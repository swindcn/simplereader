import XCTest
@testable import PureVoice

final class AnalyticsTests: XCTestCase {
    @MainActor
    func testProductionConsentDoesNotInheritTestPermission() throws {
        let suite = "ProductionConsentTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(AnalyticsConsent.granted.rawValue, forKey: AnalyticsService.consentKey)
        let client = AnalyticsClient(directory: FileManager.default.temporaryDirectory.appendingPathComponent(suite),
                                     identityStore: KeychainAnalyticsIdentityStore())
        let key = AnalyticsService.consentStorageKey(for: .production)
        let service = AnalyticsService(defaults: defaults, client: client, consentStorageKey: key)
        XCTAssertEqual(service.consent, .unknown)
        XCTAssertTrue(service.requestsConsent)
        XCTAssertNotEqual(key, AnalyticsService.consentStorageKey(for: .test))
    }
    func testServiceEnvironmentDefaultsToTestAndKeepsEndpointsTogether() {
        XCTAssertEqual(AppServiceEnvironment.resolve(nil), .test)
        XCTAssertEqual(AppServiceEnvironment.resolve("Release"), .test)
        XCTAssertEqual(AppServiceEnvironment.resolve("test"), .test)
        XCTAssertEqual(AppServiceEnvironment.resolve("production"), .production)
        for environment in [AppServiceEnvironment.test, .production] {
            let host = "\(environment.projectRef).supabase.co"
            XCTAssertEqual(environment.transferURL.host, host)
            XCTAssertEqual(environment.analyticsURL.host, host)
        }
        XCTAssertNotEqual(AppServiceEnvironment.test.transferKeychainService, AppServiceEnvironment.production.transferKeychainService)
        XCTAssertNotEqual(AppServiceEnvironment.test.analyticsKeychainService, AppServiceEnvironment.production.analyticsKeychainService)
        XCTAssertEqual(AppServiceEnvironment.test.transferPageURL.absoluteString, "https://www.wildgrassx.com/transfer-test")
    }
    func testWelcomeConsentCopyKeepsShortActionsAndExplainsOptionalStatistics() {
        let chinese = AnalyticsCopy(chinese: true)
        XCTAssertEqual(chinese.welcomeTitle, "欢迎使用简声")
        XCTAssertEqual(chinese.agree, "同意并继续")
        XCTAssertEqual(chinese.decline, "暂不允许")
        XCTAssertTrue(chinese.consentSummary.contains("使用情况统计"))
        XCTAssertTrue(chinese.consentSummary.contains("独立随机标识关联"))
        XCTAssertTrue(chinese.choiceNote.contains("不会影响阅读"))
        let english = AnalyticsCopy(chinese: false)
        XCTAssertEqual(english.welcomeTitle, "Welcome to LucidRead")
        XCTAssertEqual(english.agree, "Allow & Continue")
        XCTAssertEqual(english.decline, "Not Now")
        XCTAssertTrue(english.consentSummary.contains("allowing usage statistics"))
        XCTAssertTrue(english.consentSummary.contains("linked using a separate random identifier"))
        XCTAssertTrue(english.choiceNote.contains("does not affect"))
    }
    func testVoiceBufferingPausesDurationWithoutCountingAnotherPlaybackStart() {
        var timeline = AnalyticsTimeline()
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        _ = timeline.update(.init(foreground: true, screen: .listening, playing: false, voiceID: .afBella, buffering: true), at: date, uptime: 0)
        let first = timeline.update(.init(foreground: true, screen: .listening, playing: true, voiceID: .afBella), at: date.addingTimeInterval(2), uptime: 2)
        XCTAssertEqual(first.filter { $0.payload.name == .voicePlaybackStarted }.count, 1)
        _ = timeline.update(.init(foreground: true, screen: .listening, playing: false, voiceID: .afBella, buffering: true), at: date.addingTimeInterval(5), uptime: 5)
        let resumed = timeline.update(.init(foreground: true, screen: .listening, playing: true, voiceID: .afBella), at: date.addingTimeInterval(8), uptime: 8)
        XCTAssertFalse(resumed.contains { $0.payload.name == .voicePlaybackStarted || $0.payload.name == .voiceUsageDuration })
        let playing = timeline.checkpoint(at: date.addingTimeInterval(10), uptime: 10)
        XCTAssertEqual(playing.filter { $0.payload.name == .voiceUsageDuration }.map(\.seconds), [2])
    }
    func testVoicePayloadsSerializeOnlyCatalogAndWhitelistedFields() throws {
        let operation = UUID()
        let cases: [(AnalyticsPayload, Set<String>)] = [
            (.voiceSelected(.system), ["name", "voice_id"]),
            (.voicePreviewResult(.afBella, result: .success), ["name", "voice_id", "result"]),
            (.voicePreviewResult(.afNicole, result: .failure, error: .synthesis), ["name", "voice_id", "result", "error_code"]),
            (.voiceDownloadStarted(.bmLewis, operationID: operation), ["name", "voice_id", "operation_id"]),
            (.voiceDownloadResult(.bfEmma, operationID: operation, result: .cancelled), ["name", "voice_id", "operation_id", "result"]),
            (.voiceDeleted(.amAdam), ["name", "voice_id"]),
            (.voicePlaybackStarted(.af), ["name", "voice_id"]),
            (.voiceUsage(.afSky, background: true, seconds: 12), ["name", "voice_id", "duration_seconds", "app_state"]),
            (.screenView(.voices), ["name", "screen"]),
        ]
        for (payload, keys) in cases {
            let data = try JSONEncoder().encode(payload)
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual(Set(object.keys), keys)
            XCTAssertEqual(try JSONDecoder().decode(AnalyticsPayload.self, from: data), payload)
        }
        XCTAssertEqual(Set(AnalyticsVoiceID.allCases.map(\.rawValue)), ["system", "af", "af_bella", "af_nicole", "af_sarah", "af_sky", "am_adam", "am_michael", "bf_emma", "bf_isabella", "bm_george", "bm_lewis"])
        XCTAssertThrowsError(try JSONDecoder().decode(AnalyticsVoiceID.self, from: Data("\"private system identifier\"".utf8)))
    }

