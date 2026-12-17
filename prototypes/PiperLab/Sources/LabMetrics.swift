import Foundation
import NaturalLanguage

enum LabVoice: String, CaseIterable, Identifiable, Sendable {
    case kristin = "en_US-kristin-medium"
    case john = "en_US-john-medium"
    case ljspeech = "en_US-ljspeech-high"
    var id: String { rawValue }
    var name: String {
        switch self {
        case .kristin: return "Kristin · Female"
        case .john: return "John · Male"
        case .ljspeech: return "LJSpeech · Female"
        }
    }
    var tokensResource: String { self == .kristin ? "tokens" : rawValue + "-tokens" }
}

struct PlaybackLedger {
    private(set) var scheduled: Int64 = 0
    private(set) var completed: Int64 = 0
    private var silenceOffset: Int64 = 0

    func consumed(playerFrame: Int64?) -> Int64 {
        max(completed, min(scheduled, max(0, (playerFrame ?? completed + silenceOffset) - silenceOffset)))
    }

    mutating func enqueue(frames: Int64, playerFrame: Int64?, started: Bool) -> Bool {
        let drained = started && scheduled > 0 && consumed(playerFrame: playerFrame) >= scheduled
        // The node clock can advance through silence after starvation. Exclude that
        // silence from the source-audio budget for subsequently scheduled buffers.
        if drained, let playerFrame { silenceOffset = max(silenceOffset, playerFrame - scheduled) }
        scheduled += frames
        return drained
    }

    mutating func complete(through endpoint: Int64) { completed = max(completed, min(scheduled, endpoint)) }
}

struct ChunkMeasurement: Codable, Sendable {
    let index: Int
    let characters: Int
    let synthesisSeconds: Double
    let audioSeconds: Double
    let playbackRate: Double
    let sampleCount: Int
    let queuePlayableSeconds: Double
    let observedFootprintMB: Double
    var chapterIndex: Int? = nil
    var sentenceIndex: Int? = nil
    var rtf: Double { synthesisSeconds / audioSeconds }
}

struct LabPosition: Equatable, Sendable {
    let chapter: Int
    let sentence: Int
}

struct LabChapter: Identifiable {
    let id: Int
    let title: String
    let sentences: [String]
}

struct LabReadingEntry {
    let position: LabPosition
    let text: String
}

enum LabNavigation {
    static func nextSentence(after position: LabPosition, chapters: [LabChapter]) -> LabPosition? {
        guard chapters.indices.contains(position.chapter) else { return nil }
        if position.sentence + 1 < chapters[position.chapter].sentences.count {
            return .init(chapter: position.chapter, sentence: position.sentence + 1)
        }
        guard position.chapter + 1 < chapters.count else { return nil }
        return .init(chapter: position.chapter + 1, sentence: 0)
    }

    static func entries(from position: LabPosition, chapters: [LabChapter]) -> [LabReadingEntry] {
        guard chapters.indices.contains(position.chapter), chapters[position.chapter].sentences.indices.contains(position.sentence) else { return [] }
        return chapters.indices.filter { $0 >= position.chapter }.flatMap { chapter in
            chapters[chapter].sentences.indices.filter { chapter != position.chapter || $0 >= position.sentence }.map {
                LabReadingEntry(position: .init(chapter: chapter, sentence: $0), text: chapters[chapter].sentences[$0])
            }
        }
    }
}

enum LabMetrics {
    static func percentile(_ values: [Double], _ fraction: Double) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let index = max(0, min(sorted.count - 1, Int(ceil(fraction * Double(sorted.count))) - 1))
        return sorted[index]
    }

    static func playableSeconds(scheduled: Int64, consumed: Int64, sampleRate: Double, rate: Double) -> Double {
        guard sampleRate > 0, rate > 0 else { return 0 }
        return Double(max(0, scheduled - consumed)) / sampleRate / rate
    }
}

