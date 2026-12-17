import AVFoundation
import Foundation
import OSLog
@preconcurrency import ReadiumNavigator
@preconcurrency import ReadiumShared

@MainActor
final class ReadiumSpeechService: SpeechService {
    private static let logger = Logger(subsystem: "com.simplevoice.reader", category: "SpeechPlayback")
    private(set) var state: SpeechPlaybackState = .stopped
    var onStateChange: ((SpeechPlaybackState) -> Void)?
    private(set) var voices: [SpeechVoice]
    private let voiceProvider: (String?) -> [SpeechVoice]
    private let preferredLanguage: String
    private(set) var activeVoiceIdentifier: String?
    private let synthesizer: SerializedPublicationSpeechPlayer
    private let rateDelegate: RateApplyingAVDelegate
    private let resumeContext: SpeechResumeContext
    private let firstReadableLocator: Locator?
    private let navigationResourceHREFs: Set<String>
    private var lastAudibleUtterance: SpeechUtterance?
    private var requestedLocator: Locator?

    var rate: Double = 1 {
        didSet {
            rate = min(max(rate.isFinite ? rate : 1, 0.5), 2)
            rateDelegate.rateMultiplier = rate
            synthesizer.rate = rate
        }
    }

    var selectedVoiceIdentifier: String? {
        get { synthesizer.voiceIdentifier }
        set {
            let resolved = Self.resolvedVoiceIdentifier(requested: newValue, availableVoices: voices)
            guard resolved != synthesizer.voiceIdentifier else { return }
            let wasPlaying = state.isPlaybackRequested
            if wasPlaying { pause() }
            synthesizer.voiceIdentifier = resolved
            activeVoiceIdentifier = resolved
            if wasPlaying { resume() }
        }
    }

    init?(publication openedPublication: OpenedPublication,
          voiceProvider: @escaping (String?) -> [SpeechVoice] = { ReadiumSpeechService.deviceVoices(preferredLanguage: $0) }) {
        let publication = openedPublication.readiumPublication
        guard PublicationSpeechSynthesizer.canSpeak(publication: publication) else { return nil }
        let languageCode = publication.metadata.languages.first ?? Locale.preferredLanguages.first ?? "zh-CN"
        preferredLanguage = languageCode
        self.voiceProvider = voiceProvider
        voices = voiceProvider(languageCode)
        let rateDelegate = RateApplyingAVDelegate()
        let resumeContext = SpeechResumeContext()
        let synthesizer = SerializedPublicationSpeechPlayer(publication: publication,
            defaultLanguage: Language(code: .bcp47(languageCode)),
            engine: NativeSystemSpeechEngine(),
            tokenizerFactory: Self.makeTokenizerFactory(context: resumeContext))
        self.synthesizer = synthesizer
        self.rateDelegate = rateDelegate
        self.resumeContext = resumeContext
        let navigationResources = PublicationReadingFilter.navigationResourceHREFs(
            in: ReaderViewModel.flatten(openedPublication.tableOfContents))
        navigationResourceHREFs = navigationResources
        firstReadableLocator = publication.readingOrder.first { link in
            !PublicationReadingFilter.isLikelyNavigationEntry(title: link.title, href: link.href)
                && !navigationResources.containsResource(matching: link.href)
        }.flatMap { link in
            AnyURL(string: link.href).map { Locator(href: $0, mediaType: .xhtml,
                title: link.title, locations: .init(progression: 0)) }
        }
        synthesizer.onStateChange = { [weak self] state in
            guard let self else { return }
            if state.isPlaying { self.activeVoiceIdentifier = self.selectedVoiceIdentifier }
            if case .stopped = state { self.activeVoiceIdentifier = nil }
            self.publish(state)
        }
    }

