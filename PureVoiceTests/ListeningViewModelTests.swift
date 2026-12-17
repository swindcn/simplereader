@preconcurrency import ReadiumShared
import XCTest
import AVFoundation
import UIKit
@preconcurrency import ReadiumNavigator
@testable import PureVoice

@MainActor
final class ListeningViewModelTests: XCTestCase {
    func testListeningSentencePreviewLimitsLongText() {
        let exact = String(repeating: "书", count: 120)
        XCTAssertEqual(ListeningViewModel.sentencePreview(exact), exact)
        XCTAssertEqual(ListeningViewModel.sentencePreview(exact + "页"), String(exact.prefix(119)) + "…")
        let words = String(repeating: "Chapter ", count: 14)
        XCTAssertEqual(ListeningViewModel.sentencePreview(words + "expectations"), String(words.dropLast()) + "…")
    }

    func testVisibleCharacterCheckpointFindsLatePositionInLongParagraph() throws {
        let text = (0..<10_000).map { "itemA\($0) " }.joined()
        let needle = try XCTUnwrap(text.range(of: "A9999"))
        let before = String(text[..<needle.lowerBound].suffix(24))
        let afterStart = text.index(after: needle.lowerBound)
        let after = String(text[afterStart...].prefix(24))
        let locator = Locator(href: AnyURL(string: "story.xhtml")!, mediaType: .xhtml,
                              text: .init(highlight: text))
        let target = locator.copy(text: { $0 = .init(after: after, before: before, highlight: "A") })
        let context = SpeechResumeContext()
        context.arm(target)
        let content = TextContentElement(locator: locator, role: .body, segments: [.init(locator: locator, text: text)])
        let trimmed = try XCTUnwrap(context.trim(content) as? TextContentElement)
        XCTAssertEqual(trimmed.segments.first?.text, "A9999 ")
    }

