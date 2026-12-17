import CryptoKit
import Foundation

enum CatalogShelfItem: Identifiable {
    case book(Book)
    case download(CatalogDownloadRecord)
    var id: UUID {
        switch self { case .book(let book): return book.id; case .download(let task): return task.id }
    }
    var readableBook: Book? { if case .book(let book) = self { return book }; return nil }
}

enum BookProgressSummary: Equatable, Sendable {
    case notStarted, started, percent(Int), completed
    var coverPercentage: String? {
        switch self {
        case .notStarted: return "0%"
        case .started: return nil
        case .percent(let value): return "\(value)%"
        case .completed: return "100%"
        }
    }
    init(position: ReadingPosition?) {
        guard let position else { self = .notStarted; return }
        guard let data = position.locationsJSON?.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let value = json["totalProgression"] as? Double, value.isFinite, (0...1).contains(value) else {
            self = .started; return
        }
        self = value == 1 ? .completed : .percent(min(99, Int(value * 100)))
    }
    func label(chinese: Bool) -> String {
        switch self {
        case .notStarted: return chinese ? "未开始" : "Not started"
        case .started: return chinese ? "阅读中" : "Started"
        case .percent(let value): return chinese ? "已读 \(value)%" : "\(value)% read"
        case .completed: return chinese ? "已读完" : "Completed"
        }
    }
}

actor CatalogIdentityResolver {
    private struct CachedDigest {
        let bytes: Int
        let modified: Date?
        let sha: String
    }
    private var digests: [URL: CachedDigest] = [:]

    func match(_ catalog: CatalogBook, among books: [Book], environment: AppServiceEnvironment) async -> CatalogBinding? {
        await matchAll([catalog], among: books, environment: environment).first
    }
    func matchAll(_ catalog: [CatalogBook], among books: [Book], environment: AppServiceEnvironment) async -> [CatalogBinding] {
        var byDigest: [String: [UUID: Book]] = [:]
        for book in books where book.format == .epub {
            guard !Task.isCancelled else { return [] }
            guard let sha = try? await digest(book.originalFileURL) else { continue }
            byDigest[sha, default: [:]][book.id] = book
        }
        return catalog.compactMap { item in
            let editions = [(item.editionVersion, item.assets.epub.sha256)] + item.knownEditions.map { ($0.editionVersion, $0.sha256) }
                + BundledStarterBook.all.filter { $0.catalogID == item.id }.map { ("lucidread-epub-f-2.0.0", $0.sha256) }
            var candidates: [UUID: CatalogBinding] = [:]
            for (edition, sha) in editions {
                for book in byDigest[sha]?.values ?? Dictionary<UUID, Book>().values {
                    candidates[book.id] = CatalogBinding(environment: environment.rawValue, catalogBookID: item.id,
                        localBookID: book.id, editionVersion: edition, actualSHA256: sha)
                }
            }
            return candidates.count == 1 ? candidates.values.first : nil
        }
    }
    private func digest(_ url: URL) async throws -> String {
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey])
        guard values.isRegularFile == true, let count = values.fileSize, count > 0, count <= 262_144_000 else {
            throw CatalogFileValidationError.invalidFile
        }
        if let cached = digests[url], cached.bytes == count, cached.modified == values.contentModificationDate { return cached.sha }
        let work = Task.detached(priority: .utility) {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            var hash = SHA256()
            var received = 0
            while true {
                try Task.checkCancellation()
                let data = try handle.read(upToCount: 65_536) ?? Data()
                if data.isEmpty { break }
                received += data.count
                guard received <= count else { throw CatalogFileValidationError.wrongSize }
                hash.update(data: data)
            }
            guard received == count else { throw CatalogFileValidationError.wrongSize }
            return hash.finalize().map { String(format: "%02x", $0) }.joined()
        }
        let sha = try await withTaskCancellationHandler(operation: { try await work.value }, onCancel: { work.cancel() })
        digests[url] = CachedDigest(bytes: count, modified: values.contentModificationDate, sha: sha)
        return sha
    }
}