    func start(from locator: Locator?) {
        lastAudibleUtterance = nil
        let startLocator = locator.flatMap { locator in
            let resource = locator.href.string.resourceHREF
            return PublicationReadingFilter.isLikelyNavigationResource(resource)
                || navigationResourceHREFs.containsResource(matching: resource) ? firstReadableLocator : locator
        } ?? firstReadableLocator
        synthesizer.prepareForRestart()
        requestedLocator = startLocator
        resumeContext.arm(startLocator)
        publish(.loading)
        synthesizer.start(from: startLocator)
    }

    func pause() {
        let wasLoading = state == .loading
        synthesizer.pause()
        if wasLoading {
            if let audible = lastAudibleUtterance { publish(.paused(audible)) }
            else if let locator = requestedLocator { publish(.paused(.init(text: "", locator: locator))) }
            else { publish(.stopped) }
        }
    }
    func resume() {
        start(from: state.utterance?.locator ?? lastAudibleUtterance?.locator ?? requestedLocator)
    }
    func stop() { resumeContext.arm(nil); synthesizer.stop(); activeVoiceIdentifier = nil }
    func previous() { synthesizer.previous() }
    func next() { synthesizer.next() }

    @discardableResult
    func refreshVoices() -> [SpeechVoice] {
        voices = voiceProvider(preferredLanguage)
        return voices
    }

    nonisolated static func avSpeechRate(for multiplier: Double) -> Double {
        let multiplier = min(max(multiplier.isFinite ? multiplier : 1, 0.5), 2)
        return min(max(Double(AVSpeechUtteranceDefaultSpeechRate) * multiplier,
            Double(AVSpeechUtteranceMinimumSpeechRate)), Double(AVSpeechUtteranceMaximumSpeechRate))
    }
    nonisolated static func makeSpeechEngineFactory(delegate: RateApplyingAVDelegate) -> @Sendable () -> AVTTSEngine {
        { AVTTSEngine(delegate: delegate) }
    }

    nonisolated static func makeTokenizerFactory(context: SpeechResumeContext) -> PublicationSpeechSynthesizer.TokenizerFactory {
        { language in
            let tokenize = PublicationSpeechSynthesizer.defaultTokenizerFactory(language)
            return { element in
                guard !Task.isCancelled else { return [] }
                let elements = try tokenize(element)
                guard !Task.isCancelled else { return [] }
                return elements.map { context.trim($0) }
            }
        }
    }

    static func orderedVoices(
        _ voices: [SpeechVoice],
        preferredLanguage: String?
    ) -> [SpeechVoice] {
        let preferredBase = preferredLanguage.map(Self.baseLanguage)
        let compatible = preferredBase.map { base in
            voices.filter { Self.baseLanguage($0.language) == base }
        } ?? voices

        let candidates = compatible.isEmpty ? voices : compatible
        return candidates.sorted { lhs, rhs in
            let lhsQuality = lhs.quality?.rawValue ?? -1
            let rhsQuality = rhs.quality?.rawValue ?? -1
            if lhsQuality != rhsQuality { return lhsQuality > rhsQuality }
            let lhsGender = genderRank(lhs.gender)
            let rhsGender = genderRank(rhs.gender)
            if lhsGender != rhsGender { return lhsGender < rhsGender }
            let nameOrder = lhs.name.localizedStandardCompare(rhs.name)
            if nameOrder != .orderedSame { return nameOrder == .orderedAscending }
            return lhs.identifier < rhs.identifier
        }
    }

    static func deviceVoices(preferredLanguage: String?) -> [SpeechVoice] {
        orderedVoices(
            AVSpeechSynthesisVoice.speechVoices().map(SpeechVoice.init(systemVoice:)),
            preferredLanguage: preferredLanguage
        )
    }

    static func resolvedVoiceIdentifier(
        requested: String?,
        availableVoices: [SpeechVoice]
    ) -> String? {
        guard let requested, !SystemVoiceMigration.isRetired(requested) else { return nil }
        return availableVoices.first { $0.identifier == requested }?.identifier
            ?? availableVoices.first?.identifier
    }

    static func playbackLocator(
        utteranceLocator: Locator,
        rangeLocator: Locator?
    ) -> Locator {
        rangeLocator ?? utteranceLocator
    }

