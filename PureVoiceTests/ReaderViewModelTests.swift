@preconcurrency import ReadiumShared
@preconcurrency import ReadiumNavigator
import UIKit
import XCTest
import WebKit
@testable import PureVoice

@MainActor
final class ReaderViewModelTests: XCTestCase {
    func testListenHereFindsVisibleCharacterInsideMultiPageParagraph() async throws {
        let text = (0..<1200).map { "word\($0)" }.joined(separator: " ") + "."
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 300, height: 200))
        let window = UIWindow(frame: webView.frame)
        window.rootViewController = UIViewController()
        window.rootViewController?.view.addSubview(webView)
        window.isHidden = false
        defer { window.isHidden = true; webView.navigationDelegate = nil }
        let loaded = expectation(description: "paginated fixture loaded")
        let observer = VisiblePageNavigationObserver { loaded.fulfill() }
        webView.navigationDelegate = observer
        webView.loadHTMLString("""
        <html><head><meta name="viewport" content="width=device-width, initial-scale=1">
        <style>html{width:300px;height:200px}body{margin:0;width:300px;height:200px;column-width:300px;column-gap:0;font:20px/24px serif}p{margin:0}</style></head>
        <body><p id="text">\(text)</p><script>
        window.readium={findFirstVisibleLocator:()=>({href:'story.xhtml',type:'application/xhtml+xml',locations:{cssSelector:'#text'}})};
        </script></body></html>
        """, baseURL: nil)
        await fulfillment(of: [loaded], timeout: 10)
        _ = try await webView.evaluateJavaScript("window.scrollTo(900,0)")
        let scrollX = try await webView.evaluateJavaScript("window.scrollX") as? Double ?? 0
        XCTAssertGreaterThan(scrollX, 0)
        let result = try await webView.evaluateJavaScript(VisiblePageSpeechLocator.script)
        let locator = try XCTUnwrap(try Locator(json: result))
        XCTAssertFalse(locator.text.before?.isEmpty ?? true)
        let checkpoint = (locator.text.before ?? "") + (locator.text.highlight ?? "") + (locator.text.after ?? "")
        XCTAssertTrue(text.contains(checkpoint))
        let context = SpeechResumeContext()
        context.arm(locator)
        let base = locator.copy(text: { $0 = .init(highlight: text) })
        let content = TextContentElement(locator: base, role: .body, segments: [.init(locator: base, text: text)])
        let trimmed = try XCTUnwrap(context.trim(content) as? TextContentElement)
        XCTAssertLessThan(trimmed.segments[0].text.count, text.count)
        XCTAssertTrue(trimmed.segments[0].text.hasPrefix(locator.text.highlight ?? ""))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("visible.epub")
        try await EPUBBuilder().build(chapters: [.init(index: 0, title: "Visible", body: text)],
                                      title: "Visible", language: "en-US", destinationURL: file)
        let opened = try await PublicationService().open(at: file)
        let chapter = try XCTUnwrap(opened.chapterIndex.locator(at: 0))
        let target = locator.copy(href: chapter.href, locations: {
            $0.otherLocations["cssSelector"] = "body > p:nth-child(2)"
        })
        context.arm(target)
        let iterator = try XCTUnwrap(opened.readiumPublication.content(from: target)?.iterator())
        let firstElement = try await iterator.next()
        let first = try XCTUnwrap(firstElement)
        let tokenized = try ReadiumSpeechService.makeTokenizerFactory(context: context)(nil)(first)
        let firstText = try XCTUnwrap(tokenized.first as? TextContentElement)
        XCTAssertTrue(firstText.segments[0].text.hasPrefix(locator.text.highlight ?? ""))
        XCTAssertLessThan(firstText.segments[0].text.count, text.count)
        withExtendedLifetime(observer) {}
    }

    func testBrowsingControlsUseProvidedAssetsAndLocalizedLabels() {
        XCTAssertNotNil(UIImage(named: "ReturnSpeechPosition"))
        XCTAssertNotNil(UIImage(named: "ListenFromPage"))
        XCTAssertEqual(AppStrings(language: .chinese).originalSpeechPosition, "原进度")
        XCTAssertEqual(AppStrings(language: .chinese).listenFromThisPage, "本页听")
        XCTAssertEqual(AppStrings(language: .english).listenFromThisPage, "Listen Here")
    }
    func testManualBrowsingIsNotPulledBackBySpeechAndCanResumeLatestFollow() async throws {
        let url = try copyFixture()
        let book = Book.fixture(canonicalFileURL: url)
        let model = ReaderViewModel(book: book, repository: InMemoryBookRepository(books: [book]))
        await model.open()
        let audio = makeLocator(href: "EPUB/chapter-1.xhtml", progression: 0.2)
        model.followListening(at: audio)
        model.beginManualBrowsing()
        let page = makeLocator(href: "EPUB/chapter-2.xhtml", progression: 0.4)
        model.receive(locator: page)
        let newerAudio = makeLocator(href: "EPUB/chapter-1.xhtml", progression: 0.6)
        model.followListening(at: newerAudio)
        XCTAssertFalse(model.isFollowingListening)
        XCTAssertEqual(model.currentLocator, page)
        XCTAssertNil(model.speechHighlightLocator)
        model.resumeListeningFollow()
        XCTAssertTrue(model.isFollowingListening)
        XCTAssertEqual(model.navigationRequest?.locator, newerAudio)
        XCTAssertEqual(model.speechHighlightLocator, newerAudio)
    }

    func testBrowsingDuringSpeechDoesNotPersistASecondProgress() async throws {
        let url = try copyFixture()
        let book = Book.fixture(canonicalFileURL: url)
        let repository = InMemoryBookRepository(books: [book])
        let model = ReaderViewModel(book: book, repository: repository)
        await model.open()
        model.followListening(at: makeLocator(href: "EPUB/chapter-1.xhtml", progression: 0.2))
        model.beginManualBrowsing()
        model.receive(locator: makeLocator(href: "EPUB/chapter-2.xhtml", progression: 0.8))
        _ = await model.flushProgress()
        let saved = await repository.book(id: book.id)
        XCTAssertNil(saved?.position)
    }

    func testDismissedListeningDoesNotCancelManualBrowsingButExplicitListenHereResumesFollow() async throws {
        let url = try copyFixture()
        let book = Book.fixture(canonicalFileURL: url)
        let model = ReaderViewModel(book: book, repository: InMemoryBookRepository(books: [book]))
        await model.open()
        let audio = makeLocator(href: "EPUB/chapter-1.xhtml", progression: 0.2)
        let page = makeLocator(href: "EPUB/chapter-2.xhtml", progression: 0.4)
        model.followListening(at: audio)
        model.beginManualBrowsing()
        model.receive(locator: page)
        model.returnFromListening(at: audio)
        XCTAssertEqual(model.currentLocator, page)
        XCTAssertFalse(model.isFollowingListening)
        model.followFromVisiblePage(page)
        XCTAssertTrue(model.isFollowingListening)
        XCTAssertEqual(model.latestListeningLocator, page)
        model.finishListeningFollow()
        XCTAssertNil(model.latestListeningLocator)
        XCTAssertEqual(model.currentLocator, page)
    }

    func testTwoFingerStrokeDistinguishesChapterSwipesAndNormalZ() {
        let z: [CGPoint] = [.init(x: 20, y: 20), .init(x: 80, y: 22), .init(x: 140, y: 20),
                            .init(x: 80, y: 65), .init(x: 20, y: 110), .init(x: 80, y: 112), .init(x: 140, y: 110)]
        XCTAssertEqual(ReadingGestureStroke.classify(z), .returnToLibrary)
        XCTAssertEqual(ReadingGestureStroke.classify(Array(z.reversed())), .returnToLibrary)
        XCTAssertEqual(ReadingGestureStroke.classify([.init(x: 140, y: 30), .init(x: 90, y: 35), .init(x: 20, y: 30)]), .nextChapter)
        XCTAssertEqual(ReadingGestureStroke.classify([.init(x: 20, y: 30), .init(x: 90, y: 35), .init(x: 140, y: 30)]), .previousChapter)
        XCTAssertNil(ReadingGestureStroke.classify([.zero, .init(x: 5, y: 8)]))
        XCTAssertNil(ReadingGestureStroke.classify([.zero, .init(x: 5, y: 180)]))
        XCTAssertNil(ReadingGestureStroke.classify([.zero, .init(x: 120, y: 0), .zero]))
        let mirroredZ = z.map { CGPoint(x: 160 - $0.x, y: $0.y) }
        XCTAssertNil(ReadingGestureStroke.classify(mirroredZ))
    }

    func testNonVoiceOverGesturePolicyNeverOverridesVoiceOverOrInactivePage() {
        XCTAssertTrue(ReadingGesturePolicy.isEnabled(isActive: true, isVoiceOverRunning: false))
        XCTAssertFalse(ReadingGesturePolicy.isEnabled(isActive: true, isVoiceOverRunning: true))
        XCTAssertFalse(ReadingGesturePolicy.isEnabled(isActive: false, isVoiceOverRunning: false))
    }

    func testChapterCandidatesIncludeNestedAnchorsAndDeduplicateContainerTargets() {
        let entries = ReaderViewModel.flatten([
            PublicationTOCItem(title: "Book", href: "story.xhtml#one", children: [
                PublicationTOCItem(title: "Chapter One", href: "story.xhtml#one"),
                PublicationTOCItem(title: "Chapter Two", href: "story.xhtml#two")
            ])
        ])
        XCTAssertEqual(PublicationReadingFilter.readableTopLevelChapters(in: entries).map(\.title),
                       ["Chapter One", "Chapter Two"])
    }
    func testChapterNavigationKeepsFragmentWhenManifestOnlyListsTheResource() async throws {
        let epub = try copyFixture()
        let publication = try await PublicationService().open(at: epub)
        let href = "EPUB/chapter-1.xhtml#section-1"
        let request = ReaderNavigationRequest(href: href)
        XCTAssertEqual(request.resolvedLink(in: publication.readiumPublication)?.href, href)
        XCTAssertEqual(request.resolvedLink(in: publication.readiumPublication)?.mediaType, .xhtml)
        XCTAssertTrue(request.reportsFailure)
    }
    nonisolated(unsafe) private var temporaryDirectory: URL!

    override func setUpWithError() throws {
        temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ReaderViewModelTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let temporaryDirectory {
            try? FileManager.default.removeItem(at: temporaryDirectory)
        }
        temporaryDirectory = nil
    }

    func testOpenRestoresSavedLocatorAndPublishesInitialChapterFocus() async throws {
        let epubURL = try copyFixture()
        let position = ReadingPosition(
            href: "EPUB/chapter-2.xhtml",
            locationsJSON: "{\"progression\":0.2,\"totalProgression\":0.7}",
            progression: 0.7
        )
        let book = Book.fixture(canonicalFileURL: epubURL, position: position)
        let viewModel = ReaderViewModel(book: book, repository: InMemoryBookRepository(books: [book]))

        await viewModel.open()

        XCTAssertEqual(viewModel.initialLocator?.href.string, "EPUB/chapter-2.xhtml")
        XCTAssertEqual(viewModel.chapterTitle, "第二章 继续")
        XCTAssertEqual(viewModel.chapterFocusGeneration, 1)
        XCTAssertNotNil(viewModel.openedPublication)
        XCTAssertTrue(viewModel.isReady)
    }

    func testInvalidSavedPositionIsIgnoredUntilNavigatorProvidesAValidReplacement() async throws {
        let epubURL = try copyFixture()
        let invalidPosition = ReadingPosition(
            href: "EPUB/missing.xhtml",
            locationsJSON: "{\"progression\":0.5}",
            progression: 0.5
        )
        let book = Book.fixture(canonicalFileURL: epubURL, position: invalidPosition)
        let repository = AtomicPositionBookRepository(book: book)
        let viewModel = ReaderViewModel(book: book, repository: repository, persistenceDelay: 60)

        await viewModel.open()

        XCTAssertNotNil(viewModel.openedPublication)
        XCTAssertNil(viewModel.initialLocator)
        XCTAssertEqual(viewModel.chapterTitle, "第一章 起点")
        XCTAssertEqual(viewModel.errorMessage, "上次阅读位置已失效，已从书首开始。")
        let openingUpdates = await repository.positionUpdates
        let openingPosition = await repository.currentBook.position
        XCTAssertEqual(openingUpdates, [])
        XCTAssertEqual(openingPosition, invalidPosition)

        viewModel.receive(locator: makeLocator(href: "EPUB/chapter-1.xhtml", progression: 0.25))
        let flushSucceeded = await viewModel.flushProgress()

        let updates = await repository.positionUpdates
        let persistedProgression = await repository.currentBook.position?.progression
        let replacement = try XCTUnwrap(updates.first ?? nil)
        XCTAssertTrue(flushSucceeded)
        XCTAssertEqual(updates.count, 1)
        XCTAssertEqual(replacement.href, "EPUB/chapter-1.xhtml")
        XCTAssertEqual(persistedProgression, 0.25)
    }

    func testLocatorChangesAreCoalescedUntilFlushAndPersistOnlyLatestPosition() async throws {
        let epubURL = try copyFixture()
        let book = Book.fixture(canonicalFileURL: epubURL)
        let repository = RecordingBookRepository(book: book)
        let viewModel = ReaderViewModel(
            book: book,
            repository: repository,
            persistenceDelay: 60
        )
        await viewModel.open()
        let first = makeLocator(href: "EPUB/chapter-1.xhtml", progression: 0.1)
        let latest = makeLocator(href: "EPUB/chapter-2.xhtml", progression: 0.8)

        viewModel.receive(locator: first)
        viewModel.receive(locator: latest)

        let saveCountBeforeFlush = await repository.saveCount
        XCTAssertEqual(saveCountBeforeFlush, 0)
        await viewModel.flushProgress()

        let saveCountAfterFlush = await repository.saveCount
        let persistedBook = await repository.savedBook
        XCTAssertEqual(saveCountAfterFlush, 1)
        let saved = try XCTUnwrap(persistedBook)
        XCTAssertEqual(saved.position?.href, "EPUB/chapter-2.xhtml")
        XCTAssertEqual(saved.position?.progression, 0.8)
    }

    func testSuccessfulProgressFlushDoesNotAutoRestoreReadingOnNextLaunch() async throws {
        let epubURL = try copyFixture()
        let book = Book.fixture(canonicalFileURL: epubURL)
        let suiteName = "ReaderViewModelTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let restorer = AppStateRestorer(defaults: defaults)
        let viewModel = ReaderViewModel(
            book: book,
            repository: RecordingBookRepository(book: book),
            appStateRestorer: restorer,
            persistenceDelay: 60
        )
        await viewModel.open()

        viewModel.receive(locator: makeLocator(href: "EPUB/chapter-2.xhtml", progression: 0.8))
        let didFlush = await viewModel.flushProgress()
        XCTAssertTrue(didFlush)

        XCTAssertNil(restorer.restoreLaunchState())
    }

    func testLatestProgressIsPersistedAutomaticallyAfterDebounceDelay() async throws {
        let epubURL = try copyFixture()
        let book = Book.fixture(canonicalFileURL: epubURL)
        let repository = RecordingBookRepository(book: book)
        let viewModel = ReaderViewModel(book: book, repository: repository, persistenceDelay: 0.03)
        await viewModel.open()

        viewModel.receive(locator: makeLocator(href: "EPUB/chapter-1.xhtml", progression: 0.2))
        viewModel.receive(locator: makeLocator(href: "EPUB/chapter-2.xhtml", progression: 0.75))
        try await Task.sleep(nanoseconds: 100_000_000)

        let saveCount = await repository.saveCount
        let savedBook = await repository.savedBook
        XCTAssertEqual(saveCount, 1)
        XCTAssertEqual(savedBook?.position?.href, "EPUB/chapter-2.xhtml")
        XCTAssertEqual(savedBook?.position?.progression, 0.75)
    }

    func testFlushSerializesInFlightSaveAndDrainsLatestLocator() async throws {
        let epubURL = try copyFixture()
        let book = Book.fixture(canonicalFileURL: epubURL)
        let repository = ControlledSaveBookRepository(book: book, outcomes: [.success, .success])
        let viewModel = ReaderViewModel(book: book, repository: repository, persistenceDelay: 60)
        await viewModel.open()

        viewModel.receive(locator: makeLocator(href: "EPUB/chapter-1.xhtml", progression: 0.2))
        let firstFlush = Task { await viewModel.flushProgress() }
        await repository.waitUntilSaveStarts(1)

        viewModel.receive(locator: makeLocator(href: "EPUB/chapter-2.xhtml", progression: 0.8))
        let joinedFlush = Task { await viewModel.flushProgress() }
        for _ in 0..<20 { await Task.yield() }

        let startsWhileFirstIsBlocked = await repository.startedCount
        let maximumConcurrency = await repository.maximumConcurrentSaveCount
        XCTAssertEqual(startsWhileFirstIsBlocked, 1)
        XCTAssertEqual(maximumConcurrency, 1)

        await repository.releaseNextSave()
        await repository.waitUntilSaveStarts(2)
        await repository.releaseNextSave()
        await firstFlush.value
        await joinedFlush.value

        let savedProgressions = await repository.savedBooks.compactMap { $0.position?.progression }
        let finalMaximumConcurrency = await repository.maximumConcurrentSaveCount
        XCTAssertEqual(savedProgressions, [0.2, 0.8])
        XCTAssertEqual(finalMaximumConcurrency, 1)
    }

    func testFailedOldSaveDoesNotOverwriteNewerPendingLocator() async throws {
        let epubURL = try copyFixture()
        let book = Book.fixture(canonicalFileURL: epubURL)
        let repository = ControlledSaveBookRepository(book: book, outcomes: [.failure, .success])
        let viewModel = ReaderViewModel(book: book, repository: repository, persistenceDelay: 60)
        await viewModel.open()

        viewModel.receive(locator: makeLocator(href: "EPUB/chapter-1.xhtml", progression: 0.2))
        let failedFlush = Task { await viewModel.flushProgress() }
        await repository.waitUntilSaveStarts(1)
        viewModel.receive(locator: makeLocator(href: "EPUB/chapter-2.xhtml", progression: 0.85))
        await repository.releaseNextSave()
        await failedFlush.value

        let retry = Task { await viewModel.flushProgress() }
        await repository.waitUntilSaveStarts(2)
        await repository.releaseNextSave()
        await retry.value

        let attemptedProgressions = await repository.attemptedBooks.compactMap { $0.position?.progression }
        let savedProgressions = await repository.savedBooks.compactMap { $0.position?.progression }
        XCTAssertEqual(attemptedProgressions, [0.2, 0.85])
        XCTAssertEqual(savedProgressions, [0.85])
    }

    func testFailedSaveWithoutNewLocatorRemainsPendingForRetry() async throws {
        let epubURL = try copyFixture()
        let book = Book.fixture(canonicalFileURL: epubURL)
        let repository = ControlledSaveBookRepository(book: book, outcomes: [.failure, .success])
        let viewModel = ReaderViewModel(book: book, repository: repository, persistenceDelay: 60)
        await viewModel.open()

        viewModel.receive(locator: makeLocator(href: "EPUB/chapter-1.xhtml", progression: 0.4))
        let failedFlush = Task { await viewModel.flushProgress() }
        await repository.waitUntilSaveStarts(1)
        await repository.releaseNextSave()
        await failedFlush.value

        let retry = Task { await viewModel.flushProgress() }
        await repository.waitUntilSaveStarts(2)
        await repository.releaseNextSave()
        await retry.value

        let attemptedProgressions = await repository.attemptedBooks.compactMap { $0.position?.progression }
        let savedProgressions = await repository.savedBooks.compactMap { $0.position?.progression }
        XCTAssertEqual(attemptedProgressions, [0.4, 0.4])
        XCTAssertEqual(savedProgressions, [0.4])
    }

    func testFlushOutcomeStaysFailedUntilPendingPositionIsRetriedSuccessfully() async throws {
        let epubURL = try copyFixture()
        let book = Book.fixture(canonicalFileURL: epubURL)
        let repository = ControlledSaveBookRepository(book: book, outcomes: [.failure, .success])
        let viewModel = ReaderViewModel(book: book, repository: repository, persistenceDelay: 60)
        await viewModel.open()
        viewModel.receive(locator: makeLocator(href: "EPUB/chapter-1.xhtml", progression: 0.45))

        let firstFlush = Task { await viewModel.flushProgress() }
        await repository.waitUntilSaveStarts(1)
        await repository.releaseNextSave()
        let firstOutcome = await firstFlush.value

        let retryFlush = Task { await viewModel.flushProgress() }
        await repository.waitUntilSaveStarts(2)
        await repository.releaseNextSave()
        let retryOutcome = await retryFlush.value

        XCTAssertFalse(firstOutcome)
        XCTAssertTrue(retryOutcome)
    }

    func testProgressUpdateDoesNotRollbackBookFieldsChangedWhileReading() async throws {
        let epubURL = try copyFixture()
        let openedBook = Book.fixture(
            title: "打开时书名",
            canonicalFileURL: epubURL,
            lastOpenedAt: Date(timeIntervalSince1970: 10)
        )
        let repository = AtomicPositionBookRepository(book: openedBook)
        let viewModel = ReaderViewModel(book: openedBook, repository: repository, persistenceDelay: 60)
        await viewModel.open()
        var editedBook = openedBook
        editedBook.title = "阅读期间重命名"
        editedBook.lastOpenedAt = Date(timeIntervalSince1970: 99)
        await repository.replace(with: editedBook)

        viewModel.receive(locator: makeLocator(href: "EPUB/chapter-2.xhtml", progression: 0.9))
        let outcome = await viewModel.flushProgress()

        let persisted = await repository.currentBook
        XCTAssertTrue(outcome)
        XCTAssertEqual(persisted.title, "阅读期间重命名")
        XCTAssertEqual(persisted.lastOpenedAt, Date(timeIntervalSince1970: 99))
        XCTAssertEqual(persisted.position?.progression, 0.9)
    }

    func testChapterFocusChangesOncePerChapterRatherThanForEveryProgressUpdate() async throws {
        let epubURL = try copyFixture()
        let book = Book.fixture(canonicalFileURL: epubURL)
        let viewModel = ReaderViewModel(book: book, repository: InMemoryBookRepository(books: [book]))
        await viewModel.open()
        let openingGeneration = viewModel.chapterFocusGeneration

        viewModel.receive(locator: makeLocator(href: "EPUB/chapter-1.xhtml", progression: 0.2))
        viewModel.receive(locator: makeLocator(href: "EPUB/chapter-1.xhtml", progression: 0.4))
        XCTAssertEqual(viewModel.chapterFocusGeneration, openingGeneration)

        viewModel.receive(locator: makeLocator(href: "EPUB/chapter-2.xhtml", progression: 0.6))
        XCTAssertEqual(viewModel.chapterTitle, "第二章 继续")
        XCTAssertEqual(viewModel.chapterFocusGeneration, openingGeneration + 1)
    }

    func testListeningLocatorCreatesPreciseReaderNavigationRequest() async throws {
        let epubURL = try copyFixture()
        let book = Book.fixture(canonicalFileURL: epubURL)
        let viewModel = ReaderViewModel(book: book, repository: InMemoryBookRepository(books: [book]))
        await viewModel.open()
        let locator = makeLocator(href: "EPUB/chapter-2.xhtml", progression: 0.64)

        viewModel.returnFromListening(at: locator)

        XCTAssertEqual(viewModel.navigationRequest?.locator, locator)
        XCTAssertFalse(viewModel.navigationRequest?.reportsFailure ?? true)
        XCTAssertEqual(viewModel.currentLocator, locator)
    }

    func testFollowingListeningLocatorCreatesNavigationAndSpeechHighlight() async throws {
        let epubURL = try copyFixture()
        let book = Book.fixture(canonicalFileURL: epubURL)
        let viewModel = ReaderViewModel(book: book, repository: InMemoryBookRepository(books: [book]))
        await viewModel.open()
        let locator = makeLocator(href: "EPUB/chapter-2.xhtml", progression: 0.64)

        viewModel.followListening(at: locator)

        XCTAssertEqual(viewModel.navigationRequest?.locator, locator)
        XCTAssertFalse(viewModel.navigationRequest?.reportsFailure ?? true)
        XCTAssertEqual(viewModel.speechHighlightLocator, locator)
    }

    func testFollowingUnrelatedListeningLocatorIsIgnoredWithoutAlert() async throws {
        let epubURL = try copyFixture()
        let book = Book.fixture(canonicalFileURL: epubURL)
        let viewModel = ReaderViewModel(book: book, repository: InMemoryBookRepository(books: [book]))
        await viewModel.open()
        let locator = makeLocator(href: "EPUB/missing.xhtml", progression: 0.64)

        viewModel.followListening(at: locator)

        XCTAssertNil(viewModel.errorMessage)
        XCTAssertNil(viewModel.navigationRequest)
        XCTAssertNil(viewModel.speechHighlightLocator)
    }

    func testTableOfContentsIsFlattenedAndSelectionCreatesNavigationRequest() async throws {
        let epubURL = try copyFixture()
        let book = Book.fixture(canonicalFileURL: epubURL)
        let viewModel = ReaderViewModel(book: book, repository: InMemoryBookRepository(books: [book]))
        await viewModel.open()

        XCTAssertEqual(viewModel.tableOfContents.map(\.title), ["第一章 起点", "第一节", "第二章 继续"])
        XCTAssertEqual(viewModel.tableOfContents.map(\.level), [0, 1, 0])

        viewModel.isTableOfContentsPresented = true
        viewModel.selectChapter(viewModel.tableOfContents[2])

        XCTAssertEqual(viewModel.navigationRequest?.href, "EPUB/chapter-2.xhtml")
        XCTAssertTrue(viewModel.navigationRequest?.reportsFailure ?? false)
        XCTAssertFalse(viewModel.isTableOfContentsPresented)
        XCTAssertNil(viewModel.errorMessage)
    }

    func testAccessibilityChapterNavigationMovesBetweenAdjacentChapters() async throws {
        let epubURL = try copyFixture()
        let book = Book.fixture(canonicalFileURL: epubURL)
        let viewModel = ReaderViewModel(book: book, repository: InMemoryBookRepository(books: [book]))
        await viewModel.open()
        viewModel.receive(locator: makeLocator(href: "EPUB/chapter-1.xhtml", progression: 0.2))

        let next = viewModel.navigateAdjacentChapter(.next)

        XCTAssertEqual(next, .moved(title: "第一节"))
        XCTAssertEqual(viewModel.navigationRequest?.href, "EPUB/chapter-1.xhtml#section-1")
        XCTAssertNotNil(viewModel.navigationRequest?.locator?.locations.cssSelector)

        let previous = viewModel.navigateAdjacentChapter(.previous)

        XCTAssertEqual(previous, .moved(title: "第一章 起点"))
        XCTAssertEqual(viewModel.navigationRequest?.href, "EPUB/chapter-1.xhtml")
    }

    func testAccessibilityChapterNavigationSkipsNavigationResourcesFromTableOfContents() async throws {
        let entries = ReaderViewModel.flatten([
            PublicationTOCItem(title: "目录", href: "EPUB/nav.xhtml"),
            PublicationTOCItem(title: "第一章 正文", href: "EPUB/chapter-1.xhtml"),
            PublicationTOCItem(title: "第二章 继续", href: "EPUB/chapter-2.xhtml")
        ])

        let chapters = PublicationReadingFilter.readableTopLevelChapters(in: entries)

        XCTAssertEqual(chapters.map(\.title), ["第一章 正文", "第二章 继续"])
    }

    func testAccessibilityChapterNavigationSkipsGeneratedHtmlTableOfContentsEntry() {
        let entries = ReaderViewModel.flatten([
            PublicationTOCItem(title: "目录", href: "OEBPS/text00000.html"),
            PublicationTOCItem(title: "序", href: "OEBPS/text00001.html#title"),
            PublicationTOCItem(title: "第一章 渭城有雨，少年有侍", href: "OEBPS/text00003.html#title")
        ])

        let chapters = PublicationReadingFilter.readableTopLevelChapters(in: entries)

        XCTAssertEqual(chapters.map(\.title), ["序", "第一章 渭城有雨，少年有侍"])
    }

    func testNavigationResourceHREFsIncludeGeneratedHtmlTableOfContentsEntry() {
        let entries = ReaderViewModel.flatten([
            PublicationTOCItem(title: "目录", href: "OEBPS/text00000.html"),
            PublicationTOCItem(title: "序", href: "OEBPS/text00001.html#title")
        ])

        let resources = PublicationReadingFilter.navigationResourceHREFs(in: entries)

        XCTAssertEqual(resources, ["OEBPS/text00000.html"])
    }

    func testAccessibilityNextChapterFromNavigationResourceStartsAtFirstReadableChapter() {
        let chapters = ReaderViewModel.flatten([
            PublicationTOCItem(title: "目录", href: "EPUB/nav.xhtml"),
            PublicationTOCItem(title: "第一章 正文", href: "EPUB/chapter-1.xhtml"),
            PublicationTOCItem(title: "第二章 继续", href: "EPUB/chapter-2.xhtml")
        ])

        let targetIndex = PublicationReadingFilter.targetChapterIndex(
            for: .next,
            currentResource: "EPUB/nav.xhtml",
            in: PublicationReadingFilter.readableTopLevelChapters(in: chapters)
        )

        XCTAssertEqual(targetIndex, 0)
    }

    func testAccessibilityNextChapterMatchesReadingOrderResourceWithTocRelativeHREF() {
        let chapters = ReaderViewModel.flatten([
            PublicationTOCItem(title: "目录", href: "text00000.html"),
            PublicationTOCItem(title: "序", href: "text00001.html#title"),
            PublicationTOCItem(title: "第一章 正文", href: "text00002.html#title")
        ])

        let targetIndex = PublicationReadingFilter.targetChapterIndex(
            for: .next,
            currentResource: "OEBPS/text00001.html",
            in: PublicationReadingFilter.readableTopLevelChapters(in: chapters)
        )

        XCTAssertEqual(targetIndex, 1)
    }

    func testAccessibilityChapterNavigationReportsBoundaryWithoutAlert() async throws {
        let epubURL = try copyFixture()
        let book = Book.fixture(canonicalFileURL: epubURL)
        let viewModel = ReaderViewModel(book: book, repository: InMemoryBookRepository(books: [book]))
        await viewModel.open()
        viewModel.receive(locator: makeLocator(href: "EPUB/chapter-1.xhtml", progression: 0.2))

        let previous = viewModel.navigateAdjacentChapter(.previous)

        XCTAssertEqual(previous, .boundary(message: "已经是第一章"))
        XCTAssertNil(viewModel.errorMessage)
    }

    func testFlattenedTableOfContentsUsesTreePathForDuplicateHREFIdentity() {
        let entries = ReaderViewModel.flatten([
            PublicationTOCItem(title: "镜像一", href: "same.xhtml"),
            PublicationTOCItem(title: "镜像二", href: "same.xhtml")
        ])

        XCTAssertEqual(entries.map(\.id), ["0", "1"])
        XCTAssertEqual(Set(entries.map(\.id)).count, 2)
        XCTAssertEqual(entries.map(\.href), ["same.xhtml", "same.xhtml"])
    }

    func testHelpGestureGuideIncludesCoreVoiceOverGesturesInBothLanguages() {
        for language in [EffectiveAppLanguage.chinese, .english] {
            let entries = HelpGestureGuide.entries(strings: AppStrings(language: language))
            let gestures = entries.map(\.gesture)

            XCTAssertTrue(gestures.contains(AppStrings(language: language).magicTapGesture))
            XCTAssertTrue(gestures.contains(AppStrings(language: language).threeFingerLeftGesture))
            XCTAssertTrue(gestures.contains(AppStrings(language: language).threeFingerRightGesture))
            XCTAssertTrue(gestures.contains(AppStrings(language: language).threeFingerUpDownGesture))
            let scroll = entries.first { $0.id == "reader-scroll" }
            XCTAssertEqual(scroll?.title, AppStrings(language: language).verticalScrollHelpTitle)
            XCTAssertFalse(entries.contains { $0.id == "reader-speech-rate" })
            XCTAssertNotNil(entries.first { $0.id == "reader-speech-rate-rotor" })
            XCTAssertTrue(gestures.contains(AppStrings(language: language).scrubGesture))
            XCTAssertTrue(entries.allSatisfy { !$0.title.isEmpty && !$0.description.isEmpty })
        }
    }

    func testUnifiedPreferencesMapToReadiumPreferences() {
        let preferences = ReaderPreferences(
            fontFamily: .serif,
            fontScale: 1.25,
            lineHeight: 1.7,
            theme: .sepia,
            layout: .scroll
        ).epubPreferences(dynamicTypeCategory: .large, usesDarkSystemTheme: false)

        XCTAssertEqual(preferences.fontFamily, .serif)
        XCTAssertEqual(preferences.fontSize, 1.25)
        XCTAssertEqual(preferences.lineHeight, 1.7)
        XCTAssertEqual(preferences.scroll, true)
        XCTAssertEqual(preferences.verticalText, false)
        XCTAssertEqual(preferences.theme, .sepia)
    }

    func testChapterHeadingLabelUsesSingleLineTailTruncation() {
        let label = UILabel()

        ChapterHeadingLabelStyle.apply(to: label)

        XCTAssertEqual(label.numberOfLines, 1)
        XCTAssertEqual(label.lineBreakMode, .byTruncatingTail)
        XCTAssertEqual(label.textAlignment, .center)
        XCTAssertEqual(label.backgroundColor, .clear)
        XCTAssertFalse(label.isOpaque)
    }

    private func makeLocator(href: String, progression: Double) -> Locator {
        Locator(
            href: AnyURL(string: href)!,
            mediaType: .xhtml,
            locations: .init(progression: progression, totalProgression: progression)
        )
    }

    private func copyFixture() throws -> URL {
        let source = Bundle(for: Self.self).url(forResource: "minimal", withExtension: "epub")!
        let destination = temporaryDirectory.appendingPathComponent("minimal.epub")
        try FileManager.default.copyItem(at: source, to: destination)
        return destination
    }
}

