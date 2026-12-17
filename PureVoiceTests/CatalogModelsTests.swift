import Foundation
import XCTest
@testable import PureVoice

final class CatalogModelsTests: XCTestCase {
    func testCompletionReceiptBackoffIsBoundedAndExpiryIsThirtyDays() {
        let now = Date(timeIntervalSince1970: 1_000)
        var receipt = CatalogCompletionReceipt(environment: "test", reservationID: UUID(), now: now)
        receipt.postpone(after: now)
        XCTAssertEqual(receipt.nextAttemptAt.timeIntervalSince(now), 60)
        for _ in 0..<20 { receipt.postpone(after: now) }
        XCTAssertEqual(receipt.nextAttemptAt.timeIntervalSince(now), 3_600)
        XCTAssertFalse(receipt.expired(at: now.addingTimeInterval(30 * 86_400 - 1)))
        XCTAssertTrue(receipt.expired(at: now.addingTimeInterval(30 * 86_400)))
    }

    func testOnlyDocumentedCompletionErrorsAreTerminal() async throws {
        for (status, code, expected) in [
            (404, "reservation_not_found", CatalogServiceError.reservationNotFound),
            (409, "reservation_inactive", .reservationInactive),
            (404, "not_found", .unavailable),
            (409, "conflict", .unavailable),
            (503, "reservation_inactive", .unavailable)
        ] {
            let transport = CatalogReceiptTransport(status: status, code: code)
            let client = CatalogServiceClient(environment: .test, identityStore: InMemoryTransferIdentityStore(), transport: transport)
            do { try await client.finish(UUID(), cancelled: false); XCTFail("Expected completion error") }
            catch let error as CatalogServiceError { XCTAssertEqual(error, expected) }
        }
    }

