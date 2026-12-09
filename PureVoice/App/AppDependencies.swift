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

    static func makeProduction() async throws -> AppDependencies {
        let persistence = try await PersistenceController()
        let fileStore = try BookFileStore()
        let dependencies = production(persistence: persistence, fileStore: fileStore)
        await dependencies.installBundledReviewBookIfNeeded()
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
        return make(repository: repository, fileStore: fileStore, analytics: .production())
    }

    static func make(
        repository: any BookRepository,
        fileStore: BookFileStore,
        converter: any CanonicalPublicationConverting = ImportPipelineConverter(),
        publicationOpener: any PublicationOpening = PublicationService(),
        appStateRestorer: AppStateRestorer = AppStateRestorer(),
        analytics: AnalyticsService? = nil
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
        let transferIdentityStore = KeychainTransferIdentityStore(service: environment.transferKeychainService)
        let webTransferViewModel = WebTransferViewModel(
            identityStore: transferIdentityStore,
            client: URLSessionWebTransferClient(baseURL: transferBaseURL),
            importCoordinator: ImportCoordinatorTransferImporter(coordinator: coordinator),
            webTransferPageURL: environment.transferPageURL
        )
        return AppDependencies(
            repository: repository,
            importCoordinator: coordinator,
            webTransferViewModel: webTransferViewModel,
            transferIdentityStore: transferIdentityStore,
            serverGrantEntitlementProvider: URLSessionServerGrantEntitlementProvider(baseURL: transferBaseURL),
            libraryRefresh: libraryRefresh,
            appStateRestorer: appStateRestorer,
            analytics: analytics
        )
    }

    func installBundledReviewBookIfNeeded(
        defaults: UserDefaults = .standard,
        bundle: Bundle = .main
    ) async {
        let installer = BundledBookInstaller(
            repository: repository,
            defaults: defaults,
            sourceURL: {
                bundle.url(forResource: "pg79182-images-3", withExtension: "epub")
            },
            importBook: { url in
                try await importCoordinator.importBook(from: url)
            }
        )
        try? await installer.installIfNeeded()
    }
}
