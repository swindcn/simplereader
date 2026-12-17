import SwiftUI
import UIKit
@preconcurrency import ReadiumNavigator
@preconcurrency import ReadiumShared

struct EPUBScrollAutoAdvancePolicy {
    var bottomThreshold: CGFloat = 96
    var cooldown: TimeInterval = 1.2
    private var lastAdvanceTime: TimeInterval?

    init(bottomThreshold: CGFloat = 96, cooldown: TimeInterval = 1.2) {
        self.bottomThreshold = bottomThreshold
        self.cooldown = cooldown
    }

    mutating func shouldAdvance(
        isScrollLayout: Bool,
        isVoiceOverRunning: Bool,
        isUserScrolling: Bool,
        contentOffsetY: CGFloat,
        viewportHeight: CGFloat,
        contentHeight: CGFloat,
        now: TimeInterval
    ) -> Bool {
        guard isScrollLayout,
              !isVoiceOverRunning,
              isUserScrolling,
              viewportHeight > 0,
              contentHeight > viewportHeight + bottomThreshold
        else { return false }

        if let lastAdvanceTime, now - lastAdvanceTime < cooldown {
            return false
        }

        let remaining = contentHeight - viewportHeight - max(contentOffsetY, 0)
        guard remaining <= bottomThreshold else { return false }
        lastAdvanceTime = now
        return true
    }
}

struct PreferenceSubmissionDecision<Value: Equatable> {
    private var lastValue: Value?

    init(initialValue: Value? = nil) {
        lastValue = initialValue
    }

    mutating func shouldSubmit(_ value: Value) -> Bool {
        guard lastValue != value else { return false }
        lastValue = value
        return true
    }
}

@MainActor
final class EPUBNavigatorCommands: ObservableObject {
    fileprivate weak var navigator: EPUBNavigatorViewController?

    func previousPage() {
        Task { await navigator?.goBackward() }
    }

    func nextPage() {
        Task { await navigator?.goForward() }
    }

    func visibleSpeechLocator() async -> Locator? {
        guard let navigator, let base = await navigator.firstVisibleElementLocator() else { return nil }
        guard case let .success(json) = await navigator.evaluateJavaScript(VisiblePageSpeechLocator.script),
              let locator = try? Locator(json: json) else { return nil }
        return locator.copy(href: base.href, mediaType: base.mediaType, title: base.title)
    }
}

