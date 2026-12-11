import SwiftUI
import CoreData

@main
struct PureVoiceApp: App {
    @UIApplicationDelegateAdaptor(CatalogDownloadAppDelegate.self) private var downloadAppDelegate
    init() {
        LibraryNavigationBarStyle.apply()
    }

    var body: some Scene {
        WindowGroup {
            AppBootstrapView()
        }
    }

    @MainActor
    fileprivate static func makeBookstoreUITestDependenciesIfRequested() async throws -> AppDependencies? {
#if DEBUG && targetEnvironment(simulator)
        guard AppServiceEnvironment.current == .test,
              let value = ProcessInfo.processInfo.environment["PUREVOICE_UI_TEST_BOOKSTORE_SUITE"],
              let id = UUID(uuidString: value) else { return nil }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("LucidRead-BookstoreUITests-\(id.uuidString)")
        let identity = KeychainTransferIdentityStore(service: "com.simplevoice.reader.bookstore-uitest.\(id.uuidString)")
        if ProcessInfo.processInfo.environment["PUREVOICE_UI_TEST_BOOKSTORE_RESET"] == "1" {
            if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
            try identity.reset()
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let description = NSPersistentStoreDescription(url: directory.appendingPathComponent("library.sqlite"))
        let persistence = try await PersistenceController(storeDescription: description)
        let fileStore = try BookFileStore(applicationSupportRoot: directory)
        let repository = PathRelocatingBookRepository(base: CoreDataBookRepository(container: persistence.container), fileStore: fileStore)
        let defaults = UserDefaults(suiteName: "BookstoreUITests-\(id.uuidString)")!
        let dependencies = AppDependencies.make(repository: repository, fileStore: fileStore,
            appStateRestorer: AppStateRestorer(defaults: defaults),
            catalogRepository: CoreDataCatalogRepository(container: persistence.container), transferIdentityOverride: identity)
        await dependencies.bookstore?.start()
        return dependencies
#else
        return nil
#endif
    }

    @MainActor
    fileprivate static func makeDebugDependenciesIfRequested() -> AppDependencies? {
#if DEBUG
        if let readerPath = ProcessInfo.processInfo.environment["PUREVOICE_UI_TEST_READER_EPUB"] {
            let fileURL = URL(fileURLWithPath: readerPath)
            let book = seededBook(
                "99999999-9999-9999-9999-999999999999",
                "无障碍阅读示例",
                "示例作者",
                0,
                500,
                canonicalFileURL: fileURL
            )
            return makeDebugDependencies(books: [book])
        }
        if ProcessInfo.processInfo.environment["PUREVOICE_UI_TEST_LIBRARY_SEED"] == "1" {
            return makeDebugDependencies(books: uiTestBooks)
        }
#endif
        return nil
    }

#if DEBUG
    @MainActor
    private static func makeDebugDependencies(books: [Book]) -> AppDependencies? {
        do {
            return AppDependencies.make(
                repository: InMemoryBookRepository(books: books),
                fileStore: try BookFileStore()
            )
        } catch {
            let fallbackRoot = FileManager.default.temporaryDirectory
                .appendingPathComponent("PureVoice-Debug", isDirectory: true)
            guard let fileStore = try? BookFileStore(applicationSupportRoot: fallbackRoot) else {
                return nil
            }
            return AppDependencies.make(repository: InMemoryBookRepository(books: books), fileStore: fileStore)
        }
    }

    private static let uiTestBooks: [Book] = [
        seededBook("11111111-1111-1111-1111-111111111111", "活着", "余华", 0.35, 400),
        seededBook("22222222-2222-2222-2222-222222222222", "许三观卖血记", "余华", 0.62, 300),
        seededBook("33333333-3333-3333-3333-333333333333", "围城", "钱钟书", 0.12, 200),
        seededBook("44444444-4444-4444-4444-444444444444", "平凡的世界", "路遥", 1, 100)
    ]

    private static func seededBook(
        _ id: String,
        _ title: String,
        _ author: String,
        _ progression: Double,
        _ openedAt: TimeInterval,
        canonicalFileURL: URL? = nil
    ) -> Book {
        let id = UUID(uuidString: id)!
        return Book(
            id: id,
            title: title,
            author: author,
            format: .epub,
            originalFileURL: URL(fileURLWithPath: "/tmp/\(id)/original.epub"),
            canonicalFileURL: canonicalFileURL ?? URL(fileURLWithPath: "/tmp/\(id)/publication.epub"),
            coverFileURL: nil,
            position: ReadingPosition(href: "chapter.xhtml", progression: progression),
            lastOpenedAt: Date(timeIntervalSince1970: openedAt),
            createdAt: Date(timeIntervalSince1970: openedAt)
        )
    }
#endif
}

private struct AppBootstrapView: View {
    @Environment(\.appStrings) private var strings
    @State private var dependencies: AppDependencies?
    @State private var startupError: Error?
    @State private var pendingExternalDocumentURL: URL?
    @State private var externalImportError: UserFacingError?

