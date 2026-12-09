import ReadiumShared
import XCTest
import UIKit
import MediaPlayer
@testable import PureVoice

@MainActor
final class RemoteCommandControllerTests: XCTestCase {
    func testArtworkRequestHandlerCanRunOnMediaPlayerBackgroundQueue() async {
        let image = NowPlayingArtworkCache.placeholder(title: "Book")
        let handler = NowPlayingArtworkProvider.imageRequestHandler(for: image)
        let width = await Task.detached { handler(CGSize(width: 128, height: 128)).size.width }.value
        XCTAssertEqual(width, 512)
    }

    func testArtworkIsLoadedOnceForRepeatedProgressUpdatesAndFallsBackWithoutCover() async {
        var loads = 0
        let ready = expectation(description: "thumbnail installed")
        let decoded = NowPlayingArtworkCache.placeholder(title: "Decoded")
        let cache = NowPlayingArtworkCache { _ in loads += 1; return decoded }
        var metadata = NowPlayingMetadata(title: "Book", author: "Author", rate: 1, isPlaying: true,
                                          coverURL: URL(fileURLWithPath: "/tmp/test-cover.png"))
        cache.update(metadata) { ready.fulfill() }
        await fulfillment(of: [ready], timeout: 2)
        for percent in 0...100 {
            metadata.chapterPercent = percent
            cache.update(metadata) { XCTFail("Progress must not reload artwork") }
        }
        XCTAssertEqual(loads, 1)
        XCTAssertTrue(cache.image === decoded)
        metadata.coverURL = nil
        cache.update(metadata) {}
        XCTAssertNotNil(cache.image)
        XCTAssertEqual(cache.image?.size.width, 512)
        cache.update(nil) {}
        XCTAssertNil(cache.image)
    }

    func testLateArtworkCannotReappearAfterPlaybackStops() async {
        let started = expectation(description: "load started")
        let stale = expectation(description: "stale callback")
        stale.isInverted = true
        var continuation: CheckedContinuation<UIImage?, Never>?
        let cache = NowPlayingArtworkCache { _ in
            await withCheckedContinuation {
                continuation = $0
                started.fulfill()
            }
        }
        cache.update(.init(title: "Book", author: "Author", rate: 1, isPlaying: true,
                           coverURL: URL(fileURLWithPath: "/tmp/old-cover.png"))) { stale.fulfill() }
        await fulfillment(of: [started], timeout: 2)
        cache.update(nil) {}
        continuation?.resume(returning: NowPlayingArtworkCache.placeholder(title: "Old"))
        await fulfillment(of: [stale], timeout: 0.1)
        XCTAssertNil(cache.image)
    }

