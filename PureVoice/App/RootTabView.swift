import SwiftUI
@preconcurrency import ReadiumShared

struct RootTabView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var readerBook: Book?
    @State private var hasRestoredLaunchState = false
    @State private var restorationNotice: UserFacingError?
    @State private var isPaywallPresented = false
    @State private var hasPresentedLaunchPaywall = false
    @State private var selectedTab: AppTab = .library
    @StateObject private var analytics: AnalyticsService
    @StateObject private var preferencesStore: PreferencesStore
    @StateObject private var speechSession: SpeechSessionCoordinator
    @StateObject private var purchaseAccessStore: PurchaseAccessStore
    @StateObject private var purchaseManager: StoreKitPurchaseManager
    private let repository: any BookRepository
    private let importCoordinator: ImportCoordinator?
    private let webTransferViewModel: WebTransferViewModel?
    private let transferIdentityStore: (any TransferIdentityStoring)?
    private let serverGrantEntitlementProvider: (any ServerGrantEntitlementProviding)?
    private let libraryRefresh: LibraryRefreshSignal
    private let appStateRestorer: AppStateRestorer?
    private let bookstore: BookstoreViewModel?

    init(
        repository: any BookRepository = InMemoryBookRepository(),
        importCoordinator: ImportCoordinator? = nil,
        webTransferViewModel: WebTransferViewModel? = nil,
        transferIdentityStore: (any TransferIdentityStoring)? = nil,
        serverGrantEntitlementProvider: (any ServerGrantEntitlementProviding)? = nil,
        libraryRefresh: LibraryRefreshSignal = LibraryRefreshSignal(),
        appStateRestorer: AppStateRestorer? = nil,
        analytics: AnalyticsService? = nil,
        bookstore: BookstoreViewModel? = nil
    ) {
        self.repository = repository
        self.bookstore = bookstore
        self.importCoordinator = importCoordinator
        self.webTransferViewModel = webTransferViewModel
        self.transferIdentityStore = transferIdentityStore
        self.serverGrantEntitlementProvider = serverGrantEntitlementProvider
        self.libraryRefresh = libraryRefresh
        self.appStateRestorer = appStateRestorer
        let analytics = analytics ?? .disabled()
        _analytics = StateObject(wrappedValue: analytics)
        let defaults = Self.preferencesDefaults()
        let preferencesStore = PreferencesStore(defaults: defaults)
        _preferencesStore = StateObject(wrappedValue: preferencesStore)
        _speechSession = StateObject(wrappedValue: SpeechSessionCoordinator(
            repository: repository,
            preferencesStore: preferencesStore,
            appStateRestorer: appStateRestorer,
            onVoiceChange: { _ in analytics.setVoice(.system) },
            onPlaybackStateChange: { analytics.setPlayback(playing: $0.isPlaying, buffering: $0 == .loading) },
            onProgressSaved: {
                libraryRefresh.refresh()
            }
        ))
        let purchaseAccessStore = PurchaseAccessStore(defaults: defaults, serverGrantCacheKey:
            PurchaseAccessStore.serverGrantEntitlementKey + (AppServiceEnvironment.current == .test ? ".test" : ""))
        _purchaseAccessStore = StateObject(wrappedValue: purchaseAccessStore)
        let syncClient = transferIdentityStore.map {
            URLSessionAppleEntitlementSync(
                baseURL: AppServiceEnvironment.current.purchaseSyncURL,
                identityStore: $0,
                registrationClient: URLSessionWebTransferClient(baseURL: AppServiceEnvironment.current.transferURL)
            )
        }
        _purchaseManager = StateObject(wrappedValue: StoreKitPurchaseManager(accessStore: purchaseAccessStore, entitlementSync: syncClient))
    }

    private static func preferencesDefaults() -> UserDefaults {
#if DEBUG
        if let suite = ProcessInfo.processInfo.environment["PUREVOICE_UI_TEST_SETTINGS_SUITE"],
           let defaults = UserDefaults(suiteName: suite) {
            if ProcessInfo.processInfo.environment["PUREVOICE_UI_TEST_SETTINGS_RESET"] == "1" {
                defaults.removePersistentDomain(forName: suite)
            }
            return defaults
        }
#endif
        return .standard
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            ForEach(AppTab.allCases, id: \.self) { tab in
                tabContent(for: tab)
                    .tag(tab)
                    .tabItem {
                        Label(tab.title(in: appStrings), systemImage: tab.systemImage)
                    }
            }
        }
        .appLanguage(appLanguage)
        .environment(\.analyticsService, analytics)
        .onAppear {
            analytics.setForeground(scenePhase == .active)
            analytics.setBaseScreen(analyticsTabScreen)
            bookstore?.downloads.onPhaseChanged = { [preferencesStore, speechSession] record in
                guard UIAccessibility.isVoiceOverRunning, speechSession.viewModel?.state.isPlaying != true else { return }
                let chinese = preferencesStore.global.appLanguage.effectiveLanguage == .chinese
                let message: String
                switch record.phase {
                case .queued: message = chinese ? "已加入书架，等待下载" : "Added to Library. Download queued."
                case .ready: message = chinese ? "下载完成，可以阅读" : "Download complete. Ready to read."
                case .failed, .interrupted: message = chinese ? "下载未完成，可以重试" : "Download incomplete. You can retry."
                default: return
                }
                UIAccessibility.post(notification: .announcement, argument: message)
            }
        }
        .onChange(of: selectedTab) { _ in analytics.setBaseScreen(analyticsTabScreen) }
        .fullScreenCover(isPresented: $analytics.requestsConsent, onDismiss: {
            Task {
                await restoreLaunchStateIfNeeded()
                presentLaunchPaywallIfNeeded()
            }
        }) {
            AnalyticsConsentView(service: analytics)
                .appFontSize(preferencesStore.global.appFontSize)
                .appLanguage(AppLanguage.system.effectiveLanguage)
                .analyticsScreen(nil)
                .environment(\.analyticsService, analytics)
        }
        .fullScreenCover(item: $readerBook) { book in
            ReaderListeningHost(
                book: book,
                repository: repository,
                speechSession: speechSession,
                preferencesStore: preferencesStore,
                appStateRestorer: appStateRestorer,
                requiresPurchase: purchaseAccessStore.requiresPurchase,
                onPurchaseRequired: { isPaywallPresented = true }
            )
            .environment(\.analyticsService, analytics)
        }
        .fullScreenCover(isPresented: $isPaywallPresented) {
            PaywallView(
                accessStore: purchaseAccessStore,
                purchaseManager: purchaseManager,
                onClose: { isPaywallPresented = false }
            )
            .appFontSize(preferencesStore.global.appFontSize)
            .appLanguage(appLanguage)
            .analyticsScreen(.paywall)
            .environment(\.analyticsService, analytics)
        }
        .fullScreenCover(isPresented: rootListeningPresented) {
            if let viewModel = speechSession.viewModel {
                ListeningView(viewModel: viewModel) {
                    Task {
                        _ = await viewModel.flushProgress()
                        speechSession.dismissListening(flushesProgress: false)
                    }
                } onEscapeToLibrary: {
                    _ = speechSession.endSession()
                }
                .appFontSize(preferencesStore.global.appFontSize)
                .appLanguage(appLanguage)
                .analyticsScreen(.listening)
                .environment(\.analyticsService, analytics)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let viewModel = speechSession.viewModel,
               !speechSession.isListeningPresented,
               readerBook == nil {
                MiniPlayerView(
                    viewModel: viewModel,
                    onOpen: { requestPaidAccess { speechSession.presentListening() } },
                    onTogglePlayback: { requestPaidAccess { viewModel.togglePlayback() } },
                    onClose: { _ = speechSession.endSession() },
                    reservesTabBarSpace: true
                )
                .appFontSize(preferencesStore.global.appFontSize)
                .appLanguage(appLanguage)
            }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                analytics.setForeground(true)
                Task { await purchaseManager.refreshEntitlements() }
            }
            else if phase == .background { analytics.setForeground(false) }
            guard phase != .active else { return }
            Task { await speechSession.flushProgress() }
        }
        .alert(appStrings.listeningNotice, isPresented: rootSessionErrorPresented) {
            if speechSession.hasPendingProgressRetry {
                Button(appStrings.retrySave) { speechSession.retryPendingProgress() }
            }
            Button(appStrings.ok, role: .cancel) { speechSession.dismissError() }
        } message: {
            Text(speechSession.errorMessage ?? appStrings.unknownError)
        }
        .alert(appStrings.restoreNotice, isPresented: restorationNoticePresented) {
            Button(appStrings.ok, role: .cancel) { restorationNotice = nil }
        } message: {
            Text(restorationNoticeMessage)
        }
        .task {
            await analytics.start()
            if !analytics.requestsConsent { await restoreLaunchStateIfNeeded() }
            await purchaseManager.loadProducts()
            await purchaseManager.refreshEntitlements()
            await refreshServerGrantEntitlement()
            presentLaunchPaywallIfNeeded()
        }
