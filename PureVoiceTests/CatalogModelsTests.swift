import Foundation
import XCTest
@testable import PureVoice

final class CatalogModelsTests: XCTestCase {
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