    private static func baseLanguage(_ language: String) -> String {
        language.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init)?.lowercased()
            ?? language.lowercased()
    }

    private static func genderRank(_ gender: SpeechVoice.Gender) -> Int {
        switch gender {
        case .female: 0
        case .male: 1
        case .unspecified: 2
        }
    }

    private func publish(_ newState: SpeechPlaybackState) {
        if case let .playing(utterance) = newState { lastAudibleUtterance = utterance }
        state = newState
        onStateChange?(newState)
    }

    nonisolated static func pausedUtterance(_ whole: SpeechUtterance, lastAudible: SpeechUtterance?) -> SpeechUtterance {
        guard let lastAudible, lastAudible.locator.href.string == whole.locator.href.string else { return whole }
        return lastAudible
    }
}

/// A one-shot, lock-protected word checkpoint; Readium may tokenize on a background executor.
final class SpeechResumeContext: @unchecked Sendable {
    private let lock = NSLock()
    private var checkpoint: Locator?

    func arm(_ locator: Locator?) {
        lock.lock()
        checkpoint = locator?.text.highlight?.isEmpty == false ? locator : nil
        lock.unlock()
    }

    func trim(_ element: ContentElement) -> ContentElement {
        guard var content = element as? TextContentElement else { return element }
        lock.lock()
        guard !Task.isCancelled else { lock.unlock(); return element }
        let target = checkpoint
        checkpoint = nil
        lock.unlock()
        guard let target, let word = target.text.highlight, !word.isEmpty,
              PublicationReadingFilter.resourceHREFsMatch(target.href.string, content.locator.href.string) else { return element }
        let prefix = target.text.before ?? ""
        let suffix = target.text.after ?? ""
        let prefixCount = prefix.count, suffixCount = suffix.count
        var matches: [(Int, String.Index)] = []
        for (index, segment) in content.segments.enumerated() {
            var search = segment.text.startIndex..<segment.text.endIndex
            while let range = segment.text.range(of: word, range: search) {
                func contextMatches(before countBefore: Int, after countAfter: Int) -> Bool {
                    let before = (String((segment.locator.text.before ?? "").suffix(countBefore))
                        + String(segment.text[..<range.lowerBound].suffix(countBefore))).suffix(countBefore)
                    let after = (String(segment.text[range.upperBound...].prefix(countAfter))
                        + String((segment.locator.text.after ?? "").prefix(countAfter))).prefix(countAfter)
                    return before == prefix.suffix(countBefore) && after == suffix.prefix(countAfter)
                }
                // Reject nearby mismatches before comparing a potentially long saved sentence context.
                if contextMatches(before: min(32, prefixCount), after: min(32, suffixCount)),
                   (prefixCount <= 32 && suffixCount <= 32 || contextMatches(before: prefixCount, after: suffixCount)) {
                    matches.append((index, range.lowerBound))
                    if matches.count > 1 { return element }
                }
                search = range.upperBound..<segment.text.endIndex
            }
        }
        guard matches.count == 1, let (index, start) = matches.first else { return element }
        var first = content.segments[index]
        let original = first.text
        first.text = String(original[start...])
        first.locator = first.locator.copy(text: {
            $0 = .init(after: $0.after, before: ($0.before ?? "") + String(original[..<start]), highlight: first.text)
        })
        content.segments = [first] + Array(content.segments.dropFirst(index + 1))
        content.locator = first.locator
        return content
    }
}

private extension Set where Element == String {
    func containsResource(matching href: String) -> Bool {
        contains { PublicationReadingFilter.resourceHREFsMatch($0, href) }
    }
}

/// Readium owns content extraction/tokenization; Apple's speech synthesizer owns audio.
/// This small orchestration boundary owns all mutable playback state on one actor.
@MainActor
final class SerializedPublicationSpeechPlayer {
    var onStateChange: ((SpeechPlaybackState) -> Void)?
    var voiceIdentifier: String?
    var rate: Double = 1
    private let publication: Publication
    private let defaultLanguage: Language
    private let engine: any PublicationSpeechEngine
    private let tokenizerFactory: PublicationSpeechSynthesizer.TokenizerFactory
    private var task: Task<Void, Never>?
    private var generation = UUID()
    private var utteranceGeneration = UUID()
    private var state: SpeechPlaybackState = .stopped
    private var session: Session?