    func testSystemSpeechRapidRestartsKeepNewestPageAndContinueAfterPause() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("restart.epub")
        try await EPUBBuilder().build(chapters: [
            .init(index: 0, title: "One", body: "The first chapter has a quiet garden and a long winding road."),
            .init(index: 1, title: "Two", body: "The second chapter follows a traveler through the mountains and the forest.")
        ], title: "Restart fixture", language: "en-US", destinationURL: file)
        let opened = try await PublicationService().open(at: file)
        let service = try XCTUnwrap(ReadiumSpeechService(publication: opened))
        defer { service.stop() }
        let one = try XCTUnwrap(opened.chapterIndex.locator(at: 0))
        let two = try XCTUnwrap(opened.chapterIndex.locator(at: 1))
        for index in 0..<20 {
            service.start(from: index.isMultiple(of: 2) ? one : two)
            await Task.yield()
        }
        service.start(from: two)
        let deadline = Date().addingTimeInterval(15)
        var receivedWord = false
        while Date() < deadline {
            if let utterance = service.state.utterance,
               utterance.locator.href == two.href, let word = utterance.locator.text.highlight,
               !word.isEmpty, word.count < utterance.text.count { receivedWord = true; break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTAssertTrue(receivedWord)
        service.pause()
        XCTAssertEqual(service.state.utterance?.locator.href, two.href)
        XCTAssertFalse(service.state.isPlaybackRequested)
        service.resume()
        XCTAssertTrue(service.state.isPlaybackRequested)
    }

    func testSerializedSpeechIgnoresOldWordCallbacksAfterRestartAndPause() async throws {
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "minimal", withExtension: "epub"))
        let opened = try await PublicationService().open(at: fixture)
        let engine = ControlledPublicationSpeechEngine()
        let context = SpeechResumeContext()
        let player = SerializedPublicationSpeechPlayer(publication: opened.readiumPublication,
            defaultLanguage: Language(code: .bcp47("en-US")), engine: engine,
            tokenizerFactory: ReadiumSpeechService.makeTokenizerFactory(context: context))
        let first = expectation(description: "first request")
        let second = expectation(description: "second request")
        engine.onSpeak = { count in if count == 1 { first.fulfill() } else if count == 2 { second.fulfill() } }
        player.start(from: opened.chapterIndex.locator(at: 0))
        await fulfillment(of: [first], timeout: 5)
        let oldCallback = try XCTUnwrap(engine.callbacks.first)
        player.start(from: opened.chapterIndex.locator(at: 1))
        await fulfillment(of: [second], timeout: 5)
        var events = 0
        player.onStateChange = { _ in events += 1 }
        await Task.detached { oldCallback(NSRange(location: 0, length: 1)) }.value
        let settled = expectation(description: "old callback settled")
        DispatchQueue.main.async { settled.fulfill() }
        await fulfillment(of: [settled], timeout: 2)
        XCTAssertEqual(events, 0)
        player.pause()
        XCTAssertEqual(events, 1)
        let currentCallback = try XCTUnwrap(engine.callbacks.last)
        await Task.detached { currentCallback(NSRange(location: 0, length: 1)) }.value
        let paused = expectation(description: "paused callback settled")
        DispatchQueue.main.async { paused.fulfill() }
        await fulfillment(of: [paused], timeout: 2)
        XCTAssertEqual(events, 1)
        player.stop()
    }

    func testNowPlayingMetadataTracksSpeechChapterAndBookIdentity() async throws {
        let publication = Publication(manifest: Manifest(readingOrder: [Link(href: "chapter.xhtml", mediaType: .xhtml)]))
        let opened = OpenedPublication(publication: publication, title: "Book", author: "Author", coverURL: nil,
                                        tableOfContents: [PublicationTOCItem(title: "One", href: "chapter.xhtml")])
        await opened.chapterIndex.prepare(in: publication)
        let service = FakeSpeechService()
        let book = Book.fixture(title: "Book", author: "Author")
        let model = makeViewModel(service: service, book: book, publication: opened)
        var locator = try XCTUnwrap(opened.chapterIndex.locator(at: 0))
        locator.locations.progression = 0.35
        service.send(.playing(.init(text: "Text", locator: locator)))
        let metadata = model.nowPlayingMetadata
        XCTAssertEqual(metadata.bookID, book.id)
        XCTAssertEqual(metadata.title, "Book")
        XCTAssertEqual(metadata.author, "Author")
        XCTAssertEqual(metadata.chapterTitle, opened.chapterIndex.entries.first?.title)
        XCTAssertEqual(metadata.chapterPercent, 35)
        XCTAssertEqual(model.nowPlayingMetadata, metadata)
        service.send(.paused(.init(text: "Text", locator: locator)))
        XCTAssertFalse(model.nowPlayingMetadata.isPlaying)
        XCTAssertEqual(model.nowPlayingMetadata.chapterPercent, 35)
    }

    func testRateRotorKeepsCurrentFocusRoutesDirectionsAndPreservesOtherRotors() throws {
        let host = UIView()
        let existing = UIAccessibilityCustomRotor(name: "Existing") { _ in nil }
        host.accessibilityCustomRotors = [existing]
        let controller = SpeechRateRotorController()
        var adjustments: [Bool] = []
        controller.canAdjust = { true }
        controller.adjust = { adjustments.append($0) }
        controller.install(on: host, title: "Listening Speed")
        controller.install(on: host, title: "听书语速")
        XCTAssertEqual(host.accessibilityCustomRotors?.count, 2)
        let rotor = try XCTUnwrap(host.accessibilityCustomRotors?.last)
        XCTAssertEqual(rotor.name, "听书语速")
        let target = UIButton()
        let predicate = UIAccessibilityCustomRotorSearchPredicate()
        predicate.currentItem = UIAccessibilityCustomRotorItemResult(targetElement: target, targetRange: nil)
        predicate.searchDirection = .previous
        XCTAssertTrue(rotor.itemSearchBlock(predicate)?.targetElement === target)
        predicate.searchDirection = .next
        XCTAssertTrue(rotor.itemSearchBlock(predicate)?.targetElement === target)
        XCTAssertEqual(adjustments, [true, false])
        controller.canAdjust = { false }
        XCTAssertNil(rotor.itemSearchBlock(predicate))
        XCTAssertEqual(adjustments, [true, false])
        controller.detach()
        XCTAssertEqual(host.accessibilityCustomRotors?.count, 1)
        XCTAssertTrue(host.accessibilityCustomRotors?.first === existing)
        controller.canAdjust = { true }
        XCTAssertNil(rotor.itemSearchBlock(predicate))
    }

    func testRateRotorLocalizesFeedbackClampsAndRetainsPlaybackIntent() {
        for language in [EffectiveAppLanguage.chinese, .english] {
            let service = FakeSpeechService()
            var announcements: [String] = []
            let model = makeViewModel(service: service, announcements: { announcements.append($0) })
            let strings = AppStrings(language: language)
            model.setRate(1, announces: false)
            model.ensureStarted()
            service.send(.playing(service.utterance))
            model.adjustRateFromRotor(increases: true, strings: strings)
            XCTAssertEqual(model.rate, 1.1, accuracy: 0.001)
            XCTAssertTrue(model.state.isPlaybackRequested)
            XCTAssertEqual(announcements.last, strings.listeningRateAnnouncement(1.1))
            service.send(.paused(service.utterance))
            model.adjustRateFromRotor(increases: false, strings: strings)
            XCTAssertEqual(model.rate, 1, accuracy: 0.001)
            XCTAssertFalse(model.state.isPlaybackRequested)
            model.setRate(2, announces: false)
            model.adjustRateFromRotor(increases: true, strings: strings)
            XCTAssertEqual(model.rate, 2)
            model.setRate(0.5, announces: false)
            model.adjustRateFromRotor(increases: false, strings: strings)
            XCTAssertEqual(model.rate, 0.5)
            let restored = makeViewModel(service: FakeSpeechService())
            XCTAssertEqual(restored.rate, 0.5)
        }
    }

    func testVerticalVoiceOverCommandsUseNativeScrollingOnly() {
        let scroller = ListeningAccessibilityScroller()
        let scrollView = RecordingAccessibilityScrollView()
        scroller.scrollView = scrollView
        scroller.scroll(.up)
        scroller.scroll(.down)
        scroller.scroll(.left)
        scroller.scroll(.right)
        XCTAssertEqual(scrollView.directions, [.up, .down])
    }

    func testWordProgressDoesNotRedrawWholeListeningScreenButKeepsLatestLocator() {
        let service = FakeSpeechService()
        let model = makeViewModel(service: service)
        var redraws = 0
        let subscription = model.objectWillChange.sink { redraws += 1 }
        for index in 0..<100 {
            let locator = Locator(href: AnyURL(string: "story.xhtml")!, mediaType: .xhtml,
                locations: .init(progression: Double(index) / 100, otherLocations: ["cssSelector": "p#one"]),
                text: .init(highlight: "word \(index)"))
            service.send(.playing(.init(text: "The same sentence continues.", locator: locator)))
        }
        XCTAssertEqual(redraws, 1)
        XCTAssertEqual(model.currentLocator?.text.highlight, "word 99")
        XCTAssertEqual(model.state.utterance?.locator, model.currentLocator)
        service.send(.paused(model.state.utterance!))
        XCTAssertEqual(redraws, 2)
        withExtendedLifetime(subscription) {}
    }

    func testVoicePaginationDoesNotFollowSelectionBackToAnotherPage() {
        let voices = VoiceSelectionCatalog.systemNames.enumerated().map { index, name in
            SpeechVoice(identifier: name, name: name, language: "en-US", gender: index < 3 ? .female : .male, quality: .medium)
        }
        var pages = InlineVoicePageState()
        pages.synchronize(voices: voices, selectedIdentifier: "Moira")
        pages.advance()
        XCTAssertEqual(pages.page, 1)
        pages.synchronize(voices: voices, selectedIdentifier: "Moira")
        XCTAssertEqual(pages.page, 1)
        pages.synchronize(voices: voices, selectedIdentifier: "Fred")
        XCTAssertEqual(pages.page, 1)
        pages.advance()
        pages.synchronize(voices: voices, selectedIdentifier: "Fred")
        XCTAssertEqual(pages.page, 0)
        pages.synchronize(voices: voices, selectedIdentifier: "Moira")
        XCTAssertEqual(pages.page, 0)
    }

    func testSystemVoiceReadsUseSnapshotAndExplicitRefreshSeesNewVoices() async throws {
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "minimal", withExtension: "epub"))
        let publication = try await PublicationService().open(at: fixture)
        var enumerations = 0
        var available = [SpeechVoice(identifier: "one", name: "Moira", language: "en-US", gender: .female, quality: .medium)]
        let service = try XCTUnwrap(ReadiumSpeechService(publication: publication, voiceProvider: { _ in
            enumerations += 1
            return available
        }))
        for _ in 0..<100 { XCTAssertEqual(service.voices.count, 1) }
        XCTAssertEqual(enumerations, 1)
        available.append(.init(identifier: "two", name: "Fred", language: "en-US", gender: .male, quality: .medium))
        XCTAssertEqual(service.refreshVoices().count, 2)
        XCTAssertEqual(enumerations, 2)
    }

    func testResumeTrimsToCurrentWordAndKeepsLaterSentences() throws {
        let text = "Hello world. Hello again. Keep reading."
        let base = Locator(href: AnyURL(string: "story.xhtml")!, mediaType: .xhtml,
                           locations: .init(otherLocations: ["cssSelector": "body > p:nth-child(1)"]),
                           text: .init(highlight: text))
        let position = base.copy(text: { $0 = .init(after: " again. Keep reading.", before: "Hello world. ", highlight: "Hello") })
        let context = SpeechResumeContext()
        context.arm(position)
        let content = TextContentElement(locator: base, role: .body, segments: [.init(locator: base, text: text)])
        let resumed = try XCTUnwrap(context.trim(content) as? TextContentElement)
        XCTAssertEqual(resumed.segments.map(\.text).joined(), "Hello again. Keep reading.")
        XCTAssertEqual(resumed.segments[0].locator.locations.cssSelector, base.locations.cssSelector)
        XCTAssertEqual((context.trim(content) as? TextContentElement)?.segments[0].text, text)
    }

    func testResumeHandlesChineseAndDoesNotGuessAmbiguousWords() throws {
        let base = Locator(href: AnyURL(string: "story.xhtml")!, mediaType: .xhtml,
                           text: .init(highlight: "你好，世界。继续朗读。"))
        let context = SpeechResumeContext()
        context.arm(base.copy(text: { $0 = .init(after: "。继续朗读。", before: "你好，", highlight: "世界") }))
        let content = TextContentElement(locator: base, role: .body,
                                        segments: [.init(locator: base, text: "你好，世界。继续朗读。")])
        XCTAssertEqual((context.trim(content) as? TextContentElement)?.segments[0].text, "世界。继续朗读。")
        context.arm(base.copy(text: { $0 = .init(highlight: "word") }))
        let ambiguous = TextContentElement(locator: base, role: .body,
                                          segments: [.init(locator: base, text: "word word")])
        XCTAssertEqual((context.trim(ambiguous) as? TextContentElement)?.segments[0].text, "word word")
    }

    func testResumeTokenizerKeepsOriginalContextAcrossRepeatedPauses() throws {
        let text = "Hello world. Hello world. Keep reading."
        let base = Locator(href: AnyURL(string: "story.xhtml")!, mediaType: .xhtml, text: .init(highlight: text))
        let content = TextContentElement(locator: base, role: .body, segments: [.init(locator: base, text: text)])
        let context = SpeechResumeContext()
        let tokenize = ReadiumSpeechService.makeTokenizerFactory(context: context)(Language(code: .bcp47("en-US")))
        context.arm(base.copy(text: { $0 = .init(after: ". Keep reading.", before: "Hello world. Hello ", highlight: "world") }))
        let first = try XCTUnwrap(try tokenize(content).first as? TextContentElement)
        XCTAssertEqual(first.segments.first?.text, "world.")
        XCTAssertEqual(first.segments.first?.locator.text.before, "Hello world. Hello ")
        let word = try XCTUnwrap(first.segments.first?.locator).copy(text: {
            let highlight = $0.highlight!
            $0 = $0[highlight.startIndex..<highlight.index(highlight.startIndex, offsetBy: 5)]
        })
        context.arm(word)
        let second = try XCTUnwrap(try tokenize(content).first as? TextContentElement)
        XCTAssertEqual(second.segments.first?.text, "world.")
        XCTAssertEqual(second.segments.first?.locator.text.before, "Hello world. Hello ")
    }

    func testInlineVoicePagesHaveFourChoicesAndRetainSystemDefault() {
        let voices = VoiceSelectionCatalog.systemNames.enumerated().map { index, name in
            SpeechVoice(identifier: name, name: name, language: "en-US",
                        gender: index < 3 ? .female : .male, quality: .medium)
        }
        XCTAssertEqual(InlineVoiceCatalog.pageCount(voices), 2)
        XCTAssertEqual(InlineVoiceCatalog.page(voices, index: 0).count, 4)
        XCTAssertEqual(InlineVoiceCatalog.page(voices, index: 1).count, 3)
        XCTAssertNil(InlineVoiceCatalog.page(voices, index: 1).last?.voice)
        XCTAssertEqual(InlineVoiceCatalog.page([], index: 99).count, 1)
    }

    func testSystemSpeechResumesFromWordInsteadOfSentenceStart() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("resume.epub")
        try await EPUBBuilder().build(chapters: [.init(index: 0, title: "Resume",
            body: "Before sunrise the patient traveler quietly crosses the old wooden bridge and follows the winding river toward the distant village. Another sentence continues the story.")],
            title: "Resume", language: "en-US", destinationURL: url)
        let publication = try await PublicationService().open(at: url)
        let service = try XCTUnwrap(ReadiumSpeechService(publication: publication))
        let model = makeViewModel(service: service, publication: publication)
        defer { model.stop(announces: false) }
        model.ensureStarted()
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline, (model.currentLocator?.text.before?.count ?? 0) < 20 {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        model.pause(announces: false)
        let word = try XCTUnwrap(model.currentLocator?.text.highlight)
        XCTAssertGreaterThan(model.currentLocator?.text.before?.count ?? 0, 19)
        let original = model.state.utterance?.text
        var firstResumed: SpeechUtterance?
        let previous = service.onStateChange
        service.onStateChange = { state in
            previous?(state)
            if case let .playing(utterance) = state, firstResumed == nil { firstResumed = utterance }
        }
        model.resume(announces: false)
        let resumeDeadline = Date().addingTimeInterval(10)
        while Date() < resumeDeadline, firstResumed == nil { try await Task.sleep(nanoseconds: 20_000_000) }
        let resumed = try XCTUnwrap(firstResumed)
        XCTAssertTrue(resumed.text.hasPrefix(word))
        XCTAssertNotEqual(resumed.text, original)
    }

    func testChapterControlsDisableAtBoundariesAndDoNotRestartPlayback() async throws {
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "minimal", withExtension: "epub"))
        let publication = try await PublicationService().open(at: fixture)
        let service = FakeSpeechService()
        let first = try XCTUnwrap(publication.chapterIndex.locator(at: 0))
        let model = makeViewModel(service: service, locator: first, publication: publication)
        XCTAssertFalse(model.canNavigateChapter(.previous))
        XCTAssertTrue(model.canNavigateChapter(.next))
        XCTAssertEqual(model.navigateChapterForAccessibility(.previous), .boundary(message: "已经是第一章"))
        XCTAssertTrue(service.startedLocators.isEmpty)
        _ = model.navigateChapterForAccessibility(.next)
        XCTAssertTrue(model.canNavigateChapter(.previous))
        XCTAssertTrue(model.canNavigateChapter(.next))
        _ = model.navigateChapterForAccessibility(.next)
        XCTAssertTrue(model.canNavigateChapter(.previous))
        XCTAssertFalse(model.canNavigateChapter(.next))
        let starts = service.startedLocators.count
        XCTAssertEqual(model.navigateChapterForAccessibility(.next), .boundary(message: "已经是最后一章"))
        XCTAssertEqual(service.startedLocators.count, starts)
    }

    func testSingleChapterDisablesBothControlsBeforeSpeechStarts() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("one.epub")
        try await EPUBBuilder().build(chapters: [.init(index: 0, title: "One", body: "Only chapter.")],
                                      title: "Single", language: "en-US", destinationURL: url)
        let publication = try await PublicationService().open(at: url)
        let model = makeViewModel(service: FakeSpeechService(), publication: publication)
        XCTAssertFalse(model.canNavigateChapter(.previous))
        XCTAssertFalse(model.canNavigateChapter(.next))
        XCTAssertEqual(model.navigateChapterForAccessibility(.next), .boundary(message: "已经是最后一章"))
    }

    func testChapterBoundaryNoticesSupportBothAppLanguages() {
        let chinese = AppStrings(language: .chinese)
        let english = AppStrings(language: .english)
        XCTAssertEqual(chinese.chapterNavigationNotice("已经是第一章"), "已经是第一章")
        XCTAssertEqual(chinese.chapterNavigationNotice("已经是最后一章"), "已经是最后一章")
        XCTAssertEqual(english.chapterNavigationNotice("已经是第一章"), "Already at the first chapter")
        XCTAssertEqual(english.chapterNavigationNotice("已经是最后一章"), "Already at the last chapter")
    }

    func testOptInLargeEPUBContentStartup() async throws {
        guard let name = UserDefaults(suiteName: "com.lucidread.speech-diagnostics")?.string(forKey: "fileName"),
              name == URL(fileURLWithPath: name).lastPathComponent else {
            throw XCTSkip("Opt-in local EPUB startup diagnostic")
        }
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Inbox").appendingPathComponent(name)
        let start = ProcessInfo.processInfo.systemUptime
        let publication = try await PublicationService().open(at: url)
        let opened = ProcessInfo.processInfo.systemUptime
        let iterator = try XCTUnwrap(publication.readiumPublication.content()?.iterator())
        let firstElement = try await iterator.next()
        let first = try XCTUnwrap(firstElement)
        let elapsed = ProcessInfo.processInfo.systemUptime - opened
        let restored = try XCTUnwrap(publication.readiumPublication.content(from: first.locator)?.iterator())
        let resumedElement = try await restored.next()
        let resumed = try XCTUnwrap(resumedElement)
        XCTAssertEqual(resumed.locator.text.highlight, first.locator.text.highlight)
        XCTAssertEqual(resumed.locator.locations.cssSelector, first.locator.locations.cssSelector)
        let chapters = publication.chapterIndex
        XCTAssertGreaterThan(chapters.entries.count, 1)
        for index in chapters.entries.indices {
            let locator = try XCTUnwrap(chapters.locator(at: index))
            XCTAssertEqual(chapters.currentIndex(for: locator), index)
            XCTAssertEqual(chapters.targetIndex(for: .next, locator: locator),
                           index + 1 < chapters.entries.count ? index + 1 : nil)
            XCTAssertEqual(chapters.targetIndex(for: .previous, locator: locator), index > 0 ? index - 1 : nil)
        }
        for index in chapters.entries.indices.prefix(6) {
            let locator = try XCTUnwrap(chapters.locator(at: index))
            let iterator = try XCTUnwrap(publication.readiumPublication.content(from: locator)?.iterator())
            let element = try await iterator.next()
            let content = try XCTUnwrap(element)
            XCTAssertEqual(chapters.currentIndex(for: content.locator), index)
        }
        let data = try JSONSerialization.data(withJSONObject: ["openSeconds": opened - start,
            "firstContentSeconds": elapsed], options: [.prettyPrinted, .sortedKeys])
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.json")
        attachment.name = "Local EPUB startup timing"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertLessThan(elapsed, 5, "Large single-resource EPUB extraction is too slow")
    }
    func testRetiredVoiceAlwaysFallsBackToSystemDefault() {
        let service = FakeSpeechService(voices: [.init(identifier: "samantha", name: "Samantha",
            language: "en-US", gender: .female, quality: .medium)])
        XCTAssertNil(ReadiumSpeechService.resolvedVoiceIdentifier(requested: "lucidread.kokoro.af_bella",
            availableVoices: service.voices))
        defaults.set("lucidread.kokoro.af_bella", forKey: "speech.voiceIdentifier")
        let model = makeViewModel(service: service)
        XCTAssertNil(model.selectedVoiceIdentifier)
        XCTAssertNil(service.selectedVoiceIdentifier)
    }

    func testSystemSpeechChapterAndVoiceControlsKeepPlaybackRequested() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("system-controls-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("fixture.epub")
        try await EPUBBuilder().build(chapters: [
            .init(index: 0, title: "Chapter One", body: "The garden is quiet in the morning."),
            .init(index: 1, title: "Chapter Two", body: "The river runs past the old bridge.")
        ], title: "System controls", language: "en-US", destinationURL: url)
        let publication = try await PublicationService().open(at: url)
        let service = try XCTUnwrap(ReadiumSpeechService(publication: publication))
        let model = makeViewModel(service: service, publication: publication)
        defer { model.stop(announces: false) }
        func waitForPlayback(_ href: String? = nil) async throws {
            let deadline = Date().addingTimeInterval(15)
            while Date() < deadline {
                if case .failed = model.state { XCTFail("System speech failed"); return }
                if model.state.isPlaying, href == nil || model.currentLocator?.href.string == href { return }
                try await Task.sleep(nanoseconds: 25_000_000)
            }
            XCTFail("System speech did not resume")
        }
        model.ensureStarted()
        try await waitForPlayback()
        let first = try XCTUnwrap(model.currentLocator?.href.string)
        model.nextSentence(announces: false)
        try await waitForPlayback()
        XCTAssertNotEqual(model.currentLocator?.href.string, first)
        model.previousSentence(announces: false)
        try await waitForPlayback(first)
        model.beginVoiceSelection()
        model.selectVoice(identifier: model.voices.first?.identifier, announces: false)
        model.endVoiceSelection()
        try await waitForPlayback(first)
        model.setRate(1.2, announces: false)
        XCTAssertTrue(model.state.isPlaybackRequested)
        XCTAssertTrue(service.voices.allSatisfy { AVSpeechSynthesisVoice(identifier: $0.identifier) != nil })
    }
    func testVoicePickerRestoresPlayingIntentButNotOriginallyPausedState() {
        let service = FakeSpeechService(voices: [.init(identifier: "voice", name: "Samantha", language: "en-US", gender: .female, quality: .medium)])
        let model = makeViewModel(service: service)
        service.send(.playing(service.utterance))
        model.beginVoiceSelection()
        service.send(.paused(service.utterance))
        model.selectVoice(identifier: "voice", announces: false)
        model.endVoiceSelection()
        XCTAssertEqual(service.resumeCount, 1)
        service.send(.paused(service.utterance))
        model.beginVoiceSelection()
        model.endVoiceSelection()
        XCTAssertEqual(service.resumeCount, 1)
    }

    func testExplicitPauseDuringVoiceSelectionPreventsAutoResume() {
        let service = FakeSpeechService()
        let model = makeViewModel(service: service)
        service.send(.playing(service.utterance))
        model.beginVoiceSelection()
        model.pause(announces: false)
        model.endVoiceSelection()
        XCTAssertEqual(service.resumeCount, 0)
    }

    func testInterruptionDuringVoiceSelectionPreventsAutoResume() {
        let service = FakeSpeechService()
        let model = makeViewModel(service: service)
        service.send(.playing(service.utterance))
        model.beginVoiceSelection()
        model.handleInterruptionBegan()
        model.endVoiceSelection()
        XCTAssertEqual(service.resumeCount, 0)
    }

    func testAppleStandardVoiceIsNotMislabelledAsEnhanced() throws {
        let standard = try XCTUnwrap(AVSpeechSynthesisVoice.speechVoices().first { $0.quality == .default })
        let mapped = ReadiumSpeechService.deviceVoices(preferredLanguage: nil).first { $0.identifier == standard.identifier }
        XCTAssertEqual(mapped?.quality, .medium)
    }

    func testAppleQualityMappingSeparatesEnhancedAndPremium() {
        XCTAssertEqual(SpeechVoice.Quality(systemQuality: .default), .medium)
        XCTAssertEqual(SpeechVoice.Quality(systemQuality: .enhanced), .high)
        if #available(iOS 16, *) {
            XCTAssertEqual(SpeechVoice.Quality(systemQuality: .premium), .higher)
        }
    }

    func testVoiceQualityLabelsAndGuideAreLocalized() {
        let chinese = AppStrings(language: .chinese), english = AppStrings(language: .english)
        XCTAssertEqual(chinese.systemVoiceQualityLabel(.medium), "标准")
        XCTAssertEqual(chinese.systemVoiceQualityLabel(.high), "增强")
        XCTAssertEqual(chinese.systemVoiceQualityLabel(.higher), "高品质")
        XCTAssertEqual(english.systemVoiceQualityLabel(.medium), "Standard")
        XCTAssertEqual(english.systemVoiceQualityLabel(.high), "Enhanced")
        XCTAssertEqual(english.systemVoiceQualityLabel(.higher), "Premium")
        XCTAssertNil(english.systemVoiceQualityLabel(nil))
        XCTAssertNil(english.systemVoiceQualityLabel(.lower))
        XCTAssertTrue(chinese.systemVoiceDownloadPath.contains("旁白"))
        XCTAssertTrue(english.systemVoiceDownloadPath.contains("VoiceOver"))
        XCTAssertEqual(chinese.systemVoiceSupportURL.host, "support.apple.com")
        XCTAssertEqual(english.systemVoiceSupportURL.host, "support.apple.com")
    }

    func testSystemVoiceSelectionPrefersPremiumThenEnhancedThenStandard() {
        func voice(_ id: String, _ quality: SpeechVoice.Quality) -> SpeechVoice {
            .init(identifier: id, name: "Samantha", language: "en-US", gender: .female, quality: quality)
        }
        let standard = voice("standard", .medium), enhanced = voice("enhanced", .high), premium = voice("premium", .higher)
        XCTAssertEqual(VoiceSelectionCatalog.systemVoices([standard, premium, enhanced]).first?.identifier, "premium")
        XCTAssertEqual(VoiceSelectionCatalog.systemVoices([standard, enhanced]).first?.identifier, "enhanced")
        XCTAssertEqual(VoiceSelectionCatalog.systemVoices([standard]).first?.identifier, "standard")
    }

    func testNewlyAvailableVoiceCanBeSelectedWithoutReplacingCurrentPreference() {
        let standard = SpeechVoice(identifier: "standard", name: "Samantha", language: "en-US", gender: .female, quality: .medium)
        let premium = SpeechVoice(identifier: "premium", name: "Samantha", language: "en-US", gender: .female, quality: .higher)
        let service = FakeSpeechService(voices: [standard])
        let model = makeViewModel(service: service)
        model.selectVoice(identifier: standard.identifier, announces: false)
        service.voices.append(premium)
        XCTAssertTrue(model.voices.contains(premium))
        XCTAssertEqual(model.selectedVoiceIdentifier, standard.identifier)
        model.selectVoice(identifier: premium.identifier, announces: false)
        XCTAssertEqual(model.selectedVoiceIdentifier, premium.identifier)
        XCTAssertEqual(service.selectedVoiceIdentifier, premium.identifier)
    }

    func testVoicePickerOnlyIncludesTheSixNamedSystemVoicesAndBestVariant() {
        func voice(_ id: String, _ name: String, _ quality: SpeechVoice.Quality = .low) -> SpeechVoice {
            .init(identifier: id, name: name, language: "en-US", gender: .unspecified, quality: quality)
        }
        let choices = VoiceSelectionCatalog.systemVoices([
            voice("moira-low", "Moira"), voice("moira-high", "Moira (Enhanced)", .high),
            voice("samantha", "Samantha"), voice("tessa", "Tessa"), voice("daniel", "Daniel"),
            voice("fred", "Fred"), voice("rishi", "Rishi"), voice("alex", "Alex"),
            voice("lucidread.kokoro.af_bella", "Bella")
        ])
        XCTAssertEqual(choices.map(\.name), ["Moira", "Samantha", "Tessa", "Daniel", "Fred", "Rishi"])
        XCTAssertEqual(choices.first?.identifier, "moira-high")
    }

    func testMagicTapCanPauseWhileAudioIsLoading() {
        let service = FakeSpeechService()
        let model = makeViewModel(service: service)
        service.send(.loading)
        model.togglePlayback(announces: false)
        XCTAssertEqual(service.pauseCount, 1)
    }

    func testInterruptionPausesPendingSpeech() {
        let service = FakeSpeechService()
        let model = makeViewModel(service: service)
        service.send(.loading)
        model.handleInterruptionBegan()
        XCTAssertEqual(service.pauseCount, 1)
    }

    func testHeadphoneRemovalPausesPendingSpeech() {
        let service = FakeSpeechService()
        let model = makeViewModel(service: service, observesAudioSession: true)
        service.send(.loading)
        NotificationCenter.default.post(name: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            userInfo: [AVAudioSessionRouteChangeReasonKey: AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue])
        XCTAssertEqual(service.pauseCount, 1)
        withExtendedLifetime(model) {}
    }
    func testPauseKeepsLastAudibleChunkLocator() {
        let whole = SpeechUtterance(text: "A long sentence", locator: makeLocator(progression: 0.1))
        let chunk = SpeechUtterance(text: "A long sentence", locator: makeLocator(progression: 0.4))
        XCTAssertEqual(ReadiumSpeechService.pausedUtterance(whole, lastAudible: chunk).locator, chunk.locator)
        XCTAssertEqual(ReadiumSpeechService.pausedUtterance(whole, lastAudible: nil).locator, whole.locator)
    }

    nonisolated(unsafe) private var defaults: UserDefaults!
    nonisolated(unsafe) private var suiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "ListeningViewModelTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    func testListeningPrimaryChapterControlLabelsAreLocalized() {
        XCTAssertEqual(AppStrings(language: .chinese).previousChapterControl, "上一章")
        XCTAssertEqual(AppStrings(language: .chinese).nextChapterControl, "下一章")
        XCTAssertEqual(AppStrings(language: .english).previousChapterControl, "Previous Chapter")
        XCTAssertEqual(AppStrings(language: .english).nextChapterControl, "Next Chapter")
    }

    func testSpeechAudioSessionDoesNotMixOrDuckOtherAudio() {
        let options = SystemAudioSessionActivator.spokenPlaybackOptions

        XCTAssertFalse(options.contains(.duckOthers))
        XCTAssertFalse(options.contains(.mixWithOthers))
    }

    func testRateDelegateCanApplyRateOutsideMainActor() async {
        let delegate = RateApplyingAVDelegate()
        delegate.rateMultiplier = 1.5
        let expectedRate = Float(ReadiumSpeechService.avSpeechRate(for: 1.5))

        let appliedRate = await Task.detached { @Sendable () -> Float in
            let utterance = AVSpeechUtterance(string: "hello")
            let engine = AVTTSEngine(delegate: delegate)
            delegate.avTTSEngine(engine, didCreateUtterance: utterance)
            return utterance.rate
        }.value

        XCTAssertEqual(
            appliedRate,
            expectedRate,
            accuracy: 0.001
        )
    }

    func testEngineFactoryCreatedOnMainActorCanRunOutsideMainActor() async {
        let delegate = RateApplyingAVDelegate()
        let factory = ReadiumSpeechService.makeSpeechEngineFactory(delegate: delegate)

        let engineType = await Task.detached { @Sendable () -> String in
            String(describing: type(of: factory()))
        }.value

        XCTAssertEqual(engineType, "AVTTSEngine")
    }

    func testStartsFromReaderLocatorAndFollowsServiceState() {
        let locator = makeLocator(progression: 0.42)
        let service = FakeSpeechService()
        let viewModel = makeViewModel(service: service, locator: locator)

        viewModel.ensureStarted()
        XCTAssertEqual(service.startedLocators, [locator])
        XCTAssertEqual(viewModel.state, .loading)

        service.send(.playing(.init(text: "当前句", locator: locator)))
        XCTAssertEqual(viewModel.state, .playing(.init(text: "当前句", locator: locator)))
        XCTAssertEqual(viewModel.currentSentence, "当前句")
        XCTAssertTrue(viewModel.isMiniPlayerVisible)

        service.send(.paused(.init(text: "当前句", locator: locator)))
        XCTAssertTrue(viewModel.isMiniPlayerVisible)
        service.send(.stopped)
        XCTAssertFalse(viewModel.isMiniPlayerVisible)
        service.send(.failed("无法合成语音"))
        XCTAssertEqual(viewModel.errorMessage, "无法合成语音")
    }

    func testPlaybackAndSentenceActionsMapExactlyOnceAndAnnounceOnce() {
        let service = FakeSpeechService()
        var announcements: [String] = []
        let viewModel = makeViewModel(service: service, announcements: { announcements.append($0) })

        viewModel.ensureStarted()
        service.send(.playing(service.utterance))
        viewModel.pause()
        service.send(.paused(service.utterance))
        service.send(.paused(service.utterance))
        viewModel.resume()
        service.send(.playing(service.utterance))
        viewModel.previousSentence()
        viewModel.nextSentence()

        XCTAssertEqual(service.startCount, 1)
        XCTAssertEqual(service.pauseCount, 1)
        XCTAssertEqual(service.resumeCount, 1)
        XCTAssertEqual(service.previousCount, 1)
        XCTAssertEqual(service.nextCount, 1)
        XCTAssertEqual(announcements, ["开始播放", "已暂停", "继续播放", "上一句", "下一句"])
    }

    func testEnsureStartedDoesNotResumeOrAnnounceWhenPausedSessionReappears() {
        let service = FakeSpeechService()
        var announcements: [String] = []
        let viewModel = makeViewModel(service: service, announcements: { announcements.append($0) })

        viewModel.ensureStarted()
        service.send(.playing(service.utterance))
        viewModel.pause()
        service.send(.paused(service.utterance))
        let announcementsBeforeReappearing = announcements

        viewModel.ensureStarted()

        XCTAssertEqual(viewModel.state, .paused(service.utterance))
        XCTAssertEqual(service.startCount, 1)
        XCTAssertEqual(service.resumeCount, 0)
        XCTAssertEqual(announcements, announcementsBeforeReappearing)
    }

    func testEnsureStartedIsNoOpForOtherExistingSessionStates() {
        for existingState in [
            SpeechPlaybackState.loading,
            .playing(FakeSpeechService().utterance),
            .stopped
        ] {
            let service = FakeSpeechService()
            var announcements: [String] = []
            let viewModel = makeViewModel(service: service, announcements: { announcements.append($0) })
            viewModel.ensureStarted()
            service.send(existingState)
            let announcementsBeforeReappearing = announcements

            viewModel.ensureStarted()

            XCTAssertEqual(viewModel.state, existingState)
            XCTAssertEqual(service.startCount, 1)
            XCTAssertEqual(service.resumeCount, 0)
            XCTAssertEqual(announcements, announcementsBeforeReappearing)
        }
    }

    func testRateClampsAppliesAndPersistsSemanticMultiplier() {
        let service = FakeSpeechService()
        let viewModel = makeViewModel(service: service)

        viewModel.setRate(3)
        XCTAssertEqual(viewModel.rate, 2)
        XCTAssertEqual(service.rate, 2)
        viewModel.setRate(0.2)
        XCTAssertEqual(viewModel.rate, 0.5)
        XCTAssertEqual(service.rate, 0.5)
        viewModel.setRate(1.25)

        let restoredService = FakeSpeechService()
        let restored = makeViewModel(service: restoredService)
        XCTAssertEqual(restored.rate, 1.25)
        XCTAssertEqual(restoredService.rate, 1.25)
    }

    func testAccessibilityRateStepsMoveByOneTenthAndAnnounce() {
        let service = FakeSpeechService()
        var announcements: [String] = []
        let viewModel = makeViewModel(service: service, announcements: { announcements.append($0) })

        viewModel.increaseRateForAccessibility()
        viewModel.decreaseRateForAccessibility()

        XCTAssertEqual(viewModel.rate, 1, accuracy: 0.001)
        XCTAssertEqual(service.rate, 1, accuracy: 0.001)
        XCTAssertEqual(announcements, [
            "语速 \(ListeningViewModel.rateLabel(1.1))",
            "语速 \(ListeningViewModel.rateLabel(1.0))"
        ])
    }

    func testAccessibilityChapterNavigationRestartsSpeechAtAdjacentChapter() async throws {
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "minimal", withExtension: "epub"))
        let publication = try await PublicationService().open(at: fixture)
        let service = FakeSpeechService()
        let firstChapter = Locator(
            href: AnyURL(string: "EPUB/chapter-1.xhtml")!,
            mediaType: .xhtml,
            locations: .init(progression: 0)
        )
        let viewModel = makeViewModel(
            service: service,
            locator: firstChapter,
            publication: publication
        )

        let outcome = viewModel.navigateChapterForAccessibility(.next)

        XCTAssertEqual(outcome, .moved(title: "第一节"))
        XCTAssertEqual(service.startedLocators.last??.href.string, "EPUB/chapter-1.xhtml")
        XCTAssertEqual(viewModel.currentLocator?.locations.fragments, ["section-1"])
        XCTAssertNotNil(viewModel.currentLocator?.locations.cssSelector)
    }

    func testRemotePreviousControlUsesReadableChapterNavigationInsteadOfSpeechPrevious() async throws {
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "minimal", withExtension: "epub"))
        let publication = try await PublicationService().open(at: fixture)
        let service = FakeSpeechService()
        let secondChapter = Locator(
            href: AnyURL(string: "EPUB/chapter-2.xhtml")!,
            mediaType: .xhtml,
            locations: .init(progression: 0)
        )
        let viewModel = makeViewModel(
            service: service,
            locator: secondChapter,
            publication: publication
        )

        viewModel.previousSentence(announces: false)

        XCTAssertEqual(service.previousCount, 0)
        XCTAssertEqual(service.startedLocators.last??.href.string, "EPUB/chapter-1.xhtml")
        XCTAssertEqual(viewModel.currentLocator?.href.string, "EPUB/chapter-1.xhtml")
    }

    func testActiveVoiceDefaultsToServiceSelection() {
        let service = FakeSpeechService()
        service.selectedVoiceIdentifier = "device.voice"
        XCTAssertEqual(service.activeVoiceIdentifier, "device.voice")
    }

    func testVoiceIdentifierPersistsAndUnavailableVoiceFallsBackWithoutInventingGender() {
        let voices = [
            SpeechVoice(identifier: "zh-female", name: "Mei", language: "zh-CN", gender: .female, quality: .high),
            SpeechVoice(identifier: "zh-unknown", name: "Ting", language: "zh-CN", gender: .unspecified, quality: .medium)
        ]
        let service = FakeSpeechService(voices: voices)
        let viewModel = makeViewModel(service: service)

        viewModel.selectVoice(identifier: "zh-unknown")
        XCTAssertEqual(service.selectedVoiceIdentifier, "zh-unknown")
        XCTAssertEqual(voices[1].genderLabel, "未指定")

        let restoredService = FakeSpeechService(voices: voices)
        _ = makeViewModel(service: restoredService)
        XCTAssertEqual(restoredService.selectedVoiceIdentifier, "zh-unknown")

        let fallbackService = FakeSpeechService(voices: [voices[0]])
        let fallback = makeViewModel(service: fallbackService)
        XCTAssertEqual(fallback.selectedVoiceIdentifier, "zh-female")
        XCTAssertEqual(fallbackService.selectedVoiceIdentifier, "zh-female")
    }

    func testSystemDefaultVoiceRemainsNilInViewModelAndService() {
        let voices = [
            SpeechVoice(identifier: "zh-female", name: "Mei", language: "zh-CN", gender: .female, quality: .high)
        ]
        let service = FakeSpeechService(voices: voices)

        let viewModel = makeViewModel(service: service)

        XCTAssertNil(viewModel.selectedVoiceIdentifier)
        XCTAssertNil(service.selectedVoiceIdentifier)
    }

    func testInvalidNonNilVoiceFallsBackToFirstCompatibleVoice() {
        let voices = [
            SpeechVoice(identifier: "zh-female", name: "Mei", language: "zh-CN", gender: .female, quality: .high)
        ]
        let store = PreferencesStore(defaults: defaults)
        var preferences = store.global
        preferences.voiceIdentifier = "missing"
        store.setGlobal(preferences)
        let service = FakeSpeechService(voices: voices)

        let viewModel = ListeningViewModel(
            book: .fixture(),
            publication: nil,
            initialLocator: nil,
            repository: InMemoryBookRepository(),
            service: service,
            preferencesStore: store,
            announce: { _ in },
            observesAudioSession: false
        )

        XCTAssertEqual(viewModel.selectedVoiceIdentifier, "zh-female")
        XCTAssertEqual(service.selectedVoiceIdentifier, "zh-female")
    }

    func testUnifiedPreferencesStoreChangesUpdateCurrentSpeechSession() {
        let voices = [
            SpeechVoice(identifier: "first", name: "First", language: "zh-CN", gender: .female, quality: .high),
            SpeechVoice(identifier: "second", name: "Second", language: "zh-CN", gender: .male, quality: .high)
        ]
        let store = PreferencesStore(defaults: defaults)
        let service = FakeSpeechService(voices: voices)
        let viewModel = ListeningViewModel(
            book: .fixture(),
            publication: nil,
            initialLocator: nil,
            repository: InMemoryBookRepository(),
            service: service,
            preferencesStore: store,
            announce: { _ in },
            observesAudioSession: false
        )

        var changed = store.global
        changed.speechRate = 1.75
        changed.voiceIdentifier = "second"
        store.setGlobal(changed)

        XCTAssertEqual(viewModel.rate, 1.75)
        XCTAssertEqual(service.rate, 1.75)
        XCTAssertEqual(viewModel.selectedVoiceIdentifier, "second")
        XCTAssertEqual(service.selectedVoiceIdentifier, "second")

        store.resetDefaults()
        XCTAssertNil(viewModel.selectedVoiceIdentifier)
        XCTAssertNil(service.selectedVoiceIdentifier)
    }

    func testBookOverrideBindsListeningSessionAndGlobalChangesDoNotLeakIn() {
        let book = Book.fixture(title: "按书偏好", author: "测试作者")
        let voices = [
            SpeechVoice(identifier: "global", name: "Global", language: "zh-CN", gender: .female, quality: .high),
            SpeechVoice(identifier: "book", name: "Book", language: "zh-CN", gender: .male, quality: .high)
        ]
        let store = PreferencesStore(defaults: defaults)
        var frozen = store.global
        frozen.speechRate = 1.4
        frozen.voiceIdentifier = "book"
        store.setOverride(.freezing(frozen), for: book.id)
        let service = FakeSpeechService(voices: voices)
        let viewModel = makeViewModel(service: service, book: book, preferencesStore: store)

        XCTAssertEqual(viewModel.rate, 1.4)
        XCTAssertEqual(viewModel.selectedVoiceIdentifier, "book")

        var global = store.global
        global.speechRate = 1.8
        global.voiceIdentifier = "global"
        store.setGlobal(global)

        XCTAssertEqual(viewModel.rate, 1.4)
        XCTAssertEqual(viewModel.selectedVoiceIdentifier, "book")
        XCTAssertEqual(service.rate, 1.4)
        XCTAssertEqual(service.selectedVoiceIdentifier, "book")
    }

    func testBookListeningControlsOnlyUpdateOverrideWhenInheritanceIsDisabled() {
        let book = Book.fixture()
        let store = PreferencesStore(defaults: defaults)
        var global = store.global
        global.speechRate = 1.1
        global.voiceIdentifier = nil
        store.setGlobal(global)
        store.setUsesGlobal(false, for: book.id)
        let service = FakeSpeechService(voices: [
            SpeechVoice(identifier: "voice", name: "Voice", language: "zh-CN", gender: .female, quality: .high)
        ])
        let viewModel = makeViewModel(service: service, book: book, preferencesStore: store)

        viewModel.setRate(1.6, announces: false)
        viewModel.selectVoice(identifier: "voice", announces: false)

        XCTAssertEqual(store.global.speechRate, 1.1)
        XCTAssertNil(store.global.voiceIdentifier)
        XCTAssertEqual(store.resolved(for: book.id).speechRate, 1.6)
        XCTAssertEqual(store.resolved(for: book.id).voiceIdentifier, "voice")
    }

    func testBookListeningControlsUpdateGlobalWhileUsingGlobalPreferences() {
        let book = Book.fixture()
        let store = PreferencesStore(defaults: defaults)
        let service = FakeSpeechService(voices: [
            SpeechVoice(identifier: "voice", name: "Voice", language: "zh-CN", gender: .female, quality: .high)
        ])
        let viewModel = makeViewModel(service: service, book: book, preferencesStore: store)

        viewModel.setRate(1.7, announces: false)
        viewModel.selectVoice(identifier: "voice", announces: false)

        XCTAssertFalse(store.hasOverride(for: book.id))
        XCTAssertEqual(store.global.speechRate, 1.7)
        XCTAssertEqual(store.global.voiceIdentifier, "voice")
    }

    func testUserSettingsFlowThroughStoreAndApplyToServiceExactlyOnce() {
        let voices = [SpeechVoice(identifier: "voice", name: "Mei", language: "zh-CN", gender: .female, quality: .high)]
        let service = FakeSpeechService(voices: voices)
        var announcements: [String] = []
        let viewModel = makeViewModel(service: service, announcements: { announcements.append($0) })
        let initialRateWrites = service.rateWriteCount
        let initialVoiceWrites = service.voiceWriteCount

        viewModel.setRate(1.5)
        viewModel.selectVoice(identifier: "voice")

        XCTAssertEqual(service.rateWriteCount, initialRateWrites + 1)
        XCTAssertEqual(service.voiceWriteCount, initialVoiceWrites + 1)
        XCTAssertEqual(announcements, ["语速 \(ListeningViewModel.rateLabel(1.5))", "已选择Mei，女声"])
    }

    func testExternalPreferenceChangeUpdatesNowPlayingOnlyForRealSpeechChanges() {
        let service = FakeSpeechService()
        let store = PreferencesStore(defaults: defaults)
        let viewModel = ListeningViewModel(
            book: .fixture(),
            publication: nil,
            initialLocator: nil,
            repository: InMemoryBookRepository(),
            service: service,
            preferencesStore: store,
            announce: { _ in },
            observesAudioSession: false
        )
        var nowPlayingChanges = 0
        viewModel.onNowPlayingChange = { nowPlayingChanges += 1 }

        store.setGlobal(store.global)
        XCTAssertEqual(nowPlayingChanges, 0)

        var changed = store.global
        changed.speechRate = 1.5
        store.setGlobal(changed)
        XCTAssertEqual(nowPlayingChanges, 1)
    }

    func testReadiumVoiceResolutionPreservesNilAndFallsBackOnlyForInvalidIdentifier() {
        let voices = [SpeechVoice(identifier: "voice", name: "Mei", language: "zh-CN", gender: .female, quality: .high)]

        XCTAssertNil(ReadiumSpeechService.resolvedVoiceIdentifier(requested: nil, availableVoices: voices))
        XCTAssertEqual(
            ReadiumSpeechService.resolvedVoiceIdentifier(requested: "missing", availableVoices: voices),
            "voice"
        )
    }

    func testInterruptionOnlyResumesAfterAudioSessionActivationSucceeds() async {
        var events: [String] = []
        let service = FakeSpeechService(onResume: { events.append("resume") })
        let audioSession = FakeAudioSessionActivator(onActivate: { events.append("activate") })
        let viewModel = makeViewModel(service: service, audioSession: audioSession)
        service.send(.playing(service.utterance))

        viewModel.handleInterruptionBegan()
        service.send(.paused(service.utterance))
        XCTAssertEqual(service.pauseCount, 1)
        await viewModel.handleInterruptionEnded(shouldResume: false)
        XCTAssertEqual(service.resumeCount, 0)

        service.send(.playing(service.utterance))
        viewModel.handleInterruptionBegan()
        service.send(.paused(service.utterance))
        await viewModel.handleInterruptionEnded(shouldResume: true)
        XCTAssertEqual(audioSession.activationCount, 1)
        XCTAssertEqual(service.resumeCount, 1)
        XCTAssertEqual(events, ["activate", "resume"])

        service.send(.paused(service.utterance))
        viewModel.handleInterruptionBegan()
        await viewModel.handleInterruptionEnded(shouldResume: true)
        XCTAssertEqual(service.resumeCount, 1)
    }

    func testInterruptionActivationFailureDoesNotResumeAndReportsRecoverableError() async {
        let service = FakeSpeechService()
        let audioSession = FakeAudioSessionActivator(shouldFail: true)
        let viewModel = makeViewModel(service: service, audioSession: audioSession)
        service.send(.playing(service.utterance))

        viewModel.handleInterruptionBegan()
        service.send(.paused(service.utterance))
        await viewModel.handleInterruptionEnded(shouldResume: true)

        XCTAssertEqual(audioSession.activationCount, 1)
        XCTAssertEqual(service.resumeCount, 0)
        XCTAssertEqual(viewModel.errorMessage, UserFacingError.audioInterruptionRecoveryFailed.message)
    }

    func testStoppingWhileInterruptionActivationIsPendingDoesNotResume() async {
        let service = FakeSpeechService()
        let audioSession = ControlledAudioSessionActivator()
        let viewModel = makeViewModel(service: service, audioSession: audioSession)
        service.send(.playing(service.utterance))
        viewModel.handleInterruptionBegan()
        service.send(.paused(service.utterance))

        let recovery = Task { await viewModel.handleInterruptionEnded(shouldResume: true) }
        await audioSession.waitUntilActivationStarts()
        viewModel.stop(announces: false)
        audioSession.completeSuccessfully()
        await recovery.value

        XCTAssertEqual(service.resumeCount, 0)
    }

    func testStaleInterruptionActivationFailureDoesNotPolluteRestartedSession() async {
        let service = FakeSpeechService()
        let audioSession = ControlledAudioSessionActivator()
        let viewModel = makeViewModel(service: service, audioSession: audioSession)
        service.send(.playing(service.utterance))
        viewModel.handleInterruptionBegan()
        service.send(.paused(service.utterance))

        let recovery = Task { await viewModel.handleInterruptionEnded(shouldResume: true) }
        await audioSession.waitUntilActivationStarts()
        viewModel.stop(announces: false)
        service.send(.stopped)
        viewModel.togglePlayback(announces: false)
        audioSession.completeWithFailure()
        await recovery.value

        XCTAssertEqual(service.startCount, 1)
        XCTAssertNil(viewModel.errorMessage)
        XCTAssertEqual(service.resumeCount, 0)
    }

    func testFlushPersistsCurrentSpeechLocatorWithAtomicPositionUpdate() async throws {
        let repository = RecordingPositionRepository()
        let locator = makeLocator(progression: 0.63)
        let service = FakeSpeechService()
        let viewModel = makeViewModel(service: service, repository: repository)
        service.send(.playing(.init(text: "保存这一句", locator: locator)))

        let succeeded = await viewModel.flushProgress()

        XCTAssertTrue(succeeded)
        let snapshot = await repository.snapshot()
        let update = try XCTUnwrap(snapshot.updates.first)
        XCTAssertEqual(update.id, viewModel.bookID)
        XCTAssertEqual(update.position?.href, locator.href.string)
        XCTAssertEqual(update.position?.progression, 0.63)
        XCTAssertEqual(snapshot.fullSaveCount, 0)
    }

    func testPausePersistsCurrentSpeechLocatorImmediately() async {
        let repository = RecordingPositionRepository()
        let locator = makeLocator(progression: 0.58)
        let service = FakeSpeechService()
        let viewModel = makeViewModel(service: service, repository: repository, persistenceDelay: 60)
        service.send(.playing(.init(text: "暂停前的位置", locator: locator)))

        viewModel.pause(announces: false)
        for _ in 0..<40 { await Task.yield() }

        let snapshot = await repository.snapshot()
        XCTAssertEqual(snapshot.updates.map(\.position?.progression), [0.58])
    }

    func testSuccessfulFlushNotifiesShelfRefreshObserver() async {
        let repository = RecordingPositionRepository()
        let service = FakeSpeechService()
        var refreshCount = 0
        let viewModel = makeViewModel(
            service: service,
            repository: repository,
            onProgressSaved: { refreshCount += 1 }
        )
        service.send(.playing(.init(text: "同步到书架", locator: makeLocator(progression: 0.41))))

        let succeeded = await viewModel.flushProgress()

        XCTAssertTrue(succeeded)
        XCTAssertEqual(refreshCount, 1)
    }

    func testSuccessfulProgressFlushDoesNotAutoRestoreListeningOnNextLaunch() async throws {
        let repository = RecordingPositionRepository()
        let locator = makeLocator(progression: 0.63)
        let service = FakeSpeechService()
        let book = Book.fixture(title: "听书恢复", author: "测试作者")
        let restorer = AppStateRestorer(defaults: defaults)
        let viewModel = makeViewModel(
            service: service,
            book: book,
            repository: repository,
            appStateRestorer: restorer
        )
        service.send(.playing(.init(text: "保存这一句", locator: locator)))

        let didFlush = await viewModel.flushProgress()
        XCTAssertTrue(didFlush)

        XCTAssertNil(restorer.restoreLaunchState())
    }

    func testSavedLocatorRemainsAvailableForReaderAfterStoppedOrFailed() async {
        let locator = makeLocator(progression: 0.71)
        let service = FakeSpeechService()
        let viewModel = makeViewModel(service: service)
        service.send(.playing(.init(text: "最后一句", locator: locator)))

        _ = await viewModel.flushProgress()
        service.send(.stopped)
        XCTAssertEqual(viewModel.currentLocator, locator)
        service.send(.failed("语音失败"))
        XCTAssertEqual(viewModel.currentLocator, locator)
    }

    func testLatestLocatorPersistsAutomaticallyAfterDebounce() async throws {
        let repository = RecordingPositionRepository()
        let service = FakeSpeechService()
        let viewModel = makeViewModel(service: service, repository: repository, persistenceDelay: 0.02)
        service.send(.playing(.init(text: "第一句", locator: makeLocator(progression: 0.2))))
        service.send(.playing(.init(text: "第二句", locator: makeLocator(progression: 0.8))))

        try await Task.sleep(nanoseconds: 80_000_000)

        let snapshot = await repository.snapshot()
        XCTAssertEqual(snapshot.updates.map(\.position?.progression), [0.8])
    }

    func testNaturalStopFlushesImmediately() async {
        let repository = RecordingPositionRepository()
        let service = FakeSpeechService()
        let viewModel = makeViewModel(service: service, repository: repository, persistenceDelay: 60)
        service.send(.playing(.init(text: "最后一句", locator: makeLocator(progression: 0.9))))

        service.send(.stopped)
        for _ in 0..<30 { await Task.yield() }

        let snapshot = await repository.snapshot()
        XCTAssertEqual(snapshot.updates.map(\.position?.progression), [0.9])
    }

    func testConcurrentFlushSerializesAndDrainsLatestLocator() async {
        let repository = ControlledPositionRepository(outcomes: [.success, .success])
        let service = FakeSpeechService()
        let viewModel = makeViewModel(service: service, repository: repository, persistenceDelay: 60)
        service.send(.playing(.init(text: "旧", locator: makeLocator(progression: 0.2))))
        let firstFlush = Task { await viewModel.flushProgress() }
        await repository.waitUntilSaveStarts(1)

        service.send(.playing(.init(text: "新", locator: makeLocator(progression: 0.85))))
        let joinedFlush = Task { await viewModel.flushProgress() }
        for _ in 0..<20 { await Task.yield() }
        let startsWhileBlocked = await repository.startedCount
        let concurrencyWhileBlocked = await repository.maximumConcurrentSaveCount
        XCTAssertEqual(startsWhileBlocked, 1)
        XCTAssertEqual(concurrencyWhileBlocked, 1)

        await repository.releaseNextSave()
        await repository.waitUntilSaveStarts(2)
        await repository.releaseNextSave()
        let firstOutcome = await firstFlush.value
        let joinedOutcome = await joinedFlush.value
        let savedProgressions = await repository.savedProgressions
        let maximumConcurrency = await repository.maximumConcurrentSaveCount
        XCTAssertTrue(firstOutcome)
        XCTAssertTrue(joinedOutcome)
        XCTAssertEqual(savedProgressions, [0.2, 0.85])
        XCTAssertEqual(maximumConcurrency, 1)
    }

    func testFailedOldSaveRetainsLatestLocatorForRetry() async {
        let repository = ControlledPositionRepository(outcomes: [.failure, .success])
        let service = FakeSpeechService()
        let viewModel = makeViewModel(service: service, repository: repository, persistenceDelay: 60)
        service.send(.playing(.init(text: "旧", locator: makeLocator(progression: 0.25))))
        let failedFlush = Task { await viewModel.flushProgress() }
        await repository.waitUntilSaveStarts(1)
        service.send(.playing(.init(text: "新", locator: makeLocator(progression: 0.95))))
        await repository.releaseNextSave()
        let failedOutcome = await failedFlush.value
        XCTAssertFalse(failedOutcome)

        let retry = Task { await viewModel.flushProgress() }
        await repository.waitUntilSaveStarts(2)
        await repository.releaseNextSave()
        let retryOutcome = await retry.value
        let attemptedProgressions = await repository.attemptedProgressions
        let savedProgressions = await repository.savedProgressions
        XCTAssertTrue(retryOutcome)
        XCTAssertEqual(attemptedProgressions, [0.25, 0.95])
        XCTAssertEqual(savedProgressions, [0.95])
    }

    func testFailedPositionPersistenceIsReportedAndRetainedForRetry() async {
        let repository = RecordingPositionRepository(shouldFail: true)
        let service = FakeSpeechService()
        let viewModel = makeViewModel(service: service, repository: repository)
        service.send(.playing(service.utterance))

        let failed = await viewModel.flushProgress()
        XCTAssertFalse(failed)
        XCTAssertEqual(viewModel.errorMessage, "无法保存听书进度。")

        await repository.setShouldFail(false)
        let succeeded = await viewModel.flushProgress()
        let snapshot = await repository.snapshot()
        XCTAssertTrue(succeeded)
        XCTAssertEqual(snapshot.updates.count, 1)
    }

    func testReadiumRateMappingUsesSemanticMultiplierInsteadOfRawAVRate() {
        let defaultRate = Double(AVSpeechUtteranceDefaultSpeechRate)
        let minimum = Double(AVSpeechUtteranceMinimumSpeechRate)
        let maximum = Double(AVSpeechUtteranceMaximumSpeechRate)
        XCTAssertEqual(ReadiumSpeechService.avSpeechRate(for: 0.5), min(max(defaultRate * 0.5, minimum), maximum))
        XCTAssertEqual(ReadiumSpeechService.avSpeechRate(for: 1), Double(AVSpeechUtteranceDefaultSpeechRate))
        XCTAssertEqual(ReadiumSpeechService.avSpeechRate(for: 2), min(max(defaultRate * 2, minimum), maximum))
    }

    func testReadiumVoiceOrderingPrefersPublicationLanguageThenQualityAndStableName() {
        let voices = [
            SpeechVoice(identifier: "en", name: "Alex", language: "en-US", gender: .male, quality: .higher),
            SpeechVoice(identifier: "zh-low", name: "Yu", language: "zh-TW", gender: .male, quality: .low),
            SpeechVoice(identifier: "zh-z", name: "Zhi", language: "zh-CN", gender: .female, quality: .high),
            SpeechVoice(identifier: "zh-a", name: "An", language: "zh-CN", gender: .female, quality: .high)
        ]

        let ordered = ReadiumSpeechService.orderedVoices(voices, preferredLanguage: "zh-CN")

        XCTAssertEqual(ordered.map(\.identifier), ["zh-a", "zh-z", "zh-low"])
        XCTAssertEqual(
            ReadiumSpeechService.orderedVoices([voices[0]], preferredLanguage: "zh-CN").map(\.identifier),
            ["en"]
        )
    }

    func testReadiumDeviceVoicesAreBackedBySystemSpeechVoices() {
        let systemVoiceIdentifiers = Set(AVSpeechSynthesisVoice.speechVoices().map(\.identifier))
        let deviceVoices = ReadiumSpeechService.deviceVoices(preferredLanguage: "zh-CN")

        XCTAssertFalse(deviceVoices.isEmpty)
        XCTAssertTrue(deviceVoices.allSatisfy { systemVoiceIdentifiers.contains($0.identifier) })
    }

    func testNativeAdjustableSettingBindingsDoNotPostCustomAnnouncements() {
        let voices = [SpeechVoice(identifier: "voice", name: "Mei", language: "zh-CN", gender: .female, quality: .high)]
        let service = FakeSpeechService(voices: voices)
        var announcements: [String] = []
        let viewModel = makeViewModel(service: service, announcements: { announcements.append($0) })

        viewModel.setRate(1.5, announces: false)
        viewModel.selectVoice(identifier: "voice", announces: false)

        XCTAssertTrue(announcements.isEmpty)
        XCTAssertEqual(viewModel.rate, 1.5)
        XCTAssertEqual(viewModel.selectedVoiceIdentifier, "voice")
    }

    func testReadiumServiceWrapsSpeakablePublicationAndExposesDeviceVoiceFallback() async throws {
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "minimal", withExtension: "epub"))
        let publication = try await PublicationService().open(at: fixture)

        let service = try XCTUnwrap(ReadiumSpeechService(publication: publication))

        XCTAssertFalse(service.voices.isEmpty)
    }

    func testReadiumPlaybackLocatorPrefersCurrentRangeOverUtteranceStart() {
        let utteranceStart = makeLocator(progression: 0.2)
        let currentRange = makeLocator(progression: 0.37)

        let locator = ReadiumSpeechService.playbackLocator(
            utteranceLocator: utteranceStart,
            rangeLocator: currentRange
        )

        XCTAssertEqual(locator, currentRange)
    }

    private func makeViewModel(
        service: any SpeechService,
        book: Book = .fixture(title: "测试书", author: "测试作者"),
        locator: Locator? = nil,
        publication: OpenedPublication? = nil,
        repository: any BookRepository = InMemoryBookRepository(),
        announcements: @escaping (String) -> Void = { _ in },
        persistenceDelay: TimeInterval = 60,
        audioSession: any AudioSessionActivating = FakeAudioSessionActivator(),
        preferencesStore: PreferencesStore? = nil,
        appStateRestorer: AppStateRestorer? = nil,
        observesAudioSession: Bool = false,
        onProgressSaved: @escaping @MainActor () -> Void = {}
    ) -> ListeningViewModel {
        ListeningViewModel(
            book: book,
            publication: publication,
            initialLocator: locator,
            repository: repository,
            service: service,
            defaults: defaults,
            preferencesStore: preferencesStore,
            announce: announcements,
            appStateRestorer: appStateRestorer,
            observesAudioSession: observesAudioSession,
            persistenceDelay: persistenceDelay,
            audioSession: audioSession,
            onProgressSaved: onProgressSaved
        )
    }

    private func makeLocator(progression: Double = 0.25) -> Locator {
        Locator(
            href: AnyURL(string: "EPUB/chapter.xhtml")!,
            mediaType: .xhtml,
            locations: .init(progression: progression, totalProgression: progression)
        )
    }
}

