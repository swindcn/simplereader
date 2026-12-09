import Foundation

struct AnalyticsContext: Equatable, Sendable {
    var foreground: Bool
    var screen: AnalyticsScreen?
    var playing: Bool = false
    var readingMode: AnalyticsReadingMode = .horizontalPagination
    var voiceID: AnalyticsVoiceID = .system
    var buffering: Bool = false
}

struct AnalyticsTimedPayload: Sendable {
    let payload: AnalyticsPayload
    let at: Date
    var seconds: Double { payload.durationSeconds ?? 0 }
}

struct AnalyticsTimeline {
    private var playbackVoice: AnalyticsVoiceID?
    private var context: AnalyticsContext?
    private var anchor: Date?
    private var uptime: TimeInterval?

    mutating func update(_ next: AnalyticsContext, at date: Date, uptime: TimeInterval) -> [AnalyticsTimedPayload] {
        var events = checkpoint(at: date, uptime: uptime)
        if next.foreground, context?.foreground != true {
            events.append(.init(payload: .appOpen, at: date))
        }
        if next.foreground, let screen = next.screen,
           context?.foreground != true || context?.screen != screen {
            events.append(.init(payload: .screenView(screen), at: date))
        }
        if next.playing, playbackVoice != next.voiceID {
            events.append(.init(payload: .voicePlaybackStarted(next.voiceID), at: date))
            playbackVoice = next.voiceID
        }
        if !next.playing && !next.buffering { playbackVoice = nil }
        context = next
        anchor = date
        self.uptime = uptime
        return events
    }

    mutating func checkpoint(at date: Date, uptime: TimeInterval) -> [AnalyticsTimedPayload] {
        defer { anchor = date; self.uptime = uptime }
        guard let context, let anchor, let previousUptime = self.uptime else { return [] }
        let elapsed = uptime - previousUptime
        guard elapsed.isFinite, elapsed > 0 else { return [] }
        var events: [AnalyticsTimedPayload] = []
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        var cursor = anchor
        let end = anchor.addingTimeInterval(elapsed)
        while cursor < end {
            guard let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: cursor)) else { break }
            let segmentEnd = min(midnight, end)
            let seconds = segmentEnd.timeIntervalSince(cursor)
            if context.foreground {
                events.append(.init(payload: .foreground(seconds: seconds), at: cursor))
                if let screen = context.screen {
                    events.append(.init(payload: .screen(screen, seconds: seconds), at: cursor))
                    if screen == .reader {
                        events.append(.init(payload: .reading(context.readingMode, seconds: seconds), at: cursor))
                    }
                }
            }
            if context.playing {
                events.append(.init(payload: .listening(background: !context.foreground, seconds: seconds), at: cursor))
                events.append(.init(payload: .voiceUsage(context.voiceID, background: !context.foreground, seconds: seconds), at: cursor))
            }
            cursor = segmentEnd
        }
        return events
    }
}
