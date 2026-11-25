import Foundation

enum AnalyticsConsent: String, Sendable {
    case unknown, granted, declined
}

enum AnalyticsScreen: String, Codable, Sendable {
    case library, reader, listening
    case importBooks = "import"
    case settings, paywall, help
    case webTransfer = "web_transfer"
}

enum AnalyticsReadingMode: String, Codable, Sendable {
    case verticalScroll = "vertical_scroll"
    case horizontalPagination = "horizontal_pagination"
}

enum AnalyticsEventName: String, Codable, Sendable {
    case appOpen = "app_open"
    case foregroundDuration = "app_foreground_duration"
    case screenView = "screen_view"
    case screenDuration = "screen_duration"
    case readingDuration = "reading_duration"
    case listeningDuration = "listening_duration"
}

// No arbitrary dictionary or text properties are accepted at the business boundary.
struct AnalyticsPayload: Codable, Equatable, Sendable {
    let name: AnalyticsEventName
    let screen: AnalyticsScreen?
    let durationSeconds: Double?
    let readingMode: AnalyticsReadingMode?
    let appState: AppState?

    enum AppState: String, Codable, Sendable { case foreground, background }
    enum CodingKeys: String, CodingKey {
        case name, screen
        case durationSeconds = "duration_seconds"
        case readingMode = "reading_mode"
        case appState = "app_state"
    }

    private init(_ name: AnalyticsEventName, screen: AnalyticsScreen? = nil, seconds: Double? = nil,
                 mode: AnalyticsReadingMode? = nil, state: AppState? = nil) {
        self.name = name
        self.screen = screen
        durationSeconds = seconds
        readingMode = mode
        appState = state
    }

    static let appOpen = Self(.appOpen)
    static func screenView(_ screen: AnalyticsScreen) -> Self { Self(.screenView, screen: screen) }
    static func foreground(seconds: Double) -> Self { Self(.foregroundDuration, seconds: seconds) }
    static func screen(_ screen: AnalyticsScreen, seconds: Double) -> Self { Self(.screenDuration, screen: screen, seconds: seconds) }
    static func reading(_ mode: AnalyticsReadingMode, seconds: Double) -> Self { Self(.readingDuration, seconds: seconds, mode: mode) }
    static func listening(background: Bool, seconds: Double) -> Self {
        Self(.listeningDuration, seconds: seconds, state: background ? .background : .foreground)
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