#if DEBUG
        .task {
            guard ProcessInfo.processInfo.environment["PUREVOICE_UI_TEST_READER_EPUB"] != nil,
                  readerBook == nil
            else { return }
            readerBook = (try? await repository.allBooks())?.first
        }
#endif
    }

    private var appLanguage: EffectiveAppLanguage {
        preferencesStore.global.appLanguage.effectiveLanguage
    }

    private var analyticsTabScreen: AnalyticsScreen? {
        switch selectedTab {
        case .library: .library
        case .bookstore: nil
        case .importBooks: .importBooks
        case .settings: .settings
        }
    }

    private var appStrings: AppStrings {
        AppStrings(language: appLanguage)
    }

    private var isRootMiniPlayerVisible: Bool {
        guard let viewModel = speechSession.viewModel else { return false }
        return viewModel.isMiniPlayerVisible && !speechSession.isListeningPresented && readerBook == nil
    }

    @ViewBuilder
    private func tabContent(for tab: AppTab) -> some View {
        switch tab {
        case .library:
            LibraryView(
                repository: repository,
                libraryRefresh: libraryRefresh,
                webTransferViewModel: webTransferViewModel,
                reservesMiniPlayerSpace: isRootMiniPlayerVisible,
                bookstore: bookstore,
                onOpenBook: { book in requestPaidAccess { readerBook = book } },
                onMagicTapListen: { book in
                    requestPaidAccess {
                        Task { await speechSession.begin(book: book, presentsListening: true, startsPlayback: true) }
                    }
                }
            )
            .appFontSize(preferencesStore.global.appFontSize)
            .appLanguage(appLanguage)
        case .importBooks:
            if let importCoordinator, let webTransferViewModel {
                ImportView(
                    coordinator: importCoordinator,
                    webTransferViewModel: webTransferViewModel
                )
                    .appFontSize(preferencesStore.global.appFontSize)
                    .appLanguage(appLanguage)
            } else {
                Text(appStrings.importUnavailable)
                    .appFontSize(preferencesStore.global.appFontSize)
                    .appLanguage(appLanguage)
            }
        case .bookstore:
            if let bookstore {
                BookstoreView(model: bookstore, onRead: { book in requestPaidAccess { readerBook = book } },
                    onListen: { book in requestPaidAccess {
                        Task { await speechSession.begin(book: book, presentsListening: true, startsPlayback: true) }
                    } }, onSubscribe: { isPaywallPresented = true },
                    reservesMiniPlayerSpace: isRootMiniPlayerVisible)
                    .appFontSize(preferencesStore.global.appFontSize)
                    .appLanguage(appLanguage)
            } else {
                Text(appLanguage == .chinese ? "书城暂不可用" : "Bookstore Unavailable")
            }
        case .settings:
            NavigationView {
                SettingsView(
                    store: preferencesStore,
                    subscriptionStatus: purchaseManager.subscriptionStatus,
                    onSubscriptionTapped: { isPaywallPresented = true },
                    onVoiceSelectionOpened: { speechSession.viewModel?.beginVoiceSelection() },
                    onVoiceSelectionClosed: { speechSession.viewModel?.endVoiceSelection() }
                )
                    .appFontSize(preferencesStore.global.appFontSize)
                    .appLanguage(appLanguage)
            }
            .navigationViewStyle(.stack)
        }
    }

    private var rootListeningPresented: Binding<Bool> {
        Binding(
            get: { readerBook == nil && speechSession.isListeningPresented },
            set: { if !$0 { speechSession.dismissListening() } }
        )
    }

    private var rootSessionErrorPresented: Binding<Bool> {
        Binding(
            get: { readerBook == nil && speechSession.errorMessage != nil },
            set: { if !$0 { speechSession.dismissError() } }
        )
    }

    private var restorationNoticePresented: Binding<Bool> {
        Binding(
            get: { restorationNotice != nil },
            set: { if !$0 { restorationNotice = nil } }
        )
    }

    private var restorationNoticeMessage: String {
        guard let restorationNotice else { return appStrings.restoredReadableState }
        return "\(restorationNotice.message)\n\(restorationNotice.recoveryAction)"
    }

    private func requestPaidAccess(_ action: @escaping () -> Void) {
        guard purchaseAccessStore.requiresPurchase else {
            action()
            return
        }
        AccessibilityFeedback.notification(.warning)
        isPaywallPresented = true
    }

    private func presentLaunchPaywallIfNeeded() {
        guard analytics.consent != .unknown, !analytics.requestsConsent,
              restorationNotice == nil, !hasPresentedLaunchPaywall, purchaseAccessStore.requiresPurchase else { return }
        hasPresentedLaunchPaywall = true
        isPaywallPresented = true
    }

    private func refreshServerGrantEntitlement() async {
        guard let transferIdentityStore, let serverGrantEntitlementProvider else { return }
        do {
            let identity = try transferIdentityStore.identity()
            let entitlement = try await serverGrantEntitlementProvider.entitlement(for: identity)
            purchaseAccessStore.updateServerGrantEntitlement(entitlement)
        } catch {
            // Keep the cached entitlement when the server is temporarily unreachable.
        }
    }

    private func restoreLaunchStateIfNeeded() async {
        guard !hasRestoredLaunchState else { return }
        hasRestoredLaunchState = true
        guard let plan = appStateRestorer?.restoreLaunchState() else { return }

        switch plan {
        case let .markImportFailed(bookID, originalFileURL, error):
            importCoordinator?.restoreInterruptedImport(bookID: bookID, originalFileURL: originalFileURL)
            restorationNotice = error
            libraryRefresh.refresh()
        case let .reopenReader(bookID, _):
            readerBook = try? await repository.book(id: bookID)
        case let .reopenListening(bookID, position, _):
            guard let book = try? await repository.book(id: bookID) else { return }
            await speechSession.restorePausedSession(
                book: book,
                position: position,
                presentsListening: true
            )
        }
    }
}

