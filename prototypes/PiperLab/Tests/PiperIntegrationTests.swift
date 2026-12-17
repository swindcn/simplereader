import XCTest
@testable import PiperLab

final class PiperIntegrationTests: XCTestCase {
    func testFullTwoThousandWordPassageSynthesizesEverySentence() async throws {
        let sentences = LabCorpus.long.sentences
        XCTAssertFalse(sentences.isEmpty)
        let engine = PiperSynthesizer()
        var duration = 0.0
        var elapsed = 0.0
        for sentence in sentences {
            let chunk = try await engine.generate(sentence, voice: .kristin, previewURL: nil)
            duration += Double(chunk.samples.count) / Double(chunk.sampleRate)
            elapsed += chunk.elapsed
        }
        XCTAssertGreaterThan(duration, 300)
        let result = XCTAttachment(string: "Full passage: \(sentences.count) chunks; \(duration) generated seconds; \(elapsed) synthesis seconds. Environment follows XCTest destination; simulator is NOT iPhone CPU evidence.")
        result.name = "Full-Passage-Synthesis"
        result.lifetime = .keepAlways
        add(result)
    }

    func testAllThreeVoicesGenerateDistinctAudioAndSwitchBack() async throws {
        let engine = PiperSynthesizer()
        var outputs: [[Float]] = []
        for voice in LabVoice.allCases {
            let chunk = try await engine.generate("The morning light fell across the room.", voice: voice, previewURL: nil)
            XCTAssertEqual(chunk.sampleRate, 22_050)
            XCTAssertGreaterThan(chunk.samples.count, 1_000)
            XCTAssertGreaterThan(chunk.loadSeconds, 0)
            outputs.append(chunk.samples)
        }
        XCTAssertNotEqual(outputs[0], outputs[1])
        XCTAssertNotEqual(outputs[1], outputs[2])
        let restored = try await engine.generate("Welcome back.", voice: .kristin, previewURL: nil)
        XCTAssertGreaterThan(restored.loadSeconds, 0)
        let warm = try await engine.generate("One more sentence.", voice: .kristin, previewURL: nil)
        XCTAssertEqual(warm.loadSeconds, 0)
    }

    func testRealEnglishModelGeneratesShortAndLongAudio() async throws {
        let engine = PiperSynthesizer()
        for text in ["Wait.", "The morning light fell softly across the empty room."] {
            let chunk = try await engine.generate(text, previewURL: nil)
            XCTAssertEqual(chunk.sampleRate, 22_050)
            XCTAssertGreaterThan(chunk.samples.count, 1_000)
            XCTAssertGreaterThan(chunk.elapsed, 0)
        }
    }
}