@MainActor
private final class VisiblePageNavigationObserver: NSObject, WKNavigationDelegate {
    let onLoad: () -> Void
    init(onLoad: @escaping () -> Void) { self.onLoad = onLoad }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { onLoad() }
}

private actor RecordingBookRepository: BookRepository {
    private(set) var savedBook: Book?
    private(set) var saveCount = 0
    private var bookValue: Book

    init(book: Book) {
        bookValue = book
    }

    func allBooks() -> [Book] { [bookValue] }
    func recentBooks(limit: Int) -> [Book] { limit > 0 ? [bookValue] : [] }
    func book(id: UUID) -> Book? { id == bookValue.id ? bookValue : nil }

    func save(_ book: Book) {
        bookValue = book
        savedBook = book
        saveCount += 1
    }

    func updatePosition(id: UUID, position: ReadingPosition?) {
        guard bookValue.id == id else { return }
        bookValue.position = position
        savedBook = bookValue
        saveCount += 1
    }

    func delete(id: UUID) {}
}

private actor ControlledSaveBookRepository: BookRepository {
    enum Outcome {
        case success
        case failure
    }

    private var bookValue: Book
    private var outcomes: [Outcome]
    private var activeSaveCount = 0
    private(set) var maximumConcurrentSaveCount = 0
    private(set) var attemptedBooks: [Book] = []
    private(set) var savedBooks: [Book] = []
    private var saveContinuations: [CheckedContinuation<Void, Never>] = []
    private var startWaiters: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []

    var startedCount: Int { attemptedBooks.count }

    init(book: Book, outcomes: [Outcome]) {
        bookValue = book
        self.outcomes = outcomes
    }

    func allBooks() -> [Book] { [bookValue] }
    func recentBooks(limit: Int) -> [Book] { limit > 0 ? [bookValue] : [] }
    func book(id: UUID) -> Book? { id == bookValue.id ? bookValue : nil }

    func save(_ book: Book) async throws {
        attemptedBooks.append(book)
        activeSaveCount += 1
        maximumConcurrentSaveCount = max(maximumConcurrentSaveCount, activeSaveCount)
        resumeSatisfiedStartWaiters()

        await withCheckedContinuation { continuation in
            saveContinuations.append(continuation)
        }

        activeSaveCount -= 1
        let outcome = outcomes.isEmpty ? Outcome.success : outcomes.removeFirst()
        switch outcome {
        case .success:
            bookValue = book
            savedBooks.append(book)
        case .failure:
            throw ControlledSaveError.expected
        }
    }

    func updatePosition(id: UUID, position: ReadingPosition?) async throws {
        guard bookValue.id == id else { return }
        var updatedBook = bookValue
        updatedBook.position = position
        try await save(updatedBook)
    }

    func delete(id: UUID) {}

    func waitUntilSaveStarts(_ count: Int) async {
        guard attemptedBooks.count < count else { return }
        await withCheckedContinuation { continuation in
            startWaiters.append((count, continuation))
        }
    }

    func releaseNextSave() {
        guard !saveContinuations.isEmpty else { return }
        saveContinuations.removeFirst().resume()
    }

    private func resumeSatisfiedStartWaiters() {
        let satisfied = startWaiters.filter { attemptedBooks.count >= $0.count }
        startWaiters.removeAll { attemptedBooks.count >= $0.count }
        satisfied.forEach { $0.continuation.resume() }
    }
}

private enum ControlledSaveError: Error {
    case expected
}

private actor AtomicPositionBookRepository: BookRepository {
    private(set) var currentBook: Book
    private(set) var positionUpdates: [ReadingPosition?] = []

    init(book: Book) { currentBook = book }
    func allBooks() -> [Book] { [currentBook] }
    func recentBooks(limit: Int) -> [Book] { limit > 0 ? [currentBook] : [] }
    func book(id: UUID) -> Book? { id == currentBook.id ? currentBook : nil }
    func save(_ book: Book) { currentBook = book }
    func updatePosition(id: UUID, position: ReadingPosition?) {
        guard currentBook.id == id else { return }
        positionUpdates.append(position)
        currentBook.position = position
    }
    func delete(id: UUID) {}
    func replace(with book: Book) { currentBook = book }
}