    func testVoiceSwitchPartitionsListeningAndPausesDoNotCount() {
        var timeline = AnalyticsTimeline()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var context = AnalyticsContext(foreground: true, screen: .listening, playing: true, voiceID: .afBella)
        let first = timeline.update(context, at: start, uptime: 0)
        XCTAssertEqual(first.filter { $0.payload.name == .voicePlaybackStarted }.map { $0.payload.voiceID }, [.afBella])
        let unchanged = timeline.update(context, at: start.addingTimeInterval(5), uptime: 5)
        XCTAssertFalse(unchanged.contains { $0.payload.name == .voicePlaybackStarted })
        context.voiceID = .bmLewis
        let switched = timeline.update(context, at: start.addingTimeInterval(10), uptime: 10)
        XCTAssertEqual(switched.filter { $0.payload.name == .voiceUsageDuration }.map { $0.payload.voiceID }, [.afBella])
        XCTAssertEqual(switched.filter { $0.payload.name == .voicePlaybackStarted }.map { $0.payload.voiceID }, [.bmLewis])
        context.playing = false
        let paused = timeline.update(context, at: start.addingTimeInterval(20), uptime: 20)
        XCTAssertEqual(paused.filter { $0.payload.name == .voiceUsageDuration }.map(\.seconds), [10])
        XCTAssertEqual(paused.filter { $0.payload.name == .voiceUsageDuration }.map { $0.payload.voiceID }, [.bmLewis])
        let silence = timeline.checkpoint(at: start.addingTimeInterval(40), uptime: 40)
        XCTAssertFalse(silence.contains { $0.payload.name == .voiceUsageDuration || $0.payload.name == .listeningDuration })
        let all = first + unchanged + switched + paused + silence
        XCTAssertEqual(all.filter { $0.payload.name == .listeningDuration }.reduce(0) { $0 + $1.seconds }, 20)
        XCTAssertEqual(all.filter { $0.payload.name == .voiceUsageDuration }.reduce(0) { $0 + $1.seconds }, 20)
    }

    func testVoiceDurationUsesIdenticalMidnightSegments() {
        var timeline = AnalyticsTimeline()
        let start = ISO8601DateFormatter().date(from: "2026-11-25T15:59:50Z")!
        _ = timeline.update(.init(foreground: false, screen: .listening, playing: true, voiceID: .af), at: start, uptime: 0)
        let events = timeline.checkpoint(at: start.addingTimeInterval(20), uptime: 20)
        let overall = events.filter { $0.payload.name == .listeningDuration }
        let voices = events.filter { $0.payload.name == .voiceUsageDuration }
        XCTAssertEqual(voices.map(\.seconds), [10, 10])
        XCTAssertEqual(voices.map(\.at), overall.map(\.at))
        XCTAssertTrue(voices.allSatisfy { $0.payload.appState == .background && $0.payload.voiceID == .af })
    }

    @MainActor
    func testVoiceEventsRequireStartedGrantedConsentAndCurrentEpoch() async {
        let identity = CountingAnalyticsIdentity()
        let client = AnalyticsClient(directory: temporaryDirectory(), identityStore: identity)
        let service = AnalyticsService(defaults: nil, client: client)
        XCTAssertNil(service.voiceOperationEpoch)
        service.recordVoice(.voiceSelected(.af), epoch: nil)
        service.setVoice(.af)
        service.setPlaying(true)
        await service.start()
        service.recordVoice(.voicePreviewResult(.af, result: .success), epoch: service.voiceOperationEpoch)
        await service.drain()
        let unknownEvents = await client.pendingEvents()
        XCTAssertTrue(unknownEvents.isEmpty)
        XCTAssertEqual(identity.calls, 0)
        await service.chooseConsent(.granted)
        let old = service.voiceOperationEpoch
        XCTAssertNotNil(old)
        service.recordVoice(.voiceSelected(.afBella), epoch: old)
        await service.drain()
        let granted = await client.pendingEvents()
        XCTAssertTrue(granted.contains { $0.payload == .voiceSelected(.afBella) })
        await service.chooseConsent(.declined)
        XCTAssertNil(service.voiceOperationEpoch)
        await service.chooseConsent(.granted)
        XCTAssertNotEqual(service.voiceOperationEpoch, old)
        service.recordVoice(.voicePreviewResult(.af, result: .success), epoch: old)
        service.recordVoice(.voiceDownloadResult(.afSky, operationID: UUID(), result: .success), epoch: old)
        service.recordVoice(.voiceDeleted(.afSky), epoch: nil)
        await service.drain()
        let current = await client.pendingEvents()
        XCTAssertFalse(current.contains { [.voicePreviewResult, .voiceDownloadResult, .voiceDeleted].contains($0.payload.name) })
        await service.chooseConsent(.declined)
    }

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
