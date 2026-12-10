import CoreData
import CryptoKit
import XCTest
@testable import PureVoice

final class CatalogRepositoryTests: XCTestCase {
    @MainActor
    func testCancelDuringPreparationDiscardsFilesWithoutRevivingBook() async throws {
        let persistence = try await Self.makePersistence()
        let repository = CoreDataCatalogRepository(container: persistence.container)
        let data = Data("Synthetic cancellation test".utf8)
        let source = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).epub")
        try data.write(to: source)
        defer { try? FileManager.default.removeItem(at: source) }
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let task = try await repository.enqueue(CatalogDownloadRecord(environment: "test", catalogBookID: "se-cancel",
            editionVersion: "f1", expectedBytes: Int64(data.count), expectedSHA256: digest))
        var discarded: [UUID] = []
        let importer = CatalogImportCoordinator(repository: repository, prepare: { _, id in
            _ = try await repository.cancel(environment: "test", catalogBookID: "se-cancel")
            return .fixture(id: id)
        }, discard: { discarded.append($0) })
        let committed = try await importer.importDownloadedFile(source, record: task)
        XCTAssertFalse(committed)
        XCTAssertEqual(discarded, [task.localBookID])
        let books = try await CoreDataBookRepository(container: persistence.container).allBooks()
        XCTAssertTrue(books.isEmpty)
    }
    @MainActor
    func testValidatedDownloadCommitsOneReadableBookAndBinding() async throws {
        let persistence = try await Self.makePersistence()
        let repository = CoreDataCatalogRepository(container: persistence.container)
        let bytes = Data("Synthetic catalog import test".utf8)
        let source = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).epub")
        try bytes.write(to: source)
        defer { try? FileManager.default.removeItem(at: source) }
        let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        let task = try await repository.enqueue(CatalogDownloadRecord(environment: "test", catalogBookID: "se-test",
            editionVersion: "f1", expectedBytes: Int64(bytes.count), expectedSHA256: digest))
        let importer = CatalogImportCoordinator(repository: repository,
            prepare: { _, id in .fixture(id: id) }, discard: { _ in })
        let committed = try await importer.importDownloadedFile(source, record: task)
        XCTAssertTrue(committed)
        let books = try await CoreDataBookRepository(container: persistence.container).allBooks()
        XCTAssertEqual(books.map(\.id), [task.localBookID])
        let binding = try await repository.binding(environment: "test", catalogBookID: "se-test")
        XCTAssertEqual(binding?.actualSHA256, digest)
    }

    @MainActor
    func testInvalidDownloadedHashFailsBeforePreparingOrSavingBook() async throws {
        let persistence = try await Self.makePersistence()
        let repository = CoreDataCatalogRepository(container: persistence.container)
        let source = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).epub")
        try Data(repeating: 120, count: 100).write(to: source)
        defer { try? FileManager.default.removeItem(at: source) }
        let task = try await repository.enqueue(record())
        let importer = CatalogImportCoordinator(repository: repository,
            prepare: { _, _ in XCTFail("Hash must be checked before publication preparation"); throw CatalogError.invalidDocument },
            discard: { _ in XCTFail("No prepared files to discard") })
        do { _ = try await importer.importDownloadedFile(source, record: task); XCTFail("Expected invalid hash") }
        catch { }
        let tasks = try await repository.allTasks(environment: "test")
        XCTAssertEqual(tasks.first?.phase, .failed)
        let books = try await CoreDataBookRepository(container: persistence.container).allBooks()
        XCTAssertTrue(books.isEmpty)
    }

    func testEnqueueIsIdempotentAndDoesNotCreateReadableBook() async throws {
        let persistence = try await Self.makePersistence()
        let repository = CoreDataCatalogRepository(container: persistence.container)
        let first = try await repository.enqueue(record())
        let repeated = try await repository.enqueue(record())
        XCTAssertEqual(first.localBookID, repeated.localBookID)
        let books = try await CoreDataBookRepository(container: persistence.container).allBooks()
        XCTAssertTrue(books.isEmpty)
        let tasks = try await repository.allTasks(environment: "test")
        XCTAssertEqual(tasks, [first])
        let production = try await repository.enqueue(record(environment: "production"))
        XCTAssertNotEqual(production.localBookID, first.localBookID)
    }

    func testConcurrentEnqueueUsesOneStableIdentity() async throws {
        let persistence = try await Self.makePersistence()
        let first = CoreDataCatalogRepository(container: persistence.container)
        let second = CoreDataCatalogRepository(container: persistence.container)
        let inputA = record()
        let inputB = record()
        async let a = first.enqueue(inputA)
        async let b = second.enqueue(inputB)
        let values = try await [a, b]
        XCTAssertEqual(values[0].localBookID, values[1].localBookID)
        let tasks = try await first.allTasks(environment: "test")
        XCTAssertEqual(tasks.count, 1)
    }

    func testCancellationInvalidatesLateTransitionsAndCommit() async throws {
        let persistence = try await Self.makePersistence()
        let repository = CoreDataCatalogRepository(container: persistence.container)
        var task = try await repository.enqueue(record())
        task.phase = .downloading
        task.receivedBytes = 37
        task.backgroundTaskID = 14
        task.stagingRelativePath = "test/staging/book.epub"
        task.serverReservationID = "reservation"
        let updated = try await repository.transition(task, expectedGeneration: task.generation)
        XCTAssertTrue(updated)
        let cancelledResult = try await repository.cancel(environment: "test", catalogBookID: "book")
        let cancelled = try XCTUnwrap(cancelledResult)
        XCTAssertEqual(cancelled.phase, .cancelled)
        XCTAssertEqual(cancelled.generation, task.generation + 1)
        let stale = try await repository.transition(task, expectedGeneration: task.generation)
        XCTAssertFalse(stale)
        let committed = try await repository.commit(book: .fixture(id: task.localBookID), record: task, expectedGeneration: task.generation)
        XCTAssertFalse(committed)
        let books = try await CoreDataBookRepository(container: persistence.container).allBooks()
        XCTAssertTrue(books.isEmpty)
        let retried = try await repository.enqueue(record())
        XCTAssertEqual(retried.localBookID, task.localBookID)
        XCTAssertEqual(retried.phase, .queued)
        XCTAssertGreaterThan(retried.generation, cancelled.generation)
    }

    func testCommitCreatesBookBindingAndReadyTogetherAndDeleteUnbinds() async throws {
        let persistence = try await Self.makePersistence()
        let repository = CoreDataCatalogRepository(container: persistence.container)
        let bookRepository = CoreDataBookRepository(container: persistence.container)
        let task = try await repository.enqueue(record())
        var invalidReady = task
        invalidReady.phase = .ready
        let directReady = try await repository.transition(invalidReady, expectedGeneration: task.generation)
        XCTAssertFalse(directReady)
        let book = Book.fixture(id: task.localBookID, position: ReadingPosition(href: "chapter.xhtml#p", locationsJSON: ##"{"cssSelector":"#p"}"##, progression: 0.45))
        let committed = try await repository.commit(book: book, record: task, expectedGeneration: task.generation)
        XCTAssertTrue(committed)
        let saved = try await bookRepository.book(id: book.id)
        XCTAssertEqual(saved, book)
        let binding = try await repository.binding(environment: "test", catalogBookID: "book")
        XCTAssertEqual(binding?.localBookID, book.id)
        XCTAssertEqual(binding?.actualSHA256, task.expectedSHA256)
        var replacement = book
        replacement.title = "Must not overwrite"
        let duplicate = try await repository.commit(book: replacement, record: task, expectedGeneration: task.generation)
        XCTAssertFalse(duplicate)
        let tasks = try await repository.allTasks(environment: "test")
        XCTAssertEqual(tasks.first?.phase, .ready)
        try await bookRepository.delete(id: book.id)
        let deletedBinding = try await repository.binding(environment: "test", catalogBookID: "book")
        XCTAssertNil(deletedBinding)
        let retained = try await repository.allTasks(environment: "test")
        XCTAssertTrue(retained.isEmpty)
        let retry = try await repository.enqueue(record())
        XCTAssertNotEqual(retry.localBookID, book.id)
        XCTAssertEqual(retry.phase, .queued)
    }

    func testInvalidEnvironmentAndMismatchedBookCannotCommit() async throws {
        let persistence = try await Self.makePersistence()
        let repository = CoreDataCatalogRepository(container: persistence.container)
        do {
            _ = try await repository.enqueue(record(environment: "../production"))
            XCTFail("Invalid environment must be rejected")
        } catch { }
        let task = try await repository.enqueue(record())
        let mismatched = try await repository.commit(book: .fixture(), record: task, expectedGeneration: task.generation)
        XCTAssertFalse(mismatched)
        let books = try await CoreDataBookRepository(container: persistence.container).allBooks()
        XCTAssertTrue(books.isEmpty)
    }

    func testFailedCommitRollsBackBookBindingAndReady() async throws {
        let persistence = try await Self.makePersistence()
        let repository = CoreDataCatalogRepository(container: persistence.container)
        let task = try await repository.enqueue(record())
        let context = persistence.container.viewContext
        let observer = NotificationCenter.default.addObserver(forName: .NSManagedObjectContextWillSave, object: context, queue: nil) { _ in
            for object in context.insertedObjects where object.entity.name == "BookEntity" {
                object.setValue(nil, forKey: "title")
            }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        do {
            _ = try await repository.commit(book: .fixture(id: task.localBookID), record: task, expectedGeneration: task.generation)
            XCTFail("Expected failed Core Data validation")
        } catch { }
        let binding = try await repository.binding(environment: "test", catalogBookID: "book")
        XCTAssertNil(binding)
        let tasks = try await repository.allTasks(environment: "test")
        XCTAssertEqual(tasks.first?.phase, .queued)
        let books = try await CoreDataBookRepository(container: persistence.container).allBooks()
        XCTAssertTrue(books.isEmpty)
    }

    func testLegacySQLiteMigrationPreservesEveryBookFieldAndTaskRestart() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("library.sqlite")
        let book = Book.fixture(title: "Legacy", author: "Author", format: .mobi,
            originalFileURL: URL(fileURLWithPath: "/original/book.mobi"),
            canonicalFileURL: URL(fileURLWithPath: "/canonical/book.epub"),
            coverFileURL: URL(fileURLWithPath: "/cover.jpg"),
            position: ReadingPosition(href: "OPS/part.xhtml#p4", locationsJSON: ##"{"cssSelector":"#p4","text":{"before":"one","highlight":"two","after":"three"},"totalProgression":0.43}"##, progression: 0.37),
            lastOpenedAt: Date(timeIntervalSince1970: 789), createdAt: Date(timeIntervalSince1970: 123))
        let legacy = NSPersistentContainer(name: "Legacy", managedObjectModel: PersistenceController.makeLegacyModel())
        let description = NSPersistentStoreDescription(url: url)
        description.shouldAddStoreAsynchronously = false
        legacy.persistentStoreDescriptions = [description]
        try await load(legacy)
        try await CoreDataBookRepository(container: legacy).save(book)
        for store in legacy.persistentStoreCoordinator.persistentStores {
            try legacy.persistentStoreCoordinator.remove(store)
        }
        let migrated = try await PersistenceController(storeDescription: description)
        let saved = try await CoreDataBookRepository(container: migrated.container).book(id: book.id)
        XCTAssertEqual(saved, book)
        let repository = CoreDataCatalogRepository(container: migrated.container)
        var task = try await repository.enqueue(record())
        task.phase = .interrupted
        task.receivedBytes = 89
        task.stagingRelativePath = "test/staging/book.epub"
        task.backgroundTaskID = 23
        task.serverReservationID = "reserved"
        let updated = try await repository.transition(task, expectedGeneration: task.generation)
        XCTAssertTrue(updated)
        for store in migrated.container.persistentStoreCoordinator.persistentStores {
            try migrated.container.persistentStoreCoordinator.remove(store)
        }
        let reopened = try await PersistenceController(storeDescription: description)
        let restored = try await CoreDataCatalogRepository(container: reopened.container).allTasks(environment: "test")
        XCTAssertEqual(restored, [task])
    }

    private func record(environment: String = "test") -> CatalogDownloadRecord {
        CatalogDownloadRecord(environment: environment, catalogBookID: "book", editionVersion: "f1", expectedBytes: 100, expectedSHA256: String(repeating: "a", count: 64))
    }

    private static func makePersistence() async throws -> PersistenceController {
        let description = NSPersistentStoreDescription()
        description.type = NSInMemoryStoreType
        description.shouldAddStoreAsynchronously = false
        return try await PersistenceController(storeDescription: description)
    }

    private func load(_ container: NSPersistentContainer) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            container.loadPersistentStores { _, error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume() }
            }
        }
    }
}