    func testCoverBadgeOnlyUsesReliableWholeBookPercentage() {
        XCTAssertEqual(BookProgressSummary.notStarted.coverPercentage, "0%")
        XCTAssertEqual(BookProgressSummary.percent(35).coverPercentage, "35%")
        XCTAssertEqual(BookProgressSummary.completed.coverPercentage, "100%")
        XCTAssertNil(BookProgressSummary.started.coverPercentage)
    }
    func testUITestBackgroundSessionCannotCancelNormalDeviceDownloads() {
        let normal = BackgroundCatalogDownloader.identifier(.test)
        let isolated = BackgroundCatalogDownloader.identifier(.test, testingNamespace: UUID().uuidString)
        XCTAssertNotEqual(normal, isolated)
        XCTAssertNotEqual(isolated, BackgroundCatalogDownloader.identifier(.production))
        XCTAssertEqual(normal, BackgroundCatalogDownloader.identifier(.test, testingNamespace: "invalid"))
    }
    func testCatalogETag304AndOfflineCachePreserveLastValidVersion() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = CatalogCache(directory: directory)
        let url = URL(string: "https://example.invalid/catalog/current.json")!
        let transport = CatalogFixtureTransport(data: try fixture())
        let client = CatalogClient(url: url, cache: cache, transport: transport)
        let first = try await client.refresh()
        let second = try await client.refresh()
        XCTAssertEqual(first, second)
        let etag = await transport.lastETag
        XCTAssertEqual(etag, "fixture-etag")
        do { _ = try await client.refresh(); XCTFail("Third request must be offline") }
        catch { }
        let cached = await client.cached()
        XCTAssertEqual(cached, first)
    }
    func testHTTPBufferRejectsAdvertisedAndStreamingOversizeBodies() throws {
        XCTAssertThrowsError(try CatalogResponseBuffer(expectedBytes: 6, limit: 5))
        var buffer = try CatalogResponseBuffer(expectedBytes: -1, limit: 5)
        try buffer.append(Data("123".utf8))
        XCTAssertEqual(buffer.data.count, 3)
        XCTAssertThrowsError(try buffer.append(Data("456".utf8)))
        XCTAssertEqual(buffer.data.count, 3)
    }
    func testBatchIdentityMatchingUsesExactBytesAndRejectsAmbiguousCopies() async throws {
        let document = try CatalogDocument.decode(fixture())
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/bookstore/tiny-resource.txt")
        let book = Book.fixture(title: "Renamed by user", originalFileURL: source)
        let resolver = CatalogIdentityResolver()
        let match = await resolver.matchAll(document.books, among: [book], environment: .test)
        XCTAssertEqual(match.first?.localBookID, book.id)
        var duplicate = book
        duplicate.id = UUID()
        let ambiguous = await resolver.matchAll(document.books, among: [book, duplicate], environment: .test)
        XCTAssertTrue(ambiguous.isEmpty)
        let sameTitleDifferentFile = Book.fixture(title: document.books[0].title)
        let unknown = await resolver.matchAll(document.books, among: [sameTitleDifferentFile], environment: .test)
        XCTAssertTrue(unknown.isEmpty)
    }
    func testBookstoreNavigationAndSearchUseSeparateFourthTab() throws {
        XCTAssertEqual(AppTab.allCases.count, 4)
        XCTAssertEqual(AppTab.allCases.map { $0.title(in: AppStrings(language: .english)) },
            ["Library", "Bookstore", "Import", "Settings"])
        let document = try CatalogDocument.decode(fixture())
        XCTAssertEqual(CatalogBrowsing.filter(document.books, category: nil, query: "FIXTURE AUTHOR").count, 1)
        XCTAssertTrue(CatalogBrowsing.filter(document.books, category: "missing", query: "").isEmpty)
        XCTAssertTrue(CatalogBrowsing.filter(document.books, category: nil, query: "unknown title").isEmpty)
    }
    func testWholeBookProgressDoesNotMistakeResourceProgressForWholeBook() {
        XCTAssertEqual(BookProgressSummary(position: nil), .notStarted)
        XCTAssertEqual(BookProgressSummary(position: ReadingPosition(href: "chapter.xhtml", progression: 0.7)), .started)
        XCTAssertEqual(BookProgressSummary(position: ReadingPosition(href: "chapter.xhtml",
            locationsJSON: ##"{"totalProgression":0.999}"##, progression: 0.999)), .percent(99))
        XCTAssertEqual(BookProgressSummary(position: ReadingPosition(href: "chapter.xhtml",
            locationsJSON: ##"{"totalProgression":1}"##, progression: 1)), .completed)
    }
    func testCatalogCacheRejectsInvalidReplacementAndRetainsLastGoodDocument() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = CatalogCache(directory: directory)
        let original = try fixture()
        try await cache.store(original, etag: "version-1")
        do { try await cache.store(Data("broken".utf8), etag: "broken"); XCTFail("Invalid replacement") }
        catch { }
        let saved = try await cache.load()
        XCTAssertEqual(saved?.data, original)
        XCTAssertEqual(saved?.etag, "version-1")
    }

    func testDownloadSchedulingHasTwoTransfersAndExcludesTerminalTasks() {
        func task(_ id: String, _ phase: CatalogDownloadPhase) -> CatalogDownloadRecord {
            var value = CatalogDownloadRecord(environment: "test", catalogBookID: id,
                editionVersion: "f1", expectedBytes: 100, expectedSHA256: String(repeating: "a", count: 64))
            value.phase = phase
            return value
        }
        let tasks = [task("active", .downloading), task("first", .queued), task("second", .queued), task("done", .ready)]
        XCTAssertEqual(CatalogDownloadScheduling.next(tasks, activeIDs: [tasks[0].id]).map(\.catalogBookID), ["first"])
        XCTAssertTrue(CatalogDownloadScheduling.next(tasks, activeIDs: Set(tasks.prefix(2).map(\.id))).isEmpty)
    }

    func testSignedDownloadURLMustRemainInSamePrivateCatalogBucket() throws {
        let root = AppServiceEnvironment.test.serviceRoot
        XCTAssertNoThrow(try CatalogDownloadAuthorization.validateURL(
            URL(string: root.absoluteString + "/storage/v1/object/sign/book-catalog/books/se-test/f1/book.epub?token=abc")!, root: root))
        for address in ["https://evil.example/book.epub", root.absoluteString + "/storage/v1/object/public/book-catalog/book.epub", "http://txjgilxfwoxwplwrtgvj.supabase.co/book.epub"] {
            XCTAssertThrowsError(try CatalogDownloadAuthorization.validateURL(URL(string: address)!, root: root))
        }
    }
    private func fixture() throws -> Data {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/bookstore/catalog-v1.json")
        return try Data(contentsOf: url)
    }

    func testDecodesRuntimeFixtureAndPreservesParagraphsAndEdition() throws {
        let document = try CatalogDocument.decode(fixture())
        XCTAssertEqual(document.books.count, 1)
        XCTAssertEqual(document.books[0].id, "se-fixture-book")
        XCTAssertEqual(document.books[0].descriptionParagraphs.count, 2)
        XCTAssertEqual(document.books[0].editionVersion, document.books[0].assets.epub.version)
        XCTAssertEqual(document.books[0].assets.epub.bytes, 49)
        XCTAssertTrue(document.visibleBooks(includingDrafts: false).isEmpty)
        XCTAssertEqual(document.visibleBooks(includingDrafts: true).count, 1)
    }

    func testRejectsUnknownSchemaDuplicateIDAndUnsafePaths() throws {
        let original = try JSONSerialization.jsonObject(with: fixture()) as! [String: Any]
        var unknown = original
        unknown["schema_version"] = 2
        XCTAssertThrowsError(try CatalogDocument.decode(JSONSerialization.data(withJSONObject: unknown)))
        var duplicate = original
        let books = original["books"] as! [[String: Any]]
        duplicate["books"] = books + books
        XCTAssertThrowsError(try CatalogDocument.decode(JSONSerialization.data(withJSONObject: duplicate)))
        for path in ["../secret", "https://evil.example/book.epub", "/absolute", "books/%2e%2e/a", "books\\a", "books/a?token=x"] {
            XCTAssertThrowsError(try CatalogAssetPath.validated(path))
        }
    }

    func testRejectsMalformedHashSizeAndNonStringAuthors() throws {
        let original = try JSONSerialization.jsonObject(with: fixture()) as! [String: Any]
        var malformed = original
        var books = original["books"] as! [[String: Any]]
        books[0]["authors"] = "not-an-array"
        malformed["books"] = books
        XCTAssertThrowsError(try CatalogDocument.decode(JSONSerialization.data(withJSONObject: malformed)))
        for size in [0, -1, 262_144_001] {
            var broken = original
            var rows = original["books"] as! [[String: Any]]
            var assets = rows[0]["assets"] as! [String: Any]
            var epub = assets["epub"] as! [String: Any]
            epub["bytes"] = size
            assets["epub"] = epub
            rows[0]["assets"] = assets
            broken["books"] = rows
            XCTAssertThrowsError(try CatalogDocument.decode(JSONSerialization.data(withJSONObject: broken)))
        }
    }

    func testSafeAssetURLStaysUnderConfiguredBase() throws {
        let base = URL(string: "https://example.invalid/catalog/")!
        XCTAssertEqual(try CatalogAssetPath.url("books/se-a/f1/cover.jpg", under: base).absoluteString,
            "https://example.invalid/catalog/books/se-a/f1/cover.jpg")
        XCTAssertThrowsError(try CatalogAssetPath.url("books/a", under: URL(string: "http://example.invalid/")!))
    }
}

private actor CatalogReceiptTransport: WebTransferTransport {
    let status: Int
    let code: String
    init(status: Int, code: String) { self.status = status; self.code = code }
    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let data = try JSONSerialization.data(withJSONObject: ["error": ["code": code]])
        return (data, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
}

private actor CatalogFixtureTransport: WebTransferTransport {
    let data: Data
    private var count = 0
    private(set) var lastETag: String?
    init(data: Data) { self.data = data }
    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        count += 1
        lastETag = request.value(forHTTPHeaderField: "If-None-Match")
        guard count <= 2 else { throw URLError(.notConnectedToInternet) }
        return (count == 1 ? data : Data(), HTTPURLResponse(url: request.url!, statusCode: count == 1 ? 200 : 304,
            httpVersion: nil, headerFields: ["ETag": "fixture-etag"])!)
    }
}