@MainActor
private final class ControlledPublicationSpeechEngine: PublicationSpeechEngine {
    var callbacks: [@Sendable (NSRange) -> Void] = []
    var onSpeak: ((Int) -> Void)?
    func speak(text: String, language: Language, voiceIdentifier: String?, rate: Double,
               onRange: @escaping @Sendable (NSRange) -> Void) async throws {
        callbacks.append(onRange)
        onSpeak?(callbacks.count)
        try await Task.sleep(nanoseconds: 60_000_000_000)
    }
}

@MainActor
private final class RecordingAccessibilityScrollView: UIScrollView {
    var directions: [UIAccessibilityScrollDirection] = []

    override func accessibilityScroll(_ direction: UIAccessibilityScrollDirection) -> Bool {
        directions.append(direction)
        return true
    }
}

@MainActor
private final class FakeSpeechService: SpeechService {
    var state: SpeechPlaybackState = .stopped
    var onStateChange: ((SpeechPlaybackState) -> Void)?
    var voices: [SpeechVoice]
    var rate: Double = 1 { didSet { rateWriteCount += 1 } }
    var selectedVoiceIdentifier: String? { didSet { voiceWriteCount += 1 } }
    private(set) var rateWriteCount = 0
    private(set) var voiceWriteCount = 0