    func testArtworkThumbnailIsBoundedAndRemoteURLsAreRejected() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: url) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let source = UIGraphicsImageRenderer(size: CGSize(width: 2048, height: 1024), format: format).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 2048, height: 1024))
        }
        try XCTUnwrap(source.pngData()).write(to: url)
        let thumbnail = await NowPlayingArtworkCache.thumbnail(at: url)
        let image = try XCTUnwrap(thumbnail)
        XCTAssertLessThanOrEqual(max(image.size.width, image.size.height), 512)
        let remote = await NowPlayingArtworkCache.thumbnail(at: URL(string: "https://example.com/cover.png")!)
        XCTAssertNil(remote)
    }
    func testChapterProgressIsThrottledButChapterAndPauseAreImmediate() {
        let adapter = FakeRemoteCommandAdapter()
        var now: TimeInterval = 0
        let controller = RemoteCommandController(adapter: adapter, uptime: { now }) { _ in }
        func metadata(_ chapter: String, _ percent: Int, playing: Bool = true) -> NowPlayingMetadata {
            NowPlayingMetadata(title: "Book", author: "Author", rate: 1, isPlaying: playing,
                               chapterID: chapter, chapterTitle: chapter, chapterPercent: percent)
        }
        controller.update(state: .playing(.placeholder), metadata: metadata("One", 1))
        for percent in 2...50 {
            controller.update(state: .playing(.placeholder), metadata: metadata("One", percent))
        }
        XCTAssertEqual(adapter.metadataWrites, 1)
        now = 3
        controller.update(state: .playing(.placeholder), metadata: metadata("One", 50))
        XCTAssertEqual(adapter.metadataWrites, 2)
        controller.update(state: .playing(.placeholder), metadata: metadata("Two", 0))
        XCTAssertEqual(adapter.metadataWrites, 3)
        controller.update(state: .paused(.placeholder), metadata: metadata("Two", 5, playing: false))
        XCTAssertEqual(adapter.metadataWrites, 4)
        XCTAssertEqual(adapter.metadata?.chapterPercent, 5)
    }

    func testLockScreenSubtitlePrefersChapterAndDoesNotInventUnknownProgress() {
        let metadata = NowPlayingMetadata(title: "Book", author: "Author", rate: 1, isPlaying: true,
                                          chapterID: "one", chapterTitle: "Chapter One", chapterPercent: 35)
        XCTAssertEqual(metadata.lockScreenSubtitle, "Chapter One · 35%")
        XCTAssertEqual(metadata.systemFields[MPMediaItemPropertyTitle] as? String, "Book")
        XCTAssertEqual(metadata.systemFields[MPMediaItemPropertyArtist] as? String, "Chapter One · 35%")
        XCTAssertEqual(metadata.systemFields[MPMediaItemPropertyAlbumArtist] as? String, "Author")
        XCTAssertNil(metadata.systemFields[MPMediaItemPropertyPlaybackDuration])
        XCTAssertNil(metadata.systemFields[MPNowPlayingInfoPropertyElapsedPlaybackTime])
        let unknown = NowPlayingMetadata(title: "Book", author: "Author", rate: 1, isPlaying: true,
                                         chapterID: "one", chapterTitle: "Chapter One")
        XCTAssertEqual(unknown.lockScreenSubtitle, "Chapter One")
        XCTAssertEqual(NowPlayingMetadata(title: "Book", author: "Author", rate: 1,
                                         isPlaying: true).lockScreenSubtitle, "Author")
    }
    func testWordUpdatesDoNotRewriteIdenticalLockScreenState() {
        let adapter = FakeRemoteCommandAdapter()
        let controller = RemoteCommandController(adapter: adapter) { _ in }
        let metadata = NowPlayingMetadata(title: "Book", author: "Author", rate: 1, isPlaying: true)
        for _ in 0..<100 { controller.update(state: .playing(.placeholder), metadata: metadata) }
        XCTAssertEqual(adapter.commandWrites, 5)
        XCTAssertEqual(adapter.metadataWrites, 1)
        controller.update(state: .paused(.placeholder),
                          metadata: .init(title: "Book", author: "Author", rate: 1, isPlaying: false))
        XCTAssertEqual(adapter.commandWrites, 10)
        XCTAssertEqual(adapter.metadataWrites, 2)
        XCTAssertEqual(adapter.enabled[.play], true)
    }
    func testBufferingKeepsPauseAndLockScreenControlsAvailable() {
        let adapter = FakeRemoteCommandAdapter()
        let controller = RemoteCommandController(adapter: adapter) { _ in }
        let metadata = NowPlayingMetadata(title: "Book", author: "Author", rate: 1, isPlaying: true)
        controller.update(state: .loading, metadata: metadata)
        XCTAssertEqual(adapter.enabled[.pause], true)
        XCTAssertEqual(adapter.enabled[.toggle], true)
        XCTAssertEqual(adapter.enabled[.play], false)
        XCTAssertEqual(adapter.metadata, metadata)
    }
    func testMapsEveryRemoteCommandExactlyOnce() {
        let adapter = FakeRemoteCommandAdapter()
        var received: [RemoteCommand] = []
        let controller = RemoteCommandController(adapter: adapter) { received.append($0) }

        RemoteCommand.allCases.forEach { adapter.send($0) }

        XCTAssertEqual(received, RemoteCommand.allCases)
        withExtendedLifetime(controller) {}
    }

    func testStateEnablesOnlyValidCommandsAndUpdatesNowPlaying() {
        let adapter = FakeRemoteCommandAdapter()
        let controller = RemoteCommandController(adapter: adapter) { _ in }
        let metadata = NowPlayingMetadata(title: "测试书", author: "作者", rate: 1.25, isPlaying: true)

        controller.update(state: .playing(.placeholder), metadata: metadata)

        XCTAssertEqual(adapter.enabled[.play], false)
        XCTAssertEqual(adapter.enabled[.pause], true)
        XCTAssertEqual(adapter.enabled[.toggle], true)
        XCTAssertEqual(adapter.enabled[.next], true)
        XCTAssertEqual(adapter.enabled[.previous], true)
        XCTAssertEqual(adapter.metadata, metadata)

        controller.update(state: .paused(.placeholder), metadata: metadata)
        XCTAssertEqual(adapter.enabled[.play], true)
        XCTAssertEqual(adapter.enabled[.pause], false)
    }

    func testTeardownRemovesTargetsAndClearsNowPlaying() {
        let adapter = FakeRemoteCommandAdapter()
        var commandCount = 0
        let controller = RemoteCommandController(adapter: adapter) { _ in commandCount += 1 }
        controller.teardown()

        adapter.send(.play)

        XCTAssertEqual(commandCount, 0)
        XCTAssertEqual(adapter.teardownCount, 1)
        XCTAssertNil(adapter.metadata)
    }
}

@MainActor
private final class FakeRemoteCommandAdapter: RemoteCommandAdapting {
    var handler: ((RemoteCommand) -> Void)?
    var enabled: [RemoteCommand: Bool] = [:]
    var metadata: NowPlayingMetadata?
    private(set) var teardownCount = 0
    private(set) var commandWrites = 0
    private(set) var metadataWrites = 0

    func setEnabled(_ enabled: Bool, for command: RemoteCommand) {
        commandWrites += 1
        self.enabled[command] = enabled
    }

    func updateNowPlaying(_ metadata: NowPlayingMetadata?) {
        metadataWrites += 1
        self.metadata = metadata
    }

    func teardown() {
        teardownCount += 1
        handler = nil
    }

    func send(_ command: RemoteCommand) { handler?(command) }
}

private extension SpeechUtterance {
    static let placeholder = SpeechUtterance(
        text: "测试",
        locator: .init(
            href: AnyURL(string: "chapter.xhtml")!,
            mediaType: .xhtml
        )
    )
}
