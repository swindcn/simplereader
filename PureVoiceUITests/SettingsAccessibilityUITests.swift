import XCTest

@MainActor
final class SettingsAccessibilityUITests: XCTestCase {
    func testResetUsesCenteredAlertAndCancelKeepsSettings() {
        let app = launchSeededSettings(language: "en")
        let sizes = app.segmentedControls["settings.appFontSize"]
        XCTAssertTrue(sizes.waitForExistence(timeout: 5))
        sizes.buttons.element(boundBy: 2).tap()
        scrollUntilHittable(app.buttons["settings.reset"], in: app)
        app.buttons["settings.reset"].tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 3))
        alert.buttons["Cancel"].tap()
        XCTAssertFalse(alert.exists)
        app.swipeDown()
        app.swipeDown()
        XCTAssertTrue(sizes.buttons.element(boundBy: 2).isSelected)
        scrollUntilHittable(app.buttons["settings.reset"], in: app)
        app.buttons["settings.reset"].tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 3))
        alert.buttons.matching(identifier: "settings.reset.confirm").firstMatch.tap()
        XCTAssertFalse(alert.exists)
    }

    func testConsentFooterAndHorizontalLegalLinksRemainVisibleInBothLanguages() {
        for language in ["en", "zh-Hans"] {
            let app = launchSeededSettings(language: language)
            let sizes = app.segmentedControls["settings.appFontSize"]
            XCTAssertTrue(sizes.waitForExistence(timeout: 5))
            sizes.buttons.element(boundBy: 3).tap()
            let privacy = app.buttons["settings.legal.privacy"]
            scrollUntilHittable(privacy, in: app)
            privacy.tap()
            let collection = app.buttons["settings.analytics"]
            XCTAssertTrue(collection.waitForExistence(timeout: 5))
            collection.tap()
            let toggle = app.switches["settings.analytics.enabled"]
            XCTAssertTrue(toggle.waitForExistence(timeout: 5))
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
            let allow = app.buttons["analytics.consent.allow"]
            let decline = app.buttons["analytics.consent.decline"]
            XCTAssertTrue(allow.waitForExistence(timeout: 5))
            XCTAssertTrue(allow.isHittable)
            XCTAssertTrue(decline.isHittable)
            XCTAssertLessThanOrEqual(decline.frame.maxY, app.frame.maxY)
            let legalPrivacy = app.buttons["analytics.consent.privacy"]
            let terms = app.buttons["analytics.consent.terms"]
            XCTAssertTrue(legalPrivacy.isHittable)
            XCTAssertTrue(terms.isHittable)
            XCTAssertEqual(legalPrivacy.frame.midY, terms.frame.midY, accuracy: 2)
            XCTAssertLessThanOrEqual(legalPrivacy.frame.maxX, terms.frame.minX)
            let body = app.scrollViews["analytics.consent.body"]
            XCTAssertTrue(body.exists)
            XCTAssertLessThanOrEqual(body.frame.height, 320)
            body.swipeUp()
            XCTAssertTrue(decline.isHittable)
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = "Consent-\(language)-large-app-font"
            attachment.lifetime = .keepAlways
            add(attachment)
            decline.tap()
            XCTAssertTrue(toggle.waitForExistence(timeout: 5))
            XCTAssertEqual(toggle.value as? String, "0")
            app.terminate()
        }
    }

    private func launchSeededSettings(language: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-AppleLanguages", "(\(language))", "-AppleLocale", language == "en" ? "en_US" : "zh_CN",
                               "-debug.simulatorFreeAccess", "YES", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launchEnvironment["PUREVOICE_UI_TEST_LIBRARY_SEED"] = "1"
        app.launchEnvironment["PUREVOICE_UI_TEST_SETTINGS_SUITE"] = "ConsentLayoutUITests-\(UUID().uuidString)"
        app.launchEnvironment["PUREVOICE_UI_TEST_SETTINGS_RESET"] = "1"
        app.launch()
        let settings = app.tabBars.buttons[language == "en" ? "Settings" : "设置"]
        XCTAssertTrue(settings.waitForExistence(timeout: 8))
        settings.tap()
        return app
    }

    private func scrollUntilHittable(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<8 {
            if element.exists && element.isHittable { return }
            app.swipeUp()
        }
        XCTAssertTrue(element.isHittable)
    }

    func testSettingsChangesPersistAcrossRelaunchAndReset() {
        let suite = "SettingsAccessibilityUITests-\(UUID().uuidString)"
        var app = launch(suite: suite, resets: true, contentSizeCategory: "UICTContentSizeCategoryL")
        app.tabBars.buttons["设置"].tap()

        let navigationBar = app.navigationBars["设置"]
        XCTAssertTrue(navigationBar.waitForExistence(timeout: 3))
        XCTAssertLessThan(navigationBar.frame.height, 120)
        XCTAssertTrue(app.segmentedControls["settings.appFontSize"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["极大"].isSelected)

        let fontScale = app.sliders["settings.fontScale"]
        XCTAssertTrue(fontScale.waitForExistence(timeout: 5))
        fontScale.adjust(toNormalizedSliderPosition: 0.75)
        let persistedValue = fontScale.value as? String
        XCTAssertNotNil(persistedValue)

        app.buttons["上下滚动"].tap()
        XCTAssertTrue(app.buttons["上下滚动"].isSelected)
        app.terminate()

        app = launch(suite: suite, resets: false, contentSizeCategory: "UICTContentSizeCategoryL")
        app.tabBars.buttons["设置"].tap()
        XCTAssertTrue(app.buttons["极大"].isSelected)
        XCTAssertTrue(app.sliders["settings.fontScale"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.sliders["settings.fontScale"].value as? String, persistedValue)
        XCTAssertTrue(app.buttons["上下滚动"].isSelected)

        app.swipeUp()
        let reset = app.buttons["settings.reset"]
        XCTAssertTrue(reset.waitForExistence(timeout: 3))
        reset.tap()
        app.buttons.matching(identifier: "settings.reset.confirm").firstMatch.tap()
        app.swipeDown()
        XCTAssertTrue(app.buttons["极大"].isSelected)
        XCTAssertTrue(app.buttons["左右分页"].isSelected)
    }

    func testSettingsControlsRemainReachableAtLargestDynamicType() {
        let app = launch(
            suite: "SettingsAccessibilityXXXL-\(UUID().uuidString)",
            resets: true,
            contentSizeCategory: "UICTContentSizeCategoryAccessibilityXXXL"
        )
        app.tabBars.buttons["设置"].tap()

        let navigationBar = app.navigationBars["设置"]
        XCTAssertTrue(navigationBar.waitForExistence(timeout: 3))
        XCTAssertLessThan(navigationBar.frame.height, 120)
        let fontScale = app.sliders["settings.fontScale"]
        let lineHeight = app.sliders["settings.lineHeight"]
        XCTAssertTrue(lineHeight.waitForExistence(timeout: 5))
        XCTAssertFalse(fontScale.frame.intersects(lineHeight.frame))
        app.swipeUp()
        let layout = app.segmentedControls["settings.layout"]
        XCTAssertTrue(layout.waitForExistence(timeout: 3))
        XCTAssertFalse(layout.frame.intersects(lineHeight.frame))
        app.swipeUp()
        XCTAssertTrue(app.sliders["settings.speechRate"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["settings.reset"].exists)
    }

    func testReaderSettingsDirectEditsCreatePersistentBookOverrideAndToggleCanClearIt() {
        let fixture = Bundle(for: Self.self).url(forResource: "minimal", withExtension: "epub")!
        let app = launch(
            suite: "ReaderSettingsAccessibility-\(UUID().uuidString)",
            resets: true,
            contentSizeCategory: "UICTContentSizeCategoryL",
            readerFixturePath: fixture.path
        )
        showReaderChrome(in: app)
        XCTAssertTrue(app.buttons["reader.settings"].waitForExistence(timeout: 8))
        app.buttons["reader.settings"].tap()

        let usesGlobal = app.switches["settings.useGlobal"]
        XCTAssertTrue(usesGlobal.waitForExistence(timeout: 3))
        XCTAssertEqual(usesGlobal.value as? String, "1")
        let fontScale = app.sliders["settings.fontScale"]
        fontScale.adjust(toNormalizedSliderPosition: 0.75)
        let savedFontScale = fontScale.value as? String
        app.buttons["上下滚动"].tap()
        expectation(for: NSPredicate(format: "value == '0'"), evaluatedWith: usesGlobal)
        waitForExpectations(timeout: 3)
        app.buttons["settings.done"].tap()
        showReaderChrome(in: app)
        XCTAssertTrue(app.buttons["reader.settings"].waitForExistence(timeout: 3))
        app.buttons["reader.settings"].tap()
        XCTAssertEqual(app.switches["settings.useGlobal"].value as? String, "0")
        XCTAssertTrue(app.buttons["上下滚动"].isSelected)
        XCTAssertEqual(app.sliders["settings.fontScale"].value as? String, savedFontScale)
        tapSwitch(app.switches["settings.useGlobal"])
        expectation(
            for: NSPredicate(format: "value == '1'"),
            evaluatedWith: app.switches["settings.useGlobal"]
        )
        waitForExpectations(timeout: 3)
        app.buttons["settings.done"].tap()
        showReaderChrome(in: app)
        app.buttons["reader.settings"].tap()
        XCTAssertEqual(app.switches["settings.useGlobal"].value as? String, "1")

        tapSwitch(app.switches["settings.useGlobal"])
        expectation(
            for: NSPredicate(format: "value == '0'"),
            evaluatedWith: app.switches["settings.useGlobal"]
        )
        waitForExpectations(timeout: 3)
    }

    func testReaderSheetsFollowAppFontSizeSetting() {
        let suite = "ReaderSheetsAppFontSize-\(UUID().uuidString)"
        var app = launch(
            suite: suite,
            resets: true,
            contentSizeCategory: "UICTContentSizeCategoryAccessibilityXXXL"
        )
        app.tabBars.buttons["设置"].tap()
        XCTAssertTrue(app.segmentedControls["settings.appFontSize"].waitForExistence(timeout: 5))
        app.buttons["小"].tap()
        app.terminate()

        let fixture = Bundle(for: Self.self).url(forResource: "minimal", withExtension: "epub")!
        app = launch(
            suite: suite,
            resets: false,
            contentSizeCategory: "UICTContentSizeCategoryAccessibilityXXXL",
            readerFixturePath: fixture.path
        )
        showReaderChrome(in: app)
        XCTAssertTrue(app.buttons["reader.settings"].waitForExistence(timeout: 8))
        app.buttons["reader.settings"].tap()

        let useGlobal = app.switches["settings.useGlobal"]
        XCTAssertTrue(useGlobal.waitForExistence(timeout: 3))
        XCTAssertLessThan(useGlobal.frame.height, 56)
        app.buttons["settings.done"].tap()

        showReaderChrome(in: app)
        app.buttons["reader.tableOfContents"].tap()
        let tocEntry = app.buttons["reader.toc.0"]
        XCTAssertTrue(tocEntry.waitForExistence(timeout: 3))
        XCTAssertLessThan(tocEntry.frame.height, 64)
    }

    private func launch(
        suite: String,
        resets: Bool,
        contentSizeCategory: String,
        readerFixturePath: String? = nil
    ) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-UIPreferredContentSizeCategoryName", contentSizeCategory]
        app.launchEnvironment["PUREVOICE_UI_TEST_SETTINGS_SUITE"] = suite
        app.launchEnvironment["PUREVOICE_UI_TEST_SETTINGS_RESET"] = resets ? "1" : "0"
        if let readerFixturePath {
            app.launchEnvironment["PUREVOICE_UI_TEST_READER_EPUB"] = readerFixturePath
        }
        app.launch()
        return app
    }

    private func tapSwitch(_ element: XCUIElement) {
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
    }

    private func showReaderChrome(in app: XCUIApplication) {
        if app.buttons["reader.listen"].exists || app.buttons["reader.back"].exists {
            return
        }
        if app.otherElements["reader.chrome"].exists {
            return
        }
        let hotZone = app.buttons["reader.contentTapArea"]
        if hotZone.waitForExistence(timeout: 3) {
            hotZone.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            return
        }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)).tap()
    }
}
