import Foundation

enum AppServiceEnvironment: String, Sendable {
    case test
    case production

    static var current: Self {
        resolve(Bundle.main.object(forInfoDictionaryKey: "LucidReadServiceEnvironment") as? String)
    }

    static func resolve(_ value: String?) -> Self {
        value == "production" ? .production : .test
    }

    var projectRef: String {
        self == .test ? "txjgilxfwoxwplwrtgvj" : "nzksxspznpkquybprqms"
    }
    var serviceRoot: URL { URL(string: "https://\(projectRef).supabase.co")! }
    var transferURL: URL { serviceRoot.appendingPathComponent("functions/v1/transfer") }
    var purchaseSyncURL: URL { serviceRoot.appendingPathComponent("functions/v1/purchase-sync") }
    var catalogAssetsURL: URL { serviceRoot.appendingPathComponent("storage/v1/object/public/book-catalog-assets") }
    var catalogURL: URL { catalogAssetsURL.appendingPathComponent("catalog/current.json") }
    var analyticsURL: URL { serviceRoot.appendingPathComponent("functions/v1/analytics/events") }
    var transferPageURL: URL {
        URL(string: self == .test ? "https://www.wildgrassx.com/transfer-test" : "https://www.wildgrassx.com/transfer")!
    }
    var transferKeychainService: String {
        "com.taotaoxiaoshuo.purevoice.web-transfer" + (self == .test ? ".test" : "")
    }
    var analyticsKeychainService: String {
        "com.simplevoice.reader.analytics" + (self == .test ? ".test" : "")
    }
}

@MainActor
final class LibraryRefreshSignal: ObservableObject {
    @Published private(set) var generation = 0

    func refresh() {
        generation += 1
    }
}

@MainActor
struct AppDependencies {
    let repository: any BookRepository
    let importCoordinator: ImportCoordinator
    let webTransferViewModel: WebTransferViewModel
    let transferIdentityStore: any TransferIdentityStoring
    let serverGrantEntitlementProvider: any ServerGrantEntitlementProviding
    let libraryRefresh: LibraryRefreshSignal
    let appStateRestorer: AppStateRestorer
    let analytics: AnalyticsService
    let bookstore: BookstoreViewModel?

    static func makeProduction() async throws -> AppDependencies {
        let persistence = try await PersistenceController()
        let fileStore = try BookFileStore()
        let dependencies = production(persistence: persistence, fileStore: fileStore)
        await dependencies.installBundledReviewBookIfNeeded()
        await dependencies.bookstore?.start()
        return dependencies
    }

    static func production(
        persistence: PersistenceController,
        fileStore: BookFileStore
    ) -> AppDependencies {
        let repository = PathRelocatingBookRepository(
            base: CoreDataBookRepository(container: persistence.container),
            fileStore: fileStore
        )
        return make(repository: repository, fileStore: fileStore, analytics: .production(),
            catalogRepository: CoreDataCatalogRepository(container: persistence.container))
    }

