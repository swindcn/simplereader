import Foundation
import SwiftUI

@MainActor
final class AnalyticsService: ObservableObject {
    static let consentKey = "analytics.consent.v1"
    static func consentStorageKey(for environment: AppServiceEnvironment) -> String {
        environment == .test ? consentKey : "analytics.consent.production.v1"
    }
    @Published private(set) var consent: AnalyticsConsent
    @Published private(set) var isChangingConsent = false
    @Published var requestsConsent: Bool
    private let defaults: UserDefaults?
    private let consentStorageKey: String
    private let client: AnalyticsClient
    private var epoch: UUID
    private var timeline = AnalyticsTimeline()
    private var context = AnalyticsContext(foreground: true, screen: .library)
    private var baseScreen: AnalyticsScreen? = .library
    private var overlays: [(UUID, AnalyticsScreen?)] = []
    private var pendingWork: Task<Void, Never>?
    private var hasStarted = false
    private let checkpointIntervalNanoseconds: UInt64
    private var heartbeat: Task<Void, Never>?

    init(defaults: UserDefaults?, client: AnalyticsClient, epoch: UUID = UUID(), initialConsent: AnalyticsConsent? = nil,
         checkpointIntervalNanoseconds: UInt64 = 30_000_000_000, consentStorageKey: String = AnalyticsService.consentKey) {
        self.defaults = defaults
        self.consentStorageKey = consentStorageKey
        self.client = client
        self.epoch = epoch
        self.checkpointIntervalNanoseconds = max(1_000_000, checkpointIntervalNanoseconds)
        let saved = initialConsent ?? defaults?.string(forKey: consentStorageKey).flatMap(AnalyticsConsent.init(rawValue:)) ?? .unknown
        consent = saved
        requestsConsent = saved == .unknown
    }

    deinit { heartbeat?.cancel() }

    static func production() -> AnalyticsService {
        let defaults = UserDefaults.standard
        let epoch = UUID()
        let environment = AppServiceEnvironment.current
        let storageKey = consentStorageKey(for: environment)
        let enabled = defaults.string(forKey: storageKey) == AnalyticsConsent.granted.rawValue
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(environment == .test ? "LucidRead/Analytics-test" : "LucidRead/Analytics", isDirectory: true)
        let transport = URLSessionAnalyticsTransport(endpoint: environment.analyticsURL)
        let client = AnalyticsClient(directory: directory, identityStore: KeychainAnalyticsIdentityStore(service: environment.analyticsKeychainService),
                                     transport: transport, enabled: enabled, epoch: epoch)
        return AnalyticsService(defaults: defaults, client: client, epoch: epoch, consentStorageKey: storageKey)
    }

    static func disabled() -> AnalyticsService {
        let client = AnalyticsClient(directory: FileManager.default.temporaryDirectory.appendingPathComponent("LucidRead-Analytics-Disabled"),
                                     identityStore: KeychainAnalyticsIdentityStore())
        return AnalyticsService(defaults: nil, client: client, initialConsent: .declined)
    }

    func requestConsent() { requestsConsent = true }

    func start() async {
        guard !hasStarted else { return }
        hasStarted = true
        await client.setEnabled(consent == .granted, epoch: epoch)
        updateTimeline()
    }

    func chooseConsent(_ value: AnalyticsConsent) async {
        guard value != .unknown, !isChangingConsent else { return }
        isChangingConsent = true
        heartbeat?.cancel()
        heartbeat = nil
        consent = value
        defaults?.set(value.rawValue, forKey: consentStorageKey)
        epoch = UUID()
        timeline = AnalyticsTimeline()
        pendingWork?.cancel()
        pendingWork = nil
        await client.setEnabled(value == .granted, epoch: epoch)
        hasStarted = true
        isChangingConsent = false
        requestsConsent = false
        if value == .granted { updateTimeline() }
    }

    func setForeground(_ foreground: Bool) {
        context.foreground = foreground
        updateTimeline()
        if !foreground { flush() }
    }

    func setBaseScreen(_ screen: AnalyticsScreen?) {
        baseScreen = screen
        refreshScreen()
    }

