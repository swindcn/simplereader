import AVFoundation
import Foundation
@preconcurrency import ReadiumShared

struct SpeechUtterance: Equatable {
    let text: String
    let locator: Locator
}

enum SpeechFailureNotice: CaseIterable {
    case playback
    case piperUnavailable

    func message(language: EffectiveAppLanguage) -> String {
        switch self {
        case .playback:
            language == .chinese
                ? "无法播放当前句，请更换声音后重试。"
                : "This sentence could not be played. Select another voice and try again."
        case .piperUnavailable:
            language == .chinese
                ? "Piper 无法完整朗读当前内容。已停止，请选择系统声音继续。"
                : "Piper cannot read this content completely. Playback stopped. Select a system voice to continue."
        }
    }

    static func localized(_ message: String, language: EffectiveAppLanguage) -> String {
        allCases.first { $0.message(language: .chinese) == message }?.message(language: language) ?? message
    }
}

enum SpeechPlaybackState: Equatable {
    case loading
    case playing(SpeechUtterance)
    case paused(SpeechUtterance)
    case stopped
    case failed(String)

    var utterance: SpeechUtterance? {
        switch self {
        case let .playing(utterance), let .paused(utterance): utterance
        case .loading, .stopped, .failed: nil
        }
    }

    var isPlaying: Bool {
        if case .playing = self { return true }
        return false
    }

    var isPlaybackRequested: Bool {
        if case .loading = self { return true }
        return isPlaying
    }
}

struct SpeechVoice: Equatable, Identifiable {
    enum Gender: Equatable {
        case female
        case male
        case unspecified
    }

    enum Quality: Int, Equatable {
        case lower
        case low
        case medium
        case high
        case higher
    }

    let identifier: String
    let name: String
    let language: String
    let gender: Gender
    let quality: Quality?

    var id: String { identifier }

    var genderLabel: String {
        switch gender {
        case .female: "女声"
        case .male: "男声"
        case .unspecified: "未指定"
        }
    }

    var displayName: String { "\(name)，\(genderLabel)" }
}

enum VoiceSelectionCatalog {
    static let systemNames = ["Moira", "Samantha", "Tessa", "Daniel", "Fred", "Rishi"]

    static func systemVoices(_ voices: [SpeechVoice]) -> [SpeechVoice] {
        systemNames.compactMap { name in
            let matches = voices.filter { voice in
                guard !voice.identifier.hasPrefix("lucidread.kokoro.") else { return false }
                let base = voice.name.components(separatedBy: "(")[0].trimmingCharacters(in: .whitespaces)
                return base.caseInsensitiveCompare(name) == .orderedSame
                    || voice.identifier.lowercased().split(separator: ".").contains(Substring(name.lowercased()))
            }
            guard let voice = matches.sorted(by: {
                if $0.quality != $1.quality { return ($0.quality?.rawValue ?? -1) > ($1.quality?.rawValue ?? -1) }
                return $0.identifier < $1.identifier
            }).first else { return nil }
            return SpeechVoice(identifier: voice.identifier, name: name, language: voice.language,
                gender: voice.gender, quality: voice.quality)
        }
    }
}

@MainActor
protocol SpeechService: AnyObject {
    var state: SpeechPlaybackState { get }
    var onStateChange: ((SpeechPlaybackState) -> Void)? { get set }
    var voices: [SpeechVoice] { get }
    var rate: Double { get set }
    var selectedVoiceIdentifier: String? { get set }
    var activeVoiceIdentifier: String? { get }
    func refreshVoices() -> [SpeechVoice]

    func start(from locator: Locator?)
    func pause()
    func resume()
    func stop()
    func previous()
    func next()
}

extension SpeechService {
    var activeVoiceIdentifier: String? { selectedVoiceIdentifier }
    func refreshVoices() -> [SpeechVoice] { voices }
}

@MainActor
protocol AudioSessionActivating: AnyObject {
    func prepareForBackgroundSpeech() throws
    func activate() async throws
}

@MainActor
final class SystemAudioSessionActivator: AudioSessionActivating {
    static let spokenPlaybackOptions: AVAudioSession.CategoryOptions = []

    func prepareForBackgroundSpeech() throws {
        try AVAudioSession.sharedInstance().setCategory(
            .playback,
            mode: .spokenAudio,
            options: Self.spokenPlaybackOptions
        )
    }

    func activate() async throws {
        try AVAudioSession.sharedInstance().setActive(true)
    }
}
