import XCTest

@MainActor
final class AppLaunchUITests: XCTestCase {
    func testBookstoreCategoryTilesAndFixedTitle() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchEnvironment["PUREVOICE_UI_TEST_SETTINGS_SUITE"] = UUID().uuidString
        app.launchEnvironment["PUREVOICE_UI_TEST_SETTINGS_RESET"] = "1"
        app.launchEnvironment["PUREVOICE_UI_TEST_BOOKSTORE_SUITE"] = UUID().uuidString
        app.launchEnvironment["PUREVOICE_UI_TEST_BOOKSTORE_RESET"] = "1"
        app.launch()
        let tab = app.tabBars.buttons["Bookstore"]
        XCTAssertTrue(tab.waitForExistence(timeout: 10)); tab.tap()
        let first = app.otherElements["bookstore.category.classics"]
        let fourth = app.otherElements["bookstore.category.adventure"]
        XCTAssertTrue(first.waitForExistence(timeout: 30))
        XCTAssertEqual(first.frame.minY, fourth.frame.minY, accuracy: 2)
        let home = XCTAttachment(screenshot: app.screenshot())
        home.name = "Bookstore-Category-Tiles"; home.lifetime = .keepAlways; add(home)
        let title = app.navigationBars["Bookstore"].staticTexts["Bookstore"]
        let initial = title.frame
        app.swipeUp()
        XCTAssertEqual(title.frame.height, initial.height, accuracy: 2)
        XCTAssertEqual(title.frame.minY, initial.minY, accuracy: 2)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Bookstore-Fixed-Header-Two-Column-Picks"; shot.lifetime = .keepAlways; add(shot)
    }
    func testBookstoreDetailSupportsBothLanguagesAndAllAppFontSizes() {
        for language in ["en", "zh-Hans"] {
            for size in 0..<4 {
                let app = XCUIApplication()
                let suite = UUID().uuidString
                app.launchArguments = ["-uiTesting", "-AppleLanguages", "(\(language))", "-AppleLocale", language == "en" ? "en_US" : "zh_CN",
                    "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL", "-debug.simulatorFreeAccess", "YES"]
                app.launchEnvironment["PUREVOICE_UI_TEST_SETTINGS_SUITE"] = "BookstoreLayout-\(suite)"
                app.launchEnvironment["PUREVOICE_UI_TEST_SETTINGS_RESET"] = "1"
                app.launchEnvironment["PUREVOICE_UI_TEST_BOOKSTORE_SUITE"] = suite
                app.launchEnvironment["PUREVOICE_UI_TEST_BOOKSTORE_RESET"] = "1"
                app.launch()
                let settings = app.tabBars.buttons[language == "en" ? "Settings" : "设置"]
                XCTAssertTrue(settings.waitForExistence(timeout: 10)); settings.tap()
                let sizes = app.segmentedControls["settings.appFontSize"]
                XCTAssertTrue(sizes.waitForExistence(timeout: 5)); sizes.buttons.element(boundBy: size).tap()
                app.tabBars.buttons[language == "en" ? "Bookstore" : "书城"].tap()
                let search = app.searchFields.firstMatch
                XCTAssertTrue(search.waitForExistence(timeout: 5)); search.tap(); search.typeText("Pride")
                let book = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Pride and Prejudice")).firstMatch
                XCTAssertTrue(book.waitForExistence(timeout: 30)); book.tap()
                XCTAssertTrue(app.navigationBars[language == "en" ? "Book Details" : "书籍详情"].waitForExistence(timeout: 5))
                let add = app.buttons["bookstore.add"]
                XCTAssertTrue(add.isHittable)
                XCTAssertLessThanOrEqual(add.frame.maxY, app.frame.maxY)
                XCTAssertGreaterThanOrEqual(add.frame.minX, app.frame.minX)
                XCTAssertLessThanOrEqual(add.frame.maxX, app.frame.maxX)
                XCTAssertFalse(app.tabBars.firstMatch.isHittable)
                let attachment = XCTAttachment(screenshot: app.screenshot())
                attachment.name = "Bookstore-\(language)-font-\(size)"
                attachment.lifetime = .keepAlways; self.add(attachment)
                app.terminate()
            }
        }
    }
    func testTestBookstoreSearchDetailAndReturnPreserveSearch() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
            "-debug.simulatorFreeAccess", "YES"]
        app.launchEnvironment["PUREVOICE_UI_TEST_SETTINGS_SUITE"] = "BookstoreBrowseUITests-\(UUID().uuidString)"
        app.launchEnvironment["PUREVOICE_UI_TEST_SETTINGS_RESET"] = "1"
        app.launchEnvironment["PUREVOICE_UI_TEST_BOOKSTORE_SUITE"] = UUID().uuidString
        app.launchEnvironment["PUREVOICE_UI_TEST_BOOKSTORE_RESET"] = "1"
        app.launch()
        let decline = app.buttons["analytics.consent.decline"]
        if decline.waitForExistence(timeout: 3) { decline.tap() }
        let tab = app.tabBars.buttons["Bookstore"]
        XCTAssertTrue(tab.waitForExistence(timeout: 10))
        tab.tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap(); search.typeText("Pride")
        let book = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Pride and Prejudice, Jane Austen")).firstMatch
        XCTAssertTrue(book.waitForExistence(timeout: 30))
        book.tap()
        XCTAssertTrue(app.navigationBars["Book Details"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.tabBars.firstMatch.isHittable)
        XCTAssertLessThan(app.staticTexts["bookstore.detail.title"].frame.height, 120)
        XCTAssertTrue(app.buttons["bookstore.add"].exists)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Bookstore-English-Detail"
        attachment.lifetime = .keepAlways
        add(attachment)
        app.buttons["Back to Bookstore"].tap()
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        XCTAssertEqual(search.value as? String, "Pride")
    }

    func testBookstoreDownloadsIntoIsolatedLibraryAndSurvivesRelaunch() {
        let app = XCUIApplication()
        let suite = UUID().uuidString
        app.launchArguments = ["-uiTesting", "-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-debug.simulatorFreeAccess", "YES"]
        app.launchEnvironment["PUREVOICE_UI_TEST_SETTINGS_SUITE"] = "BookstoreDownloadUI-\(suite)"
        app.launchEnvironment["PUREVOICE_UI_TEST_SETTINGS_RESET"] = "1"
        app.launchEnvironment["PUREVOICE_UI_TEST_BOOKSTORE_SUITE"] = suite
        app.launchEnvironment["PUREVOICE_UI_TEST_BOOKSTORE_RESET"] = "1"
        app.launch()
        let tab = app.tabBars.buttons["Bookstore"]
        XCTAssertTrue(tab.waitForExistence(timeout: 10)); tab.tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5)); search.tap(); search.typeText("Pride")
        let book = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Pride and Prejudice, Jane Austen")).firstMatch
        XCTAssertTrue(book.waitForExistence(timeout: 30)); book.tap()
        let addButton = app.buttons["bookstore.add"]
        XCTAssertTrue(addButton.waitForExistence(timeout: 5)); addButton.tap()
        let read = app.buttons["bookstore.read"]
        XCTAssertTrue(read.waitForExistence(timeout: 90))
        XCTAssertTrue(app.buttons["bookstore.listen"].exists)
        app.buttons["Back to Bookstore"].tap()
        app.tabBars.buttons["Library"].tap()
        let shelf = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Pride and Prejudice")).firstMatch
        XCTAssertTrue(shelf.waitForExistence(timeout: 10))
        app.terminate()
        app.launchEnvironment["PUREVOICE_UI_TEST_BOOKSTORE_RESET"] = "0"
        app.launchEnvironment["PUREVOICE_UI_TEST_SETTINGS_RESET"] = "0"
        app.launch()
        XCTAssertTrue(shelf.waitForExistence(timeout: 10))
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Bookstore-Downloaded-Library-Relaunch"
        attachment.lifetime = .keepAlways; add(attachment)
    }
    func testFixedTabsAreVisible() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting"]
        app.launch()

        XCTAssertTrue(app.tabBars.buttons["书架"].exists)
        XCTAssertTrue(app.tabBars.buttons["导入"].exists)
        XCTAssertTrue(app.tabBars.buttons["设置"].exists)
        XCTAssertFalse(app.tabBars.buttons["听书"].exists)
        XCTAssertTrue(app.staticTexts["简声"].exists)
        XCTAssertFalse(app.navigationBars["我的书架"].exists)
    }
}
