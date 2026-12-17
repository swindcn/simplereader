import SwiftUI
import XCTest
@testable import PureVoice

@MainActor
final class PreferencesStoreTests: XCTestCase {
    func testRetiredOfflineVoicePreferencesMigrateWithoutResettingOtherSettings() throws {
        struct LegacyPayload: Codable {
            let version: Int
            let global: ReaderPreferences
            let overrides: [UUID: ReaderPreferencesOverride]
        }
        let bookID = UUID()
        var global = ReaderPreferences.defaults
        global.voiceIdentifier = "lucidread.kokoro.af_bella"
        global.speechRate = 1.4
        global.fontScale = 1.3
        let payload = LegacyPayload(version: 1, global: global,
            overrides: [bookID: .init(voice: .identifier("lucidread.kokoro.bm_george"), speechRate: 1.6)])
        defaults.set(try JSONEncoder().encode(payload), forKey: PreferencesStore.storageKey)
        let store = PreferencesStore(defaults: defaults)
        XCTAssertNil(store.global.voiceIdentifier)
        XCTAssertEqual(store.global.speechRate, 1.4)
        XCTAssertEqual(store.global.fontScale, 1.3)
        XCTAssertEqual(store.override(for: bookID)?.voice, .systemDefault)
        XCTAssertEqual(store.resolved(for: bookID).speechRate, 1.6)
        let saved = try JSONDecoder().decode(LegacyPayload.self,
            from: XCTUnwrap(defaults.data(forKey: PreferencesStore.storageKey)))
        XCTAssertNil(saved.global.voiceIdentifier)
        XCTAssertEqual(saved.overrides[bookID]?.voice, .systemDefault)
    }

    func testRetiredVoiceCleanupOnlyRemovesItsOwnResources() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("voice-retirement-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let voices = root.appendingPathComponent("LucidRead/OfflineVoices")
        let books = root.appendingPathComponent("LucidRead/Books")
        try FileManager.default.createDirectory(at: voices, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: books, withIntermediateDirectories: true)
        try Data("voice".utf8).write(to: voices.appendingPathComponent("voice.bin"))
        let book = books.appendingPathComponent("book.epub")
        try Data("book".utf8).write(to: book)
        let temporary = root.appendingPathComponent("tmp")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        let bank = temporary.appendingPathComponent("kokoro-bank-\(UUID()).bin")
        try Data("bank".utf8).write(to: bank)
        let unrelated = temporary.appendingPathComponent("book.epub")
        try Data("book".utf8).write(to: unrelated)
        try SystemVoiceMigration.removeRetiredResources(applicationSupport: root, temporaryDirectory: temporary)
        try SystemVoiceMigration.removeRetiredResources(applicationSupport: root, temporaryDirectory: temporary)
        XCTAssertFalse(FileManager.default.fileExists(atPath: voices.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: bank.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: unrelated.path))
        XCTAssertEqual(try Data(contentsOf: book), Data("book".utf8))
    }

