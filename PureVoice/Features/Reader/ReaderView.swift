import SwiftUI
import UIKit
@preconcurrency import ReadiumShared

struct ReaderView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appStrings) private var strings
    @Environment(\.analyticsService) private var analytics
    @StateObject private var viewModel: ReaderViewModel
    @StateObject private var commands = EPUBNavigatorCommands()
    @ObservedObject private var preferencesStore: PreferencesStore
    @State private var isSettingsPresented = false
    @State private var chapterNotice: TransientNotice?
    @State private var isChromeVisible = true
    @State private var chromeHideTask: Task<Void, Never>?
    @State private var pageSpeechTask: Task<Void, Never>?
    @State private var isResolvingPageSpeech = false
    @State private var browsingRevision = 0
    @AccessibilityFocusState private var isChromeFocused: Bool

    private let onListen: (OpenedPublication, Locator?) -> Void
    private let onMagicTap: (OpenedPublication, Locator?) -> Void
    private let onListenFromPage: (OpenedPublication, Locator) -> Bool
    private let onEscape: () -> Void
    private let onSettings: () -> Void
    private let listeningReturnLocator: Locator?
    private let activeListeningLocator: Locator?
    private let isListeningActive: Bool

    init(
        book: Book,
        repository: any BookRepository,
        preferencesStore: PreferencesStore? = nil,
        appStateRestorer: AppStateRestorer? = nil,
        onListen: @escaping (OpenedPublication, Locator?) -> Void = { _, _ in },
        onMagicTap: @escaping (OpenedPublication, Locator?) -> Void = { _, _ in },
        onListenFromPage: @escaping (OpenedPublication, Locator) -> Bool = { _, _ in false },
        onEscape: @escaping () -> Void = {},
        onSettings: @escaping () -> Void = {},
        listeningReturnLocator: Locator? = nil,
        activeListeningLocator: Locator? = nil,
        isListeningActive: Bool = false
    ) {
        _viewModel = StateObject(wrappedValue: ReaderViewModel(
            book: book,
            repository: repository,
            appStateRestorer: appStateRestorer
        ))
        self.preferencesStore = preferencesStore ?? PreferencesStore()
        self.onListen = onListen
        self.onMagicTap = onMagicTap
        self.onListenFromPage = onListenFromPage
        self.onEscape = onEscape
        self.onSettings = onSettings
        self.listeningReturnLocator = listeningReturnLocator
        self.activeListeningLocator = activeListeningLocator
        self.isListeningActive = isListeningActive
    }

    var body: some View {
        Group {
            if viewModel.isLoading {
                ProgressView(strings.openingBook)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let message = viewModel.errorMessage, viewModel.openedPublication == nil {
                failureView(message)
            } else if let publication = viewModel.openedPublication {
                reader(publication)
            } else {
                ProgressView()
            }
        }
        .background(Color(uiColor: readerAppearance.backgroundColor).ignoresSafeArea())
        .readingGestures(isActive: viewModel.isReady && !isSettingsPresented
            && !viewModel.isTableOfContentsPresented && viewModel.errorMessage == nil,
            action: handleReadingGesture)
        .transientNotice($chapterNotice)
        .preferredColorScheme(preferredColorScheme)
        .task { await viewModel.open() }
        .onChange(of: viewModel.isReady) { ready in
            if ready, isListeningActive, let locator = activeListeningLocator { viewModel.followListening(at: locator) }
        }
        .onAppear { analytics?.setReadingMode(currentPreferences.layout) }
        .onChange(of: currentPreferences.layout) { analytics?.setReadingMode($0) }
        .onDisappear { Task { await viewModel.flushProgress() } }
        .onDisappear { cancelChromeAutoHide(); pageSpeechTask?.cancel() }
        .onChange(of: scenePhase) { phase in
            if phase != .active {
                Task { await viewModel.flushProgress() }
            }
        }
        .onChange(of: listeningReturnLocator) { locator in
            if let locator, isListeningActive { viewModel.returnFromListening(at: locator) }
        }
        .onChange(of: activeListeningLocator) { locator in
            if let locator {
                viewModel.followListening(at: locator)
            } else {
                viewModel.finishListeningFollow()
            }
        }
        .onChange(of: isListeningActive) { active in
            if !active { viewModel.finishListeningFollow() }
        }
        .onChange(of: isChromeFocused) { focused in
            if focused {
                cancelChromeAutoHide()
            } else {
                scheduleChromeAutoHide()
            }
        }
        .sheet(isPresented: $viewModel.isTableOfContentsPresented) {
            tableOfContents
                .appFontSize(preferencesStore.global.appFontSize)
                .analyticsScreen(nil)
        }
        .sheet(isPresented: $isSettingsPresented) {
            NavigationView {
                SettingsView(store: preferencesStore, bookID: viewModel.bookID, showsCloseButton: true)
            }
            .navigationViewStyle(.stack)
            .appFontSize(preferencesStore.global.appFontSize)
            .analyticsScreen(.settings)
        }
        .alert(strings.readerNotice, isPresented: nonfatalErrorPresented) {
            Button(strings.ok, role: .cancel) { viewModel.dismissError() }
        } message: {
            Text(viewModel.errorMessage ?? strings.unknownError)
        }
    }

    private func reader(_ publication: OpenedPublication) -> some View {
        ZStack(alignment: .topLeading) {
            if currentPreferences.layout == .scroll {
                ContinuousReaderContentView(
                    publication: publication,
                    initialLocator: viewModel.currentLocator ?? viewModel.initialLocator,
                    navigationRequest: viewModel.navigationRequest,
                    speechHighlightLocator: viewModel.speechHighlightLocator,
                    preferences: currentPreferences,
                    dynamicTypeCategory: readerFontCategory,
                    appearance: readerAppearance,
                    isSpeechFollowing: isListeningActive && viewModel.isFollowingListening,
                    onLocationChange: viewModel.receive(locator:),
                    onUserNavigation: userDidBrowse,
                    onError: viewModel.reportNavigatorError
                )
                .accessibilityLabel(strings.readingContent)
                .accessibilityHidden(isListeningActive)
            } else {
                EPUBNavigatorController(
                    publication: publication,
                    initialLocation: viewModel.currentLocator ?? viewModel.initialLocator,
                    preferences: currentPreferences.epubPreferences(
                        dynamicTypeCategory: readerFontCategory,
                        usesDarkSystemTheme: colorScheme == .dark
                    ),
                    navigationRequest: viewModel.navigationRequest,
                    speechHighlightLocator: viewModel.speechHighlightLocator,
                    commands: commands,
                    onLocationChange: viewModel.receive(locator:),
                    onUserNavigation: userDidBrowse,
                    onNavigationFailure: viewModel.reportNavigationFailure,
                    onError: viewModel.reportNavigatorError
                )
                .id(currentPreferences.layout)
                .accessibilityLabel(strings.readingContent)
                .accessibilityHidden(isListeningActive)
            }

            GeometryReader { proxy in
                VStack(spacing: 0) {
                    Rectangle()
                        .fill(Color.black.opacity(0.001))
                        .contentShape(Rectangle())
                        .onTapGesture(perform: toggleReaderChrome)
                        .frame(maxWidth: .infinity)
                        .frame(height: max(proxy.size.height / 3, 120))
                        .accessibilityAddTraits(.isButton)
                        .accessibilityLabel(isChromeVisible ? strings.hideReaderControls : strings.showReaderControls)
                        .accessibilityIdentifier(isChromeVisible ? "reader.chromeDismissArea" : "reader.contentTapArea")
                        .accessibilityHidden(isChromeVisible)
                    Spacer(minLength: 0)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .zIndex(1)

            if isChromeVisible {
                VStack(spacing: 0) {
                    VStack(spacing: 0) {
                        AccessibilityChapterHeading(
                            title: displayedHeading(for: publication),
                            focusGeneration: viewModel.chapterFocusGeneration
                        )
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 64)

                ReaderHeaderToolbar(
                    onBack: closeReader,
                    onTableOfContents: { viewModel.isTableOfContentsPresented = true },
                    backgroundColor: Color(uiColor: readerAppearance.chromeBackgroundColor)
                )
                    }
                    .background(Color(uiColor: readerAppearance.chromeBackgroundColor))
                    .excludingReadingGestures()
                    .accessibilityElement(children: .contain)
                    .accessibilityFocused($isChromeFocused)
                    .accessibilitySortPriority(10)
                    .accessibilityIdentifier("reader.chrome")
                    .transition(.move(edge: .top).combined(with: .opacity))

                    Spacer(minLength: 0)

                ReaderToolbar(
                    onListen: { onListen(publication, viewModel.currentLocator) },
                    onSettings: {
                        isSettingsPresented = true
                        onSettings()
                    },
                    backgroundColor: Color(uiColor: readerAppearance.chromeBackgroundColor)
                )
                    .background(Color(uiColor: readerAppearance.chromeBackgroundColor))
                    .excludingReadingGestures()
                    .accessibilityElement(children: .contain)
                    .accessibilityFocused($isChromeFocused)
                    .accessibilitySortPriority(10)
                    .accessibilityIdentifier("reader.bottomToolbar")
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                .zIndex(2)
            }
#if DEBUG
            if ProcessInfo.processInfo.environment["PUREVOICE_UI_TEST_READER_EPUB"] != nil {
                Text(debugLocatorLabel)
                    .font(.system(size: 1))
                    .frame(width: 2, height: 2)
                    .foregroundStyle(.clear)
                    .accessibilityLabel(debugLocatorLabel)
                    .accessibilityIdentifier("reader.debug.locator")
            }
#endif
        }
        .animation(.easeInOut(duration: 0.2), value: isChromeVisible)
        .overlay(alignment: .bottom) {
            if let current = viewModel.currentLocator, publication.isCatalogNotes(current.href.string),
               let index = publication.bodyStartIndex {
                Button(strings.language == .chinese ? "前往正文" : "Go to text") {
                    viewModel.selectChapter(publication.chapterIndex.entries[index])
                }
                .buttonStyle(.borderedProminent)
                .padding(.bottom, isChromeVisible ? 76 : 16)
            } else if isListeningActive && !viewModel.isFollowingListening {
                listeningBrowseControls(publication)
                    .padding(.bottom, isChromeVisible ? 76 : 16)
            }
        }
        .onAppear { scheduleChromeAutoHide() }
        .accessibilityAction(.magicTap) {
            AccessibilityFeedback.doubleLightPulse()
            onMagicTap(publication, viewModel.currentLocator)
        }
        .accessibilityAction(.escape) {
            AccessibilityFeedback.impact(.medium)
            AccessibilityFeedback.announce(strings.savedAndReturnedToLibrary)
            closeReader()
            onEscape()
        }
        .accessibilityScrollAction { edge in
            switch edge {
            case .trailing:
                handleChapterNavigation(.previous)
            case .leading:
                handleChapterNavigation(.next)
            default:
                break
            }
        }
    }

    private func handleChapterNavigation(_ direction: ReaderChapterDirection) {
        let outcome = viewModel.navigateAdjacentChapter(direction)
        switch outcome {
        case let .moved(title):
            chapterNotice = nil
            AccessibilityFeedback.impact(.heavy)
            switch direction {
            case .next:
                AccessibilityFeedback.announce(strings.nextChapterAnnouncement(title))
            case .previous:
                AccessibilityFeedback.announce(strings.previousChapterAnnouncement(title))
            }
        case let .boundary(message), let .unavailable(message):
            let localized = strings.chapterNavigationNotice(message)
            chapterNotice = TransientNotice(message: localized)
            AccessibilityFeedback.notification(.warning)
            AccessibilityFeedback.announce(localized)
        }
    }

    private func listeningBrowseControls(_ publication: OpenedPublication) -> some View {
        HStack(spacing: 16) {
            Button {
                viewModel.resumeListeningFollow()
                AccessibilityFeedback.impact(.light)
            } label: {
                browseLabel(strings.originalSpeechPosition, asset: "ReturnSpeechPosition")
            }
            .accessibilityLabel(strings.resumeSpeechFollowLabel)
            .accessibilityIdentifier("reader.returnToSpeech")
            Button {
                let revision = browsingRevision
                let layout = currentPreferences.layout
                let before = viewModel.currentLocator
                isResolvingPageSpeech = true
                pageSpeechTask?.cancel()
                pageSpeechTask = Task { @MainActor in
                    defer { isResolvingPageSpeech = false }
                    let locator = layout == .scroll
                        ? viewModel.currentLocator : await commands.visibleSpeechLocator()
                    guard !Task.isCancelled, revision == browsingRevision, currentPreferences.layout == layout,
                          viewModel.currentLocator == before, !isSettingsPresented,
                          !viewModel.isTableOfContentsPresented else { return }
                    guard let locator else {
                        chapterNotice = TransientNotice(message: strings.cannotStartFromVisiblePage)
                        AccessibilityFeedback.announce(strings.cannotStartFromVisiblePage)
                        return
                    }
                    guard onListenFromPage(publication, locator) else { return }
                    viewModel.followFromVisiblePage(locator)
                    AccessibilityFeedback.impact(.light)
                }
            } label: {
                browseLabel(strings.listenFromThisPage, asset: "ListenFromPage")
            }
            .disabled(viewModel.currentLocator == nil || isResolvingPageSpeech)
            .accessibilityLabel(strings.listenFromPageLabel)
            .accessibilityIdentifier("reader.listenFromPage")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .excludingReadingGestures()
    }

    private func userDidBrowse() {
        browsingRevision += 1
        viewModel.beginManualBrowsing()
    }

    private func browseLabel(_ title: String, asset: String) -> some View {
        HStack(spacing: 8) {
            Image(asset).resizable().scaledToFit().frame(width: 20, height: 20).accessibilityHidden(true)
            Text(title).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.5)
        }
        .foregroundStyle(Color(uiColor: readerAppearance.backgroundColor == .black ? .white : .label))
        .padding(.horizontal, 14)
        .frame(minHeight: 44)
        .background(.regularMaterial, in: Capsule())
    }

    private func handleReadingGesture(_ action: ReadingGestureAction) {
        switch action {
        case .togglePlayback:
            guard let publication = viewModel.openedPublication else { return }
            AccessibilityFeedback.doubleLightPulse()
            onMagicTap(publication, viewModel.currentLocator)
        case .nextChapter: handleChapterNavigation(.next)
        case .previousChapter: handleChapterNavigation(.previous)
        case .returnToLibrary:
            AccessibilityFeedback.impact(.medium)
            AccessibilityFeedback.announce(strings.savedAndReturnedToLibrary)
            closeReader()
            onEscape()
        }
    }

    private var tableOfContents: some View {
        NavigationView {
            List(viewModel.tableOfContents) { entry in
                Button {
                    viewModel.selectChapter(entry)
                } label: {
                    Text(entry.title)
                        .padding(.leading, CGFloat(entry.level) * 20)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .accessibilityIdentifier("reader.toc.\(entry.id)")
            }
            .navigationTitle(strings.tableOfContents)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(strings.close) { viewModel.isTableOfContentsPresented = false }
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func failureView(_ message: String) -> some View {
        VStack(spacing: 16) {
            Text(strings.cannotOpenBook)
                .font(.title2.bold())
            Text(message)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button(strings.backToLibrary, action: closeReader)
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("reader.failure.back")
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var nonfatalErrorPresented: Binding<Bool> {
        Binding(
            get: { viewModel.errorMessage != nil && viewModel.openedPublication != nil },
            set: { if !$0 { viewModel.dismissError() } }
        )
    }

    private var currentPreferences: ReaderPreferences {
        preferencesStore.resolved(for: viewModel.bookID)
    }

    private var readerFontCategory: ReaderDynamicTypeCategory {
        .large
    }

    private var readerAppearance: ReaderThemeAppearance {
        currentPreferences.theme.readerAppearance(usesDarkSystemTheme: colorScheme == .dark)
    }

    private var preferredColorScheme: ColorScheme? {
        switch currentPreferences.theme {
        case .system:
            nil
        case .light, .sepia:
            .light
        case .dark:
            .dark
        }
    }

    private func closeReader() {
        Task {
            if await viewModel.flushProgress() {
                dismiss()
            }
        }
    }

    private func showReaderChrome() {
        isChromeVisible = true
        scheduleChromeAutoHide()
    }

    private func hideReaderChrome() {
        isChromeVisible = false
        cancelChromeAutoHide()
    }

    private func toggleReaderChrome() {
        if isChromeVisible {
            hideReaderChrome()
        } else {
            showReaderChrome()
        }
    }

    private func scheduleChromeAutoHide() {
        cancelChromeAutoHide()
        guard isChromeVisible else { return }
        guard !isChromeFocused else { return }
        chromeHideTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled, !isChromeFocused else { return }
            isChromeVisible = false
        }
    }

    private func cancelChromeAutoHide() {
        chromeHideTask?.cancel()
        chromeHideTask = nil
    }

    private func displayedHeading(for publication: OpenedPublication) -> String {
#if DEBUG
        if let override = ProcessInfo.processInfo.environment["PUREVOICE_UI_TEST_READER_HEADING"] {
            return override
        }
#endif
        return viewModel.chapterTitle.isEmpty ? publication.title : viewModel.chapterTitle
    }

#if DEBUG
    private var debugLocatorLabel: String {
        guard let locator = viewModel.currentLocator else { return "等待定位" }
        let progression = locator.locations.totalProgression ?? locator.locations.progression ?? 0
        return "\(locator.href.string)|\(progression)"
    }
#endif
}

private struct ReaderVisibleParagraph: Equatable {
    let id: String
    let locator: Locator
    let frame: CGRect

    static func id(href: String, index: Int) -> String { "\(href.resourceHREF)::paragraph-\(index)" }

    init?(reference: ContinuousReaderChapterReference, paragraph: String, index: Int, count: Int,
         selector: String?, total: Int, frame: CGRect) {
        guard let href = AnyURL(string: reference.href) else { return nil }
        id = Self.id(href: reference.href, index: index)
        self.frame = frame
        let progression = Double(index) / Double(max(count, 1))
        locator = Locator(href: href, mediaType: .xhtml, title: reference.title,
            locations: .init(progression: progression,
                totalProgression: (Double(reference.index) + progression) / Double(max(total, 1)),
                otherLocations: selector.map { ["cssSelector": $0] } ?? [:]),
            text: .init(highlight: paragraph))
    }
}

private struct ReaderVisibleParagraphPreference: PreferenceKey {
    static let defaultValue: [ReaderVisibleParagraph] = []
    static func reduce(value: inout [ReaderVisibleParagraph], nextValue: () -> [ReaderVisibleParagraph]) {
        value.append(contentsOf: nextValue())
    }
}

private struct ContinuousReaderContentView: View {
    let publication: OpenedPublication
    let initialLocator: Locator?
    let navigationRequest: ReaderNavigationRequest?
    let speechHighlightLocator: Locator?
    let preferences: ReaderPreferences
    let dynamicTypeCategory: ReaderDynamicTypeCategory
    let appearance: ReaderThemeAppearance
    let isSpeechFollowing: Bool
    let onLocationChange: (Locator) -> Void
    let onUserNavigation: () -> Void
    let onError: () -> Void

    @State private var references: [ContinuousReaderChapterReference] = []
    @State private var chapters: [String: ContinuousReaderChapter] = [:]
    @State private var loadingHREFs: Set<String> = []
    @State private var didScrollToInitialLocation = false
    @State private var lastVisibleParagraph: String?
    @State private var lastScrollTarget: String?
    @State private var pendingScrollLocator: Locator?

    var body: some View {
        GeometryReader { viewport in
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                chapterList
                .frame(maxWidth: 780)
                .padding(.horizontal, viewport.size.width < 360 ? 6 : 14)
                .frame(maxWidth: .infinity)
                .padding(.top, 70)
                .padding(.bottom, 92)
            }
            .coordinateSpace(name: "reader.scrollViewport")
            .simultaneousGesture(DragGesture(minimumDistance: 8).onChanged { _ in
                if isSpeechFollowing, lastVisibleParagraph != nil { lastVisibleParagraph = nil }
                if lastScrollTarget != nil { lastScrollTarget = nil }
                if pendingScrollLocator != nil { pendingScrollLocator = nil }
                onUserNavigation()
            })
            .onPreferenceChange(ReaderVisibleParagraphPreference.self) { positions in
                guard let visible = positions.filter({ $0.frame.maxY > 0 && $0.frame.minY < viewport.size.height })
                    .min(by: { $0.frame.minY < $1.frame.minY }), visible.id != lastVisibleParagraph else { return }
                lastVisibleParagraph = visible.id
                onLocationChange(visible.locator)
            }
            .background(Color(uiColor: appearance.backgroundColor).ignoresSafeArea())
            .onAppear {
                let loadedReferences = publication.continuousChapterReferences()
                references = loadedReferences
                loadInitialWindow(in: loadedReferences)
            }
            .onChange(of: navigationRequest) { request in
                guard let request else { return }
                scroll(to: request.href, locator: request.locator, proxy: proxy)
            }
            .onChange(of: speechHighlightLocator) { locator in
                guard let locator else { return }
                scroll(to: locator.href.string, locator: locator, proxy: proxy)
            }
            .onChange(of: chapters.count) { _ in
                if let locator = pendingScrollLocator {
                    pendingScrollLocator = nil
                    lastScrollTarget = nil
                    scroll(to: locator.href.string, locator: locator, proxy: proxy)
                }
            }
            .onChange(of: references) { _ in
                scrollToInitialLocationIfNeeded(proxy: proxy)
            }
        }
        }
    }

    private var chapterList: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(references) { reference in
                chapterView(for: reference)
            }
        }
    }

    private func chapterView(for reference: ContinuousReaderChapterReference) -> some View {
        ContinuousReaderChapterView(
            reference: reference,
            chapter: chapters[reference.href],
            isListeningChapter: isListeningChapter(reference),
            preferences: preferences,
            dynamicTypeCategory: dynamicTypeCategory,
            appearance: appearance,
            totalChapterCount: references.count
        )
        .id(reference.href)
        .onAppear {
            loadWindow(around: reference.index)
        }
    }

    private func isListeningChapter(_ reference: ContinuousReaderChapterReference) -> Bool {
        speechHighlightLocator?.href.string.resourceHREF == reference.href.resourceHREF
    }

    private func loadInitialWindow(in references: [ContinuousReaderChapterReference]) {
        let initialIndex = index(for: initialLocator?.href.string, in: references) ?? 0
        loadWindow(around: initialIndex, in: references)
    }

    private func loadWindow(around index: Int) {
        loadWindow(around: index, in: references)
    }

    private func loadWindow(around index: Int, in references: [ContinuousReaderChapterReference]) {
        guard !references.isEmpty else { return }
        let lower = max(0, index - 1)
        let upper = min(references.count - 1, index + 2)
        for reference in references[lower ... upper] {
            load(reference)
        }
    }

    private func load(_ reference: ContinuousReaderChapterReference) {
        guard chapters[reference.href] == nil, !loadingHREFs.contains(reference.href) else { return }
        loadingHREFs.insert(reference.href)
        Task {
            do {
                let chapter = try await publication.continuousChapter(for: reference)
                chapters[reference.href] = chapter
            } catch {
                onError()
            }
            loadingHREFs.remove(reference.href)
        }
    }

    private func scroll(to href: String, locator: Locator? = nil, proxy: ScrollViewProxy) {
        let target = href.resourceHREF
        guard let reference = references.first(where: { $0.href.resourceHREF == target }) else { return }
        loadWindow(around: reference.index)
        var scrollTarget = target
        if let locator, let selector = locator.locations.cssSelector {
            if let chapter = chapters[target], let index = chapter.paragraphSelectors.firstIndex(where: {
                $0 == selector || "html > " + $0 == selector || ":root > " + $0 == selector
            }) {
                scrollTarget = ReaderVisibleParagraph.id(href: target, index: index)
            } else if chapters[target] == nil { pendingScrollLocator = locator }
        }
        guard lastScrollTarget != scrollTarget else { return }
        lastScrollTarget = scrollTarget
        withAnimation(.easeInOut(duration: 0.25)) {
            proxy.scrollTo(scrollTarget, anchor: .top)
        }
    }

    private func scrollToInitialLocationIfNeeded(proxy: ScrollViewProxy) {
        guard !didScrollToInitialLocation else { return }
        didScrollToInitialLocation = true
        guard let href = initialLocator?.href.string.resourceHREF else { return }
        DispatchQueue.main.async {
            proxy.scrollTo(href, anchor: .top)
        }
    }

    private func index(for href: String?) -> Int? {
        index(for: href, in: references)
    }

    private func index(
        for href: String?,
        in references: [ContinuousReaderChapterReference]
    ) -> Int? {
        guard let href else { return nil }
        let target = href.resourceHREF
        return references.first { $0.href.resourceHREF == target }?.index
    }
}

private struct ContinuousReaderChapterView: View {
    @Environment(\.appStrings) private var strings
    let reference: ContinuousReaderChapterReference
    let chapter: ContinuousReaderChapter?
    let isListeningChapter: Bool
    let preferences: ReaderPreferences
    let dynamicTypeCategory: ReaderDynamicTypeCategory
    let appearance: ReaderThemeAppearance
    let totalChapterCount: Int

    private var bodyFontSize: CGFloat {
        27 * preferences.effectiveFontScale(for: dynamicTypeCategory)
    }

    private var titleFontSize: CGFloat {
        bodyFontSize * 1.25
    }

    private var textColor: Color {
        appearance.backgroundColor == .black ? .white : Color(uiColor: .label)
    }

    private var secondaryTextColor: Color {
        appearance.backgroundColor == .black ? Color.white.opacity(0.72) : Color(uiColor: .secondaryLabel)
    }

    private var listeningBackground: Color {
        appearance.backgroundColor == .black ? Color.white.opacity(0.12) : Color.accentColor.opacity(0.12)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text(chapter?.title ?? reference.title)
                .font(readerFont(size: titleFontSize, weight: .bold))
                .foregroundStyle(textColor)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, reference.index == 0 ? 12 : 34)

            if let chapter {
                LazyVStack(alignment: .leading, spacing: max(14, bodyFontSize * (preferences.lineHeight - 1))) {
                    ForEach(Array(chapter.paragraphs.enumerated()), id: \.offset) { index, paragraph in
                        Text(paragraph)
                            .font(readerFont(size: bodyFontSize, weight: .regular))
                            .lineSpacing(max(4, bodyFontSize * (preferences.lineHeight - 1) * 0.4))
                            .foregroundStyle(textColor)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(ReaderVisibleParagraph.id(href: reference.href, index: index))
                            .background(GeometryReader { geometry in
                                Color.clear.preference(key: ReaderVisibleParagraphPreference.self, value: [
                                    ReaderVisibleParagraph(reference: reference, paragraph: paragraph, index: index,
                                        count: chapter.paragraphs.count, selector: chapter.paragraphSelectors.indices.contains(index)
                                            ? chapter.paragraphSelectors[index] : nil,
                                        total: totalChapterCount,
                                        frame: geometry.frame(in: .named("reader.scrollViewport")))
                                ].compactMap { $0 })
                            })
                    }
                }
            } else {
                Text(strings.language == .chinese ? "正在加载正文" : "Loading text")
                    .font(readerFont(size: bodyFontSize, weight: .regular))
                    .foregroundStyle(secondaryTextColor)
                    .frame(maxWidth: .infinity, minHeight: 180, alignment: .topLeading)
            }
        }
        .padding(.vertical, 18)
        .padding(.horizontal, 14)
        .background(isListeningChapter ? listeningBackground : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .contain)
    }

    private func readerFont(size: CGFloat, weight: Font.Weight) -> Font {
        switch preferences.fontFamily {
        case .system:
            return .system(size: size, weight: weight)
        case .serif:
            return .system(size: size, weight: weight, design: .serif)
        case .sans:
            return .system(size: size, weight: weight, design: .default)
        }
    }
}