    private(set) var startedLocators: [Locator?] = []
    private(set) var pauseCount = 0
    private(set) var resumeCount = 0
    private(set) var stopCount = 0
    private(set) var previousCount = 0
    private(set) var nextCount = 0
    var startCount: Int { startedLocators.count }
    private let onResume: () -> Void

    let utterance = SpeechUtterance(
        text: "测试句子",
        locator: Locator(
            href: AnyURL(string: "EPUB/chapter.xhtml")!,
            mediaType: .xhtml,
            locations: .init(progression: 0.2, totalProgression: 0.2)
        )
    )

    init(voices: [SpeechVoice] = [], onResume: @escaping () -> Void = {}) {
        self.voices = voices
        self.onResume = onResume
    }

    func start(from locator: Locator?) { startedLocators.append(locator) }
    func pause() { pauseCount += 1 }
    func resume() {
        resumeCount += 1
        onResume()
    }
    func stop() { stopCount += 1 }
    func previous() { previousCount += 1 }
    func next() { nextCount += 1 }

    func send(_ state: SpeechPlaybackState) {
        self.state = state
        onStateChange?(state)
    }
}

@MainActor
private final class FakeAudioSessionActivator: AudioSessionActivating {
    private(set) var prepareForBackgroundSpeechCount = 0
    private(set) var activationCount = 0
    private let shouldFail: Bool
    private let onActivate: () -> Void