    private final class Session {
        let iterator: ContentIterator
        var pieces: [(SpeechUtterance, Language?)] = []
        var cursor = -1
        init(_ iterator: ContentIterator) { self.iterator = iterator }
    }

    init(publication: Publication, defaultLanguage: Language, engine: any PublicationSpeechEngine,
         tokenizerFactory: @escaping PublicationSpeechSynthesizer.TokenizerFactory) {
        self.publication = publication
        self.defaultLanguage = defaultLanguage
        self.engine = engine
        self.tokenizerFactory = tokenizerFactory
    }

    func start(from locator: Locator?) {
        cancel()
        guard let iterator = publication.content(from: locator)?.iterator() else { emit(.stopped); return }
        let session = Session(iterator)
        self.session = session
        run(session, direction: 1)
    }

    func stop() { cancel(); session = nil; emit(.stopped) }
    func prepareForRestart() { cancel(); session = nil }
    func pause() {
        cancel()
        if let utterance = state.utterance { emit(.paused(utterance)) }
        else { emit(.stopped) }
    }
    func next() { move(1) }
    func previous() { move(-1) }

    private func move(_ direction: Int) {
        guard let session else { return }
        cancel()
        run(session, direction: direction)
    }

    private func cancel() {
        generation = UUID()
        utteranceGeneration = UUID()
        task?.cancel()
        task = nil
    }

    private func emit(_ state: SpeechPlaybackState) {
        self.state = state
        onStateChange?(state)
    }

    private func run(_ session: Session, direction: Int) {
        let generation = generation
        task = Task { [weak self] in
            guard let self else { return }
            var direction = direction
            do {
                while self.generation == generation, !Task.isCancelled {
                    guard let (piece, language) = try await self.nextPiece(session, direction: direction,
                                                                         generation: generation) else {
                        if self.generation == generation, !Task.isCancelled { self.emit(.stopped) }
                        return
                    }
                    guard self.generation == generation, !Task.isCancelled else { return }
                    let utteranceGeneration = UUID()
                    self.utteranceGeneration = utteranceGeneration
                    self.emit(.playing(piece))
                    let callback = Self.rangeCallback { [weak self] range in
                        guard let self, self.generation == generation,
                              self.utteranceGeneration == utteranceGeneration else { return }
                        let locator = piece.locator.copy(text: { text in
                            guard let highlight = text.highlight, let local = Range(range, in: highlight) else { return }
                            text = text[local]
                        })
                        self.emit(.playing(.init(text: piece.text, locator: locator)))
                    }
                    try await self.engine.speak(text: piece.text, language: language ?? self.defaultLanguage,
                                               voiceIdentifier: self.voiceIdentifier, rate: self.rate, onRange: callback)
                    guard self.generation == generation, !Task.isCancelled else { return }
                    direction = 1
                }
            } catch {
                guard self.generation == generation, !Task.isCancelled else { return }
                self.emit(.failed(SpeechFailureNotice.playback.message(language: .chinese)))
            }
        }
    }

    private func nextPiece(_ session: Session, direction: Int, generation: UUID) async throws -> (SpeechUtterance, Language?)? {
        let next = session.cursor + direction
        if session.pieces.indices.contains(next) { session.cursor = next; return session.pieces[next] }
        while self.generation == generation, !Task.isCancelled {
            let content = try await (direction > 0 ? session.iterator.next() : session.iterator.previous())
            guard self.generation == generation, !Task.isCancelled, let content else { return nil }
            let input = TokenizationInput(content: content, language: defaultLanguage, factory: tokenizerFactory)
            let pieces = try await Self.tokenized(input)
            guard self.generation == generation, !Task.isCancelled else { return nil }
            guard !pieces.isEmpty else { continue }
            session.pieces = pieces
            session.cursor = direction > 0 ? 0 : pieces.count - 1
            return session.pieces[session.cursor]
        }
        return nil
    }