enum VisiblePageSpeechLocator {
    static let script = #"""
    (() => {
      const locator = readium.findFirstVisibleLocator();
      const root = document.querySelector(locator.locations.cssSelector);
      if (!root) return null;
      const vertical = document.documentElement.scrollHeight > window.innerHeight + 2;
      const rtl = getComputedStyle(document.documentElement).direction === 'rtl';
      const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
      let node, visited = 0;
      while ((node = walker.nextNode()) && ++visited < 4096) {
        if (!node.textContent.trim()) continue;
        const range = document.createRange();
        const rectAt = index => {
          range.setStart(node, index);
          range.setEnd(node, Math.min(node.length, index + 1));
          return range.getBoundingClientRect();
        };
        const past = rect => vertical ? rect.bottom <= 0 : (rtl ? rect.left >= innerWidth : rect.right <= 0);
        let low = 0, high = node.length;
        while (low < high) {
          const mid = Math.floor((low + high) / 2);
          if (past(rectAt(mid))) low = mid + 1; else high = mid;
        }
        while (low < node.length && /\s/.test(node.textContent[low])) low++;
        if (low >= node.length) continue;
        const rect = rectAt(low);
        if (rect.bottom <= 0 || rect.top >= innerHeight || rect.right <= 0 || rect.left >= innerWidth) continue;
        const text = node.textContent;
        const character = Array.from(text.slice(low))[0];
        locator.text = {
          before: Array.from(text.slice(0, low).replace(/\s+/g, ' ')).slice(-24).join(''),
          highlight: character,
          after: Array.from(text.slice(low + character.length).replace(/\s+/g, ' ')).slice(0, 24).join('')
        };
        return locator;
      }
      return null;
    })()
    """#
}

struct EPUBNavigatorController: UIViewControllerRepresentable {
    let publication: OpenedPublication
    let initialLocation: Locator?
    let preferences: EPUBPreferences
    let navigationRequest: ReaderNavigationRequest?
    let speechHighlightLocator: Locator?
    let commands: EPUBNavigatorCommands
    let onLocationChange: (Locator) -> Void
    var onUserNavigation: () -> Void = {}
    let onNavigationFailure: () -> Void
    let onError: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            onLocationChange: onLocationChange,
            onUserNavigation: onUserNavigation,
            onNavigationFailure: onNavigationFailure,
            onError: onError
        )
    }

    func makeUIViewController(context: Context) -> UIViewController {
        do {
            let navigator = try EPUBNavigatorViewController(
                publication: publication.readiumPublication,
                initialLocation: initialLocation,
                config: .init(
                    preferences: preferences,
                    disablePageTurnsWhileScrolling: true
                )
            )
            navigator.delegate = context.coordinator
            context.coordinator.navigator = navigator
            context.coordinator.isScrollLayout = preferences.scroll == true
            context.coordinator.preferencesDecision = .init(initialValue: preferences)
            commands.navigator = navigator
            let coordinator = context.coordinator
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 400_000_000)
                coordinator.refreshScrollObservers(in: navigator.view)
            }
            return navigator
        } catch {
            Task { @MainActor in onError() }
            return UIViewController()
        }
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {
        context.coordinator.onUserNavigation = onUserNavigation
        if context.coordinator.preferencesDecision.shouldSubmit(preferences) {
            context.coordinator.navigator?.submitPreferences(preferences)
        }
        context.coordinator.isScrollLayout = preferences.scroll == true
        context.coordinator.refreshScrollObservers(in: uiViewController.view)
        context.coordinator.applySpeechHighlight(locator: speechHighlightLocator)
        if navigationRequest == nil { context.coordinator.navigationTask?.cancel() }
        guard let request = navigationRequest,
              request.id != context.coordinator.lastNavigationRequestID,
              let navigator = context.coordinator.navigator
        else { return }
        context.coordinator.lastNavigationRequestID = request.id
        let coordinator = context.coordinator

        if let locator = request.locator {
            coordinator.navigationTask?.cancel()
            coordinator.navigationTask = Task {
                if !(await navigator.go(to: locator)), !Task.isCancelled, request.reportsFailure,
                   coordinator.lastNavigationRequestID == request.id {
                    onNavigationFailure()
                }
            }
            return
        }

        guard let link = request.resolvedLink(in: publication.readiumPublication)
        else {
            if request.reportsFailure {
                onNavigationFailure()
            }
            return
        }
        coordinator.navigationTask?.cancel()
        coordinator.navigationTask = Task {
            if !(await navigator.go(to: link)), !Task.isCancelled, request.reportsFailure,
               coordinator.lastNavigationRequestID == request.id {
                onNavigationFailure()
            }
        }
    }

    static func dismantleUIViewController(_ uiViewController: UIViewController, coordinator: Coordinator) {
        coordinator.teardown()
    }

    final class Coordinator: NSObject, EPUBNavigatorDelegate {
        weak var navigator: EPUBNavigatorViewController?
        var lastNavigationRequestID: UUID?
        var preferencesDecision = PreferenceSubmissionDecision<EPUBPreferences>()
        var isScrollLayout = false
        var navigationTask: Task<Void, Never>?
        var onUserNavigation: () -> Void
        private var trackedScrollViews: [ObjectIdentifier: WeakScrollView] = [:]
        private var lastSpeechHighlightLocator: Locator?
        private var observedScrollViews: [ObjectIdentifier: NSKeyValueObservation] = [:]
        private var autoAdvancePolicy = EPUBScrollAutoAdvancePolicy()
        private var isAutoAdvancing = false
        private let onLocationChange: (Locator) -> Void
        private let onNavigationFailure: () -> Void
        private let onError: () -> Void

        init(
            onLocationChange: @escaping (Locator) -> Void,
            onUserNavigation: @escaping () -> Void = {},
            onNavigationFailure: @escaping () -> Void,
            onError: @escaping () -> Void
        ) {
            self.onLocationChange = onLocationChange
            self.onUserNavigation = onUserNavigation
            self.onNavigationFailure = onNavigationFailure
            self.onError = onError
        }

        func navigator(_ navigator: Navigator, locationDidChange locator: Locator) {
            onLocationChange(locator)
        }

        func navigator(_ navigator: Navigator, presentError error: NavigatorError) {
            onError()
        }

        func refreshScrollObservers(in view: UIView) {
            let scrollViews = view.descendantScrollViews()
                .filter { $0.contentSize.height > 0 || !$0.bounds.isEmpty }
            let currentIDs = Set(scrollViews.map(ObjectIdentifier.init))
            for (id, tracked) in trackedScrollViews where !currentIDs.contains(id) {
                tracked.view?.panGestureRecognizer.removeTarget(self, action: #selector(userPanned(_:)))
            }
            trackedScrollViews = trackedScrollViews.filter { currentIDs.contains($0.key) }
            observedScrollViews = observedScrollViews.filter { currentIDs.contains($0.key) }

            for scrollView in scrollViews {
                let id = ObjectIdentifier(scrollView)
                guard observedScrollViews[id] == nil else { continue }
                scrollView.panGestureRecognizer.addTarget(self, action: #selector(userPanned(_:)))
                trackedScrollViews[id] = WeakScrollView(scrollView)
                observedScrollViews[id] = scrollView.observe(\.contentOffset, options: [.new]) { [weak self, weak scrollView] _, _ in
                    Task { @MainActor in
                        guard let self, let scrollView else { return }
                        self.handleScrollOffsetChange(scrollView)
                    }
                }
            }
        }

        @objc private func userPanned(_ recognizer: UIPanGestureRecognizer) {
            guard recognizer.state == .began else { return }
            navigationTask?.cancel()
            onUserNavigation()
        }

        func navigator(_ navigator: VisualNavigator, shouldNavigateToLink link: ReadiumShared.Link) -> Bool {
            onUserNavigation()
            return true
        }

        func teardown() {
            navigationTask?.cancel()
            for tracked in trackedScrollViews.values {
                tracked.view?.panGestureRecognizer.removeTarget(self, action: #selector(userPanned(_:)))
            }
            trackedScrollViews.removeAll()
            observedScrollViews.removeAll()
        }

        private final class WeakScrollView {
            weak var view: UIScrollView?
            init(_ view: UIScrollView) { self.view = view }
        }

        private func handleScrollOffsetChange(_ scrollView: UIScrollView) {
            guard let navigator, !isAutoAdvancing else { return }
            let userScrolling = scrollView.isDragging || scrollView.isDecelerating || scrollView.isTracking
            guard autoAdvancePolicy.shouldAdvance(
                isScrollLayout: isScrollLayout,
                isVoiceOverRunning: UIAccessibility.isVoiceOverRunning,
                isUserScrolling: userScrolling,
                contentOffsetY: scrollView.contentOffset.y + scrollView.adjustedContentInset.top,
                viewportHeight: scrollView.bounds.height - scrollView.adjustedContentInset.top - scrollView.adjustedContentInset.bottom,
                contentHeight: scrollView.contentSize.height,
                now: ProcessInfo.processInfo.systemUptime
            ) else { return }

            isAutoAdvancing = true
            Task {
                _ = await navigator.goForward(options: NavigatorGoOptions(animated: false))
                await MainActor.run { self.isAutoAdvancing = false }
            }
        }

        func applySpeechHighlight(locator: Locator?) {
            guard locator != lastSpeechHighlightLocator else { return }
            lastSpeechHighlightLocator = locator
            let decorations = locator.map {
                [
                    Decoration(
                        id: "current-speech",
                        locator: $0,
                        style: .highlight(tint: UIColor.systemYellow, isActive: true)
                    )
                ]
            } ?? []
            navigator?.apply(decorations: decorations, in: "tts")
        }
    }
}

private extension UIView {
    func descendantScrollViews() -> [UIScrollView] {
        var result: [UIScrollView] = []
        if let scrollView = self as? UIScrollView {
            result.append(scrollView)
        }
        for subview in subviews {
            result.append(contentsOf: subview.descendantScrollViews())
        }
        return result
    }
}

extension ReaderPreferences {
    func epubPreferences(
        dynamicTypeCategory: ReaderDynamicTypeCategory,
        usesDarkSystemTheme: Bool
    ) -> EPUBPreferences {
        let readiumFont: FontFamily? = switch fontFamily {
        case .system: nil
        case .serif: .serif
        case .sans: .sansSerif
        }
        let readiumTheme: Theme = switch theme {
        case .system: usesDarkSystemTheme ? .dark : .sepia
        case .light: .light
        case .sepia: .sepia
        case .dark: .dark
        }
        return EPUBPreferences(
            columnCount: .one,
            fontFamily: readiumFont,
            fontSize: effectiveFontScale(for: dynamicTypeCategory),
            lineHeight: lineHeight,
            pageMargins: 0.75,
            publisherStyles: false,
            scroll: layout == .scroll,
            spread: .never,
            textNormalization: true,
            theme: readiumTheme,
            verticalText: false
        )
    }
}
