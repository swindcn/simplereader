import XCTest
@testable import PiperLab

@MainActor
final class LabPlaybackTests: XCTestCase {
    func testRapidChapterAndSentenceSeeksDiscardOldBuffersAndResults() async throws {
        let model = LabController()
        model.corpus = .long
        model.rate = 2
        model.start()
        try await waitUntil { model.report.measurements.count >= 3 && model.report.startToPlayerPlaySeconds != nil }
        let audible = model.position
        XCTAssertGreaterThan(model.report.measurements.last?.sentenceIndex ?? 0, audible.sentence)
        let next = try XCTUnwrap(LabNavigation.nextSentence(after: audible, chapters: model.chapters))
        model.nextSentence()
        XCTAssertEqual(model.report.startingChapter, next.chapter)
        XCTAssertEqual(model.report.startingSentence, next.sentence)
        XCTAssertEqual(model.report.navigationAction, "next-sentence")

        model.selectChapter(4)
        model.nextChapter()
        model.previousChapter()
        XCTAssertEqual(model.position, .init(chapter: 4, sentence: 0))
        XCTAssertEqual(model.report.startingChapter, 4)
        XCTAssertEqual(model.report.startingSentence, 0)
        try await waitUntil { !model.report.measurements.isEmpty }
        XCTAssertEqual(model.report.measurements.first?.chapterIndex, 4)
        XCTAssertEqual(model.report.measurements.first?.sentenceIndex, 0)
        XCTAssertTrue(model.report.measurements.allSatisfy { ($0.chapterIndex ?? -1) >= 4 })
        model.stop()
        let stoppedPosition = model.position
        let stoppedCount = model.report.measurements.count
        try await Task.sleep(nanoseconds: 1_000_000_000)
        XCTAssertEqual(model.position, stoppedPosition)
        XCTAssertEqual(model.report.measurements.count, stoppedCount)
        XCTAssertNil(model.error)
    }

    func testChapterBoundariesDisableNavigationWithoutStartingPlayback() {
        let model = LabController()
        XCTAssertFalse(model.canPreviousChapter)
        model.selectChapter(9)
        XCTAssertFalse(model.running)
        XCTAssertFalse(model.canNextChapter)
        XCTAssertTrue(model.canPreviousChapter)
        model.nextChapter()
        XCTAssertEqual(model.position.chapter, 9)
        model.selectChapter(0)
        XCTAssertFalse(model.canPreviousChapter)
        XCTAssertEqual(model.position.sentence, 0)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(20)
        while !condition(), Date() < deadline { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertTrue(condition(), "Playback condition timed out")
    }

    func testShortSentenceQueueCompletesAtTwoTimesPlayback() async throws {
        let model = LabController()
        model.rate = 2
        model.corpus = .short
        model.start(maximumChunks: 8)
        let deadline = Date().addingTimeInterval(90)
        while model.running && Date() < deadline {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        if model.running { model.stop(); XCTFail("Playback did not drain") }
        XCTAssertNil(model.error)
        XCTAssertEqual(model.report.status, "completed")
        XCTAssertEqual(model.report.measurements.count, 8)
        XCTAssertEqual(model.report.playbackRate, 2)
        XCTAssertNotNil(model.report.startToPlayerPlaySeconds)
        XCTAssertFalse(model.exportURLs.isEmpty)
    }

    func testImmediateStopDiscardsLateSynthesis() async throws {
        let model = LabController()
        model.start(maximumChunks: 12)
        model.stop()
        try await Task.sleep(nanoseconds: 1_000_000_000)
        XCTAssertFalse(model.running)
        XCTAssertEqual(model.report.status, "stopped")
        XCTAssertEqual(model.status, "Stopped")
        XCTAssertEqual(model.report.measurements.count, 0)
    }
}