private struct ReaderListeningHost: View {
    @Environment(\.dismiss) private var dismiss
    @State private var listeningReturnLocator: Locator?
    let book: Book
    let repository: any BookRepository
    @ObservedObject var speechSession: SpeechSessionCoordinator
    @ObservedObject var preferencesStore: PreferencesStore
    let appStateRestorer: AppStateRestorer?
    let requiresPurchase: Bool
    let onPurchaseRequired: () -> Void

    var body: some View {
        ReaderView(
            book: book,
            repository: repository,
            preferencesStore: preferencesStore,
            appStateRestorer: appStateRestorer,
            onListen: { publication, locator in
                requestPaidAccess {
                    speechSession.begin(book: book, publication: publication, locator: locator)
                }
            },
            onMagicTap: { publication, locator in
                requestPaidAccess {
                    if isListeningCurrentBook, let viewModel = speechSession.viewModel {
                        viewModel.togglePlayback()
                    } else {
                        speechSession.begin(book: book, publication: publication, locator: locator, startsPlayback: true)
                    }
                }
            },
            onListenFromPage: { publication, locator in
                guard !requiresPurchase else { onPurchaseRequired(); return false }
                return speechSession.playFromPage(book: book, publication: publication, locator: locator)
            },
            onEscape: {
                if isListeningCurrentBook {
                    _ = speechSession.endSession()
                } else {
                    Task { await speechSession.flushProgress() }
                }
            },
            listeningReturnLocator: listeningReturnLocator,
            activeListeningLocator: isListeningCurrentBook && speechSession.viewModel?.isMiniPlayerVisible == true ? speechSession.currentLocator : nil,
            isListeningActive: isListeningCurrentBook && speechSession.viewModel?.isMiniPlayerVisible == true
        )
        .appFontSize(preferencesStore.global.appFontSize)
        .appLanguage(appLanguage)
        .analyticsScreen(.reader)
        .speechRateRotor(title: appStrings.listeningRateRotor,
                         isActive: isListeningCurrentBook && speechSession.viewModel?.isMiniPlayerVisible == true) {
            speechSession.viewModel?.adjustRateFromRotor(increases: $0, strings: appStrings)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let viewModel = speechSession.viewModel,
               !speechSession.isListeningPresented {
                MiniPlayerView(
                    viewModel: viewModel,
                    onOpen: { requestPaidAccess { speechSession.presentListening() } },
                    onTogglePlayback: { requestPaidAccess { viewModel.togglePlayback() } },
                    onClose: {
                        let shouldReturnToReader = isListeningCurrentBook
                        let returnLocator = speechSession.endSession()
                        if shouldReturnToReader {
                            listeningReturnLocator = returnLocator
                        }
                    }
                )
                .appFontSize(preferencesStore.global.appFontSize)
                .appLanguage(appLanguage)
            }
        }
        .fullScreenCover(isPresented: $speechSession.isListeningPresented) {
            if let viewModel = speechSession.viewModel {
                ListeningView(viewModel: viewModel) {
                    Task {
                        let returnLocator = viewModel.currentLocator
                        _ = await viewModel.flushProgress()
                        if isListeningCurrentBook {
                            listeningReturnLocator = returnLocator
                        }
                        speechSession.dismissListening(flushesProgress: false)
                    }
                } onEscapeToLibrary: {
                    _ = speechSession.endSession()
                    dismiss()
                }
                .appFontSize(preferencesStore.global.appFontSize)
                .appLanguage(appLanguage)
                .analyticsScreen(.listening)
            }
        }
        .alert(appStrings.listeningNotice, isPresented: sessionErrorPresented) {
            if speechSession.hasPendingProgressRetry {
                Button(appStrings.retrySave) { speechSession.retryPendingProgress() }
            }
            Button(appStrings.ok, role: .cancel) { speechSession.dismissError() }
        } message: {
            Text(speechSession.errorMessage ?? appStrings.unknownError)
        }
    }

    private var appLanguage: EffectiveAppLanguage {
        preferencesStore.global.appLanguage.effectiveLanguage
    }

    private var appStrings: AppStrings {
        AppStrings(language: appLanguage)
    }

    private var isListeningCurrentBook: Bool {
        speechSession.currentBookID == book.id
    }

    private var sessionErrorPresented: Binding<Bool> {
        Binding(
            get: { speechSession.errorMessage != nil },
            set: { if !$0 { speechSession.dismissError() } }
        )
    }

    private func requestPaidAccess(_ action: @escaping () -> Void) {
        guard requiresPurchase else {
            action()
            return
        }
        AccessibilityFeedback.notification(.warning)
        onPurchaseRequired()
    }
}
