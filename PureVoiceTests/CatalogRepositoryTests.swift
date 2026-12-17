import CoreData
import CryptoKit
import XCTest
@testable import PureVoice

final class CatalogRepositoryTests: XCTestCase {
    func testCompletionReceiptCommitsAtomicallyAndSurvivesBookDeletionAndRedownload() async throws {
        let persistence = try await Self.makePersistence()
        let repository = CoreDataCatalogRepository(container: persistence.container)
        let books = CoreDataBookRepository(container: persistence.container)
        var first = record()
        first.serverReservationID = UUID().uuidString
        first = try await repository.enqueue(first)
        let committed = try await repository.commit(book: .fixture(id: first.id), record: first, expectedGeneration: 0)
        XCTAssertTrue(committed)
        let duplicate = try await repository.commit(book: .fixture(id: first.id), record: first, expectedGeneration: 0)
        XCTAssertFalse(duplicate)
        try await books.delete(id: first.id)
        let afterDelete = try await repository.pendingCompletionReceipts(environment: "test", dueBefore: .distantFuture, limit: 16)
        XCTAssertEqual(afterDelete.map(\.reservationID), [UUID(uuidString: first.serverReservationID!)!])
        var second = record()
        second.serverReservationID = UUID().uuidString
        second = try await repository.enqueue(second)
        let newCommit = try await repository.commit(book: .fixture(id: second.id), record: second, expectedGeneration: 0)
        XCTAssertTrue(newCommit)
        let receipts = try await repository.pendingCompletionReceipts(environment: "test", dueBefore: .distantFuture, limit: 16)
        XCTAssertEqual(receipts.count, 2)
        XCTAssertEqual(Set(receipts.map(\.reservationID)).count, 2)
        let production = try await repository.pendingCompletionReceipts(environment: "production", dueBefore: .distantFuture, limit: 16)
        XCTAssertTrue(production.isEmpty)
    }

    @MainActor
    func testCompletionReceiptTriggersAreSingleFlightAndBounded() async throws {
        let persistence = try await Self.makePersistence()
        let repository = CoreDataCatalogRepository(container: persistence.container)
        for index in 0..<20 {
            var task = record()
            task.catalogBookID = "receipt-\(index)"
            task.serverReservationID = UUID().uuidString
            task = try await repository.enqueue(task)
            _ = try await repository.commit(book: .fixture(id: task.id), record: task, expectedGeneration: 0)
        }
        let authorizer = ReceiptTestAuthorizer(failure: nil, holdFirst: true)
        let importer = CatalogImportCoordinator(repository: repository, prepare: { _, id in .fixture(id: id) }, discard: { _ in })
        let coordinator = CatalogDownloadCoordinator(environment: .test, repository: repository,
            downloader: CatalogFakeDownloader(), authorizer: authorizer, importer: importer,
            stagingRoot: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        coordinator.retryCompletionReceipts()
        await authorizer.waitUntilStarted()
        for _ in 0..<20 { coordinator.retryCompletionReceipts() }
        let inFlightCalls = await authorizer.calls
        XCTAssertEqual(inFlightCalls, 1)
        await authorizer.releaseFirst()
        await coordinator.flushCompletionReceipts()
        let firstBatch = await authorizer.calls
        XCTAssertEqual(firstBatch, 16)
        let remaining = try await repository.pendingCompletionReceipts(environment: "test", dueBefore: .distantFuture, limit: 100)
        XCTAssertEqual(remaining.count, 4)
        await coordinator.flushCompletionReceipts()
        let finalCalls = await authorizer.calls
        XCTAssertEqual(finalCalls, 20)
        let final = try await repository.pendingCompletionReceipts(environment: "test", dueBefore: .distantFuture, limit: 100)
        XCTAssertTrue(final.isEmpty)
    }

    @MainActor
    func testCompletionReceiptRetriesWithBackoffAndDoesNotBlockReadyBook() async throws {
        let persistence = try await Self.makePersistence()
        let repository = CoreDataCatalogRepository(container: persistence.container)
        var task = record()
        task.serverReservationID = UUID().uuidString
        task = try await repository.enqueue(task)
        _ = try await repository.commit(book: .fixture(id: task.id), record: task, expectedGeneration: 0)
        let authorizer = ReceiptTestAuthorizer(failure: .unavailable)
        var clock = Date().addingTimeInterval(5)
        let importer = CatalogImportCoordinator(repository: repository, prepare: { _, id in .fixture(id: id) }, discard: { _ in })
        let coordinator = CatalogDownloadCoordinator(environment: .test, repository: repository,
            downloader: CatalogFakeDownloader(), authorizer: authorizer, importer: importer,
            stagingRoot: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), now: { clock })
        await coordinator.flushCompletionReceipts()
        let firstCalls = await authorizer.calls
        XCTAssertEqual(firstCalls, 1)
        let pending = try await repository.pendingCompletionReceipts(environment: "test", dueBefore: .distantFuture, limit: 16)
        XCTAssertEqual(pending.first?.attempts, 1)
        let ready = try await repository.allTasks(environment: "test")
        XCTAssertEqual(ready.first?.phase, .ready)
        XCTAssertNil(coordinator.error)
        await coordinator.flushCompletionReceipts()
        let repeatedCalls = await authorizer.calls
        XCTAssertEqual(repeatedCalls, 1)
        clock = clock.addingTimeInterval(61)
        await authorizer.setFailure(nil)
        await coordinator.flushCompletionReceipts()
        let finalCalls = await authorizer.calls
        XCTAssertEqual(finalCalls, 2)
        let remaining = try await repository.pendingCompletionReceipts(environment: "test", dueBefore: .distantFuture, limit: 16)
        XCTAssertTrue(remaining.isEmpty)
        let book = try await CoreDataBookRepository(container: persistence.container).book(id: task.id)
        XCTAssertNotNil(book)
    }

