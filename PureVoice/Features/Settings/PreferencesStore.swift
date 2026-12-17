import Foundation

@MainActor
final class PreferencesStore: ObservableObject {
    static let storageKey = "preferences.readerAndSpeech.v1"

    @Published private(set) var global: ReaderPreferences
    @Published private(set) var overrides: [UUID: ReaderPreferencesOverride]

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.storageKey) {
            if let header = try? JSONDecoder().decode(PayloadHeader.self, from: data),
               header.version == Payload.currentVersion,
               let payload = try? JSONDecoder().decode(Payload.self, from: data) {
                global = payload.global.sanitized()
                overrides = payload.overrides.mapValues { $0.sanitized() }
                if global != payload.global || overrides != payload.overrides { persist() }
            } else {
                global = .defaults
                overrides = [:]
            }
        } else {
            var migrated = ReaderPreferences.defaults
            if let rate = defaults.object(forKey: "speech.rateMultiplier") as? Double {
                migrated.speechRate = rate
            }
            if let legacyVoice = defaults.string(forKey: "speech.voiceIdentifier") {
                migrated.voiceIdentifier = legacyVoice
            }
            if let fontScale = defaults.object(forKey: "reader.epub.preferences.fontSize") as? Double {
                migrated.fontScale = fontScale
            }
            if let lineHeight = defaults.object(forKey: "reader.epub.preferences.lineHeight") as? Double {
                migrated.lineHeight = lineHeight
            }
            if let scroll = defaults.object(forKey: "reader.epub.preferences.scroll") as? Bool {
                migrated.layout = scroll ? .scroll : .paginated
            }
            if let rawTheme = defaults.string(forKey: "reader.epub.preferences.theme"),
               let theme = ReaderTheme(rawValue: rawTheme) {
                migrated.theme = theme
            }
            global = migrated.sanitized()
            overrides = [:]
            if persist() {
                clearLegacyPreferences()
            }
        }
    }

    func setGlobal(_ preferences: ReaderPreferences) {
        global = preferences.sanitized()
        persist()
    }

    func resolved(for bookID: UUID?) -> ReaderPreferences {
        guard let bookID, let override = overrides[bookID] else { return global }
        return override.resolving(global)
    }

    func override(for bookID: UUID) -> ReaderPreferencesOverride? {
        overrides[bookID]
    }

    func hasOverride(for bookID: UUID) -> Bool {
        overrides[bookID] != nil
    }

    func setOverride(_ override: ReaderPreferencesOverride, for bookID: UUID) {
        var updated = overrides
        updated[bookID] = override.sanitized()
        overrides = updated
        persist()
    }

    func clearOverride(for bookID: UUID) {
        var updated = overrides
        updated.removeValue(forKey: bookID)
        overrides = updated
        persist()
    }

    func setUsesGlobal(_ usesGlobal: Bool, for bookID: UUID) {
        if usesGlobal {
            clearOverride(for: bookID)
        } else if !hasOverride(for: bookID) {
            setOverride(.freezing(resolved(for: bookID)), for: bookID)
        }
    }

    func resetDefaults() {
        global = .defaults
        overrides = [:]
        persist()
    }

    @discardableResult
    private func persist() -> Bool {
        let payload = Payload(
            version: Payload.currentVersion,
            global: global,
            overrides: overrides
        )
        guard let data = try? JSONEncoder().encode(payload) else { return false }
        defaults.set(data, forKey: Self.storageKey)
        return defaults.data(forKey: Self.storageKey) == data
    }

    private func clearLegacyPreferences() {
        defaults.removeObject(forKey: "speech.rateMultiplier")
        defaults.removeObject(forKey: "speech.voiceIdentifier")
        for key in ["fontSize", "lineHeight", "scroll", "theme"] {
            defaults.removeObject(forKey: "reader.epub.preferences.\(key)")
        }
    }

    private struct PayloadHeader: Decodable {
        let version: Int
    }

    private struct Payload: Codable {
        static let currentVersion = 1
        let version: Int
        let global: ReaderPreferences
        let overrides: [UUID: ReaderPreferencesOverride]
    }
}
