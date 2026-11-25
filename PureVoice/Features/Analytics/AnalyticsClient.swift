import Foundation

actor AnalyticsClient {
    private struct State: Codable {
        var events: [AnalyticsEvent] = []
        var failures = 0
        var retryAt: Date?
    }

    private let directory: URL
    private let identityStore: any AnalyticsIdentityStoring
    private let transport: (any AnalyticsTransport)?
    private let maximumCount: Int
    private let maximumBytes: Int
    private var enabled: Bool
    private var epoch: UUID
    private var state: State
    private var hasLoaded = false
    private let restoresExistingQueue: Bool
    private var upload: Task<[AnalyticsReceipt], Error>?
    private var uploadID: UUID?
    private var fileURL: URL { directory.appendingPathComponent("events-v1.json") }

    init(directory: URL, identityStore: any AnalyticsIdentityStoring,
         transport: (any AnalyticsTransport)? = nil, enabled: Bool = false,
         epoch: UUID = UUID(), maximumCount: Int = 2_000, maximumBytes: Int = 2 * 1_024 * 1_024) {
        self.directory = directory
        self.identityStore = identityStore
        self.transport = transport
        self.enabled = enabled
        self.epoch = epoch
        self.maximumCount = max(1, maximumCount)
        self.maximumBytes = max(1, maximumBytes)
        restoresExistingQueue = enabled
        state = State()
    }

    func setEnabled(_ value: Bool, epoch: UUID? = nil) {
        enabled = value
        if let epoch { self.epoch = epoch }
        upload?.cancel()
        upload = nil
        uploadID = nil
        if !value {
            hasLoaded = true
            state = State()
            try? FileManager.default.removeItem(at: fileURL)
        } else {
            loadIfNeeded()
        }
    }

    func record(_ payload: AnalyticsPayload, at date: Date, epoch: UUID? = nil) {
        guard enabled, epoch == nil || epoch == self.epoch else { return }
        loadIfNeeded()
        if let seconds = payload.durationSeconds, !seconds.isFinite || seconds <= 0 || seconds > 86_400 { return }
        guard let identity = try? identityStore.identity() else { return }
        let os = ProcessInfo.processInfo.operatingSystemVersion
        state.events.append(AnalyticsEvent(
            id: UUID(), occurredAt: date, analyticsID: identity.id,
            appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.1.0",
            osVersion: .init(major: os.majorVersion, minor: os.minorVersion, patch: os.patchVersion),
            schemaVersion: 1, payload: payload
        ))
        prune()
        save()
    }

    func pendingEvents() -> [AnalyticsEvent] {
        loadIfNeeded()
        prune()
        return state.events
    }

    func flush(now: Date = Date()) async {
        loadIfNeeded()
        guard enabled, upload == nil, let transport,
              state.retryAt.map({ $0 <= now }) ?? true else { return }
        prune()
        guard !state.events.isEmpty, let identity = try? identityStore.identity() else { return }
        var batch = Array(state.events.prefix(50))
        while batch.count > 1, let data = try? JSONEncoder().encode(batch), data.count > 120 * 1_024 {
            batch.removeLast()
        }
        let sentIDs = Set(batch.map(\.id))
        let requestID = UUID()
        let task = Task { try await transport.send(batch, identity: identity) }
        uploadID = requestID
        upload = task
        do {
            let receipts = try await task.value
            guard enabled, uploadID == requestID else { return }
            let terminalIDs = Set(receipts.filter { $0.status != .retry && sentIDs.contains($0.id) }.map(\.id))
            state.events.removeAll { terminalIDs.contains($0.id) }
            if terminalIDs.count == sentIDs.count {
                state.failures = 0
                state.retryAt = nil
            } else {
                scheduleRetry(now: now)
            }
        } catch {
            guard enabled, uploadID == requestID else { return }
            scheduleRetry(now: now)
        }
        upload = nil
        uploadID = nil
        save()
    }

    private func scheduleRetry(now: Date) {
        state.failures = min(state.failures + 1, 8)
        let seconds = min(3_600, 30 * pow(2, Double(state.failures - 1)))
        state.retryAt = now.addingTimeInterval(seconds)
    }

    private func loadIfNeeded() {
        guard !hasLoaded else { return }
        hasLoaded = true
        guard enabled, restoresExistingQueue,
              let size = try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size <= maximumBytes,
              let data = try? Data(contentsOf: fileURL),
              let saved = try? JSONDecoder().decode(State.self, from: data) else {
            try? FileManager.default.removeItem(at: fileURL)
            return
        }
        state = saved
        prune()
    }

    private func prune() {
        let cutoff = Date().addingTimeInterval(-7 * 86_400)
        state.events.removeAll { $0.occurredAt < cutoff }
        if state.events.count > maximumCount { state.events.removeFirst(state.events.count - maximumCount) }
        while !state.events.isEmpty, let data = try? JSONEncoder().encode(state), data.count > maximumBytes {
            state.events.removeFirst()
        }
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var resourceURL = directory
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try resourceURL.setResourceValues(values)
            try JSONEncoder().encode(state).write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            // Analytics must never turn a disk error into an application failure.
        }
    }
}
