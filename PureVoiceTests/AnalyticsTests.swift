import XCTest
@testable import PureVoice

final class AnalyticsTests: XCTestCase {
    func testClientInitializationDoesNotTouchQueueFilesOnCallingThread() throws {
        let directory = temporaryDirectory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("events-v1.json")
        try Data("old-queue".utf8).write(to: file)
        let client = AnalyticsClient(directory: directory, identityStore: CountingAnalyticsIdentity())
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        withExtendedLifetime(client) {}
    }

    func testNoIdentityOrEventsBeforeConsent() async throws {
        let identity = CountingAnalyticsIdentity()
        let client = AnalyticsClient(directory: temporaryDirectory(), identityStore: identity)
        await client.record(.appOpen, at: Date())
        let events = await client.pendingEvents()
        XCTAssertTrue(events.isEmpty)
        XCTAssertEqual(identity.calls, 0)
    }

    func testConsentPersistsEventsAndRevokeClearsThem() async throws {
        let directory = temporaryDirectory()
        let identity = CountingAnalyticsIdentity()
        let client = AnalyticsClient(directory: directory, identityStore: identity)
        await client.setEnabled(true)
        await client.record(.appOpen, at: Date())
        let original = await client.pendingEvents()
        XCTAssertEqual(original.count, 1)
        let restored = AnalyticsClient(directory: directory, identityStore: identity, enabled: true)
        let restoredEvents = await restored.pendingEvents()
        XCTAssertEqual(restoredEvents.map(\.id), original.map(\.id))
        await client.setEnabled(false)
        await client.record(.appOpen, at: Date())
        let remaining = await client.pendingEvents()
        XCTAssertTrue(remaining.isEmpty)
    }

    func testQueueRetainsOnlyNewestEventsWithinCountLimit() async throws {
        let client = AnalyticsClient(directory: temporaryDirectory(), identityStore: CountingAnalyticsIdentity(), maximumCount: 2)
        await client.setEnabled(true)
        for _ in 0..<3 { await client.record(.appOpen, at: Date()) }
        let events = await client.pendingEvents()
        XCTAssertEqual(events.count, 2)
        XCTAssertEqual(Set(events.map(\.id)).count, 2)
    }

    func testTimelineDoesNotCountPausedOrBackgroundReading() {
        var timeline = AnalyticsTimeline()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        _ = timeline.update(.init(foreground: true, screen: .reader, playing: false, readingMode: .verticalScroll), at: start, uptime: 0)
        let reading = timeline.update(.init(foreground: false, screen: .reader, playing: true, readingMode: .verticalScroll), at: start.addingTimeInterval(10), uptime: 10)
        XCTAssertEqual(reading.filter { $0.payload.name == .readingDuration }.map(\.seconds), [10])
        let background = timeline.checkpoint(at: start.addingTimeInterval(30), uptime: 30)
        XCTAssertFalse(background.contains { $0.payload.name == .readingDuration })
        XCTAssertEqual(background.filter { $0.payload.name == .listeningDuration }.map(\.seconds), [20])
    }

    func testTimelineSplitsDurationAtShanghaiMidnight() {
        var timeline = AnalyticsTimeline()
        let formatter = ISO8601DateFormatter()
        let start = formatter.date(from: "2026-11-25T15:59:50Z")!
        _ = timeline.update(.init(foreground: true, screen: .library), at: start, uptime: 0)
        let segments = timeline.checkpoint(at: start.addingTimeInterval(20), uptime: 20)
            .filter { $0.payload.name == .foregroundDuration }
        XCTAssertEqual(segments.map(\.seconds), [10, 10])
        XCTAssertEqual(segments.map(\.at), [start, start.addingTimeInterval(10)])
    }

    func testSameScreenDoesNotGenerateAnotherView() {
        var timeline = AnalyticsTimeline()
        let context = AnalyticsContext(foreground: true, screen: .library)
        _ = timeline.update(context, at: Date(), uptime: 0)
        let events = timeline.update(context, at: Date(), uptime: 1)
        XCTAssertFalse(events.contains { $0.payload.name == .screenView || $0.payload.name == .appOpen })
    }

    func testMonotonicClockPreventsWallClockJumpFromInflatingDuration() {
        var timeline = AnalyticsTimeline()
        let start = Date()
        _ = timeline.update(.init(foreground: true, screen: .library), at: start, uptime: 100)
        let events = timeline.checkpoint(at: start.addingTimeInterval(86_400), uptime: 110)
        XCTAssertEqual(events.filter { $0.payload.name == .foregroundDuration }.reduce(0) { $0 + $1.seconds }, 10)
    }

