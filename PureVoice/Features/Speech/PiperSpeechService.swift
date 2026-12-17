import AVFoundation
import Foundation
@preconcurrency import ReadiumNavigator
@preconcurrency import ReadiumShared

enum PiperVoiceCatalog {
    static let voices: [SpeechVoice] = [
        .init(identifier: "piper.en_US-kristin-medium", name: "Kristin", language: "en-US", gender: .female, quality: .medium),
        .init(identifier: "piper.en_US-john-medium", name: "John", language: "en-US", gender: .male, quality: .medium),
        .init(identifier: "piper.en_US-ljspeech-high", name: "LJSpeech", language: "en-US", gender: .female, quality: .high)
    ]
    static func contains(_ identifier: String?) -> Bool { voices.contains { $0.identifier == identifier } }
    static func supports(language: String, text: String) -> Bool {
        language.lowercased().split(separator: "-").first == "en"
            && !text.unicodeScalars.contains { CharacterSet.letters.contains($0) && $0.value > 0x024F }
    }
}

struct PiperPCM: Sendable {
    let samples: [Float]
    let sampleRate: Int
    var duration: Double { Double(samples.count) / Double(sampleRate) }
    func validate() throws {
        guard sampleRate > 0, !samples.isEmpty, samples.allSatisfy(\.isFinite),
              samples.contains(where: { abs($0) > 0.0001 }) else { throw PiperSpeechError.invalidAudio }
    }
}

enum PiperSpeechError: Error { case unsupportedText, unavailable, invalidAudio }

protocol PiperSynthesizing: Sendable {
    func generate(text: String, voice: String) async throws -> PiperPCM
}

@MainActor
protocol PiperSentenceSource: AnyObject {
    func next() async throws -> (SpeechUtterance, String)?
}

@MainActor
protocol PiperPCMPlaying: AnyObject {
    var position: Double { get }
    var rate: Double { get set }
    func enqueue(_ pcm: PiperPCM) throws
    func play() throws
    func pause()
    func stop()
}

/// The audio clock, not synthesis completion, determines the current original Locator.
@MainActor
final class PiperSpeechService: SpeechService {
    private struct Span { let utterance: SpeechUtterance; let start: Double; let end: Double }
    private(set) var state: SpeechPlaybackState = .stopped
    var onStateChange: ((SpeechPlaybackState) -> Void)?
    let voices = PiperVoiceCatalog.voices
    var activeVoiceIdentifier: String? { state.utterance == nil ? nil : selectedVoiceIdentifier }
    var selectedVoiceIdentifier: String? {
        didSet {
            guard oldValue != selectedVoiceIdentifier,
                  producer != nil || started || state.utterance != nil else { return }
            let playing = wantsPlayback
            let locator = state.utterance?.locator ?? requestedLocator
            start(from: locator)
            if !playing { pause() }
        }
    }
    var rate: Double = 1 {
        didSet { rate = min(max(rate.isFinite ? rate : 1, 0.5), 2); player.rate = rate }
    }
    private let sourceFactory: (Locator?) -> (any PiperSentenceSource)?
    private let synthesizer: any PiperSynthesizing
    typealias Fallback = @MainActor (String, String) async throws -> PiperPCM
    private let fallback: Fallback?
    private let player: any PiperPCMPlaying
    private var generation = UUID()
    private var producer: Task<Void, Never>?
    private var monitor: Task<Void, Never>?
    private var spans: [Span] = []
    private var history: [SpeechUtterance] = []
    private var scheduledEnd = 0.0
    private var audible: SpeechUtterance?
    private var requestedLocator: Locator?
    private var wantsPlayback = false
    private var started = false
    private var exhausted = false
    private var failedAhead = false
    private var pendingUtterance: SpeechUtterance?

    init(synthesizer: any PiperSynthesizing, player: any PiperPCMPlaying,
         fallback: Fallback? = nil,
         sourceFactory: @escaping (Locator?) -> (any PiperSentenceSource)?) {
        self.fallback = fallback
        self.synthesizer = synthesizer; self.player = player; self.sourceFactory = sourceFactory
    }

