import AVFoundation
import Combine
import Foundation
import UIKit
@preconcurrency import ReadiumShared

@MainActor
final class ListeningViewModel: NSObject, ObservableObject {
    private(set) var state: SpeechPlaybackState = .stopped {
        willSet {
            if Self.requiresDisplayUpdate(from: state, to: newValue) { objectWillChange.send() }
        }
    }
    @Published private(set) var rate: Double
    @Published private(set) var selectedVoiceIdentifier: String?
    @Published private(set) var errorMessage: String?
    var onNowPlayingChange: (() -> Void)?

    let bookID: UUID
    let title: String
    let author: String
    let coverURL: URL?
    var voices: [SpeechVoice] { service.voices }
    func refreshVoices() -> [SpeechVoice] { service.refreshVoices() }

    var currentSentence: String { state.utterance?.text ?? "等待播放" }

    static func sentencePreview(_ text: String) -> String {
        let prefix = text.prefix(120)
        guard prefix.endIndex != text.endIndex else { return text }
        let excerpt = prefix.dropLast()
        if let boundary = excerpt.suffix(20).lastIndex(where: { $0.isWhitespace }) {
            return String(excerpt[..<boundary]) + "…"
        }
        return String(excerpt) + "…"
    }
    var activeVoiceIdentifier: String? { service.activeVoiceIdentifier }
    var currentLocator: Locator? { lastKnownLocator ?? initialLocator }
    var nowPlayingMetadata: NowPlayingMetadata {
        let locator = currentLocator
        let key = ChapterMetadataKey(href: locator?.href.string, selector: locator?.locations.cssSelector,
                                     fragments: locator?.locations.fragments ?? [], progression: locator?.locations.progression)
        if key != chapterMetadataKey {
            chapterMetadataKey = key
            cachedPlaybackChapter = publication?.chapterIndex.playbackChapter(for: locator)
        }
        return NowPlayingMetadata(title: title, author: author, rate: rate, isPlaying: state.isPlaybackRequested,
                                  chapterID: cachedPlaybackChapter?.id, chapterTitle: cachedPlaybackChapter?.title,
                                  chapterPercent: cachedPlaybackChapter?.percent, bookID: bookID, coverURL: coverURL)
    }
    var isMiniPlayerVisible: Bool {
        switch state {
        case .playing, .paused, .loading: true
        case .stopped, .failed: false
        }
    }

    private let publication: OpenedPublication?
    private let initialLocator: Locator?
    private let repository: any BookRepository
    private let service: any SpeechService
    private let preferencesStore: PreferencesStore
    private let announce: (String) -> Void
    private let appStateRestorer: AppStateRestorer?
    private let onProgressSaved: @MainActor () -> Void
    private let persistenceDelay: TimeInterval
    private let audioSession: any AudioSessionActivating
    private var lastKnownLocator: Locator?
    private var pendingLocator: Locator?
    private var persistenceTask: Task<Void, Never>?
    private var isPersisting = false
    private var persistenceWaiters: [CheckedContinuation<Bool, Never>] = []
    private var wasPlayingBeforeInterruption = false
    private var interruptionGeneration = 0
    private var hasStarted = false
    private var isRestoredPausedSession = false
    private var isSelectingVoice = false
    private var resumeAfterVoiceSelection = false
    private var globalPreferencesCancellable: AnyCancellable?
    private var overridePreferencesCancellable: AnyCancellable?
    private struct ChapterMetadataKey: Equatable {
        let href: String?
        let selector: String?
        let fragments: [String]
        let progression: Double?
    }
    private var chapterMetadataKey: ChapterMetadataKey?
    private var cachedPlaybackChapter: PublicationChapterIndex.PlaybackChapter?