    var body: some View {
        Group {
            if let dependencies {
                RootTabView(
                    repository: dependencies.repository,
                    importCoordinator: dependencies.importCoordinator,
                    webTransferViewModel: dependencies.webTransferViewModel,
                    transferIdentityStore: dependencies.transferIdentityStore,
                    serverGrantEntitlementProvider: dependencies.serverGrantEntitlementProvider,
                    libraryRefresh: dependencies.libraryRefresh,
                    appStateRestorer: dependencies.appStateRestorer,
                    analytics: dependencies.analytics,
                    bookstore: dependencies.bookstore
                )
            } else if let startupError {
                FatalStartupView(error: startupError)
            } else {
                ProgressView(strings.language == .chinese ? "正在启动 LucidRead" : "Starting LucidRead")
            }
        }
        .onOpenURL { url in
            Task { await openExternalDocument(url) }
        }
        .alert(externalImportError?.title ?? strings.cannotOpenBook, isPresented: externalImportErrorPresented) {
            Button(strings.ok, role: .cancel) { externalImportError = nil }
        } message: {
            Text(externalImportErrorMessage)
        }
        .task {
            guard dependencies == nil, startupError == nil else { return }
            do {
                if let bookstoreDependencies = try await PureVoiceApp.makeBookstoreUITestDependenciesIfRequested() {
                    dependencies = bookstoreDependencies
                    await openPendingExternalDocumentIfNeeded()
                    return
                }
            } catch { startupError = error; return }
            if let debugDependencies = PureVoiceApp.makeDebugDependenciesIfRequested() {
                dependencies = debugDependencies
                await openPendingExternalDocumentIfNeeded()
                return
            }
            do {
                dependencies = try await AppDependencies.makeProduction()
                await openPendingExternalDocumentIfNeeded()
            } catch {
                startupError = error
            }
        }
    }

    private var externalImportErrorPresented: Binding<Bool> {
        Binding(
            get: { externalImportError != nil },
            set: { if !$0 { externalImportError = nil } }
        )
    }

    private var externalImportErrorMessage: String {
        guard let externalImportError else { return strings.unknownError }
        return "\(externalImportError.message)\n\(externalImportError.recoveryAction)"
    }

    private func openPendingExternalDocumentIfNeeded() async {
        guard let url = pendingExternalDocumentURL else { return }
        pendingExternalDocumentURL = nil
        await openExternalDocument(url)
    }

    private func openExternalDocument(_ url: URL) async {
        guard let dependencies else {
            pendingExternalDocumentURL = url
            return
        }
        let importer = ExternalDocumentImporter(importCoordinator: dependencies.importCoordinator)
        await importer.open(url)
        externalImportError = importer.error
    }
}

private struct FatalStartupView: View {
    @Environment(\.appStrings) private var strings
    let error: Error

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.largeTitle)
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            Text(strings.language == .chinese ? "无法启动 LucidRead" : "Unable to Start LucidRead")
                .font(.title3.bold())
            Text(strings.language == .chinese ? "本地书库初始化失败，请稍后重试。" : "The local library could not be initialized. Please try again later.")
                .multilineTextAlignment(.center)
            Text(error.localizedDescription)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding()
    }
}
