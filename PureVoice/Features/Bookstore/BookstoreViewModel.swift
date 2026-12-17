import Foundation
import Combine

enum CatalogBrowsing {
    static func filter(_ books: [CatalogBook], category: String?, query: String) -> [CatalogBook] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return books.filter { book in
            (category == nil || book.categoryID == category) && (query.isEmpty ||
                ([book.title] + book.authors).contains { $0.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil })
        }
    }
}

@MainActor
final class BookstoreViewModel: ObservableObject {
    @Published private(set) var document: CatalogDocument?
    @Published private(set) var loading = false
    @Published private(set) var loadFailed = false
    @Published private(set) var localBooks: [String: Book] = [:]
    @Published var query = ""
    @Published var categoryID: String?
    let downloads: CatalogDownloadCoordinator
    let environment: AppServiceEnvironment
    private let client: CatalogClient
    private let repository: any BookRepository
    private let catalogRepository: any CatalogRepository
    private let resolver = CatalogIdentityResolver()
    private var projectionGeneration = 0
    private var refreshSubscription: AnyCancellable?
    private struct LibraryIdentity: Hashable { let id: UUID; let url: URL }
    private var matchedIdentities: Set<LibraryIdentity>?
    private var matchedCatalogVersion: String?

    init(environment: AppServiceEnvironment, client: CatalogClient, repository: any BookRepository,
         catalogRepository: any CatalogRepository, downloads: CatalogDownloadCoordinator,
         libraryRefresh: LibraryRefreshSignal? = nil) {
        self.environment = environment; self.client = client; self.repository = repository
        self.catalogRepository = catalogRepository; self.downloads = downloads
        refreshSubscription = libraryRefresh?.objectWillChange.sink { [weak self] in
            Task { @MainActor [weak self] in await self?.refreshLibrary() }
        }
    }
    var visibleBooks: [CatalogBook] { document?.visibleBooks(includingDrafts: false) ?? [] }
    var filteredBooks: [CatalogBook] { CatalogBrowsing.filter(visibleBooks, category: categoryID, query: query) }
    var featuredBooks: [CatalogBook] {
        visibleBooks.filter { $0.featuredOrder != nil }.sorted { ($0.featuredOrder ?? 0) < ($1.featuredOrder ?? 0) }
    }
    func start() async { await downloads.restore(); await refreshLibrary() }
    func load() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        if document == nil { document = await client.cached() }
        await refreshLibrary()
        do {
            document = try await client.refresh()
            loadFailed = false
            await refreshLibrary()
        } catch { loadFailed = true }
    }
    func refreshLibrary() async {
        projectionGeneration += 1
        let generation = projectionGeneration
        do {
            let books = try await repository.allBooks()
            var bindings = try await catalogRepository.allBindings(environment: environment.rawValue)
            let mapped = Set(bindings.map(\.catalogBookID))
            let pending = Set(downloads.records.filter { $0.phase != .cancelled }.map(\.catalogBookID))
            let identities = Set(books.map { LibraryIdentity(id: $0.id, url: $0.originalFileURL) })
            if identities != matchedIdentities || document?.catalogVersion != matchedCatalogVersion {
                let candidates = visibleBooks.filter { !mapped.contains($0.id) && !pending.contains($0.id) }
                let matches = await resolver.matchAll(candidates, among: books, environment: environment)
                guard generation == projectionGeneration else { return }
                for match in matches {
                    try? await catalogRepository.bindExisting(match)
                }
                matchedIdentities = identities
                matchedCatalogVersion = document?.catalogVersion
            }
            guard generation == projectionGeneration else { return }
            bindings = try await catalogRepository.allBindings(environment: environment.rawValue)
            let byID = Dictionary(uniqueKeysWithValues: books.map { ($0.id, $0) })
            localBooks = Dictionary(uniqueKeysWithValues: bindings.compactMap { binding in
                byID[binding.localBookID].map { (binding.catalogBookID, $0) }
            })
        } catch { loadFailed = true }
    }
    func task(for book: CatalogBook) -> CatalogDownloadRecord? {
        downloads.records.first { $0.catalogBookID == book.id && $0.phase != .cancelled && $0.phase != .ready }
    }
    func coverURL(for book: CatalogBook, thumbnail: Bool = false) -> URL? {
        try? CatalogAssetPath.url(thumbnail ? book.assets.thumbnail.path : book.assets.cover.path,
            under: environment.catalogAssetsURL)
    }
}
