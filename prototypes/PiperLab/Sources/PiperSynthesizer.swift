import Foundation
import SherpaOnnx
import AVFoundation

struct SynthesizedChunk: Sendable {
    let samples: [Float]
    let sampleRate: Int
    let elapsed: Double
    let loadSeconds: Double
    let previewURL: URL?
}

actor PiperSynthesizer {
    private var engine: SherpaOnnxOfflineTtsWrapper?
    private var loadedVoice: LabVoice?

    func reset() { engine = nil; loadedVoice = nil }

    func generate(_ text: String, voice: LabVoice = .kristin, previewURL: URL?) throws -> SynthesizedChunk {
        try Task.checkCancellation()
        if loadedVoice != voice { reset() }
        var loadSeconds = 0.0
        if engine == nil {
            let start = ProcessInfo.processInfo.systemUptime
            guard let directory = Bundle.main.resourceURL?.appendingPathComponent("Voice"),
                  FileManager.default.fileExists(atPath: directory.appendingPathComponent(voice.rawValue + ".onnx").path) else {
                throw LabError.message("Voice resources are missing. Run setup.sh first.")
            }
            let vits = sherpaOnnxOfflineTtsVitsModelConfig(
                model: directory.appendingPathComponent(voice.rawValue + ".onnx").path,
                lexicon: directory.appendingPathComponent("lexicon-en-us.txt").path,
                tokens: directory.appendingPathComponent(voice.tokensResource + ".txt").path)
            let model = sherpaOnnxOfflineTtsModelConfig(vits: vits, numThreads: 2, debug: 0, provider: "cpu")
            var configuration = sherpaOnnxOfflineTtsConfig(model: model, maxNumSentences: 1)
            let candidate = SherpaOnnxOfflineTtsWrapper(config: &configuration)
            guard candidate.tts != nil, candidate.sampleRate > 0 else {
                throw LabError.message("Piper engine initialization failed.")
            }
            engine = candidate
            loadedVoice = voice
            loadSeconds = ProcessInfo.processInfo.systemUptime - start
        }
        guard let engine else { throw LabError.message("Engine unavailable.") }
        try Task.checkCancellation()
        let start = ProcessInfo.processInfo.systemUptime
        let audio = engine.generate(text: text, sid: 0, speed: 1)
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        let samples = audio.samples
        guard audio.sampleRate > 0, !samples.isEmpty, samples.allSatisfy(\.isFinite), samples.contains(where: { abs($0) > 0.0001 }) else {
            throw LabError.message("Piper returned empty or invalid audio. No sentence was skipped.")
        }
        if let previewURL, audio.save(filename: previewURL.path) != 1 {
            throw LabError.message("Could not save preview WAV.")
        }
        return SynthesizedChunk(samples: samples, sampleRate: Int(audio.sampleRate), elapsed: elapsed,
                                loadSeconds: loadSeconds, previewURL: previewURL)
    }
}

enum LabError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let value) = self { return value }; return nil }
}