    func start(from locator: Locator?) {
        invalidate()
        requestedLocator = locator
        guard let source = sourceFactory(locator), let voice = selectedVoiceIdentifier,
              PiperVoiceCatalog.contains(voice) else { fail(); return }
        wantsPlayback = true
        publish(.loading)
        let token = generation
        producer = Task { [weak self] in
            guard let self else { return }
            do {
                while self.generation == token, !Task.isCancelled {
                    guard let (utterance, language) = try await source.next() else {
                        guard self.generation == token, !Task.isCancelled else { return }
                        self.exhausted = true
                        if self.spans.isEmpty, !self.started { self.stop(); return }
                        try self.startPlayerIfReady()
                        self.samplePlayback()
                        return
                    }
                    guard self.generation == token, !Task.isCancelled else { return }
                    self.pendingUtterance = utterance
                    var remaining = utterance.text[...]
                    while !remaining.isEmpty {
                        // Limit PCM lookahead even for an unpunctuated paragraph. All pieces
                        // retain the same original sentence and never advance the Locator.
                        while (self.scheduledEnd - self.player.position) / self.rate >= 12 {
                            try await Task.sleep(nanoseconds: 50_000_000)
                            guard self.generation == token else { return }
                        }
                        let slice = Self.takePhrase(&remaining)
                        guard slice.contains(where: { $0.isLetter || $0.isNumber }) else { continue }
                        let pcm = try await self.render(slice, language: language, voice: voice)
                        guard self.generation == token, !Task.isCancelled else { return }
                        try pcm.validate()
                        try self.player.enqueue(pcm)
                        self.spans.append(.init(utterance: utterance, start: self.scheduledEnd,
                                                end: self.scheduledEnd + pcm.duration))
                        self.scheduledEnd += pcm.duration
                        try self.startPlayerIfReady()
                    }
                    self.pendingUtterance = nil
                }
            } catch {
                guard self.generation == token, !Task.isCancelled else { return }
#if DEBUG
                let cause = error as NSError
                print("Piper failure: \(cause.domain) \(cause.code), length \(self.pendingUtterance?.text.count ?? 0)")
#endif
                // A failure in lookahead must not discard earlier, playable speech.
                if !self.spans.isEmpty {
                    self.failedAhead = true
                    self.exhausted = true
                    do { try self.startPlayerIfReady() } catch { self.fail() }
                } else { self.fail() }
            }
        }
        monitor = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 50_000_000)
                guard let self, self.generation == token, !Task.isCancelled else { return }
                self.samplePlayback()
            }
        }
    }

    private func render(_ text: String, language: String, voice: String) async throws -> PiperPCM {
        if PiperVoiceCatalog.supports(language: language, text: text) {
            do {
                let pcm = try await synthesizer.generate(text: text, voice: voice)
                try pcm.validate()
                return pcm
            } catch is CancellationError { throw CancellationError() }
            catch { try Task.checkCancellation() }
        }
        try Task.checkCancellation()
        guard let fallback else { throw PiperSpeechError.unsupportedText }
        return try await fallback(text, language)
    }

    static func takePhrase(_ text: inout Substring) -> String {
        var end = text.startIndex
        var pause: String.Index?
        var words = 0, length = 0
        var inWord = false
        var latin: Bool?
        while end < text.endIndex {
            let character = text[end]
            if character.isLetter {
                let isLatin = character.unicodeScalars.first!.value <= 0x024F
                if let latin, latin != isLatin { break }
                latin = isLatin
            }
            if !character.isWhitespace && !inWord {
                if words == 15 { end = pause ?? end; break }
                words += 1
            }
            inWord = !character.isWhitespace
            end = text.index(after: end)
            length += 1
            if words >= 9 && ",;:—".contains(character) { pause = end }
            if "!?。！？".contains(character) { break }
            if character == ".", end < text.endIndex, text[end].isWhitespace,
               words >= 4 { break }
            if length >= (latin == false ? 44 : 128) {
                if end < text.endIndex, inWord, !text[end].isWhitespace,
                   let space = text[..<end].lastIndex(where: \.isWhitespace), space > text.startIndex {
                    end = space
                }
                break
            }
        }
        let slice = String(text[..<end])
        text = text[end...].drop(while: { $0.isWhitespace })
        return slice
    }

    func pause() {
        guard wantsPlayback else { return }
        samplePlayback()
        wantsPlayback = false
        player.pause()
        if let utterance = audible { publish(.paused(utterance)) }
        else if let requestedLocator { publish(.paused(.init(text: "", locator: requestedLocator))) }
        else { publish(.stopped) }
    }

    func resume() {
        guard !wantsPlayback else { return }
        guard producer != nil || started else { start(from: requestedLocator); return }
        wantsPlayback = true
        do {
            if started { try player.play(); samplePlayback() }
            else { publish(.loading); try startPlayerIfReady() }
        } catch { fail() }
    }

    func stop() { requestedLocator = audible?.locator ?? requestedLocator; invalidate(); publish(.stopped) }
    func previous() {
        samplePlayback()
        guard let previous = history.last else { return }
        let retainedHistory = Array(history.dropLast())
        start(from: previous.locator)
        history = retainedHistory
    }
    func next() {
        samplePlayback()
        guard let next = spans.first(where: { $0.start > player.position + 0.001 && $0.utterance != audible })?.utterance ?? pendingUtterance,
              next != audible else { return }
        let retainedHistory = history + (audible.map { [$0] } ?? [])
        start(from: next.locator)
        history = Array(retainedHistory.suffix(100))
    }

    private func startPlayerIfReady() throws {
        guard wantsPlayback, !started, !spans.isEmpty,
              scheduledEnd / rate >= 1.3 || exhausted else { return }
        try player.play()
        started = true
        samplePlayback()
    }

    func samplePlayback() {
        guard started, wantsPlayback else { return }
        let position = player.position
        if let span = spans.first(where: { position >= $0.start && position < $0.end }),
           span.utterance != audible || !state.isPlaying {
            if let audible, audible != span.utterance { history.append(audible); history = Array(history.suffix(100)) }
            audible = span.utterance
            publish(.playing(span.utterance))
        }
        spans.removeAll { $0.end <= position }
        if exhausted, position >= scheduledEnd - 0.001 {
            if failedAhead { fail() } else { stop() }
        }
    }

    private func invalidate() {
        generation = UUID(); producer?.cancel(); monitor?.cancel()
        producer = nil; monitor = nil; player.stop()
        spans = []; history = []; scheduledEnd = 0; audible = nil
        pendingUtterance = nil
        started = false; exhausted = false; failedAhead = false; wantsPlayback = false
    }
    private func fail() {
        requestedLocator = pendingUtterance?.locator ?? audible?.locator ?? requestedLocator
        invalidate()
        publish(.failed(SpeechFailureNotice.piperUnavailable.message(language: .chinese)))
    }
    private func publish(_ value: SpeechPlaybackState) { state = value; onStateChange?(value) }
}

