import Foundation
@preconcurrency import AVFoundation
import NaturalLanguage
import SherpaOnnx
@preconcurrency import ReadiumShared

enum PiperVoiceProvider {
    @MainActor private static var sharedSynthesizer: LocalPiperSynthesizer?
    static let directory: URL? = {
#if !(DEBUG && targetEnvironment(simulator) && PIPER_LOCAL_DEVELOPMENT && !PIPER_BUNDLED_SIMULATOR)
        guard let url = Bundle.main.url(forResource: "PiperEnglish", withExtension: nil) else { return nil }
        let names = PiperVoiceCatalog.voices.map { String($0.identifier.dropFirst("piper.".count)) + ".onnx" }
        guard (names + ["tokens.txt", "en-US.ipa.tsv"]).allSatisfy({
            FileManager.default.fileExists(atPath: url.appendingPathComponent($0).path)
        }) else { return nil }
        return url
#else
        guard let path = ProcessInfo.processInfo.environment["LUCIDREAD_PIPER_LOCAL_VOICE_DIRECTORY"],
              path.hasPrefix("/"), FileManager.default.fileExists(atPath: path) else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
#endif
    }()

    static var availableVoices: [SpeechVoice] {
        directory == nil ? [] : PiperVoiceCatalog.voices
    }

    static var defaultVoiceIdentifier: String? {
#if !(DEBUG && targetEnvironment(simulator) && PIPER_LOCAL_DEVELOPMENT && !PIPER_BUNDLED_SIMULATOR)
        return availableVoices.first?.identifier
#else
        return nil
#endif
    }

    static func isEnglish(book: Book, language: String?) -> Bool {
        if book.format != .txt {
            return language?.lowercased().split(separator: "-").first == "en"
        }
        // Imported TXT has synthetic zh-CN metadata. Never scan the full book for a voice hint.
        guard let file = try? FileHandle(forReadingFrom: book.originalFileURL) else { return false }
        defer { try? file.close() }
        guard let data = try? file.read(upToCount: 4096) else { return false }
        let sample = String(decoding: data, as: UTF8.self)
        return !sample.contains("\u{FFFD}") && NLLanguageRecognizer.dominantLanguage(for: sample) == .english
    }

    @MainActor
    static func route(system: any SpeechService, publication: OpenedPublication, book: Book) -> any SpeechService {
        guard let directory else { return system }
#if !(DEBUG && targetEnvironment(simulator) && PIPER_LOCAL_DEVELOPMENT && !PIPER_BUNDLED_SIMULATOR)
        guard isEnglish(book: book, language: publication.readiumPublication.metadata.languages.first) else { return system }
#endif
        let isTXT = book.format == .txt
        if sharedSynthesizer == nil {
            sharedSynthesizer = LocalPiperSynthesizer(directory: directory)
        }
        guard let synthesizer = sharedSynthesizer else { return system }
        let navigation = PublicationReadingFilter.navigationResourceHREFs(in: ReaderViewModel.flatten(publication.tableOfContents))
        let first = publication.readiumPublication.readingOrder.first { link in
            !PublicationReadingFilter.isLikelyNavigationEntry(title: link.title, href: link.href)
                && !navigation.contains(where: { PublicationReadingFilter.resourceHREFsMatch($0, link.href) })
        }
        let piper = PiperSpeechService(synthesizer: synthesizer, player: PiperAudioPlayer(),
                                       fallback: SystemPhraseRenderer.render) { locator in
            let start = locator.flatMap { location -> Locator? in
                guard publication.isCatalogNotes(location.href.string) else { return location }
                return publication.bodyStartIndex.flatMap { publication.chapterIndex.locator(at: $0) }
            }
            let resolved = start ?? first.flatMap { link in
                AnyURL(string: link.href).map { Locator(href: $0, mediaType: .xhtml, title: link.title, locations: .init(progression: 0)) }
            }
            return ReadiumPiperSentenceSource(publication: publication.readiumPublication, locator: resolved,
                                             excludedResources: navigation, isTXT: isTXT)
        }
        return ProviderRoutingSpeechService(system: system, piper: piper)
    }
}

/// Render only the affected span into the Piper queue, never speak over it.
enum SystemPhraseRenderer {
    static func voiceLanguage(_ text: String, hint: String) -> String {
        let scalars = text.unicodeScalars
        if scalars.contains(where: { (0x3040...0x30FF).contains($0.value) }) { return "ja-JP" }
        if scalars.contains(where: { (0xAC00...0xD7AF).contains($0.value) }) { return "ko-KR" }
        if scalars.contains(where: { (0x3400...0x9FFF).contains($0.value) }) { return "zh-CN" }
        if scalars.contains(where: { (0x0370...0x03FF).contains($0.value) }) { return "el-GR" }
        if PiperVoiceCatalog.supports(language: "en", text: text) { return hint }
        if let language = NLLanguageRecognizer.dominantLanguage(for: text), language != .undetermined {
            return language.rawValue
        }
        if scalars.contains(where: { (0x0400...0x04FF).contains($0.value) }) { return "ru-RU" }
        if scalars.contains(where: { (0x0600...0x06FF).contains($0.value) }) { return "ar-SA" }
        return hint
    }