    init(shouldFail: Bool = false, onActivate: @escaping () -> Void = {}) {
        self.shouldFail = shouldFail
        self.onActivate = onActivate
    }

    func prepareForBackgroundSpeech() throws {
        prepareForBackgroundSpeechCount += 1
    }

    func activate() async throws {
        activationCount += 1
        onActivate()
        if shouldFail { throw ActivationError.expected }
    }

    private enum ActivationError: Error { case expected }
}

@MainActor
private final class ControlledAudioSessionActivator: AudioSessionActivating {
    private var activationContinuation: CheckedContinuation<Void, Error>?
    private var startWaiters: [CheckedContinuation<Void, Never>] = []
    private(set) var prepareForBackgroundSpeechCount = 0
    private(set) var activationCount = 0

    func prepareForBackgroundSpeech() throws {
        prepareForBackgroundSpeechCount += 1
    }

    func activate() async throws {
        activationCount += 1
        let waiters = startWaiters
        startWaiters.removeAll()
        waiters.forEach { $0.resume() }
        try await withCheckedThrowingContinuation { continuation in
            activationContinuation = continuation
        }
    }

    func waitUntilActivationStarts() async {
        guard activationCount == 0 else { return }
        await withCheckedContinuation { continuation in
            startWaiters.append(continuation)
        }
    }