enum LabCorpus: String, CaseIterable, Identifiable {
    case long = "Long Reading · 2000 Words"
    case quality = "Quality"
    case short = "Short Sentences"
    case mixed = "Mixed Length"
    var id: String { rawValue }
    var playsOnce: Bool { self == .quality || self == .long }
    var chapters: [LabChapter] {
        self == .long ? Self.longChapters : [.init(id: 0, title: rawValue, sentences: sentences)]
    }
    private static let longChapters: [LabChapter] = {
        let paragraphs = LabCorpus.long.text.components(separatedBy: "\n\n").filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard paragraphs.count == 21 else { return [] }
        let titles = ["Arrival", "The House", "The Notebook", "The Waiting Room", "A Decision", "Open Doors", "The Rain", "A Light", "Coming Back", "The Journey"]
        return (0..<10).map { chapter in
            let body = Array(paragraphs[(1 + chapter * 2)...(2 + chapter * 2)])
            let content = (chapter == 0 ? [paragraphs[0]] : []) + body
            return LabChapter(id: chapter, title: "Chapter \(chapter + 1) · \(titles[chapter])", sentences: content.flatMap(Self.tokenize))
        }
    }()
    private static func tokenize(_ paragraph: String) -> [String] {
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = paragraph
        tokenizer.setLanguage(.english)
        return tokenizer.tokens(for: paragraph.startIndex..<paragraph.endIndex).map {
            String(paragraph[$0]).trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { !$0.isEmpty }
    }
    var text: String {
        guard self == .long else { return sentences.joined(separator: " ") }
        guard let url = Bundle.main.url(forResource: "long-reading", withExtension: "txt") else { return "" }
        return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }
    var sentences: [String] {
        switch self {
        case .long:
            return Self.longChapters.flatMap(\.sentences)
        case .quality:
            return [
                "The morning light fell softly across the empty room. Outside, the town was beginning to wake.",
                "Are you quite sure? she asked. He looked at the letter, hesitated, and then nodded.",
                "At half past seven, Doctor Smith paid twelve dollars for three tickets to New York.",
                "It was not the answer he expected; nevertheless, he decided to continue his journey."
            ]
        case .short:
            return ["Wait.", "Come in.", "Not yet.", "Why not?", "I know.", "She smiled.", "He stopped.", "Go on.", "Really?", "Of course.", "The door opened.", "Nobody moved.", "Listen.", "All right.", "We are here.", "Thank you."]
        case .mixed:
            return ["Stop.", "The train had already left when we reached the station, so we sat beside the window and watched the rain.", "What now?", "A young woman in a blue coat walked slowly across the platform, carrying a letter that nobody had yet opened.", "We waited.", "For the first time that evening, he understood why his friend had refused to answer the question."]
        }
    }
}

struct LabReport: Codable {
    var schemaVersion = 2
    var runID = UUID()
    var date = Date()
    var voice = "Piper en_US-kristin-medium"
    var engine = "sherpa-onnx 2.0.4 / ORT 1.28.2 / CPU / 2 threads / lexicon"
    var modelSHA256 = ""
    var hardware = ""
    var os = ""
    var simulator = false
    var corpus = ""
    var plannedChunks = 0
    var inputWords = 0
    var startingChapter = 0
    var startingSentence = 0
    var navigationAction = "start"
    var mode = ""
    var playbackRate = 1.0
    var rateMethod = "Synthesis at 1x; AVAudioUnitTimePitch playback rate"
    var startupBufferPlayableSeconds = 3.0
    var bufferLimitPlayableSeconds = 12.0
    var engineLoadSeconds = 0.0
    var startToPlayerPlaySeconds: Double?
    var schedulingUnderruns = 0
    var thermalStart = ""
    var thermalEnd = ""
    var lowPowerMode = false
    var status = "running"
    var measurements: [ChunkMeasurement] = []
    var p50RTF: Double? { LabMetrics.percentile(measurements.map(\.rtf), 0.5) }
    var p95RTF: Double? { LabMetrics.percentile(measurements.map(\.rtf), 0.95) }
    var totalRTF: Double? {
        let audio = measurements.reduce(0) { $0 + $1.audioSeconds }
        return audio > 0 ? measurements.reduce(0) { $0 + $1.synthesisSeconds } / audio : nil
    }
}
