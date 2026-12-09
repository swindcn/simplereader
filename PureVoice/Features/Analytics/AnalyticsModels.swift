import Foundation

enum AnalyticsConsent: String, Sendable {
    case unknown, granted, declined
}

enum AnalyticsScreen: String, Codable, Sendable {
    case library, reader, listening
    case importBooks = "import"
    case settings, paywall, help, voices
    case webTransfer = "web_transfer"
}

enum AnalyticsReadingMode: String, Codable, Sendable {
    case verticalScroll = "vertical_scroll"
    case horizontalPagination = "horizontal_pagination"
}

// Retired voice IDs remain decodable for existing queues and historical reports only.
enum AnalyticsVoiceID: String, Codable, CaseIterable, Sendable {
    case system, af
    case afBella = "af_bella"
    case afNicole = "af_nicole"
    case afSarah = "af_sarah"
    case afSky = "af_sky"
    case amAdam = "am_adam"
    case amMichael = "am_michael"
    case bfEmma = "bf_emma"
    case bfIsabella = "bf_isabella"
    case bmGeorge = "bm_george"
    case bmLewis = "bm_lewis"
}

enum AnalyticsVoiceResult: String, Codable, Sendable { case success, failure, cancelled }

enum AnalyticsVoiceError: String, Codable, Sendable {
    case none, network, checksum, synthesis, unknown
    case voiceResources = "voice_resources"
    case downloadUnavailable = "download_unavailable"
}

enum AnalyticsEventName: String, Codable, Sendable {
    case appOpen = "app_open"
    case foregroundDuration = "app_foreground_duration"
    case screenView = "screen_view"
    case screenDuration = "screen_duration"
    case readingDuration = "reading_duration"
    case listeningDuration = "listening_duration"
    case voiceSelected = "voice_selected"
    case voicePreviewResult = "voice_preview_result"
    case voiceDownloadStarted = "voice_download_started"
    case voiceDownloadResult = "voice_download_result"
    case voiceDeleted = "voice_deleted"
    case voicePlaybackStarted = "voice_playback_started"
    case voiceUsageDuration = "voice_usage_duration"
}

// No arbitrary dictionary or text properties are accepted at the business boundary.
struct AnalyticsPayload: Codable, Equatable, Sendable {
    let name: AnalyticsEventName
    let screen: AnalyticsScreen?
    let durationSeconds: Double?
    let readingMode: AnalyticsReadingMode?
    let appState: AppState?
    let voiceID: AnalyticsVoiceID?
    let operationID: UUID?
    let result: AnalyticsVoiceResult?
    let errorCode: AnalyticsVoiceError?

    enum AppState: String, Codable, Sendable { case foreground, background }
    enum CodingKeys: String, CodingKey {
        case name, screen
        case durationSeconds = "duration_seconds"
        case readingMode = "reading_mode"
        case appState = "app_state"
        case voiceID = "voice_id"
        case operationID = "operation_id"
        case result
        case errorCode = "error_code"
    }

    private init(_ name: AnalyticsEventName, screen: AnalyticsScreen? = nil, seconds: Double? = nil,
                 mode: AnalyticsReadingMode? = nil, state: AppState? = nil,
                 voice: AnalyticsVoiceID? = nil, operation: UUID? = nil,
                 result: AnalyticsVoiceResult? = nil, error: AnalyticsVoiceError? = nil) {
        self.name = name
        self.screen = screen
        durationSeconds = seconds
        readingMode = mode
        appState = state
        voiceID = voice
        operationID = operation
        self.result = result
        errorCode = error
    }

    static let appOpen = Self(.appOpen)
    static func screenView(_ screen: AnalyticsScreen) -> Self { Self(.screenView, screen: screen) }
    static func foreground(seconds: Double) -> Self { Self(.foregroundDuration, seconds: seconds) }
    static func screen(_ screen: AnalyticsScreen, seconds: Double) -> Self { Self(.screenDuration, screen: screen, seconds: seconds) }
    static func reading(_ mode: AnalyticsReadingMode, seconds: Double) -> Self { Self(.readingDuration, seconds: seconds, mode: mode) }
    static func listening(background: Bool, seconds: Double) -> Self {
        Self(.listeningDuration, seconds: seconds, state: background ? .background : .foreground)
    }
    static func voiceSelected(_ voice: AnalyticsVoiceID) -> Self { Self(.voiceSelected, voice: voice) }
    static func voicePreviewResult(_ voice: AnalyticsVoiceID, result: AnalyticsVoiceResult, error: AnalyticsVoiceError? = nil) -> Self {
        Self(.voicePreviewResult, voice: voice, result: result, error: error)
    }
    static func voiceDownloadStarted(_ voice: AnalyticsVoiceID, operationID: UUID) -> Self {
        Self(.voiceDownloadStarted, voice: voice, operation: operationID)
    }
    static func voiceDownloadResult(_ voice: AnalyticsVoiceID, operationID: UUID, result: AnalyticsVoiceResult, error: AnalyticsVoiceError? = nil) -> Self {
        Self(.voiceDownloadResult, voice: voice, operation: operationID, result: result, error: error)
    }
    static func voiceDeleted(_ voice: AnalyticsVoiceID) -> Self { Self(.voiceDeleted, voice: voice) }
    static func voicePlaybackStarted(_ voice: AnalyticsVoiceID) -> Self { Self(.voicePlaybackStarted, voice: voice) }
    static func voiceUsage(_ voice: AnalyticsVoiceID, background: Bool, seconds: Double) -> Self {
        Self(.voiceUsageDuration, seconds: seconds, state: background ? .background : .foreground, voice: voice)
    }
}

struct AnalyticsEvent: Codable, Equatable, Sendable, Identifiable {
    let id: UUID
    let occurredAt: Date
    let analyticsID: UUID
    let appVersion: String
    let osVersion: OSVersion
    let schemaVersion: Int
    let payload: AnalyticsPayload

    struct OSVersion: Codable, Equatable, Sendable {
        let major: Int
        let minor: Int
        let patch: Int
    }

    enum CodingKeys: String, CodingKey {
        case id = "event_id"
        case occurredAt = "occurred_at"
        case analyticsID = "analytics_id"
        case appVersion = "app_version"
        case osVersion = "os_version"
        case schemaVersion = "schema_version"
        case payload
    }
}

struct AnalyticsReceipt: Codable, Sendable {
    let id: UUID
    let status: Status
    enum Status: String, Codable, Sendable { case accepted, duplicate, rejected, retry }
    enum CodingKeys: String, CodingKey { case id = "event_id", status }
}

struct AnalyticsIdentity: Codable, Sendable {
    let id: UUID
    let token: String
}

protocol AnalyticsIdentityStoring: Sendable {
    func identity() throws -> AnalyticsIdentity
}

protocol AnalyticsTransport: Sendable {
    func send(_ events: [AnalyticsEvent], identity: AnalyticsIdentity) async throws -> [AnalyticsReceipt]
}