    init(
        book: Book,
        publication: OpenedPublication?,
        initialLocator: Locator?,
        repository: any BookRepository,
        service: any SpeechService,
        defaults: UserDefaults = .standard,
        preferencesStore: PreferencesStore? = nil,
        announce: @escaping (String) -> Void = { message in
            UIAccessibility.post(notification: .announcement, argument: message)
        },
        appStateRestorer: AppStateRestorer? = nil,
        observesAudioSession: Bool = true,
        persistenceDelay: TimeInterval = 1,
        audioSession: any AudioSessionActivating = SystemAudioSessionActivator(),
        onProgressSaved: @escaping @MainActor () -> Void = {}
    ) {
        bookID = book.id
        title = book.title
        author = book.author
        coverURL = book.coverFileURL ?? publication?.coverURL
        self.publication = publication
        self.initialLocator = initialLocator
        self.repository = repository
        self.service = service
        let preferencesStore = preferencesStore ?? PreferencesStore(defaults: defaults)
        self.preferencesStore = preferencesStore
        self.announce = announce
        self.appStateRestorer = appStateRestorer
        self.onProgressSaved = onProgressSaved
        self.persistenceDelay = persistenceDelay
        self.audioSession = audioSession
        lastKnownLocator = initialLocator

        let restoredPreferences = preferencesStore.resolved(for: bookID)
        let restoredRate = restoredPreferences.speechRate
        rate = restoredRate
        service.rate = restoredRate

        let restoredVoiceIdentifier = Self.resolvedVoiceIdentifier(
            requested: restoredPreferences.voiceIdentifier,
            voices: service.voices
        )
        selectedVoiceIdentifier = restoredVoiceIdentifier
        service.selectedVoiceIdentifier = restoredVoiceIdentifier

        super.init()
        globalPreferencesCancellable = preferencesStore.$global
            .dropFirst()
            .sink { [weak self] preferences in
                guard let self else { return }
                self.apply(self.resolved(global: preferences, overrides: self.preferencesStore.overrides))
            }
        overridePreferencesCancellable = preferencesStore.$overrides
            .dropFirst()
            .sink { [weak self] overrides in
                guard let self else { return }
                self.apply(self.resolved(global: self.preferencesStore.global, overrides: overrides))
            }
        service.onStateChange = { [weak self] state in
            self?.receive(state)
        }
        if observesAudioSession {
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(audioSessionInterrupted(_:)),
                name: AVAudioSession.interruptionNotification,
                object: AVAudioSession.sharedInstance()
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(audioRouteChanged(_:)),
                name: AVAudioSession.routeChangeNotification,
                object: AVAudioSession.sharedInstance()
            )
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func ensureStarted() {
        guard !hasStarted else { return }
        guard !isRestoredPausedSession else { return }
        startPlayback(from: initialLocator, announces: true)
    }

    func pause(announces: Bool = true) {
        resumeAfterVoiceSelection = false
        invalidateInterruptionRecovery()
        service.pause()
        if announces { announce("已暂停") }
        Task { await flushProgress() }
    }

    func resume(announces: Bool = true) {
        resumeAfterVoiceSelection = false
        invalidateInterruptionRecovery()
        if isRestoredPausedSession {
            startPlayback(from: pendingLocator ?? currentLocator, announces: announces)
            return
        }
        resumePlayback(announces: announces)
    }

    func togglePlayback(announces: Bool = true) {
        switch state {
        case .playing:
            pause(announces: announces)
        case .paused:
            if isRestoredPausedSession {
                startPlayback(from: pendingLocator ?? currentLocator, announces: announces)
            } else {
                resume(announces: announces)
            }
        case .stopped, .failed:
            hasStarted = false
            startPlayback(from: pendingLocator ?? initialLocator, announces: announces)
        case .loading:
            pause(announces: announces)
        }
    }

    func stop(announces: Bool = true) {
        resumeAfterVoiceSelection = false
        invalidateInterruptionRecovery()
        service.stop()
        if announces { announce("已停止") }
        Task { await flushProgress() }
    }

    func teardown() {
        stop(announces: false)
        onNowPlayingChange = nil
    }

    func beginVoiceSelection() {
        guard !isSelectingVoice else { return }
        let wasRequested = state.isPlaybackRequested
        if wasRequested { pause(announces: false) }
        isSelectingVoice = true
        resumeAfterVoiceSelection = wasRequested
    }

    func endVoiceSelection() {
        guard isSelectingVoice else { return }
        let shouldResume = resumeAfterVoiceSelection
        isSelectingVoice = false
        resumeAfterVoiceSelection = false
        guard shouldResume, !state.isPlaying else { return }
        if case .failed = state { return }
        resume(announces: false)
    }

    func previousSentence(announces: Bool = true) {
        if publication != nil {
            let outcome = navigateChapterForAccessibility(.previous)
            if announces { announceChapterNavigation(outcome, direction: .previous) }
            return
        }
        service.previous()
        if announces { announce("上一句") }
    }

    func nextSentence(announces: Bool = true) {
        if publication != nil {
            let outcome = navigateChapterForAccessibility(.next)
            if announces { announceChapterNavigation(outcome, direction: .next) }
            return
        }
        service.next()
        if announces { announce("下一句") }
    }

    func setRate(_ newValue: Double, announces: Bool = true) {
        let clamped = Self.clampedRate(newValue)
        if var override = preferencesStore.override(for: bookID) {
            override.speechRate = clamped
            preferencesStore.setOverride(override, for: bookID)
        } else {
            var preferences = preferencesStore.global
            preferences.speechRate = clamped
            preferencesStore.setGlobal(preferences)
        }
        apply(preferencesStore.resolved(for: bookID))
        if announces { announce("语速 \(Self.rateLabel(clamped))") }
    }

    func increaseRateForAccessibility() {
        setRate(Self.steppedRate(rate + 0.1))
    }

    func decreaseRateForAccessibility() {
        setRate(Self.steppedRate(rate - 0.1))
    }

    func adjustRateFromRotor(increases: Bool, strings: AppStrings) {
        let previousRate = rate
        let nextRate = Self.clampedRate(Self.steppedRate(rate + (increases ? 0.1 : -0.1)))
        if nextRate != previousRate { setRate(nextRate, announces: false) }
        AccessibilityFeedback.impact(nextRate == previousRate ? .medium : .light)
        announce(strings.listeningRateAnnouncement(rate))
    }

    func canNavigateChapter(_ direction: ReaderChapterDirection) -> Bool {
        guard let index = publication?.chapterIndex, !index.entries.isEmpty else { return false }
        return index.targetIndex(for: direction, locator: currentLocator ?? index.locator(at: 0)) != nil
    }

    func navigateChapterForAccessibility(_ direction: ReaderChapterDirection) -> ReaderChapterNavigationOutcome {
        guard let publication else {
            return .unavailable(message: "没有可用章节")
        }
        let index = publication.chapterIndex
        let chapters = index.entries
        guard !chapters.isEmpty else {
            return .unavailable(message: "没有可用章节")
        }

        let boundaryMessage: String

        switch direction {
        case .previous:
            boundaryMessage = "已经是第一章"
        case .next:
            boundaryMessage = "已经是最后一章"
        }

        guard let targetIndex = index.targetIndex(
            for: direction,
            locator: currentLocator ?? index.locator(at: 0)
        ) else {
            return .boundary(message: boundaryMessage)
        }
        guard chapters.indices.contains(targetIndex) else {
            return .boundary(message: boundaryMessage)
        }

        let entry = chapters[targetIndex]
        guard let locator = index.locator(at: targetIndex) else {
            return .unavailable(message: "无法定位章节")
        }
        lastKnownLocator = locator
        pendingLocator = locator
        if hasStarted {
            service.stop()
            hasStarted = false
        }
        startPlayback(from: locator, announces: false)
        return .moved(title: entry.title)
    }

    private func announceChapterNavigation(
        _ outcome: ReaderChapterNavigationOutcome,
        direction: ReaderChapterDirection
    ) {
        switch outcome {
        case let .moved(title):
            switch direction {
            case .previous:
                announce("上一章，\(title)")
            case .next:
                announce("下一章，\(title)")
            }
        case let .boundary(message), let .unavailable(message):
            announce(message)
        }
    }

    func selectVoice(identifier: String?, announces: Bool = true) {
        guard identifier == nil || voices.contains(where: { $0.identifier == identifier }) else { return }
        if var override = preferencesStore.override(for: bookID) {
            override.voice = identifier.map(ReaderPreferencesOverride.Voice.identifier) ?? .systemDefault
            preferencesStore.setOverride(override, for: bookID)
        } else {
            var preferences = preferencesStore.global
            preferences.voiceIdentifier = identifier
            preferencesStore.setGlobal(preferences)
        }
        apply(preferencesStore.resolved(for: bookID))
        if announces {
            if let voice = voices.first(where: { $0.identifier == identifier }) {
                announce("已选择\(voice.displayName)")
            } else {
                announce("已选择系统默认")
            }
        }
    }

    func dismissError() { errorMessage = nil }

    @discardableResult
    func restartFromPage(_ locator: Locator) -> Bool {
        guard publication?.readiumPublication.linkWithHREF(locator.href) != nil else { return false }
        invalidateInterruptionRecovery()
        resumeAfterVoiceSelection = false
        isRestoredPausedSession = false
        lastKnownLocator = locator
        pendingLocator = locator
        service.stop()
        hasStarted = false
        startPlayback(from: locator, announces: false)
        return state.isPlaybackRequested
    }

    func restorePaused(at locator: Locator) {
        isRestoredPausedSession = true
        hasStarted = false
        lastKnownLocator = locator
        pendingLocator = locator
        state = .paused(.init(text: "已恢复到上次听书位置", locator: locator))
        onNowPlayingChange?()
    }

    func handleInterruptionBegan() {
        resumeAfterVoiceSelection = false
        invalidateInterruptionRecovery()
        wasPlayingBeforeInterruption = state.isPlaybackRequested
        if wasPlayingBeforeInterruption { service.pause() }
    }

    func handleInterruptionEnded(shouldResume: Bool) async {
        let generation = interruptionGeneration
        await completeInterruptionRecovery(shouldResume: shouldResume, generation: generation)
    }

    private func completeInterruptionRecovery(shouldResume: Bool, generation: Int) async {
        guard shouldResume, isInterruptionRecoveryCurrent(generation: generation) else {
            if generation == interruptionGeneration { invalidateInterruptionRecovery() }
            return
        }
        do {
            try audioSession.prepareForBackgroundSpeech()
            try await audioSession.activate()
        } catch {
            guard canCompleteInterruptionRecovery(generation: generation) else { return }
            errorMessage = UserFacingError.audioInterruptionRecoveryFailed.message
            invalidateInterruptionRecovery()
            return
        }
        guard canCompleteInterruptionRecovery(generation: generation) else { return }
        invalidateInterruptionRecovery()
        service.resume()
    }

    @discardableResult
    func flushProgress() async -> Bool {
        persistenceTask?.cancel()
        persistenceTask = nil

        if isPersisting {
            return await withCheckedContinuation { continuation in
                persistenceWaiters.append(continuation)
            }
        }

        guard pendingLocator != nil else { return true }
        isPersisting = true
        let succeeded = await drainPendingProgress()
        isPersisting = false

        let waiters = persistenceWaiters
        persistenceWaiters.removeAll()
        waiters.forEach { $0.resume(returning: succeeded) }
        return succeeded
    }

    static func rateLabel(_ rate: Double) -> String {
        rate.formatted(.number.precision(.fractionLength(rate == rate.rounded() ? 1 : 2))) + " 倍"
    }

    private func receive(_ state: SpeechPlaybackState) {
        self.state = state
        if let locator = state.utterance?.locator {
            lastKnownLocator = locator
            pendingLocator = locator
            schedulePersistence()
        }
        if case let .failed(message) = state {
            errorMessage = message
        }
        if case .stopped = state {
            Task { await flushProgress() }
        }
        onNowPlayingChange?()
    }

    private static func requiresDisplayUpdate(from old: SpeechPlaybackState, to new: SpeechPlaybackState) -> Bool {
        if case let .playing(previous) = old, case let .playing(current) = new {
            return previous.text != current.text
                || previous.locator.href != current.locator.href
                || previous.locator.locations.cssSelector != current.locator.locations.cssSelector
                || previous.locator.locations.fragments != current.locator.locations.fragments
        }
        return old != new
    }

    private func schedulePersistence() {
        persistenceTask?.cancel()
        persistenceTask = Task { [weak self, persistenceDelay] in
            do {
                let nanoseconds = UInt64(max(persistenceDelay, 0) * 1_000_000_000)
                try await Task.sleep(nanoseconds: nanoseconds)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            await self?.flushScheduledProgress()
        }
    }

    private func flushScheduledProgress() async {
        persistenceTask = nil
        await flushProgress()
    }

    private func drainPendingProgress() async -> Bool {
        while let locator = pendingLocator {
            persistenceTask?.cancel()
            persistenceTask = nil
            pendingLocator = nil

            do {
                let position = try readingPosition(from: locator)
                try await repository.updatePosition(id: bookID, position: position)
                appStateRestorer?.recordListening(bookID: bookID, position: position, wasPlaying: state.isPlaying)
                onProgressSaved()
            } catch {
                if pendingLocator == nil {
                    pendingLocator = locator
                }
                errorMessage = "无法保存听书进度。"
                return false
            }
        }
        return true
    }

    private func startPlayback(from locator: Locator?, announces: Bool) {
        guard !hasStarted else { return }
        invalidateInterruptionRecovery()
        hasStarted = true
        isRestoredPausedSession = false
        state = .loading
        do {
            try audioSession.prepareForBackgroundSpeech()
        } catch {
            hasStarted = false
            state = .failed(UserFacingError.audioInterruptionRecoveryFailed.message)
            errorMessage = UserFacingError.audioInterruptionRecoveryFailed.message
            onNowPlayingChange?()
            return
        }
        service.start(from: locator)
        if announces { announce("开始播放") }
        Task { [weak self] in
            await self?.activateAudioSessionReportingFailure()
        }
    }

    private func resumePlayback(announces: Bool) {
        do {
            try audioSession.prepareForBackgroundSpeech()
        } catch {
            errorMessage = UserFacingError.audioInterruptionRecoveryFailed.message
            onNowPlayingChange?()
            return
        }
        service.resume()
        if announces { announce("继续播放") }
        Task { [weak self] in
            await self?.activateAudioSessionReportingFailure()
        }
    }

    private func activateAudioSessionReportingFailure() async {
        do {
            try await audioSession.activate()
        } catch {
            errorMessage = UserFacingError.audioInterruptionRecoveryFailed.message
            onNowPlayingChange?()
        }
    }

    private func readingPosition(from locator: Locator) throws -> ReadingPosition {
        if let publication { return try publication.readingPosition(from: locator) }
        let data = try JSONSerialization.data(withJSONObject: locator.locations.json, options: [.sortedKeys])
        return ReadingPosition(
            href: locator.href.string,
            locationsJSON: String(data: data, encoding: .utf8),
            progression: locator.locations.totalProgression ?? locator.locations.progression ?? 0
        )
    }

    private static func clampedRate(_ rate: Double) -> Double {
        guard rate.isFinite else { return 1 }
        return min(max(rate, 0.5), 2)
    }

    private static func steppedRate(_ rate: Double) -> Double {
        (clampedRate(rate) * 10).rounded() / 10
    }

    private func apply(_ preferences: ReaderPreferences) {
        var changed = false
        if rate != preferences.speechRate {
            rate = preferences.speechRate
            service.rate = preferences.speechRate
            changed = true
        }
        let availableVoices = preferences.voiceIdentifier != selectedVoiceIdentifier ? service.refreshVoices() : voices
        let voiceIdentifier = Self.resolvedVoiceIdentifier(
            requested: preferences.voiceIdentifier,
            voices: availableVoices
        )
        if selectedVoiceIdentifier != voiceIdentifier {
            selectedVoiceIdentifier = voiceIdentifier
            service.selectedVoiceIdentifier = voiceIdentifier
            changed = true
        }
        if changed { onNowPlayingChange?() }
    }

    private func resolved(
        global: ReaderPreferences,
        overrides: [UUID: ReaderPreferencesOverride]
    ) -> ReaderPreferences {
        overrides[bookID]?.resolving(global) ?? global
    }

    private static func resolvedVoiceIdentifier(requested: String?, voices: [SpeechVoice]) -> String? {
        guard let requested, !SystemVoiceMigration.isRetired(requested) else { return nil }
        if PiperVoiceCatalog.contains(requested), !voices.contains(where: { $0.identifier == requested }) {
            return nil
        }
        return voices.first { $0.identifier == requested }?.identifier ?? voices.first?.identifier
    }

    private func canCompleteInterruptionRecovery(generation: Int) -> Bool {
        guard isInterruptionRecoveryCurrent(generation: generation) else { return false }
        if case .paused = state { return true }
        return false
    }

    private func isInterruptionRecoveryCurrent(generation: Int) -> Bool {
        generation == interruptionGeneration && wasPlayingBeforeInterruption
    }

    private func invalidateInterruptionRecovery() {
        interruptionGeneration &+= 1
        wasPlayingBeforeInterruption = false
    }

    @objc private func audioSessionInterrupted(_ notification: Notification) {
        guard let typeValue = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeValue)
        else { return }
        switch type {
        case .began:
            handleInterruptionBegan()
        case .ended:
            let rawOptions = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let shouldResume = AVAudioSession.InterruptionOptions(rawValue: rawOptions).contains(.shouldResume)
            let generation = interruptionGeneration
            Task { [weak self] in
                await self?.completeInterruptionRecovery(shouldResume: shouldResume, generation: generation)
            }
        @unknown default:
            break
        }
    }

    @objc private func audioRouteChanged(_ notification: Notification) {
        guard let value = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              AVAudioSession.RouteChangeReason(rawValue: value) == .oldDeviceUnavailable
        else { return }
        resumeAfterVoiceSelection = false
        guard state.isPlaybackRequested else { return }
        pause(announces: false)
    }
}