    func testSystemVoicePreferenceIsNotChangedByRetirement() {
        var preferences = ReaderPreferences.defaults
        preferences.voiceIdentifier = "com.apple.voice.compact.en-US.Samantha"
        XCTAssertEqual(preferences.sanitized().voiceIdentifier, preferences.voiceIdentifier)
        XCTAssertEqual(ReaderPreferencesOverride(voice: .identifier(preferences.voiceIdentifier!)).sanitized().voice,
                       .identifier(preferences.voiceIdentifier!))
    }
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "PreferencesStoreTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    func testLegalDocumentsUseWildGrassXLinksAndLocalizedTitles() {
        XCTAssertEqual(LegalDocument.privacy.url.absoluteString, "https://www.wildgrassx.com/privacy")
        XCTAssertEqual(LegalDocument.terms.url.absoluteString, "https://www.wildgrassx.com/terms")
        XCTAssertEqual(LegalDocument.privacy.title(in: AppStrings(language: .english)), "Privacy Policy")
        XCTAssertEqual(LegalDocument.terms.title(in: AppStrings(language: .chinese)), "服务条款")
    }

    func testAppVersionInfoUsesCurrentVersionAndAppStoreUpdateURL() {
        let version = AppVersionInfo(shortVersion: "1.0.0", buildNumber: "2026072901")

        XCTAssertEqual(version.displayText(in: AppStrings(language: .english)), "Version 1.0.0")
        XCTAssertEqual(version.displayText(in: AppStrings(language: .chinese)), "版本 1.0.0")
        XCTAssertEqual(version.updateURL.absoluteString, "itms-apps://apps.apple.com/app/id6793768789")
    }

    func testAppFontSizesUseBoundedDynamicTypeValues() {
        XCTAssertEqual(AppFontSize.small.dynamicTypeSize, .medium)
        XCTAssertEqual(AppFontSize.medium.dynamicTypeSize, .large)
        XCTAssertEqual(AppFontSize.large.dynamicTypeSize, .xLarge)
        XCTAssertEqual(AppFontSize.extraLarge.dynamicTypeSize, .xxLarge)
    }

    func testDefaultsAreAccessibleReaderAndSpeechValues() {
        let store = PreferencesStore(defaults: defaults)

        XCTAssertEqual(store.global, .defaults)
        XCTAssertEqual(store.global.fontFamily, .system)
        XCTAssertEqual(store.global.fontScale, 1)
        XCTAssertEqual(store.global.lineHeight, 1.5)
        XCTAssertEqual(store.global.theme, .sepia)
        XCTAssertEqual(store.global.layout, .paginated)
        XCTAssertEqual(store.global.appFontSize, .medium)
        XCTAssertEqual(store.global.appLanguage, .system)
        XCTAssertEqual(store.global.speechRate, 1)
        XCTAssertEqual(store.global.voiceIdentifier, PiperVoiceProvider.defaultVoiceIdentifier)
    }

    func testUpgradeKeepsSystemDefaultAndExplicitAppleVoice() {
        let store = PreferencesStore(defaults: defaults)
        var previous = store.global
        previous.voiceIdentifier = nil
        store.setGlobal(previous)
        XCTAssertNil(store.global.voiceIdentifier)
        XCTAssertNil(PreferencesStore(defaults: defaults).global.voiceIdentifier)
        previous.voiceIdentifier = "com.apple.voice.compact.en-US.Samantha"
        store.setGlobal(previous)
        XCTAssertEqual(PreferencesStore(defaults: defaults).global.voiceIdentifier, previous.voiceIdentifier)
    }

    func testGlobalPreferencesPersistAcrossStoreInstances() {
        let store = PreferencesStore(defaults: defaults)
        var changed = store.global
        changed.fontFamily = .serif
        changed.fontScale = 1.4
        changed.lineHeight = 1.8
        changed.theme = .sepia
        changed.layout = .scroll
        changed.appFontSize = .small
        changed.appLanguage = .english
        changed.voiceIdentifier = "voice.test"
        changed.speechRate = 1.5
        store.setGlobal(changed)

        XCTAssertEqual(PreferencesStore(defaults: defaults).global, changed)
    }

    func testInvalidNumericValuesAreClampedAndNonfiniteValuesFallBack() {
        let store = PreferencesStore(defaults: defaults)
        var changed = store.global
        changed.fontScale = 8
        changed.lineHeight = -2
        changed.speechRate = .infinity
        store.setGlobal(changed)

        XCTAssertEqual(store.global.fontScale, 2)
        XCTAssertEqual(store.global.lineHeight, 1)
        XCTAssertEqual(store.global.speechRate, 1)

        changed.fontScale = .nan
        changed.lineHeight = .infinity
        changed.speechRate = 0.1
        store.setGlobal(changed)
        XCTAssertEqual(store.global.fontScale, 1)
        XCTAssertEqual(store.global.lineHeight, 1.5)
        XCTAssertEqual(store.global.speechRate, 0.5)
    }

    func testSparseBookOverrideInheritsSubsequentGlobalChanges() {
        let bookID = UUID()
        let store = PreferencesStore(defaults: defaults)
        store.setOverride(.init(theme: .dark), for: bookID)

        var global = store.global
        global.fontScale = 1.6
        global.lineHeight = 2
        store.setGlobal(global)

        let resolved = store.resolved(for: bookID)
        XCTAssertEqual(resolved.theme, .dark)
        XCTAssertEqual(resolved.fontScale, 1.6)
        XCTAssertEqual(resolved.lineHeight, 2)
        XCTAssertEqual(PreferencesStore(defaults: defaults).resolved(for: bookID), resolved)
    }

    func testBookLayoutOverridePreservesExistingThemeOverride() {
        let bookID = UUID()
        let store = PreferencesStore(defaults: defaults)
        store.setOverride(.init(theme: .dark), for: bookID)

        var override = store.override(for: bookID)!
        override.layout = .scroll
        store.setOverride(override, for: bookID)

        let resolved = store.resolved(for: bookID)
        XCTAssertEqual(resolved.theme, .dark)
        XCTAssertEqual(resolved.layout, .scroll)
    }

    func testDisablingGlobalPreferencesFreezesAllEffectiveBookPreferences() {
        let bookID = UUID()
        let store = PreferencesStore(defaults: defaults)
        let initial = ReaderPreferences(
            fontFamily: .serif,
            fontScale: 1.3,
            lineHeight: 1.8,
            theme: .sepia,
            layout: .scroll,
            voiceIdentifier: nil,
            speechRate: 1.5
        )
        store.setGlobal(initial)

        store.setUsesGlobal(false, for: bookID)
        store.setGlobal(
            ReaderPreferences(
                fontFamily: .sans,
                fontScale: 1.8,
                lineHeight: 2.1,
                theme: .dark,
                layout: .paginated,
                voiceIdentifier: "voice.changed",
                speechRate: 0.5
            )
        )

        XCTAssertTrue(store.hasOverride(for: bookID))
        XCTAssertEqual(store.resolved(for: bookID), initial)
        XCTAssertEqual(PreferencesStore(defaults: defaults).resolved(for: bookID), initial)

        store.setUsesGlobal(true, for: bookID)

        XCTAssertFalse(store.hasOverride(for: bookID))
        XCTAssertEqual(store.resolved(for: bookID).voiceIdentifier, "voice.changed")
    }

    func testClearOverrideAndResetDefaults() {
        let bookID = UUID()
        let store = PreferencesStore(defaults: defaults)
        store.setOverride(.init(layout: .scroll), for: bookID)
        store.clearOverride(for: bookID)
        XCTAssertFalse(store.hasOverride(for: bookID))

        var changed = store.global
        changed.fontScale = 1.8
        store.setGlobal(changed)
        store.setOverride(.init(theme: .dark), for: bookID)
        store.resetDefaults()

        XCTAssertEqual(store.global, .defaults)
        XCTAssertFalse(store.hasOverride(for: bookID))
        XCTAssertEqual(PreferencesStore(defaults: defaults).global, .defaults)
    }

    func testFuturePayloadFallsBackWithoutMutatingPayloadOrLegacyKeys() {
        let payload = try! JSONEncoder().encode(["version": 999, "futureField": 42])
        defaults.set(payload, forKey: PreferencesStore.storageKey)
        defaults.set(1.75, forKey: "speech.rateMultiplier")

        let store = PreferencesStore(defaults: defaults)

        XCTAssertEqual(store.global, .defaults)
        XCTAssertEqual(defaults.data(forKey: PreferencesStore.storageKey), payload)
        XCTAssertEqual(defaults.double(forKey: "speech.rateMultiplier"), 1.75)
    }

    func testCorruptCurrentPayloadFallsBackWithoutMutatingPayload() {
        let payload = Data(#"{"version":1,"global":{"fontFamily":"system"}}"#.utf8)
        defaults.set(payload, forKey: PreferencesStore.storageKey)

        let store = PreferencesStore(defaults: defaults)

        XCTAssertEqual(store.global, .defaults)
        XCTAssertEqual(defaults.data(forKey: PreferencesStore.storageKey), payload)
    }

    func testLegacyPayloadWithoutLanguageDefaultsToSystemLanguage() {
        let payload = Data(
            #"{"fontFamily":"system","fontScale":1,"lineHeight":1.5,"theme":"sepia","layout":"paginated","appFontSize":"small","speechRate":1}"#.utf8
        )
        let decoded = try! JSONDecoder().decode(ReaderPreferences.self, from: payload)

        XCTAssertEqual(decoded.appLanguage, .system)
    }

    func testExplicitChangeReplacesUnsupportedPayloadWithCurrentPayload() {
        let futurePayload = try! JSONEncoder().encode(["version": 999])
        defaults.set(futurePayload, forKey: PreferencesStore.storageKey)
        let store = PreferencesStore(defaults: defaults)

        var changed = store.global
        changed.fontScale = 1.4
        store.setGlobal(changed)

        XCTAssertNotEqual(defaults.data(forKey: PreferencesStore.storageKey), futurePayload)
        XCTAssertEqual(PreferencesStore(defaults: defaults).global.fontScale, 1.4)
    }

    func testDynamicTypeMultipliesUserScaleWithUsableCap() {
        let preferences = ReaderPreferences(fontScale: 1.25)

        XCTAssertEqual(preferences.effectiveFontScale(for: .large), 1.25)
        XCTAssertEqual(preferences.effectiveFontScale(for: .accessibilityExtraExtraExtraLarge), 2.5)
        XCTAssertEqual(ReaderPreferences(fontScale: 2).effectiveFontScale(for: .accessibilityExtraExtraExtraLarge), 3)
    }

    func testReaderThemeProvidesMatchingReaderChromeColors() {
        XCTAssertEqual(ReaderTheme.sepia.readerAppearance(usesDarkSystemTheme: false).backgroundColor, .pureVoiceSepiaBackground)
        XCTAssertEqual(ReaderTheme.sepia.readerAppearance(usesDarkSystemTheme: false).chromeBackgroundColor, .pureVoiceSepiaChrome)
        XCTAssertEqual(ReaderTheme.dark.readerAppearance(usesDarkSystemTheme: false).backgroundColor, .black)
        XCTAssertEqual(ReaderTheme.system.readerAppearance(usesDarkSystemTheme: true).backgroundColor, .black)
        XCTAssertEqual(ReaderTheme.system.readerAppearance(usesDarkSystemTheme: false).backgroundColor, .pureVoiceSepiaBackground)
    }

    func testLegacySpeechKeysMigrateOnceIntoUnifiedPayload() {
        defaults.set(1.75, forKey: "speech.rateMultiplier")
        defaults.set("legacy.voice", forKey: "speech.voiceIdentifier")

        let store = PreferencesStore(defaults: defaults)

        XCTAssertEqual(store.global.speechRate, 1.75)
        XCTAssertEqual(store.global.voiceIdentifier, "legacy.voice")
        XCTAssertNil(defaults.object(forKey: "speech.rateMultiplier"))
        XCTAssertNil(defaults.object(forKey: "speech.voiceIdentifier"))
    }

    func testLegacyReaderKeysMigrateIntoUnifiedPayload() {
        defaults.set(1.4, forKey: "reader.epub.preferences.fontSize")
        defaults.set(1.9, forKey: "reader.epub.preferences.lineHeight")
        defaults.set(true, forKey: "reader.epub.preferences.scroll")
        defaults.set("sepia", forKey: "reader.epub.preferences.theme")

        let store = PreferencesStore(defaults: defaults)

        XCTAssertEqual(store.global.fontScale, 1.4)
        XCTAssertEqual(store.global.lineHeight, 1.9)
        XCTAssertEqual(store.global.layout, .scroll)
        XCTAssertEqual(store.global.theme, .sepia)
        XCTAssertNil(defaults.object(forKey: "reader.epub.preferences.fontSize"))
        XCTAssertNotNil(defaults.data(forKey: PreferencesStore.storageKey))
    }


    func testPreferenceSubmissionDecisionSkipsLocationAndOrdinaryUpdatesAndSubmitsOneRealChange() {
        var decision = PreferenceSubmissionDecision(initialValue: "initial")
        var submissions: [String] = []

        func update(preferences: String, location: Int) {
            _ = location
            if decision.shouldSubmit(preferences) {
                submissions.append(preferences)
            }
        }

        update(preferences: "initial", location: 1)
        update(preferences: "initial", location: 2)
        update(preferences: "changed", location: 2)
        update(preferences: "changed", location: 2)

        XCTAssertEqual(submissions, ["changed"])
    }

    func testScrollAutoAdvanceRequiresUserGestureAtBottomInScrollLayout() {
        var policy = EPUBScrollAutoAdvancePolicy(bottomThreshold: 80, cooldown: 1)

        XCTAssertFalse(policy.shouldAdvance(
            isScrollLayout: false,
            isVoiceOverRunning: false,
            isUserScrolling: true,
            contentOffsetY: 920,
            viewportHeight: 600,
            contentHeight: 1_500,
            now: 10
        ))
        XCTAssertFalse(policy.shouldAdvance(
            isScrollLayout: true,
            isVoiceOverRunning: true,
            isUserScrolling: true,
            contentOffsetY: 920,
            viewportHeight: 600,
            contentHeight: 1_500,
            now: 10
        ))
        XCTAssertFalse(policy.shouldAdvance(
            isScrollLayout: true,
            isVoiceOverRunning: false,
            isUserScrolling: false,
            contentOffsetY: 920,
            viewportHeight: 600,
            contentHeight: 1_500,
            now: 10
        ))
        XCTAssertTrue(policy.shouldAdvance(
            isScrollLayout: true,
            isVoiceOverRunning: false,
            isUserScrolling: true,
            contentOffsetY: 830,
            viewportHeight: 600,
            contentHeight: 1_500,
            now: 10
        ))
    }

    func testScrollAutoAdvanceDebouncesRepeatedBottomEvents() {
        var policy = EPUBScrollAutoAdvancePolicy(bottomThreshold: 80, cooldown: 1)

        XCTAssertTrue(policy.shouldAdvance(
            isScrollLayout: true,
            isVoiceOverRunning: false,
            isUserScrolling: true,
            contentOffsetY: 830,
            viewportHeight: 600,
            contentHeight: 1_500,
            now: 10
        ))
        XCTAssertFalse(policy.shouldAdvance(
            isScrollLayout: true,
            isVoiceOverRunning: false,
            isUserScrolling: true,
            contentOffsetY: 870,
            viewportHeight: 600,
            contentHeight: 1_500,
            now: 10.5
        ))
        XCTAssertTrue(policy.shouldAdvance(
            isScrollLayout: true,
            isVoiceOverRunning: false,
            isUserScrolling: true,
            contentOffsetY: 870,
            viewportHeight: 600,
            contentHeight: 1_500,
            now: 11.1
        ))
    }
}