    @MainActor
    func testTerminalCompletionReceiptDoesNotRetryOrDeleteBook() async throws {
        for failure in [CatalogServiceError.reservationNotFound, .reservationInactive] {
            let persistence = try await Self.makePersistence()
            let repository = CoreDataCatalogRepository(container: persistence.container)
            var task = record()
            task.serverReservationID = UUID().uuidString
            task = try await repository.enqueue(task)
            _ = try await repository.commit(book: .fixture(id: task.id), record: task, expectedGeneration: 0)
            let authorizer = ReceiptTestAuthorizer(failure: failure)
            let importer = CatalogImportCoordinator(repository: repository, prepare: { _, id in .fixture(id: id) }, discard: { _ in })
            let coordinator = CatalogDownloadCoordinator(environment: .test, repository: repository,
                downloader: CatalogFakeDownloader(), authorizer: authorizer, importer: importer,
                stagingRoot: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
            await coordinator.flushCompletionReceipts()
            await coordinator.flushCompletionReceipts()
            let calls = await authorizer.calls
            XCTAssertEqual(calls, 1)
            let pending = try await repository.pendingCompletionReceipts(environment: "test", dueBefore: .distantFuture, limit: 16)
            XCTAssertTrue(pending.isEmpty)
            let book = try await CoreDataBookRepository(container: persistence.container).book(id: task.id)
            XCTAssertNotNil(book)
        }
    }

    func testCatalogV120SQLiteMigrationPreservesBooksAndPendingDownloads() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let description = NSPersistentStoreDescription(url: directory.appendingPathComponent("v120.sqlite"))
        description.shouldAddStoreAsynchronously = false
        let old = NSPersistentContainer(name: "V120", managedObjectModel: PersistenceController.makeCatalogModel())
        old.persistentStoreDescriptions = [description]
        try await load(old)
        let book = Book.fixture(position: .init(href: "chapter.xhtml#p3", progression: 0.44))
        try await CoreDataBookRepository(container: old).save(book)
        let task = try await CoreDataCatalogRepository(container: old).enqueue(record())
        for store in old.persistentStoreCoordinator.persistentStores { try old.persistentStoreCoordinator.remove(store) }
        let migrated = try await PersistenceController(storeDescription: description)
        let saved = try await CoreDataBookRepository(container: migrated.container).book(id: book.id)
        XCTAssertEqual(saved, book)
        let repository = CoreDataCatalogRepository(container: migrated.container)
        let tasks = try await repository.allTasks(environment: "test")
        XCTAssertEqual(tasks, [task])
        let pending = try await repository.pendingCompletionReceipts(environment: "test", dueBefore: .distantFuture, limit: 16)
        XCTAssertTrue(pending.isEmpty)
    }