private extension DynamicTypeSize {
    var readerCategory: ReaderDynamicTypeCategory {
        switch self {
        case .xSmall: .extraSmall
        case .small: .small
        case .medium: .medium
        case .large: .large
        case .xLarge: .extraLarge
        case .xxLarge: .extraExtraLarge
        case .xxxLarge: .extraExtraExtraLarge
        case .accessibility1: .accessibilityMedium
        case .accessibility2: .accessibilityLarge
        case .accessibility3: .accessibilityExtraLarge
        case .accessibility4: .accessibilityExtraExtraLarge
        case .accessibility5: .accessibilityExtraExtraExtraLarge
        @unknown default: .large
        }
    }
}

private struct AccessibilityChapterHeading: UIViewRepresentable {
    let title: String
    let focusGeneration: Int

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UILabel {
        let label = UILabel()
        ChapterHeadingLabelStyle.apply(to: label)
        return label
    }

    func updateUIView(_ label: UILabel, context: Context) {
        label.text = title
        label.accessibilityLabel = title
        guard focusGeneration > 0,
              focusGeneration != context.coordinator.lastPostedGeneration
        else { return }
        context.coordinator.lastPostedGeneration = focusGeneration
        UIAccessibility.post(notification: .layoutChanged, argument: label)
    }

    final class Coordinator {
        var lastPostedGeneration = 0
    }
}

enum ChapterHeadingLabelStyle {
    @MainActor
    static func apply(to label: UILabel) {
        label.font = .preferredFont(forTextStyle: .headline)
        label.adjustsFontForContentSizeCategory = true
        label.textAlignment = .center
        label.numberOfLines = 1
        label.lineBreakMode = .byTruncatingTail
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.setContentHuggingPriority(.required, for: .vertical)
        label.setContentCompressionResistancePriority(.required, for: .vertical)
        label.backgroundColor = .clear
        label.isOpaque = false
        label.isAccessibilityElement = true
        label.accessibilityTraits = .header
        label.accessibilityIdentifier = "reader.chapterHeading"
    }
}