    @MainActor static func render(_ text: String, hint: String) async throws -> PiperPCM {
        try Task.checkCancellation()
        let utterance = AVSpeechUtterance(string: text)
        guard let voice = AVSpeechSynthesisVoice(language: voiceLanguage(text, hint: hint)) else {
            throw PiperSpeechError.unavailable
        }
        utterance.voice = voice
        let synth = AVSpeechSynthesizer()
        let (buffers, sink) = AsyncThrowingStream<PiperPCM, Error>.makeStream()
        let timeout = Task {
            try await Task.sleep(nanoseconds: 12_000_000_000)
            sink.finish(throwing: PiperSpeechError.unavailable)
        }
        defer {
            timeout.cancel()
            sink.finish()
            synth.stopSpeaking(at: .immediate)
        }
        synth.write(utterance) { @Sendable buffer in
            guard let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 else {
                sink.finish()
                return
            }
            let count = Int(pcm.frameLength)
            let frames: [Float]
            if let data = pcm.floatChannelData {
                frames = (0..<count).map { data[0][$0 * pcm.stride] }
            } else if let data = pcm.int16ChannelData {
                frames = (0..<count).map { Float(data[0][$0 * pcm.stride]) / 32768 }
            } else {
                sink.finish(throwing: PiperSpeechError.invalidAudio)
                return
            }
            sink.yield(PiperPCM(samples: frames, sampleRate: Int(pcm.format.sampleRate)))
        }
        var samples = [Float]()
        var rate = 0
        for try await chunk in buffers {
            guard rate == 0 || rate == chunk.sampleRate else { throw PiperSpeechError.invalidAudio }
            rate = chunk.sampleRate
            samples += chunk.samples
        }
        try Task.checkCancellation()
        return try await resample(PiperPCM(samples: samples, sampleRate: rate))
    }

    // All bundled models output 22.05 kHz mono. Convert off the main actor.
    private static func resample(_ pcm: PiperPCM) async throws -> PiperPCM {
        try pcm.validate()
        guard pcm.sampleRate != 22050 else { return pcm }
        let ratio = Double(pcm.sampleRate) / 22050
        let samples = (0..<Int(Double(pcm.samples.count) / ratio)).map { index -> Float in
            let position = Double(index) * ratio
            let i = Int(position)
            let next = min(i + 1, pcm.samples.count - 1)
            return pcm.samples[i] + (pcm.samples[next] - pcm.samples[i]) * Float(position - Double(i))
        }
        return PiperPCM(samples: samples, sampleRate: 22050)
    }
}

/// Keep only one voice model resident across listening sessions.
actor LocalPiperSynthesizer: PiperSynthesizing {
    private let directory: URL
    private var engine: SherpaOnnxOfflineTtsWrapper?
    private var loadedVoice: String?
    private var frontend: PiperEnglishFrontend?
    init(directory: URL) { self.directory = directory }

    func generate(text: String, voice: String) throws -> PiperPCM {
        try Task.checkCancellation()
        guard PiperVoiceCatalog.contains(voice) else { throw PiperSpeechError.unavailable }
        if frontend == nil { frontend = try PiperEnglishFrontend(directory: directory) }
        guard let frontend else { throw PiperSpeechError.unavailable }
        let phones = try frontend.pronounce(text).phones
        if voice != loadedVoice { engine = nil; loadedVoice = nil }
        if engine == nil {
            let resource = String(voice.dropFirst("piper.".count))
            // All three pinned model configs have the same verified phoneme map.
            let paths = [resource + ".onnx", "tokens.txt"]
            guard paths.allSatisfy({ FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path) }) else {
                throw PiperSpeechError.unavailable
            }
            let vits = sherpaOnnxOfflineTtsVitsModelConfig(model: directory.appendingPathComponent(paths[0]).path,
                tokens: directory.appendingPathComponent(paths[1]).path)
            let model = sherpaOnnxOfflineTtsModelConfig(vits: vits, numThreads: 2, debug: 0, provider: "cpu")
            var config = sherpaOnnxOfflineTtsConfig(model: model, maxNumSentences: 1)
            let candidate = SherpaOnnxOfflineTtsWrapper(config: &config)
            guard candidate.tts != nil, candidate.sampleRate > 0 else { throw PiperSpeechError.unavailable }
            engine = candidate; loadedVoice = voice
        }
        guard let engine else { throw PiperSpeechError.unavailable }
        try Task.checkCancellation()
        // Bound inference even for long, unpunctuated sentences. No text is passed
        // to Sherpa's lexicon fallback; only validated Unicode phoneme codepoints.
        var samples: [Float] = []
        for chunk in Self.chunks(phones) {
            try Task.checkCancellation()
            let config = SherpaOnnxGenerationConfigSwift(phonemeCodepoints: [chunk])
            let audio = engine.generateWithConfig(text: "", config: config, callback: nil, arg: nil)
            try Task.checkCancellation()
            guard audio.sampleRate == engine.sampleRate else { throw PiperSpeechError.invalidAudio }
            let pcm = PiperPCM(samples: audio.samples, sampleRate: Int(audio.sampleRate))
            try pcm.validate()
            samples.append(contentsOf: pcm.samples)
        }
        return PiperPCM(samples: samples, sampleRate: Int(engine.sampleRate))
    }

    static func chunks(_ phones: String) -> [[Int32]] {
        var result = [[Int32]](), chunk = [Int32]()
        for word in phones.split(separator: " ") {
            if !chunk.isEmpty, chunk.count + word.unicodeScalars.count >= 240 {
                result.append(chunk)
                chunk = []
            }
            if !chunk.isEmpty { chunk.append(32) }
            for scalar in word.unicodeScalars {
                if chunk.count == 240 { result.append(chunk); chunk = [] }
                chunk.append(Int32(scalar.value))
            }
        }
        if !chunk.isEmpty { result.append(chunk) }
        return result
    }
}