    func testExpiredEventsAreNotRetained() async {
        let client = AnalyticsClient(directory: temporaryDirectory(), identityStore: CountingAnalyticsIdentity())
        await client.setEnabled(true)
        await client.record(.appOpen, at: Date().addingTimeInterval(-8 * 86_400))
        let events = await client.pendingEvents()
        XCTAssertTrue(events.isEmpty)
    }

    func testUploadAcknowledgementsRemoveOnlyTerminalEvents() async {
        let transport = RecordingAnalyticsTransport()
        let client = AnalyticsClient(directory: temporaryDirectory(), identityStore: CountingAnalyticsIdentity(), transport: transport)
        await client.setEnabled(true)
        await client.record(.appOpen, at: Date())
        await client.record(.screenView(.library), at: Date())
        let before = await client.pendingEvents()
        await transport.setReceipts([.init(id: before[0].id, status: .accepted), .init(id: before[1].id, status: .retry)])
        await client.flush()
        let after = await client.pendingEvents()
        XCTAssertEqual(after.map(\.id), [before[1].id])
        await client.flush()
        let count = await transport.calls
        XCTAssertEqual(count, 1, "Retry backoff must prevent immediate repeat requests")
    }

    func testByteLimitIsEnforced() async throws {
        let client = AnalyticsClient(directory: temporaryDirectory(), identityStore: CountingAnalyticsIdentity(), maximumBytes: 1_024)
        await client.setEnabled(true)
        for _ in 0..<20 { await client.record(.appOpen, at: Date()) }
        let events = await client.pendingEvents()
        XCTAssertLessThan(events.count, 20)
        XCTAssertLessThanOrEqual(try JSONEncoder().encode(events).count, 1_024)
    }

    func testStaleEpochCannotRecordAfterConsentChanges() async {
        let client = AnalyticsClient(directory: temporaryDirectory(), identityStore: CountingAnalyticsIdentity())
        let old = UUID()
        await client.setEnabled(true, epoch: old)
        await client.setEnabled(false, epoch: UUID())
        await client.setEnabled(true, epoch: UUID())
        await client.record(.appOpen, at: Date(), epoch: old)
        let events = await client.pendingEvents()
        XCTAssertTrue(events.isEmpty)
    }

    func testWithdrawalIgnoresLateUploadCompletion() async {
        let transport = SuspendedAnalyticsTransport()
        let client = AnalyticsClient(directory: temporaryDirectory(), identityStore: CountingAnalyticsIdentity(), transport: transport)
        await client.setEnabled(true)
        await client.record(.appOpen, at: Date())
        let old = await client.pendingEvents()
        let upload = Task { await client.flush() }
        await transport.waitUntilStarted()
        await client.setEnabled(false)
        await client.setEnabled(true)
        await client.record(.screenView(.settings), at: Date())
        await transport.complete([.init(id: old[0].id, status: .accepted)])
        await upload.value
        let events = await client.pendingEvents()
        XCTAssertEqual(events.map(\.payload), [.screenView(.settings)])
    }