    func enterScreen(_ screen: AnalyticsScreen?, token: UUID) {
        overlays.removeAll { $0.0 == token }
        overlays.append((token, screen))
        refreshScreen()
    }

    func leaveScreen(token: UUID) {
        overlays.removeAll { $0.0 == token }
        refreshScreen()
    }

    func setPlaying(_ playing: Bool) {
        setPlayback(playing: playing, buffering: false)
    }

    func setPlayback(playing: Bool, buffering: Bool) {
        guard context.playing != playing || context.buffering != buffering else { return }
        context.playing = playing
        context.buffering = buffering
        updateTimeline()
    }

    var voiceOperationEpoch: UUID? {
        hasStarted && consent == .granted && !isChangingConsent ? epoch : nil
    }

    func recordVoice(_ payload: AnalyticsPayload, epoch operationEpoch: UUID?) {
        guard let operationEpoch, operationEpoch == voiceOperationEpoch else { return }
        switch payload.name {
        case .voiceSelected, .voicePreviewResult, .voiceDownloadStarted, .voiceDownloadResult,
             .voiceDeleted, .voicePlaybackStarted, .voiceUsageDuration:
            emit([.init(payload: payload, at: Date())])
        default:
            return
        }
    }

    func setVoice(_ voice: AnalyticsVoiceID) {
        guard context.voiceID != voice else { return }
        context.voiceID = voice
        updateTimeline()
    }

    func setReadingMode(_ layout: ReaderLayout) {
        context.readingMode = layout == .scroll ? .verticalScroll : .horizontalPagination
        updateTimeline()
    }

    func checkpoint() {
        guard hasStarted, consent == .granted, !isChangingConsent else { return }
        emit(timeline.checkpoint(at: Date(), uptime: ProcessInfo.processInfo.systemUptime))
        flush()
    }

    func drain() async { await pendingWork?.value }

    private func refreshScreen() {
        context.screen = overlays.last.map { $0.1 } ?? baseScreen
        updateTimeline()
    }

    private func updateTimeline() {
        guard hasStarted, consent == .granted, !isChangingConsent else { return }
        emit(timeline.update(context, at: Date(), uptime: ProcessInfo.processInfo.systemUptime))
        updateHeartbeat()
    }

    private func updateHeartbeat() {
        guard consent == .granted, context.foreground || context.playing else {
            heartbeat?.cancel()
            heartbeat = nil
            return
        }
        guard heartbeat == nil else { return }
        let interval = checkpointIntervalNanoseconds
        heartbeat = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: interval) }
                catch { return }
                guard let self else { return }
                self.checkpoint()
            }
        }
    }

    private func emit(_ events: [AnalyticsTimedPayload]) {
        guard !events.isEmpty else { return }
        let previous = pendingWork
        let client = client
        let epoch = epoch
        pendingWork = Task {
            await previous?.value
            for event in events {
                guard !Task.isCancelled else { return }
                await client.record(event.payload, at: event.at, epoch: epoch)
            }
        }
    }

    private func flush() {
        guard consent == .granted, !isChangingConsent else { return }
        let previous = pendingWork
        let client = client
        Task {
            await previous?.value
            await client.flush()
        }
    }
}

private struct AnalyticsServiceKey: EnvironmentKey {
    static let defaultValue: AnalyticsService? = nil
}

extension EnvironmentValues {
    var analyticsService: AnalyticsService? {
        get { self[AnalyticsServiceKey.self] }
        set { self[AnalyticsServiceKey.self] = newValue }
    }
}

private struct AnalyticsScreenModifier: ViewModifier {
    @Environment(\.analyticsService) private var service
    @State private var token = UUID()
    let screen: AnalyticsScreen?

    func body(content: Content) -> some View {
        content
            .onAppear { service?.enterScreen(screen, token: token) }
            .onDisappear { service?.leaveScreen(token: token) }
    }
}

extension View {
    func analyticsScreen(_ screen: AnalyticsScreen?) -> some View {
        modifier(AnalyticsScreenModifier(screen: screen))
    }
}