@MainActor
final class PiperAudioPlayer: PiperPCMPlaying {
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let pitch = AVAudioUnitTimePitch()
    private var sampleRate: Double?
    private var scheduledFrames: Int64 = 0
    private var silenceFrames: Int64 = 0
    private var playerFrame: Int64? {
        guard let time = node.lastRenderTime else { return nil }
        return node.playerTime(forNodeTime: time)?.sampleTime
    }
    var rate: Double = 1 { didSet { pitch.rate = Float(rate) } }
    var position: Double {
        guard let sampleRate, let time = node.lastRenderTime, let played = node.playerTime(forNodeTime: time) else { return 0 }
        return min(Double(scheduledFrames) / sampleRate, max(0, Double(played.sampleTime - silenceFrames) / played.sampleRate))
    }
    init() { engine.attach(node); engine.attach(pitch) }
    func enqueue(_ pcm: PiperPCM) throws {
        if let frame = playerFrame, frame - silenceFrames >= scheduledFrames {
            silenceFrames = max(silenceFrames, frame - scheduledFrames)
        }
        if sampleRate == nil {
            sampleRate = Double(pcm.sampleRate)
            guard let format = AVAudioFormat(standardFormatWithSampleRate: Double(pcm.sampleRate), channels: 1) else {
                throw PiperSpeechError.invalidAudio
            }
            engine.connect(node, to: pitch, format: format)
            engine.connect(pitch, to: engine.mainMixerNode, format: format)
        }
        guard sampleRate == Double(pcm.sampleRate), let format = AVAudioFormat(standardFormatWithSampleRate: Double(pcm.sampleRate), channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(pcm.samples.count)),
              let channel = buffer.floatChannelData?[0] else { throw PiperSpeechError.invalidAudio }
        buffer.frameLength = buffer.frameCapacity
        pcm.samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: $0.count) }
        node.scheduleBuffer(buffer)
        scheduledFrames += Int64(pcm.samples.count)
    }
    func play() throws { if !engine.isRunning { try engine.start() }; node.play() }
    func pause() { node.pause() }
    func stop() { node.stop(); engine.stop(); engine.disconnectNodeOutput(node); engine.disconnectNodeOutput(pitch); sampleRate = nil; scheduledFrames = 0; silenceFrames = 0 }
}