    func completeSuccessfully() {
        activationContinuation?.resume()
        activationContinuation = nil
    }

    func completeWithFailure() {
        activationContinuation?.resume(throwing: ActivationError.expected)
        activationContinuation = nil
    }

    private enum ActivationError: Error { case expected }
}

private actor RecordingPositionRepository: BookRepository {
    struct Update: Sendable {
        let id: UUID
        let position: ReadingPosition?
    }

    private(set) var updates: [Update] = []
    private(set) var fullSaveCount = 0
    private var shouldFail: Bool

    init(shouldFail: Bool = false) { self.shouldFail = shouldFail }

    func setShouldFail(_ value: Bool) { shouldFail = value }
    func snapshot() -> (updates: [Update], fullSaveCount: Int) { (updates, fullSaveCount) }
    func allBooks() -> [Book] { [] }
    func recentBooks(limit: Int) -> [Book] { [] }
    func book(id: UUID) -> Book? { nil }
    func save(_ book: Book) { fullSaveCount += 1 }
    func updatePosition(id: UUID, position: ReadingPosition?) throws {
        if shouldFail { throw TestError.failed }
        updates.append(.init(id: id, position: position))
    }
    func delete(id: UUID) {}

    private enum TestError: Error { case failed }
}

private actor ControlledPositionRepository: BookRepository {
    enum Outcome { case success, failure }

    private var outcomes: [Outcome]
    private var attempted: [Double] = []
    private var saved: [Double] = []
    private var activeSaveCount = 0
    private(set) var maximumConcurrentSaveCount = 0
    private var saveContinuations: [CheckedContinuation<Void, Never>] = []
    private var startWaiters: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []

    init(outcomes: [Outcome]) { self.outcomes = outcomes }

    var startedCount: Int { attempted.count }
    var attemptedProgressions: [Double] { attempted }
    var savedProgressions: [Double] { saved }

    func allBooks() -> [Book] { [] }
    func recentBooks(limit: Int) -> [Book] { [] }
    func book(id: UUID) -> Book? { nil }
    func save(_ book: Book) {}

    func updatePosition(id: UUID, position: ReadingPosition?) async throws {
        let progression = position?.progression ?? 0
        attempted.append(progression)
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
            saved.append(progression)
        case .failure:
            throw ControlledSaveError.expected
        }
    }

    func delete(id: UUID) {}

    func waitUntilSaveStarts(_ count: Int) async {
        guard attempted.count < count else { return }
        await withCheckedContinuation { continuation in
            startWaiters.append((count, continuation))
        }
    }

    func releaseNextSave() {
        guard !saveContinuations.isEmpty else { return }
        saveContinuations.removeFirst().resume()
    }

    private func resumeSatisfiedStartWaiters() {
        let satisfied = startWaiters.filter { attempted.count >= $0.count }
        startWaiters.removeAll { attempted.count >= $0.count }
        satisfied.forEach { $0.continuation.resume() }
    }

    private enum ControlledSaveError: Error { case expected }
}