    func testPayloadContainsNoBusinessTextFields() throws {
        let data = try JSONEncoder().encode(AnalyticsPayload.screenView(.reader))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["name", "screen"])
        XCTAssertEqual(object["screen"] as? String, "reader")
    }

    func testPrivacyManifestDeclaresUsageTimingAndDefaultsWithoutTracking() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"))
        let manifest = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: Any])
        XCTAssertEqual(manifest["NSPrivacyTracking"] as? Bool, false)
        let APIs = try XCTUnwrap(manifest["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        XCTAssertTrue(APIs.contains { $0["NSPrivacyAccessedAPIType"] as? String == "NSPrivacyAccessedAPICategorySystemBootTime" })
        XCTAssertTrue(APIs.contains { $0["NSPrivacyAccessedAPIType"] as? String == "NSPrivacyAccessedAPICategoryUserDefaults" })
    }

    @MainActor
    func testConsentChoicePersistsIndependentlyAndRejectDoesNotCreateIdentity() async throws {
        let suite = "AnalyticsConsentTests-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let identity = CountingAnalyticsIdentity()
        let client = AnalyticsClient(directory: temporaryDirectory(), identityStore: identity)
        let service = AnalyticsService(defaults: defaults, client: client)
        XCTAssertEqual(service.consent, .unknown)
        XCTAssertTrue(service.requestsConsent)
        await service.chooseConsent(.declined)
        XCTAssertEqual(service.consent, .declined)
        XCTAssertFalse(service.requestsConsent)
        XCTAssertEqual(identity.calls, 0)
        let restored = AnalyticsService(defaults: defaults, client: client)
        XCTAssertEqual(restored.consent, .declined)
        XCTAssertFalse(restored.requestsConsent)
    }

    @MainActor
    func testRevokingConsentClearsQueuedDataAndReenableRequiresExplanation() async {
        let client = AnalyticsClient(directory: temporaryDirectory(), identityStore: CountingAnalyticsIdentity())
        let service = AnalyticsService(defaults: nil, client: client)
        await service.chooseConsent(.granted)
        await service.drain()
        let before = await client.pendingEvents()
        XCTAssertFalse(before.isEmpty)
        await service.chooseConsent(.declined)
        let after = await client.pendingEvents()
        XCTAssertTrue(after.isEmpty)
        service.requestConsent()
        XCTAssertEqual(service.consent, .declined)
        XCTAssertTrue(service.requestsConsent)
    }

    @MainActor
    func testReturningUserStartsWithPersistedConsentAndNoRepeatedPrompt() async throws {
        let suite = "AnalyticsConsentTests-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(AnalyticsConsent.granted.rawValue, forKey: AnalyticsService.consentKey)
        let client = AnalyticsClient(directory: temporaryDirectory(), identityStore: CountingAnalyticsIdentity())
        let service = AnalyticsService(defaults: defaults, client: client)
        await service.start()
        await service.drain()
        XCTAssertFalse(service.requestsConsent)
        let events = await client.pendingEvents()
        XCTAssertTrue(events.contains { $0.payload.name == .appOpen })
    }

    @MainActor
    func testNestedScreensRestoreUnderlyingScreenWithoutDuplicateVisits() async {
        let client = AnalyticsClient(directory: temporaryDirectory(), identityStore: CountingAnalyticsIdentity())
        let service = AnalyticsService(defaults: nil, client: client)
        await service.chooseConsent(.granted)
        let reader = UUID()
        let listening = UUID()
        service.enterScreen(.reader, token: reader)
        service.enterScreen(.listening, token: listening)
        service.leaveScreen(token: reader)
        service.leaveScreen(token: listening)
        await service.drain()
        let events = await client.pendingEvents()
        XCTAssertEqual(events.filter { $0.payload.name == .screenView }.compactMap { $0.payload.screen },
                       [.library, .reader, .listening, .library])
    }

    @MainActor
    func testGrantWhileBackgroundedDoesNotBackfillForegroundActivity() async {
        let client = AnalyticsClient(directory: temporaryDirectory(), identityStore: CountingAnalyticsIdentity())
        let service = AnalyticsService(defaults: nil, client: client)
        service.setForeground(false)
        await service.chooseConsent(.granted)
        await service.drain()
        let events = await client.pendingEvents()
        XCTAssertTrue(events.isEmpty)
    }

    @MainActor
    func testPeriodicCheckpointDoesNotDependOnAVisibleRootViewTask() async throws {
        let client = AnalyticsClient(directory: temporaryDirectory(), identityStore: CountingAnalyticsIdentity())
        let service = AnalyticsService(defaults: nil, client: client, checkpointIntervalNanoseconds: 1_000_000)
        await service.chooseConsent(.granted)
        var recordedDuration = false
        for _ in 0..<100 {
            try await Task.sleep(nanoseconds: 10_000_000)
            let events = await client.pendingEvents()
            if events.contains(where: { $0.payload.name == .foregroundDuration }) {
                recordedDuration = true
                break
            }
        }
        await service.chooseConsent(.declined)
        XCTAssertTrue(recordedDuration)
    }

    private func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("AnalyticsTests-\(UUID())")
    }
}

private actor RecordingAnalyticsTransport: AnalyticsTransport {
    private var receipts: [AnalyticsReceipt] = []
    private(set) var calls = 0
    func setReceipts(_ value: [AnalyticsReceipt]) { receipts = value }
    func send(_ events: [AnalyticsEvent], identity: AnalyticsIdentity) async throws -> [AnalyticsReceipt] {
        calls += 1
        return receipts
    }
}

private actor SuspendedAnalyticsTransport: AnalyticsTransport {
    private var continuation: CheckedContinuation<[AnalyticsReceipt], Never>?
    private var started: CheckedContinuation<Void, Never>?
    func waitUntilStarted() async {
        if continuation != nil { return }
        await withCheckedContinuation { started = $0 }
    }
    func send(_ events: [AnalyticsEvent], identity: AnalyticsIdentity) async throws -> [AnalyticsReceipt] {
        await withCheckedContinuation {
            continuation = $0
            started?.resume()
            started = nil
        }
    }
    func complete(_ receipts: [AnalyticsReceipt]) {
        continuation?.resume(returning: receipts)
        continuation = nil
    }
}

private final class CountingAnalyticsIdentity: AnalyticsIdentityStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    private let value = AnalyticsIdentity(id: UUID(), token: String(repeating: "a", count: 64))
    var calls: Int { lock.lock(); defer { lock.unlock() }; return count }
    func identity() throws -> AnalyticsIdentity {
        lock.lock(); defer { lock.unlock() }
        count += 1
        return value
    }
}
