import Foundation

enum CatalogError: Error, Equatable {
    case invalidDocument
    case unsupportedSchema
    case unsafeAssetPath
    case invalidResponse
}

struct CatalogDocument: Codable, Equatable, Sendable {
    let schemaVersion: Int
    let catalogVersion: String
    let territory: String
    let categories: [CatalogCategory]
    let books: [CatalogBook]

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version", catalogVersion = "catalog_version"
        case territory, categories, books
    }

    static func decode(_ data: Data) throws -> Self {
        guard data.count <= 5 * 1_024 * 1_024 else { throw CatalogError.invalidDocument }
        let value = try JSONDecoder().decode(Self.self, from: data)
        guard value.schemaVersion == 1 else { throw CatalogError.unsupportedSchema }
        guard !value.catalogVersion.isEmpty, value.territory == "US", !value.categories.isEmpty,
              value.categories.count <= 100, value.books.count <= 10_000 else { throw CatalogError.invalidDocument }
        let categoryIDs = Set(value.categories.map(\.id))
        guard categoryIDs.count == value.categories.count,
              value.categories.allSatisfy({ !$0.id.isEmpty && !$0.nameEn.isEmpty && !$0.nameZh.isEmpty }),
              Set(value.books.map(\.id)).count == value.books.count else { throw CatalogError.invalidDocument }
        for book in value.books {
            guard !book.id.isEmpty, !book.title.isEmpty, !book.editionVersion.isEmpty,
                  categoryIDs.contains(book.categoryID), !book.authors.isEmpty, !book.languages.isEmpty,
                  !book.abstract.isEmpty, !book.descriptionParagraphs.isEmpty,
                  (book.authors + book.translators + book.languages + book.descriptionParagraphs).allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
                  book.wordCount >= 0, book.featuredOrder.map({ $0 > 0 }) ?? true,
                  book.assets.epub.bytes > 0, book.assets.epub.bytes <= 262_144_000,
                  book.assets.epub.version == book.editionVersion,
                  isSHA256(book.assets.epub.sha256),
                  book.rights.territories == ["US"], !book.rights.license.isEmpty,
                  !book.rights.adaptationNotice.isEmpty,
                  book.rights.sourceURL.scheme == "https", book.rights.sourceURL.host != nil,
                  book.rights.sourceURL.user == nil, book.rights.sourceURL.password == nil else { throw CatalogError.invalidDocument }
            for path in [book.assets.epub.path, book.assets.cover.path, book.assets.thumbnail.path] {
                _ = try CatalogAssetPath.validated(path)
            }
            for edition in book.knownEditions {
                guard !edition.editionVersion.isEmpty, !edition.packageIdentifier.isEmpty,
                      isSHA256(edition.sha256) else { throw CatalogError.invalidDocument }
            }
        }
        return value
    }

    func visibleBooks(includingDrafts: Bool) -> [CatalogBook] {
        books.filter { $0.visibility == .published || (includingDrafts && $0.visibility == .draft) }
    }

    private static func isSHA256(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}

struct CatalogCategory: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let nameEn: String
    let nameZh: String
    enum CodingKeys: String, CodingKey { case id, nameEn = "name_en", nameZh = "name_zh" }
}

struct CatalogBook: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let editionVersion: String
    let title: String
    let authors: [String]
    let translators: [String]
    let languages: [String]
    let categoryID: String
    let featuredOrder: Int?
    let wordCount: Int
    let abstract: String
    let descriptionParagraphs: [String]
    let subjects: [String]
    let visibility: Visibility
    let assets: Assets
    let rights: Rights
    let knownEditions: [KnownEdition]

    enum Visibility: String, Codable, Sendable { case draft, published, hidden }
    struct ImageAsset: Codable, Equatable, Sendable { let path: String }
    struct EPUBAsset: Codable, Equatable, Sendable {
        let path: String
        let version: String
        let bytes: Int64
        let sha256: String
    }
    struct Assets: Codable, Equatable, Sendable {
        let epub: EPUBAsset
        let cover: ImageAsset
        let thumbnail: ImageAsset
    }
    struct Rights: Codable, Equatable, Sendable {
        let territories: [String]
        let license: String
        let sourceURL: URL
        let adaptationNotice: String
        let statement: String?
        enum CodingKeys: String, CodingKey {
            case territories, license, statement
            case sourceURL = "source_url", adaptationNotice = "adaptation_notice"
        }
    }
    struct KnownEdition: Codable, Equatable, Sendable {
        let editionVersion: String
        let sha256: String
        let packageIdentifier: String
        enum CodingKeys: String, CodingKey {
            case editionVersion = "edition_version", sha256, packageIdentifier = "package_identifier"
        }
    }
    enum CodingKeys: String, CodingKey {
        case id, title, authors, translators, languages, abstract, subjects, visibility, assets, rights
        case editionVersion = "edition_version", categoryID = "category_id", featuredOrder = "featured_order"
        case wordCount = "word_count", descriptionParagraphs = "description_paragraphs", knownEditions = "known_editions"
    }
}

enum CatalogAssetPath {
    static func validated(_ path: String) throws -> String {
        let pieces = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !pieces.isEmpty, pieces.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
              path.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) ||
                  (97...122).contains($0) || [45, 46, 47, 95].contains($0) }) else { throw CatalogError.unsafeAssetPath }
        return path
    }

    static func url(_ path: String, under base: URL) throws -> URL {
        guard base.scheme == "https", base.host != nil, base.user == nil, base.password == nil,
              base.query == nil, base.fragment == nil else { throw CatalogError.unsafeAssetPath }
        return base.appendingPathComponent(try validated(path))
    }
}
