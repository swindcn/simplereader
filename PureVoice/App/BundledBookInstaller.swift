import Foundation

struct BundledStarterBook: Sendable {
    let resource: String
    let id: UUID
    let catalogID: String
    let sha256: String
    static let all: [Self] = [
        .init(resource: "sherlock-f2", id: UUID(uuidString: "F2000000-0000-4000-8000-000000000001")!, catalogID: "se-2d16530355d7142f", sha256: "8c7e4c58630889c539089414ece1446ee702a1236a47537c1914b2d34f1ddfb7"),
        .init(resource: "pride-f2", id: UUID(uuidString: "F2000000-0000-4000-8000-000000000002")!, catalogID: "se-3fa468545efdf1bf", sha256: "39448a15da92635f8f1c2e78f66d3a6d29e6db39e70287bbf4968ce2ba8429ae"),
        .init(resource: "gatsby-f2", id: UUID(uuidString: "F2000000-0000-4000-8000-000000000003")!, catalogID: "se-a9c0d51bd736d156", sha256: "b92576d109e46057fb9ce97937684eac716fded769ff1291235befbfb54a884e"),
        .init(resource: "time-machine-f2", id: UUID(uuidString: "F2000000-0000-4000-8000-000000000004")!, catalogID: "se-5df0d883fe692a79", sha256: "f3cd8a6d75c3ba4241830a9ed19995ad45b33e83c1ad62e19c849131be55d773")
    ]
}

@MainActor
struct BundledBookInstaller {
    static let installedDefaultsKey = "BundledBookInstaller.didInstallReviewBook.v1"

    let repository: any BookRepository
    let defaults: UserDefaults
    let sourceURLs: () -> [URL]?
    let importBook: (URL) async throws -> Void

    init(
        repository: any BookRepository,
        defaults: UserDefaults = .standard,
        sourceURL: @escaping () -> URL?,
        importBook: @escaping (URL) async throws -> Void
    ) {
        self.repository = repository
        self.defaults = defaults
        self.sourceURLs = { sourceURL().map { [$0] } }
        self.importBook = importBook
    }

    init(repository: any BookRepository, defaults: UserDefaults = .standard,
         sourceURLs: @escaping () -> [URL]?, importBook: @escaping (URL) async throws -> Void) {
        self.repository = repository
        self.defaults = defaults
        self.sourceURLs = sourceURLs
        self.importBook = importBook
    }

    func installIfNeeded() async throws {
        guard !defaults.bool(forKey: Self.installedDefaultsKey) else { return }

        let existingBooks = try await repository.allBooks()
        let pendingKey = Self.installedDefaultsKey + ".pending"
        let completedKey = Self.installedDefaultsKey + ".completedResources"
        guard defaults.bool(forKey: pendingKey) || existingBooks.isEmpty else {
            defaults.set(true, forKey: Self.installedDefaultsKey)
            return
        }

        guard let sources = sourceURLs(), !sources.isEmpty else { return }
        defaults.set(true, forKey: pendingKey)
        var completed = Set(defaults.stringArray(forKey: completedKey) ?? [])
        for source in sources where !completed.contains(source.lastPathComponent) {
            try await importBook(source)
            completed.insert(source.lastPathComponent)
            defaults.set(Array(completed), forKey: completedKey)
        }
        defaults.set(true, forKey: Self.installedDefaultsKey)
        defaults.removeObject(forKey: pendingKey)
        defaults.removeObject(forKey: completedKey)
    }
}