@MainActor
final class ReadiumPiperSentenceSource: PiperSentenceSource {
    private let iterator: ContentIterator
    private let language: Language
    private let tokenizer: PublicationSpeechSynthesizer.TokenizerFactory
    private var pieces: [(SpeechUtterance, String)] = []
    private let excludedResources: Set<String>
    private let isTXT: Bool
    init?(publication: Publication, locator: Locator?, excludedResources: Set<String> = [], isTXT: Bool = false) {
        self.isTXT = isTXT
        guard let iterator = publication.content(from: locator)?.iterator() else { return nil }
        self.iterator = iterator
        self.excludedResources = excludedResources
        // Canonical TXT uses zh-CN even for imported English; never mutate its metadata.
        language = Language(code: .bcp47(isTXT ? "en" : (publication.metadata.languages.first ?? "en")))
        let context = SpeechResumeContext(); context.arm(locator)
        tokenizer = ReadiumSpeechService.makeTokenizerFactory(context: context)
    }
    func next() async throws -> (SpeechUtterance, String)? {
        while pieces.isEmpty {
            try Task.checkCancellation()
            guard let content = try await iterator.next() else { return nil }
            if excludedResources.contains(where: { PublicationReadingFilter.resourceHREFsMatch($0, content.locator.href.string) })
                || PublicationReadingFilter.isLikelyNavigationResource(content.locator.href.string) { continue }
            // HTMLResourceContentIterator labels h1 as .body; only our TXT builder
            // inserts these placeholders, and only in the chapter's h1.
            if isTXT, let text = content as? TextContentElement,
               ["正文", "序章"].contains(text.text ?? ""),
               text.locator.locations.cssSelector?.range(of: #"(?:^|[ >])h1(?:$|:)"#, options: .regularExpression) != nil {
                continue
            }
            pieces = try tokenizer(language)(content).flatMap { element -> [(SpeechUtterance, String)] in
                if let text = element as? TextContentElement {
                    return text.segments.filter { $0.text.contains { $0.isLetter || $0.isNumber } }.map {
                        // Embedded quotations may carry a different xml:lang. Keep their
                        // text and locator; the script check still rejects non-Latin text.
                        let embedded = $0.language?.code.bcp47
                        let useBookLanguage = isTXT || language.code.bcp47.lowercased().split(separator: "-").first == "en"
                        return (SpeechUtterance(text: $0.text, locator: $0.locator),
                                useBookLanguage ? language.code.bcp47 : (embedded ?? language.code.bcp47))
                    }
                }
                guard let text = element as? TextualContentElement, let value = text.text,
                      value.contains(where: { $0.isLetter || $0.isNumber }) else { return [] }
                return [(.init(text: value, locator: text.locator), language.code.bcp47)]
            }
        }
        return pieces.removeFirst()
    }
}

/// Both providers keep the existing coordinator's audio-session and remote-command ownership.
@MainActor
final class ProviderRoutingSpeechService: SpeechService {
    private let system: any SpeechService
    private let piper: any SpeechService
    private var active: any SpeechService
    private var lastLocator: Locator?
    private var pausedBeforeFirstAudio = false
    private(set) var state: SpeechPlaybackState = .stopped
    var onStateChange: ((SpeechPlaybackState) -> Void)?
    var voices: [SpeechVoice] { system.voices + piper.voices }
    var activeVoiceIdentifier: String? { active.activeVoiceIdentifier }
    var rate: Double = 1 { didSet { system.rate = rate; piper.rate = rate } }
    var selectedVoiceIdentifier: String? {
        didSet {
            let target = PiperVoiceCatalog.contains(selectedVoiceIdentifier) ? piper : system
            let switching = (target as AnyObject) !== (active as AnyObject)
            let oldState = state
            let wasPausedBeforeFirstAudio = pausedBeforeFirstAudio
            let failed: Bool
            if case .failed = oldState { failed = true } else { failed = false }
            let resumeLocator = oldState.utterance?.locator ?? (oldState.isPlaybackRequested || failed ? lastLocator : nil)
            if switching { active.stop(); active = target }
            active.selectedVoiceIdentifier = selectedVoiceIdentifier
            if switching, oldState.utterance != nil || oldState.isPlaybackRequested || failed || wasPausedBeforeFirstAudio {
                active.start(from: resumeLocator)
                if !oldState.isPlaybackRequested || wasPausedBeforeFirstAudio { active.pause() }
            }
        }
    }
    init(system: any SpeechService, piper: any SpeechService) {
        self.system = system; self.piper = piper; active = system
        system.onStateChange = { [weak self, weak system] value in
            guard let self, let system, (self.active as AnyObject) === (system as AnyObject) else { return }
            self.publish(value)
        }
        piper.onStateChange = { [weak self, weak piper] value in
            guard let self, let piper, (self.active as AnyObject) === (piper as AnyObject) else { return }
            self.publish(value)
        }
    }
    func refreshVoices() -> [SpeechVoice] { system.refreshVoices() + piper.refreshVoices() }
    func start(from locator: Locator?) { pausedBeforeFirstAudio = false; lastLocator = locator; active.start(from: locator) }
    func pause() {
        let wasLoading = state == .loading
        active.pause()
        pausedBeforeFirstAudio = wasLoading && state.utterance == nil
    }
    func resume() { pausedBeforeFirstAudio = false; active.resume() }
    func stop() { pausedBeforeFirstAudio = false; active.stop() }
    func previous() { active.previous() }
    func next() { active.next() }
    private func publish(_ value: SpeechPlaybackState) {
        if let locator = value.utterance?.locator { lastLocator = locator }
        state = value; onStateChange?(value)
    }
}