    static func make(
        repository: any BookRepository,
        fileStore: BookFileStore,
        converter: any CanonicalPublicationConverting = ImportPipelineConverter(),
        publicationOpener: any PublicationOpening = PublicationService(),
        appStateRestorer: AppStateRestorer = AppStateRestorer(),
        analytics: AnalyticsService? = nil,
        catalogRepository: (any CatalogRepository)? = nil,
        transferIdentityOverride: (any TransferIdentityStoring)? = nil
    ) -> AppDependencies {
        let analytics = analytics ?? .disabled()
        if let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            let temporaryDirectory = FileManager.default.temporaryDirectory
            Task.detached(priority: .utility) {
                try? SystemVoiceMigration.removeRetiredResources(applicationSupport: support,
                    temporaryDirectory: temporaryDirectory)
            }
        }
        let libraryRefresh = LibraryRefreshSignal()
        let coordinator = ImportCoordinator(
            fileStore: fileStore,
            detector: BookFormatDetector(),
            converter: converter,
            publicationOpener: publicationOpener,
            repository: repository,
            stateObserver: { state in
                if case .completed = state {
                    libraryRefresh.refresh()
                }
            },
            importRecoveryRecorder: { bookID, originalFileURL, state in
                appStateRestorer.recordImport(bookID: bookID, originalFileURL: originalFileURL, state: state)
            }
        )
        let environment = AppServiceEnvironment.current
        let transferBaseURL = environment.transferURL
        let transferIdentityStore: any TransferIdentityStoring = transferIdentityOverride ?? KeychainTransferIdentityStore(service: environment.transferKeychainService)
        let webTransferViewModel = WebTransferViewModel(
            identityStore: transferIdentityStore,
            client: URLSessionWebTransferClient(baseURL: transferBaseURL),
            importCoordinator: ImportCoordinatorTransferImporter(coordinator: coordinator),
            webTransferPageURL: environment.transferPageURL
        )
        let bookstore: BookstoreViewModel?
        if let catalogRepository {
            let directory = fileStore.booksRoot.deletingLastPathComponent().appendingPathComponent("Bookstore-\(environment.rawValue)")
            let staging = directory.appendingPathComponent("staging")
            let importer = CatalogImportCoordinator(repository: catalogRepository,
                prepare: { try await coordinator.prepareCatalogBook(from: $0, bookID: $1) },
                discard: { try await coordinator.discardPreparedCatalogBook(bookID: $0) })
            let downloads = CatalogDownloadCoordinator(environment: environment, repository: catalogRepository,
                downloader: BackgroundCatalogDownloader(environment: environment, stagingRoot: staging),
                authorizer: CatalogServiceClient(environment: environment, identityStore: transferIdentityStore,
                    registrationClient: URLSessionWebTransferClient(baseURL: transferBaseURL)),
                importer: importer, stagingRoot: staging)
            downloads.onLibraryChanged = { libraryRefresh.refresh() }
            bookstore = BookstoreViewModel(environment: environment,
                client: CatalogClient(url: environment.catalogURL, cache: CatalogCache(directory: directory)),
                repository: repository, catalogRepository: catalogRepository, downloads: downloads,
                libraryRefresh: libraryRefresh)
        } else { bookstore = nil }
        return AppDependencies(
            repository: repository,
            importCoordinator: coordinator,
            webTransferViewModel: webTransferViewModel,
            transferIdentityStore: transferIdentityStore,
            serverGrantEntitlementProvider: URLSessionServerGrantEntitlementProvider(baseURL: transferBaseURL),
            libraryRefresh: libraryRefresh,
            appStateRestorer: appStateRestorer,
            analytics: analytics,
            bookstore: bookstore
        )
    }

    func installBundledReviewBookIfNeeded(
        defaults: UserDefaults = .standard,
        bundle: Bundle = .main
    ) async {
        let installer = BundledBookInstaller(
            repository: repository,
            defaults: defaults,
            sourceURLs: {
                let urls = BundledStarterBook.all.compactMap {
                    bundle.url(forResource: $0.resource, withExtension: "epub", subdirectory: "StarterF2")
                }
                return urls.count == BundledStarterBook.all.count ? urls : nil
            },
            importBook: { url in
                guard let entry = BundledStarterBook.all.first(where: { $0.resource == url.deletingPathExtension().lastPathComponent }) else {
                    throw CocoaError(.fileReadInvalidFileName)
                }
                guard try await repository.book(id: entry.id) == nil else { return }
                do {
                    let book = try await importCoordinator.prepareCatalogBook(from: url, bookID: entry.id)
                    try await repository.save(book)
                    libraryRefresh.refresh()
                } catch {
                    try? await importCoordinator.discardPreparedCatalogBook(bookID: entry.id)
                    throw error
                }
            }
        )
        try? await installer.installIfNeeded()
    }
}