    func testCompletionReceiptPersistsAcrossSQLiteReopenAndConcurrentFailureCannotRecreateAcknowledgedReceipt() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let description = NSPersistentStoreDescription(url: directory.appendingPathComponent("outbox.sqlite"))
        description.shouldAddStoreAsynchronously = false
        let first = try await PersistenceController(storeDescription: description)
        let repository = CoreDataCatalogRepository(container: first.container)
        var task = record()
        task.serverReservationID = UUID().uuidString
        task = try await repository.enqueue(task)
        _ = try await repository.commit(book: .fixture(id: task.id), record: task, expectedGeneration: 0)
        for store in first.container.persistentStoreCoordinator.persistentStores { try first.container.persistentStoreCoordinator.remove(store) }
        let reopened = try await PersistenceController(storeDescription: description)
        let restored = CoreDataCatalogRepository(container: reopened.container)
        let pending = try await restored.pendingCompletionReceipts(environment: "test", dueBefore: .distantFuture, limit: 16)
        let receipt = try XCTUnwrap(pending.first)
        XCTAssertEqual(receipt.reservationID, UUID(uuidString: task.serverReservationID!))
        try await restored.removeCompletionReceipt(receipt)
        try await restored.postponeCompletionReceipt(receipt, now: Date())
        let remaining = try await restored.pendingCompletionReceipts(environment: "test", dueBefore: .distantFuture, limit: 16)
        XCTAssertTrue(remaining.isEmpty)
    }

    func testCancelledDownloadDoesNotPreventMatchingLaterLocalImport() async throws {
        let persistence = try await Self.makePersistence()
        let repository = CoreDataCatalogRepository(container: persistence.container)
        let task = try await repository.enqueue(record())
        _ = try await repository.cancel(environment: "test", catalogBookID: task.catalogBookID)
        let book = Book.fixture(position: ReadingPosition(href: "saved.xhtml", progression: 0.4))
        try await CoreDataBookRepository(container: persistence.container).save(book)
        let binding = CatalogBinding(environment: "test", catalogBookID: task.catalogBookID, localBookID: book.id,
            editionVersion: task.editionVersion, actualSHA256: task.expectedSHA256)
        try await repository.bindExisting(binding)
        let saved = try await repository.allBindings(environment: "test")
        XCTAssertEqual(saved, [binding])
        let tasks = try await repository.allTasks(environment: "test")
        XCTAssertTrue(tasks.isEmpty)
        let unchanged = try await CoreDataBookRepository(container: persistence.container).book(id: book.id)
        XCTAssertEqual(unchanged, book)
    }
    @MainActor
    func testRestartRemovesOnlyOrphanTransferFiles() async throws {
        let persistence = try await Self.makePersistence()
        let repository = CoreDataCatalogRepository(container: persistence.container)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let orphan = root.appendingPathComponent(CatalogTransferKey(id: UUID(), generation: 0).filename)
        let unrelated = root.appendingPathComponent("unrelated.txt")
        try Data("old transfer".utf8).write(to: orphan)
        try Data("keep".utf8).write(to: unrelated)
        let importer = CatalogImportCoordinator(repository: repository, prepare: { _, id in .fixture(id: id) }, discard: { _ in })
        let coordinator = CatalogDownloadCoordinator(environment: .test, repository: repository,
            downloader: CatalogFakeDownloader(), authorizer: CatalogFakeAuthorizer(), importer: importer, stagingRoot: root)
        await coordinator.restore()
        XCTAssertFalse(FileManager.default.fileExists(atPath: orphan.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: unrelated.path))
    }
    func testAutomaticRestartCannotReviveCancelledGeneration() async throws {
        let persistence = try await Self.makePersistence()
        let repository = CoreDataCatalogRepository(container: persistence.container)
        var task = try await repository.enqueue(record())
        task.phase = .interrupted
        _ = try await repository.transition(task, expectedGeneration: task.generation)
        _ = try await repository.cancel(environment: "test", catalogBookID: task.catalogBookID)
        let restarted = try await repository.restartInterrupted(task)
        XCTAssertFalse(restarted)
        let saved = try await repository.allTasks(environment: "test")
        XCTAssertEqual(saved.first?.phase, .cancelled)
    }
    @MainActor
    func testExpiredURLRetriesOnceAndNetworkWaitingResumesOnProgress() async throws {
        let persistence = try await Self.makePersistence()
        let repository = CoreDataCatalogRepository(container: persistence.container)
        let fixtureURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/bookstore/catalog-v1.json")
        let book = try CatalogDocument.decode(Data(contentsOf: fixtureURL)).books[0]
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let importer = CatalogImportCoordinator(repository: repository, prepare: { _, id in .fixture(id: id) }, discard: { _ in })
        let downloader = CatalogFakeDownloader()
        let coordinator = CatalogDownloadCoordinator(environment: .test, repository: repository,
            downloader: downloader, authorizer: CatalogFakeAuthorizer(), importer: importer, stagingRoot: root)
        var phases: [CatalogDownloadPhase] = []
        coordinator.onPhaseChanged = { phases.append($0.phase) }
        await coordinator.restore()
        try await coordinator.add(book)
        let record = try XCTUnwrap(coordinator.records.first)
        let key = CatalogTransferKey(id: record.id, generation: record.generation)
        await coordinator.receive(.waiting(key))
        XCTAssertEqual(coordinator.records.first?.phase, .waitingForNetwork)
        await coordinator.receive(.progress(key, 1))
        XCTAssertEqual(coordinator.records.first?.phase, .downloading)
        await coordinator.receive(.progress(key, 2))
        XCTAssertEqual(phases.filter { $0 == .downloading }.count, 2)
        await coordinator.receive(.completed(key, root.appendingPathComponent(key.filename), 403))
        XCTAssertEqual(coordinator.records.first?.phase, .downloading)
        let prepared = await downloader.prepared
        XCTAssertEqual(prepared, 2)
        await coordinator.receive(.failed(key, -999, nil))
        XCTAssertEqual(coordinator.records.first?.phase, .downloading)
        let replacement = try XCTUnwrap(coordinator.records.first)
        let replacementKey = CatalogTransferKey(id: replacement.id, generation: replacement.generation)
        await coordinator.receive(.completed(replacementKey, root.appendingPathComponent(replacementKey.filename), 403))
        XCTAssertEqual(coordinator.records.first?.phase, .interrupted)
        let finalCount = await downloader.prepared
        XCTAssertEqual(finalCount, 2)
    }
    @MainActor
    func testRestartReconcilesMissingSystemTaskAndAutomaticallyReauthorizesDownload() async throws {
        let persistence = try await Self.makePersistence()
        let repository = CoreDataCatalogRepository(container: persistence.container)
        let fixtureURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/bookstore/catalog-v1.json")
        let book = try CatalogDocument.decode(Data(contentsOf: fixtureURL)).books[0]
        var task = CatalogDownloadRecord(environment: "test", catalogBookID: book.id,
            editionVersion: book.editionVersion, expectedBytes: book.assets.epub.bytes, expectedSHA256: book.assets.epub.sha256)
        task.bookSnapshot = book
        task = try await repository.enqueue(task)
        task.phase = .downloading; task.backgroundTaskID = 99
        _ = try await repository.transition(task, expectedGeneration: task.generation)
        let downloader = CatalogFakeDownloader()
        let importer = CatalogImportCoordinator(repository: repository, prepare: { _, id in .fixture(id: id) }, discard: { _ in })
        let coordinator = CatalogDownloadCoordinator(environment: .test, repository: repository,
            downloader: downloader, authorizer: CatalogFakeAuthorizer(), importer: importer,
            stagingRoot: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        await coordinator.restore()
        XCTAssertEqual(coordinator.records.first?.phase, .downloading)
        XCTAssertEqual(coordinator.records.first?.backgroundTaskID, 1)
    }
    func testRetryCanRefreshUncommittedEditionWithoutReusingOldResumeData() async throws {
        let persistence = try await Self.makePersistence()
        let repository = CoreDataCatalogRepository(container: persistence.container)
        let first = try await repository.enqueue(record())
        _ = try await repository.cancel(environment: "test", catalogBookID: first.catalogBookID)
        var replacement = record()
        replacement.editionVersion = "f2"
        replacement.expectedBytes = 200
        replacement.expectedSHA256 = String(repeating: "b", count: 64)
        let retried = try await repository.enqueue(replacement)
        XCTAssertEqual(retried.id, first.id)
        XCTAssertEqual(retried.editionVersion, "f2")
        XCTAssertEqual(retried.expectedBytes, 200)
        XCTAssertEqual(retried.expectedSHA256, replacement.expectedSHA256)
        XCTAssertNil(retried.resumeData)
    }
    func testDownloadShelfItemKeepsIdentityButCannotBecomeReadingCandidate() {
        let task = record()
        let placeholder = CatalogShelfItem.download(task)
        let ready = CatalogShelfItem.book(.fixture(id: task.localBookID))
        XCTAssertEqual(placeholder.id, ready.id)
        XCTAssertNil(placeholder.readableBook)
        XCTAssertNotNil(ready.readableBook)
    }
    @MainActor
    func testThreeDownloadsStartOnlyTwoAndCancelStartsQueuedThird() async throws {
        let persistence = try await Self.makePersistence()
        let repository = CoreDataCatalogRepository(container: persistence.container)
        let downloader = CatalogFakeDownloader()
        let fixtureURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/bookstore/catalog-v1.json")
        let source = try JSONSerialization.jsonObject(with: Data(contentsOf: fixtureURL)) as! [String: Any]
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let importer = CatalogImportCoordinator(repository: repository, prepare: { _, id in .fixture(id: id) }, discard: { _ in })
        let coordinator = CatalogDownloadCoordinator(environment: .test, repository: repository,
            downloader: downloader, authorizer: CatalogFakeAuthorizer(), importer: importer, stagingRoot: root)
        await coordinator.restore()
        for index in 1...3 {
            var document = source
            var rows = document["books"] as! [[String: Any]]
            rows[0]["id"] = "se-queue-\(index)"
            document["books"] = rows
            let book = try CatalogDocument.decode(JSONSerialization.data(withJSONObject: document)).books[0]
            try await coordinator.add(book)
        }
        XCTAssertEqual(coordinator.records.filter { $0.phase == .downloading }.count, 2)
        XCTAssertEqual(coordinator.records.filter { $0.phase == .queued }.count, 1)
        let first = try XCTUnwrap(coordinator.records.first { $0.catalogBookID == "se-queue-1" })
        await coordinator.cancel(first)
        XCTAssertEqual(coordinator.records.first { $0.catalogBookID == "se-queue-3" }?.phase, .downloading)
        let started = await downloader.prepared
        XCTAssertEqual(started, 3)
    }
    func testExistingBindingKeepsOriginalBookAndPositionAndDoesNotCreateTask() async throws {
        let persistence = try await Self.makePersistence()
        let repository = CoreDataCatalogRepository(container: persistence.container)
        let books = CoreDataBookRepository(container: persistence.container)
        let book = Book.fixture(position: ReadingPosition(href: "original.xhtml", progression: 0.4))
        try await books.save(book)
        let relation = CatalogBinding(environment: "test", catalogBookID: "se-known", localBookID: book.id,
            editionVersion: "original", actualSHA256: String(repeating: "a", count: 64))
        try await repository.bindExisting(relation)
        let bindings = try await repository.allBindings(environment: "test")
        XCTAssertEqual(bindings, [relation])
        let saved = try await books.book(id: book.id)
        XCTAssertEqual(saved, book)
        let tasks = try await repository.allTasks(environment: "test")
        XCTAssertTrue(tasks.isEmpty)
    }
    @MainActor
    func testDownloadCoordinatorRejectsCancelledLateCompletion() async throws {
        let persistence = try await Self.makePersistence()
        let repository = CoreDataCatalogRepository(container: persistence.container)
        let downloader = CatalogFakeDownloader()
        let fixtureURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/bookstore/catalog-v1.json")
        let book = try CatalogDocument.decode(Data(contentsOf: fixtureURL)).books[0]
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let importer = CatalogImportCoordinator(repository: repository, prepare: { _, _ in
            XCTFail("Cancelled completion must not import"); throw CancellationError()
        }, discard: { _ in })
        let coordinator = CatalogDownloadCoordinator(environment: .test, repository: repository,
            downloader: downloader, authorizer: CatalogFakeAuthorizer(), importer: importer, stagingRoot: root)
        await coordinator.restore()
        try await coordinator.add(book)
        let first = try XCTUnwrap(coordinator.records.first)
        XCTAssertEqual(first.phase, .downloading)
        await coordinator.cancel(first)
        let file = root.appendingPathComponent("late.epub")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("late".utf8).write(to: file)
        await coordinator.receive(.completed(CatalogTransferKey(id: first.id, generation: first.generation), file, 200))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(coordinator.records.first?.phase, .cancelled)
        let books = try await CoreDataBookRepository(container: persistence.container).allBooks()
        XCTAssertTrue(books.isEmpty)
    }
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
        var input = record()
        input.serverReservationID = UUID().uuidString
        let task = try await repository.enqueue(input)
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
        let receipts = try await repository.pendingCompletionReceipts(environment: "test", dueBefore: .distantFuture, limit: 16)
        XCTAssertTrue(receipts.isEmpty)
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

private actor ReceiptTestAuthorizer: CatalogDownloadAuthorizing {
    private var failure: CatalogServiceError?
    private(set) var calls = 0
    private let holdFirst: Bool
    private var first: CheckedContinuation<Void, Never>?
    init(failure: CatalogServiceError?, holdFirst: Bool = false) { self.failure = failure; self.holdFirst = holdFirst }
    func setFailure(_ value: CatalogServiceError?) { failure = value }
    func waitUntilStarted() async { while calls == 0 { await Task.yield() } }
    func releaseFirst() { first?.resume(); first = nil }
    func authorize(_ book: CatalogBook) async throws -> CatalogDownloadAuthorization { throw CatalogServiceError.unavailable }
    func finish(_ id: UUID, cancelled: Bool) async throws {
        calls += 1
        if holdFirst && calls == 1 { await withCheckedContinuation { first = $0 } }
        if let failure { throw failure }
    }
}

private actor CatalogFakeDownloader: CatalogFileDownloading {
    private(set) var prepared = 0
    func setEventHandler(_ handler: @escaping @Sendable (CatalogTransferEvent) -> Void) async {}
    func prepare(url: URL, key: CatalogTransferKey, resumeData: Data?) async throws -> Int { prepared += 1; return prepared }
    func resume(_ id: Int) async {}
    func cancel(_ id: Int) async {}
    func snapshots() async -> [CatalogTransferSnapshot] { [] }
}

private struct CatalogFakeAuthorizer: CatalogDownloadAuthorizing {
    func authorize(_ book: CatalogBook) async throws -> CatalogDownloadAuthorization {
        let url = URL(string: "https://txjgilxfwoxwplwrtgvj.supabase.co/storage/v1/object/sign/book-catalog/" + book.assets.epub.path + "?token=fixture")!
        return CatalogDownloadAuthorization(reservationID: UUID(), catalogBookID: book.id,
            editionVersion: book.editionVersion, byteSize: book.assets.epub.bytes,
            sha256: book.assets.epub.sha256, download: .init(url: url))
    }
    func finish(_ id: UUID, cancelled: Bool) async throws {}
}
