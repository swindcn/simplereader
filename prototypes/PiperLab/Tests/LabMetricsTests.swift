import XCTest
@testable import PiperLab

final class LabMetricsTests: XCTestCase {
    func testTenChaptersPreserveTwoThousandWordsInOrder() {
        let chapters = LabCorpus.long.chapters
        XCTAssertEqual(chapters.count, 10)
        XCTAssertEqual(chapters.map(\.id), Array(0..<10))
        XCTAssertTrue(chapters.allSatisfy { !$0.sentences.isEmpty })
        XCTAssertEqual(chapters.flatMap(\.sentences), LabCorpus.long.sentences)
        XCTAssertEqual(chapters.flatMap(\.sentences).joined(separator: " ").split(whereSeparator: \.isWhitespace).count, 2_000)
    }

    func testNextSentenceCrossesChapterBoundaryAndStopsAtBookEnd() {
        let chapters = LabCorpus.long.chapters
        XCTAssertEqual(LabNavigation.nextSentence(after: .init(chapter: 0, sentence: 0), chapters: chapters), .init(chapter: 0, sentence: 1))
        XCTAssertEqual(LabNavigation.nextSentence(after: .init(chapter: 0, sentence: chapters[0].sentences.count - 1), chapters: chapters), .init(chapter: 1, sentence: 0))
        XCTAssertNil(LabNavigation.nextSentence(after: .init(chapter: 9, sentence: chapters[9].sentences.count - 1), chapters: chapters))
    }

    func testNavigationEntriesStartAtExactSentenceNotPreviousChapter() {
        let chapters = LabCorpus.long.chapters
        let entries = LabNavigation.entries(from: .init(chapter: 3, sentence: 2), chapters: chapters)
        XCTAssertEqual(entries.first?.position, .init(chapter: 3, sentence: 2))
        XCTAssertEqual(entries.first?.text, chapters[3].sentences[2])
        XCTAssertEqual(entries.last?.position.chapter, 9)
        XCTAssertTrue(LabNavigation.entries(from: .init(chapter: 10, sentence: 0), chapters: chapters).isEmpty)
    }

    func testStarvationDoesNotConsumeFutureAudioBudget() {
        var ledger = PlaybackLedger()
        XCTAssertFalse(ledger.enqueue(frames: 100, playerFrame: nil, started: false))
        ledger.complete(through: 100)
        XCTAssertTrue(ledger.enqueue(frames: 100, playerFrame: 200, started: true))
        XCTAssertEqual(ledger.consumed(playerFrame: 250), 150)
        XCTAssertEqual(ledger.scheduled - ledger.consumed(playerFrame: 250), 50)
    }

    func testPlaybackBudgetAtTwoTimesSpeed() {
        XCTAssertEqual(LabMetrics.playableSeconds(scheduled: 220_500, consumed: 0, sampleRate: 22_050, rate: 2), 5)
        XCTAssertEqual(LabMetrics.playableSeconds(scheduled: 100, consumed: 200, sampleRate: 22_050, rate: 2), 0)
    }
    func testPercentilesExposeSlowTail() {
        XCTAssertEqual(LabMetrics.percentile(Array(repeating: 0.1, count: 18) + [0.4, 0.8], 0.95), 0.4)
        XCTAssertNil(LabMetrics.percentile([], 0.95))
    }
    func testRTFUsesGeneratedAudioNotAcceleratedPlaybackDuration() {
        let chunk = ChunkMeasurement(index: 0, characters: 10, synthesisSeconds: 1, audioSeconds: 10,
                                     playbackRate: 2, sampleCount: 220_500, queuePlayableSeconds: 5, observedFootprintMB: 0)
        XCTAssertEqual(chunk.rtf, 0.1)
    }
    func testCorporaContainVeryShortAndLongInputs() {
        XCTAssertTrue(LabCorpus.short.sentences.allSatisfy { $0.count < 20 })
        XCTAssertTrue(LabCorpus.mixed.sentences.contains { $0.count > 100 })
    }
    func testLongReadingHasTwoThousandWordsAndPreservesSentenceContent() {
        let corpus = LabCorpus.long
        XCTAssertEqual(corpus.text.split(whereSeparator: \.isWhitespace).count, 2_000)
        XCTAssertEqual(corpus.sentences.joined(separator: " ").split(whereSeparator: \.isWhitespace).count, 2_000)
        XCTAssertGreaterThan(corpus.sentences.count, 100)
        XCTAssertTrue(corpus.playsOnce)
        XCTAssertFalse(LabCorpus.short.playsOnce)
    }

    func testReportPersistsEachMeasurementForIndependentAnalysis() throws {
        var report = LabReport()
        report.measurements = [.init(index: 0, characters: 3, synthesisSeconds: 0.2, audioSeconds: 1,
                                     playbackRate: 2, sampleCount: 100, queuePlayableSeconds: 0, observedFootprintMB: 1)]
        let decoded = try JSONDecoder().decode(LabReport.self, from: JSONEncoder().encode(report))
        XCTAssertEqual(decoded.totalRTF, 0.2)
        XCTAssertEqual(decoded.p95RTF, 0.2)
    }
}