    nonisolated static func rangeCallback(_ action: @escaping @MainActor @Sendable (NSRange) -> Void)
        -> @Sendable (NSRange) -> Void {
        { range in Task { @MainActor in action(range) } }
    }

    private struct TokenizationInput: @unchecked Sendable {
        let content: ContentElement
        let language: Language
        let factory: PublicationSpeechSynthesizer.TokenizerFactory
    }
    private struct TokenizationResult: @unchecked Sendable {
        let pieces: [(SpeechUtterance, Language?)]
    }
    nonisolated private static func tokenized(_ input: TokenizationInput) async throws -> [(SpeechUtterance, Language?)] {
        let task = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let pieces = try input.factory(input.language)(input.content).flatMap { element -> [(SpeechUtterance, Language?)] in
            if let text = element as? TextContentElement {
                return text.segments.filter { $0.text.contains { $0.isLetter || $0.isNumber } }
                    .map { (.init(text: $0.text, locator: $0.locator), $0.language) }
            }
            guard let text = element as? TextualContentElement, let value = text.text,
                  value.contains(where: { $0.isLetter || $0.isNumber }) else { return [] }
            return [(.init(text: value, locator: text.locator), nil)]
            }
            try Task.checkCancellation()
            return TokenizationResult(pieces: pieces)
        }
        return try await withTaskCancellationHandler { try await task.value.pieces }
            onCancel: { task.cancel() }
    }
}

@MainActor
protocol PublicationSpeechEngine: AnyObject {
    func speak(text: String, language: Language, voiceIdentifier: String?, rate: Double,
               onRange: @escaping @Sendable (NSRange) -> Void) async throws
}

@MainActor
final class NativeSystemSpeechEngine: NSObject, PublicationSpeechEngine {
    private final class Request {
        let id: UUID
        let utterance: TaggedUtterance
        let onRange: @Sendable (NSRange) -> Void
        var continuation: CheckedContinuation<Void, Error>?
        var started = false
        var cancelled = false
        init(id: UUID, utterance: TaggedUtterance, onRange: @escaping @Sendable (NSRange) -> Void,
             continuation: CheckedContinuation<Void, Error>) {
            self.id = id; self.utterance = utterance; self.onRange = onRange; self.continuation = continuation
        }
        func finish(_ error: Error? = nil) {
            guard let continuation else { return }
            self.continuation = nil
            if let error { continuation.resume(throwing: error) }
            else { continuation.resume() }
        }
    }
    private let synthesizer = AVSpeechSynthesizer()
    private var current: Request?
    private var queued: Request?
    private var bridge: DelegateBridge!

    override init() {
        super.init()
        bridge = DelegateBridge(callback: Self.eventCallback { [weak self] event in self?.receive(event) })
        synthesizer.delegate = bridge
    }

    func speak(text: String, language: Language, voiceIdentifier: String?, rate: Double,
               onRange: @escaping @Sendable (NSRange) -> Void) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try await withCheckedThrowingContinuation { continuation in
                let utterance = TaggedUtterance(text: text, id: id)
                let selected = voiceIdentifier.flatMap(AVSpeechSynthesisVoice.init(identifier:))
                utterance.voice = selected.flatMap {
                    $0.language.split(separator: "-").first == language.code.bcp47.split(separator: "-").first ? $0 : nil
                } ?? AVSpeechSynthesisVoice(language: language.code.bcp47)
                utterance.rate = Float(ReadiumSpeechService.avSpeechRate(for: rate))
                let request = Request(id: id, utterance: utterance, onRange: onRange, continuation: continuation)
                if let current {
                    queued?.finish(CancellationError())
                    queued = request
                    cancel(current)
                } else { start(request) }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.cancel(id: id) }
        }
    }

    private func start(_ request: Request) {
        current = request
        synthesizer.speak(request.utterance)
    }
    private func cancel(id: UUID) {
        if queued?.id == id { queued?.finish(CancellationError()); queued = nil }
        if let current, current.id == id { cancel(current) }
    }
    private func cancel(_ request: Request) {
        request.cancelled = true
        request.finish(CancellationError())
        // iOS 15 may ignore new utterances if stopped before didStart arrives.
        if request.started { synthesizer.stopSpeaking(at: .immediate) }
    }
    private func receive(_ event: Event) {
        guard let current, current.id == event.id else { return }
        switch event {
        case .started:
            current.started = true
            if current.cancelled { synthesizer.stopSpeaking(at: .immediate) }
        case let .range(_, range):
            if !current.cancelled { current.onRange(range) }
        case .finished:
            current.finish(current.cancelled ? CancellationError() : nil)
            self.current = nil
            if let queued { self.queued = nil; start(queued) }
        }
    }
    private enum Event: Sendable {
        case started(UUID), range(UUID, NSRange), finished(UUID)
        var id: UUID {
            switch self { case let .started(id), let .range(id, _), let .finished(id): id }
        }
    }
    nonisolated private static func eventCallback(_ action: @escaping @MainActor @Sendable (Event) -> Void)
        -> @Sendable (Event) -> Void {
        { event in Task { @MainActor in action(event) } }
    }
    private final class TaggedUtterance: AVSpeechUtterance, @unchecked Sendable {
        let requestID: UUID
        init(text: String, id: UUID) { requestID = id; super.init(string: text) }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    }
    private final class DelegateBridge: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
        let callback: @Sendable (Event) -> Void
        init(callback: @escaping @Sendable (Event) -> Void) { self.callback = callback }
        nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
            if let utterance = utterance as? TaggedUtterance { callback(.started(utterance.requestID)) }
        }
        nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) { finish(utterance) }
        nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) { finish(utterance) }
        nonisolated private func finish(_ utterance: AVSpeechUtterance) {
            if let utterance = utterance as? TaggedUtterance { callback(.finished(utterance.requestID)) }
        }
        nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString range: NSRange,
                               utterance: AVSpeechUtterance) {
            if let utterance = utterance as? TaggedUtterance { callback(.range(utterance.requestID, range)) }
        }
    }
}

final class RateApplyingAVDelegate: NSObject, @unchecked Sendable {
    private let lock = NSLock()
    private var protectedRateMultiplier: Double = 1

    var rateMultiplier: Double {
        get {
            lock.lock()
            defer { lock.unlock() }
            return protectedRateMultiplier
        }
        set {
            lock.lock()
            protectedRateMultiplier = newValue
            lock.unlock()
        }
    }
}

extension RateApplyingAVDelegate: AVTTSEngineDelegate {
    func avTTSEngine(_ engine: AVTTSEngine, didCreateUtterance utterance: AVSpeechUtterance) {
        utterance.rate = Float(ReadiumSpeechService.avSpeechRate(for: rateMultiplier))
    }
}

private extension SpeechVoice {
    init(systemVoice voice: AVSpeechSynthesisVoice) {
        self.init(
            identifier: voice.identifier,
            name: voice.name,
            language: voice.language,
            gender: .init(systemGender: voice.gender),
            quality: .init(systemQuality: voice.quality)
        )
    }

}

private extension SpeechVoice.Gender {
    init(systemGender: AVSpeechSynthesisVoiceGender) {
        switch systemGender {
        case .female:
            self = .female
        case .male:
            self = .male
        case .unspecified:
            self = .unspecified
        @unknown default:
            self = .unspecified
        }
    }

}

extension SpeechVoice.Quality {
    init?(systemQuality: AVSpeechSynthesisVoiceQuality) {
        if #available(iOS 16, *), systemQuality == .premium { self = .higher; return }
        switch systemQuality {
        case .default: self = .medium
        case .enhanced: self = .high
        default: return nil
        }
    }

}
