import XCTest
import AVFoundation
import UIKit
import ReadiumNavigator
import ReadiumShared
@testable import PureVoice

final class PiperSpeechServiceTests: XCTestCase {
    func testPreviewLabelsOnlyStripKnownTerminalMarkers() {
        XCTAssertEqual(Book.epubTitle("Alice [LucidRead AI Cover E]"), "Alice")
        XCTAssertEqual(Book.epubTitle("Middlemarch [LucidRead AI F]"), "Middlemarch")
        XCTAssertEqual(Book.epubTitle("Alice [Annotated]"), "Alice [Annotated]")
        XCTAssertEqual(Book.epubTitle("A [LucidRead AI F] Story"), "A [LucidRead AI F] Story")
    }

    @MainActor
    func testReadiumSourceUsesSharedChapterTargetAndOriginalSentenceLocators() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("source.epub")
        try await EPUBBuilder().build(chapters: [
            .init(index: 0, title: "One", body: "The first chapter remains behind."),
            .init(index: 1, title: "Two", body: "The river is calm. The road is clear.")
        ], title: "Source", language: "en-US", destinationURL: url)
        let opened = try await PublicationService().open(at: url)
        let target = try XCTUnwrap(opened.chapterIndex.locator(at: 1))
        let source = try XCTUnwrap(ReadiumPiperSentenceSource(publication: opened.readiumPublication, locator: target))
        var utterances: [SpeechUtterance] = []
        while let (utterance, _) = try await source.next() { utterances.append(utterance) }
        XCTAssertTrue(utterances.contains { $0.text.contains("The river is calm.") })
        XCTAssertFalse(utterances.contains { $0.text.contains("first chapter") })
        XCTAssertTrue(utterances.allSatisfy { $0.locator.href.string == target.href.string })
        let sentence = try XCTUnwrap(utterances.first { $0.text.contains("The road is clear.") })
        let resumed = try XCTUnwrap(ReadiumPiperSentenceSource(publication: opened.readiumPublication, locator: sentence.locator))
        let resumedPiece = try await resumed.next()
        XCTAssertEqual(resumedPiece?.0.locator.href, sentence.locator.href)
        XCTAssertTrue(resumedPiece?.0.text.contains("The road is clear.") == true)
        XCTAssertFalse(resumedPiece?.0.text.contains("The river is calm.") == true)
    }

    @MainActor
    func testCanonicalTXTSourceUsesExistingChapterIndexWithoutAnotherPositionStore() async throws {
        let sourceURL = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "utf8-novel", withExtension: "txt"))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("canonical.epub")
        try await TXTCanonicalPublicationConverter().convert(originalURL: sourceURL, format: .txt,
            suggestedTitle: "TXT source", destinationURL: url)
        let opened = try await PublicationService().open(at: url)
        XCTAssertGreaterThan(opened.chapterIndex.entries.count, 1)
        for index in [0, opened.chapterIndex.entries.count - 1] {
            let target = try XCTUnwrap(opened.chapterIndex.locator(at: index))
            let source = try XCTUnwrap(ReadiumPiperSentenceSource(publication: opened.readiumPublication, locator: target))
            let piece = try await source.next()
            let utterance = try XCTUnwrap(piece?.0)
            XCTAssertFalse(utterance.text.isEmpty)
            XCTAssertEqual(opened.chapterIndex.currentIndex(for: utterance.locator), index)
            XCTAssertNotNil(opened.readiumPublication.linkWithHREF(utterance.locator.href))
        }
    }

#if DEBUG && targetEnvironment(simulator)
    private func localDirectory() throws -> URL {
        try XCTUnwrap(PiperVoiceProvider.directory)
    }

    @MainActor
    func testAlicePreviewTurnsPastFrontispiece() async throws {
        guard let path = ProcessInfo.processInfo.environment["PIPER_CATALOG_ROOT"] else {
            throw XCTSkip("Requires the local comparison files")
        }
        let file = URL(fileURLWithPath: path).appendingPathComponent("comparison-5-d/ai-cover-preview/alice-in-wonderland-E-ai-cover.epub")
        let book = try await PublicationService().open(at: file)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let navigator = try EPUBNavigatorViewController(publication: book.readiumPublication,
            initialLocation: nil, config: .init(preferences: .init(scroll: false)))
        window.rootViewController = navigator
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        for _ in 0..<60 {
            try await Task.sleep(nanoseconds: 250_000_000)
            if navigator.currentLocation?.href.string.hasSuffix("chapter-1.xhtml") == true { return }
            if navigator.currentLocation != nil { _ = await navigator.goForward(options: .init(animated: false)) }
        }
        XCTFail("Did not reach chapter 1: \(navigator.currentLocation?.href.string ?? "nil")")
    }

    @MainActor
    func testCatalogChapterRestarts() async throws {
        guard let path = ProcessInfo.processInfo.environment["PIPER_CATALOG_ROOT"] else {
            throw XCTSkip("Requires the local comparison and catalog files")
        }
        let root = URL(fileURLWithPath: path)
        let synth = LocalPiperSynthesizer(directory: try localDirectory())
        let player = PiperAudioPlayer()
        for relative in ["comparison-5-d/ai-cover-preview/alice-in-wonderland-E-ai-cover.epub",
                         "comparison-5-f/middlemarch/middlemarch-F-ai.epub"] {
            let opened = try await PublicationService().open(at: root.appendingPathComponent(relative))
            XCTAssertFalse(opened.title.contains("[LucidRead"))
            let notes = try XCTUnwrap(opened.readiumPublication.readingOrder.last)
            XCTAssertTrue(opened.isCatalogNotes(notes.href))
            let restored = try await opened.locator(from: .init(href: notes.href, locationsJSON: nil, progression: 1))
            XCTAssertTrue(restored.href.string.hasSuffix("chapter-1.xhtml"))
            XCTAssertFalse(opened.chapterIndex.entries.contains { $0.href.contains("publication-notes") })
            let service = PiperSpeechService(synthesizer: synth, player: player) {
                ReadiumPiperSentenceSource(publication: opened.readiumPublication, locator: $0)
            }
            defer { service.stop() }
            for voice in PiperVoiceCatalog.voices {
                service.selectedVoiceIdentifier = voice.identifier
                service.rate = 0.9
                for chapter in [1,2,1] {
                    let target = try XCTUnwrap(opened.chapterIndex.entries.lastIndex { $0.href.resourceHREF.hasSuffix("chapter-\(chapter).xhtml") })
                    let locator = try XCTUnwrap(opened.chapterIndex.locator(at: target))
                    service.stop()
                    service.start(from: locator)
                    for _ in 0..<200 {
                        if case .failed = service.state { break }
                        if service.state.isPlaying { break }
                        try await Task.sleep(nanoseconds: 50_000_000)
                    }
                    XCTAssertEqual(service.state.utterance?.locator.href, locator.href, "\(relative) \(voice.name) \(service.state)")
                }
            }
        }
    }

#if !PIPER_LOCAL_DEVELOPMENT || PIPER_BUNDLED_SIMULATOR
    @MainActor
    func testBundledReaderDefaultsAndExplicitSystemChoice() async throws {
        let suite = "FP16-Preferences-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PreferencesStore(defaults: defaults)
        let coordinator = SpeechSessionCoordinator(repository: InMemoryBookRepository(), preferencesStore: store,
            audioSessionFactory: { TestPiperAudioSession() })
        defer { coordinator.endSession() }
        let url = try XCTUnwrap(Bundle.main.url(forResource:"gatsby-f2", withExtension:"epub", subdirectory:"StarterF2"))
        let opened = try await PublicationService().open(at: url)
        let book = Book.fixture(originalFileURL: url, canonicalFileURL: url)
        coordinator.begin(book: book, publication: opened, locator: nil)
        let model = try XCTUnwrap(coordinator.viewModel)
        XCTAssertEqual(model.selectedVoiceIdentifier, "piper.en_US-kristin-medium")
        XCTAssertEqual(InlineVoiceCatalog.page(model.voices, index: 0).prefix(3).compactMap(\.voice), PiperVoiceCatalog.voices)
        model.selectVoice(identifier: nil, announces: false)
        XCTAssertNil(model.selectedVoiceIdentifier)
        XCTAssertNil(PreferencesStore(defaults: defaults).global.voiceIdentifier)
        store.resetDefaults()
        XCTAssertEqual(model.selectedVoiceIdentifier, "piper.en_US-kristin-medium")
        XCTAssertFalse(PiperVoiceProvider.isEnglish(book: book, language: "zh-Hans"))
        XCTAssertFalse(PiperVoiceProvider.isEnglish(book: book, language: nil))
        let chinese = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "utf8-novel", withExtension: "txt"))
        XCTAssertFalse(PiperVoiceProvider.isEnglish(book: .fixture(format: .txt, originalFileURL: chinese), language: "en-US"))
    }
#endif

    func testVoiceAuditionSamples() async throws {
        let synth = LocalPiperSynthesizer(directory: try localDirectory())
        let passage = "It was still early. Beyond the garden wall, a little light fell across the path. Could that be John, coming home at last?"
        for voice in PiperVoiceCatalog.voices {
            let pcm = try await synth.generate(text: passage, voice: voice.identifier)
            try pcm.validate()
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(voice.name + ".wav")
            defer { try? FileManager.default.removeItem(at: url) }
            let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: Double(pcm.sampleRate), channels: 1))
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(pcm.samples.count)))
            buffer.frameLength = buffer.frameCapacity
            let channel = try XCTUnwrap(buffer.floatChannelData?[0])
            pcm.samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: $0.count) }
            do {
                let output = try AVAudioFile(forWriting: url, settings: [
                    AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: pcm.sampleRate,
                    AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false
                ])
                try output.write(from: buffer)
            }
            let attachment = XCTAttachment(contentsOfFile: url)
            attachment.name = voice.name + ".wav"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    func testEnglishPhonemesAndNoLegacyDictionary() throws {
        let directory = try localDirectory()
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("lexicon-en-us.txt").path))
        let frontend = try PiperEnglishFrontend(directory: directory)
        func ipa(_ text: String) throws -> String { try frontend.pronounce(text).phones }
        let formerlyMissing = try frontend.pronounce("her or seem technician remix per")
        XCTAssertEqual(formerlyMissing.words, 6)
        XCTAssertEqual(formerlyMissing.approximated + formerlyMissing.spelled, 0)
        XCTAssertEqual(try ipa("Dr. Watson"), try ipa("Doctor Watson"))
        XCTAssertEqual(try ipa("£1,235"), try ipa("one thousand two hundred thirty five pounds"))
        XCTAssertEqual(try ipa("21st"), try ipa("twenty first"))
        XCTAssertEqual(try ipa("12.50%"), try ipa("twelve point five zero percent"))
        XCTAssertEqual(try ipa("Chapter XIV"), try ipa("Chapter fourteen"))
        XCTAssertEqual(try ipa("Gatsby’s café"), try ipa("Gatsby's cafe"))
        XCTAssertEqual(try ipa("001"), try ipa("zero zero one"))
        XCTAssertNotEqual(try ipa("U.S.A."), try ipa("us"))
        XCTAssertEqual(try frontend.pronounce("Zxqv").spelled, 1)
        XCTAssertThrowsError(try ipa("words 混合"))
        XCTAssertThrowsError(try ipa("..."))
        let chunks = LocalPiperSynthesizer.chunks(try ipa(String(repeating:"incredulously ", count:120)))
        XCTAssertGreaterThan(chunks.count, 2)
        XCTAssertTrue(chunks.allSatisfy { (1...240).contains($0.count) })
    }

    @MainActor
    func testFourRealBooksAllReadiumSentencesAndNativeSamples() async throws {
        let directory = try localDirectory()
        let frontend = try PiperEnglishFrontend(directory: directory)
        let synth = LocalPiperSynthesizer(directory: directory)
        var report = [String]()
        for entry in BundledStarterBook.all {
            let url = try XCTUnwrap(Bundle.main.url(forResource:entry.resource, withExtension:"epub", subdirectory:"StarterF2"))
            let book = try await PublicationService().open(at:url)
            let navigation = PublicationReadingFilter.navigationResourceHREFs(in: ReaderViewModel.flatten(book.tableOfContents))
            let source = try XCTUnwrap(ReadiumPiperSentenceSource(publication:book.readiumPublication, locator:nil, excludedResources:navigation))
            var words = 0, approximated = 0, spelled = 0, sentences = 0, samples = 0
            var chapters = Set<String>()
            while let (piece, lang) = try await source.next() {
                guard PiperVoiceCatalog.supports(language:lang, text:piece.text) else {
                    XCTFail("\(entry.resource): unsupported \(lang) in \(piece.locator.href.string)"); return
                }
                let output = try frontend.pronounce(piece.text)
                words += output.words
                approximated += output.approximated
                spelled += output.spelled
                sentences += 1
                chapters.insert(piece.locator.href.string)
                if samples == 0 && piece.text.count > 45 || samples == 1 && output.approximated > 0 {
                    let audio = try await synth.generate(text: piece.text, voice: PiperVoiceCatalog.voices[0].identifier)
                    try audio.validate()
                    samples += 1
                }
            }
            XCTAssertGreaterThan(words, 25000, entry.resource)
            XCTAssertGreaterThan(chapters.count, 2)
            XCTAssertEqual(samples, 2)
            XCTAssertLessThan(Double(approximated + spelled) / Double(max(1, words)), 0.025)
            report.append("\(entry.resource): \(sentences) segments, \(words) normalized words, \(approximated) rule, \(spelled) spelled, \(samples) native")
        }
        let attachment = XCTAttachment(string: report.joined(separator:"\n"))
        attachment.name = "Piper-English-Coverage"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testEnglishTXTWithGeneratedHeadingAndChineseMetadata() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root, withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:root) }
        let txt = root.appendingPathComponent("sample.txt"), epub = root.appendingPathComponent("canonical.epub")
        try "She saw her sister at 10. It was a fine day.".write(to:txt, atomically:true, encoding:.utf8)
        try await TXTCanonicalPublicationConverter().convert(originalURL:txt, format:.txt, suggestedTitle:"Test", destinationURL:epub)
        let opened = try await PublicationService().open(at:epub)
        XCTAssertTrue(PiperVoiceProvider.isEnglish(book: .fixture(format: .txt, originalFileURL: txt), language: "zh-CN"))
        let source = try XCTUnwrap(ReadiumPiperSentenceSource(publication:opened.readiumPublication, locator:nil, isTXT:true))
        let first = try await source.next()
        let (piece, lang) = try XCTUnwrap(first)
        XCTAssertTrue(piece.text.contains("her sister"))
        XCTAssertTrue(PiperVoiceCatalog.supports(language:lang,text:piece.text))
        let audio = try await LocalPiperSynthesizer(directory:localDirectory()).generate(text:piece.text,voice:PiperVoiceCatalog.voices[1].identifier)
        try audio.validate()
    }

    @MainActor
    func testNativePlaybackClockAcrossRealBookSentencesAtDoubleSpeed() async throws {
        let directory = try localDirectory()
        let url = try XCTUnwrap(Bundle.main.url(forResource:"pride-f2", withExtension:"epub", subdirectory:"StarterF2"))
        let opened = try await PublicationService().open(at:url)
        let target = try XCTUnwrap(opened.chapterIndex.locator(at:opened.chapterIndex.entries.count / 2))
        let player = PiperAudioPlayer()
        let service = PiperSpeechService(synthesizer:LocalPiperSynthesizer(directory:directory), player:player) {
            ReadiumPiperSentenceSource(publication:opened.readiumPublication, locator:$0)
        }
        defer { service.stop() }
        var heard = [SpeechUtterance]()
        service.onStateChange = {
            if case let .playing(piece) = $0, heard.last != piece { heard.append(piece) }
        }
        service.rate = 2
        service.selectedVoiceIdentifier = PiperVoiceCatalog.voices[1].identifier
        service.start(from:target)
        let deadline = ProcessInfo.processInfo.systemUptime + 50
        var paused = false
        while ProcessInfo.processInfo.systemUptime < deadline && heard.count < 4 {
            try await Task.sleep(nanoseconds: 50_000_000)
            if case .failed = service.state { XCTFail("Native playback stopped unexpectedly"); return }
            if !paused, player.position > 0.4, service.state.isPlaying {
                service.pause()
                let position = player.position
                try await Task.sleep(nanoseconds: 250_000_000)
                XCTAssertEqual(position,player.position,accuracy:0.15)
                service.resume()
                XCTAssertTrue(service.state.isPlaying)
                paused = true
            }
        }
        XCTAssertTrue(paused)
        XCTAssertGreaterThanOrEqual(heard.count,4)
        XCTAssertEqual(heard.first?.locator.href.string,target.href.string)
        XCTAssertTrue(heard.allSatisfy { !$0.text.isEmpty })
    }

    func testLocalNativeThreeVoicesAndEnglishCoverage() async throws {
        let synth = LocalPiperSynthesizer(directory: try localDirectory())
        for voice in PiperVoiceCatalog.voices {
            let pcm = try await synth.generate(text: "Dr. Watson saw her at 12:30, or so it seemed.", voice: voice.identifier)
            XCTAssertGreaterThan(pcm.duration, 0)
            XCTAssertGreaterThan(pcm.sampleRate, 0)
        }
        do {
            _ = try await synth.generate(text: "Read 中文.", voice: PiperVoiceCatalog.voices[0].identifier)
            XCTFail("Unsupported script must not disappear")
        } catch PiperSpeechError.unsupportedText { }
    }
#endif
    @MainActor
    func testChangingPiperVoiceWhilePausedBeforeFirstAudioDiscardsOldInference() async throws {
        let synth = GenerationControlledPiperSynthesizer()
        let player = TestPiperPlayer()
        var requestedLocators: [Locator?] = []
        let piper = PiperSpeechService(synthesizer: synth, player: player) { locator in
            requestedLocators.append(locator)
            return TestPiperSource([self.piece(0)])
        }
        let service = ProviderRoutingSpeechService(system: RoutingTestSpeechService(voices: []), piper: piper)
        let firstVoice = PiperVoiceCatalog.voices[0].identifier
        let secondVoice = PiperVoiceCatalog.voices[1].identifier
        service.selectedVoiceIdentifier = firstVoice
        var publishedLocators: [Locator] = []
        service.onStateChange = { if let locator = $0.utterance?.locator { publishedLocators.append(locator) } }
        service.start(from: nil)
        for _ in 0..<100 {
            if await synth.voices().count == 1 { break }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        service.pause()
        service.selectedVoiceIdentifier = secondVoice
        for _ in 0..<100 {
            if await synth.voices().count == 2 { break }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        let voices = await synth.voices()
        XCTAssertEqual(voices, [firstVoice, secondVoice])
        XCTAssertEqual(requestedLocators.count, 2)
        XCTAssertTrue(requestedLocators.allSatisfy { $0 == nil })
        await synth.finish(index: 0, sample: 0.2)
        for _ in 0..<20 { await Task.yield() }
        XCTAssertEqual(player.enqueued, 0)
        await synth.finish(index: 1, sample: 0.7)
        try await wait { player.enqueued == 1 }
        XCTAssertEqual(player.enqueuedSamples, [0.7])
        XCTAssertTrue(publishedLocators.isEmpty)
        XCTAssertFalse(service.state.isPlaybackRequested)
        service.resume()
        try await wait { service.state.isPlaying }
        XCTAssertEqual(service.state.utterance?.locator, piece(0).locator)
        XCTAssertEqual(service.activeVoiceIdentifier, secondVoice)
        service.stop()
    }

    @MainActor
    func testCoordinatorVoicePickerPreservesLoadingIntentWithoutSpeculativeLocator() async throws {
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "minimal", withExtension: "epub"))
        let publication = try await PublicationService().open(at: fixture)
        let player = TestPiperPlayer()
        let piper = PiperSpeechService(synthesizer: TestPiperSynthesizer(), player: player) { _ in TestPiperSource([self.piece(0)]) }
        let system = RoutingTestSpeechService(voices: [])
        let router = ProviderRoutingSpeechService(system: system, piper: piper)
        let suite = "Piper-Loading-Picker-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let coordinator = SpeechSessionCoordinator(repository: InMemoryBookRepository(), preferencesStore: PreferencesStore(defaults: defaults),
            serviceFactory: { _ in router }, audioSessionFactory: { TestPiperAudioSession() })
        coordinator.begin(book: Book.fixture(), publication: publication, locator: nil, startsPlayback: true)
        try await wait { router.state == .loading }
        let model = try XCTUnwrap(coordinator.viewModel)
        model.beginVoiceSelection()
        XCTAssertNil(model.currentLocator)
        model.selectVoice(identifier: PiperVoiceCatalog.voices[0].identifier, announces: false)
        XCTAssertNil(model.currentLocator)
        model.endVoiceSelection()
        try await wait { model.state.isPlaying }
        XCTAssertEqual(model.currentLocator, piece(0).locator)
        coordinator.endSession()
    }

    @MainActor
    func testEmptySourceStopsInsteadOfRemainingLoading() async throws {
        let player = TestPiperPlayer()
        let service = PiperSpeechService(synthesizer: TestPiperSynthesizer(), player: player) { _ in TestPiperSource([]) }
        service.selectedVoiceIdentifier = PiperVoiceCatalog.voices[0].identifier
        service.start(from: nil)
        try await wait { service.state == .stopped }
        XCTAssertEqual(player.enqueued, 0)
        XCTAssertNil(service.state.utterance)
    }

    @MainActor
    func testProviderSwitchDuringLoadingStartsTargetAtNilOriginalLocator() {
        let system = RoutingTestSpeechService(voices: [])
        let piper = RoutingTestSpeechService(voices: PiperVoiceCatalog.voices)
        let service = ProviderRoutingSpeechService(system: system, piper: piper)
        service.start(from: nil)
        system.emit(.loading)
        service.selectedVoiceIdentifier = PiperVoiceCatalog.voices[0].identifier
        XCTAssertEqual(piper.startCount, 1)
        XCTAssertNil(piper.locator)
    }

    @MainActor
    func testResumeAfterStopRestartsAtLastAudibleOriginalLocator() async throws {
        let player = TestPiperPlayer()
        let pieces = [piece(0), piece(1), piece(2)]
        var requested: Locator?
        let service = PiperSpeechService(synthesizer: TestPiperSynthesizer(), player: player) { locator in
            requested = locator
            return TestPiperSource(pieces)
        }
        service.selectedVoiceIdentifier = PiperVoiceCatalog.voices[0].identifier
        service.start(from: pieces[0].locator)
        try await wait { player.enqueued == 3 }
        player.position = 1.2
        service.samplePlayback()
        service.stop()
        service.resume()
        XCTAssertEqual(requested, pieces[1].locator)
        service.stop()
    }

    @MainActor
    func testPausingBeforeAudiblePlaybackNeverPublishesSynthesizedLocator() async throws {
        let player = TestPiperPlayer()
        let service = PiperSpeechService(synthesizer: TestPiperSynthesizer(), player: player) { _ in
            TestPiperSource([self.piece(1)], waitsAtEnd: true)
        }
        service.selectedVoiceIdentifier = PiperVoiceCatalog.voices[0].identifier
        var publishedLocators: [Locator] = []
        service.onStateChange = { if let locator = $0.utterance?.locator { publishedLocators.append(locator) } }
        service.start(from: nil)
        try await wait { player.enqueued == 1 }
        service.pause()
        XCTAssertTrue(publishedLocators.isEmpty)
        XCTAssertEqual(service.state, .stopped)
        service.stop()
    }

    @MainActor
    func testMixedPhraseReturnsToPiperWithoutMovingLocator() async throws {
        let original = SpeechUtterance(text: "He said 你好，世界。 Then he left.", locator: piece(0).locator)
        let player = TestPiperPlayer()
        let service = PiperSpeechService(synthesizer: TestPiperSynthesizer(), player: player, fallback: { text, hint in
            XCTAssertEqual(text, "你好，世界。")
            XCTAssertEqual(SystemPhraseRenderer.voiceLanguage(text, hint: hint), "zh-CN")
            return PiperPCM(samples: Array(repeating: 0.5, count: 100), sampleRate: 100)
        }) { _ in TestPiperSource([original]) }
        service.selectedVoiceIdentifier = PiperVoiceCatalog.voices[1].identifier
        service.start(from: nil)
        defer { service.stop() }
        try await wait { player.enqueued == 3 }
        XCTAssertEqual(player.enqueuedSamples, [0.1,0.5,0.1])
        for time in [0.1, 1.5, 2.1] {
            player.position = time
            service.samplePlayback()
            XCTAssertEqual(service.state, .playing(original))
        }
        XCTAssertEqual(service.selectedVoiceIdentifier, PiperVoiceCatalog.voices[1].identifier)
    }

    @MainActor
    func testLateForeignAudioAfterChapterChangeIsIgnored() async throws {
        let player = TestPiperPlayer()
        let pending = SuspendedPiperSynthesizer()
        let first = SpeechUtterance(text: "你好", locator: piece(0).locator)
        let next = piece(1)
        let service = PiperSpeechService(synthesizer: TestPiperSynthesizer(), player: player, fallback: { text, hint in
            await pending.generate(text: text, voice: hint)
        }) { locator in TestPiperSource([locator == nil ? first : next]) }
        service.selectedVoiceIdentifier = PiperVoiceCatalog.voices[0].identifier
        service.start(from: nil)
        defer { service.stop() }
        for _ in 0..<100 {
            if await pending.waiting { break }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        let waiting = await pending.waiting
        XCTAssertTrue(waiting)
        service.start(from: next.locator)
        try await wait { service.state.isPlaying }
        await pending.finish()
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(player.enqueuedSamples, [0.1])
        XCTAssertEqual(service.state, .playing(next))
    }

    @MainActor
    func testSystemRendererProducesPiperFormat() async throws {
        let pcm = try await SystemPhraseRenderer.render("你好，世界。", hint: "en-US")
        XCTAssertEqual(pcm.sampleRate, 22050)
        try pcm.validate()
    }

    @MainActor
    func testFirstShortPhrasePlaysBeforeNextSentenceArrives() async throws {
        let player = TestPiperPlayer()
        let service = PiperSpeechService(synthesizer: TestPiperSynthesizer(sampleCount: 150), player: player) { _ in
            TestPiperSource([self.piece(1)], waitsAtEnd: true)
        }
        service.selectedVoiceIdentifier = PiperVoiceCatalog.voices[0].identifier
        service.start(from: nil)
        defer { service.stop() }
        try await wait { service.state.isPlaying }
        XCTAssertEqual(player.enqueued, 1)
    }

    @MainActor
    func testUnpunctuatedParagraphProducesBoundedAudioBeforeFinishing() async throws {
        let original = SpeechUtterance(text:String(repeating:"a long sentence ", count:1000), locator:piece(0).locator)
        var remaining = original.text[...]
        var words = [Substring]()
        while !remaining.isEmpty {
            let slice = PiperSpeechService.takePhrase(&remaining)
            XCTAssertLessThanOrEqual(slice.count, 128)
            XCTAssertLessThanOrEqual(slice.split(separator: " ").count, 15)
            words += slice.split(separator:" ")
        }
        XCTAssertEqual(words, original.text.split(separator:" "))
        let player = TestPiperPlayer()
        let service = PiperSpeechService(synthesizer:TestPiperSynthesizer(sampleCount:400), player:player) { _ in
            TestPiperSource([original])
        }
        service.selectedVoiceIdentifier = PiperVoiceCatalog.voices[0].identifier
        service.start(from:nil)
        defer { service.stop() }
        try await wait { player.enqueued >= 3 }
        XCTAssertEqual(player.enqueued, 3)
        XCTAssertEqual(service.state, .playing(original))
    }

    @MainActor
    func testNextUsesTextLookaheadWhileLongSentenceFillsBuffer() async throws {
        let pieces = [piece(0), piece(1), piece(2)]
        let player = TestPiperPlayer()
        var requested: Locator?
        let service = PiperSpeechService(synthesizer: TestPiperSynthesizer(sampleCount: 2_000), player: player) { locator in
            requested = locator
            return TestPiperSource(pieces)
        }
        service.selectedVoiceIdentifier = PiperVoiceCatalog.voices[0].identifier
        service.start(from: pieces[0].locator)
        try await wait { player.enqueued == 1 }
        for _ in 0..<20 { await Task.yield() }
        XCTAssertEqual(player.enqueued, 1)
        service.next()
        XCTAssertEqual(requested, pieces[1].locator)
        service.stop()
    }

    @MainActor
    func testLookaheadNeverPublishesFutureLocatorAndPausePreservesSamplePosition() async throws {
        let pieces = [piece(0), piece(1), piece(2)]
        let player = TestPiperPlayer()
        let service = PiperSpeechService(synthesizer: TestPiperSynthesizer(), player: player) { _ in TestPiperSource(pieces) }
        service.selectedVoiceIdentifier = PiperVoiceCatalog.voices[0].identifier
        var played: [SpeechUtterance] = []
        service.onStateChange = { if case let .playing(value) = $0 { played.append(value) } }
        service.start(from: pieces[0].locator)
        try await wait { player.enqueued == 3 }
        XCTAssertEqual(played, [pieces[0]])
        player.position = 0.4
        service.pause()
        XCTAssertEqual(service.state, .paused(pieces[0]))
        XCTAssertEqual(player.position, 0.4)
        service.resume()
        XCTAssertEqual(player.position, 0.4)
        XCTAssertEqual(service.state, .playing(pieces[0]))
        XCTAssertEqual(player.stopCount, 1)
        player.position = 1.1
        service.samplePlayback()
        XCTAssertEqual(service.state, .playing(pieces[1]))
        XCTAssertEqual(played.last?.locator, pieces[1].locator)
        service.stop()
    }

    @MainActor
    func testLateInferenceAfterStopCannotEnqueueOrPublish() async throws {
        let synth = SuspendedPiperSynthesizer()
        let player = TestPiperPlayer()
        let service = PiperSpeechService(synthesizer: synth, player: player) { _ in TestPiperSource([self.piece(0)]) }
        service.selectedVoiceIdentifier = PiperVoiceCatalog.voices[0].identifier
        service.start(from: nil)
        for _ in 0..<100 { if await synth.waiting { break }; await Task.yield() }
        service.stop()
        await synth.finish()
        for _ in 0..<50 { await Task.yield() }
        XCTAssertEqual(player.enqueued, 0)
        XCTAssertEqual(service.state, .stopped)
    }

    @MainActor
    func testUnsupportedLanguageFailsExplicitlyWithoutAudio() async throws {
        let player = TestPiperPlayer()
        let service = PiperSpeechService(synthesizer: TestPiperSynthesizer(), player: player) { _ in
            TestPiperSource([self.piece(0)], language: "zh-CN")
        }
        service.selectedVoiceIdentifier = PiperVoiceCatalog.voices[0].identifier
        service.start(from: nil)
        try await wait { if case .failed = service.state { return true }; return false }
        XCTAssertEqual(player.enqueued, 0)
        XCTAssertEqual(service.state, .failed(SpeechFailureNotice.piperUnavailable.message(language: .chinese)))
    }

    @MainActor
    func testRateChangeDoesNotRestartOrDiscardPausedPCM() async throws {
        let player = TestPiperPlayer()
        let service = PiperSpeechService(synthesizer: TestPiperSynthesizer(), player: player) { _ in TestPiperSource([self.piece(0)]) }
        service.selectedVoiceIdentifier = PiperVoiceCatalog.voices[0].identifier
        service.start(from: nil)
        try await wait { service.state.isPlaying }
        player.position = 0.23
        service.pause()
        service.rate = 2
        service.resume()
        XCTAssertEqual(player.rate, 2)
        XCTAssertEqual(player.position, 0.23)
        XCTAssertEqual(player.enqueued, 1)
        service.stop()
    }

    @MainActor
    func testProviderRoutingPreservesSystemDefaultsAndOriginalLocator() {
        let system = RoutingTestSpeechService(voices: [])
        let piper = RoutingTestSpeechService(voices: PiperVoiceCatalog.voices)
        let service = ProviderRoutingSpeechService(system: system, piper: piper)
        let utterance = piece(0)
        service.start(from: utterance.locator)
        XCTAssertEqual(system.locator, utterance.locator)
        system.emit(.playing(utterance))
        service.selectedVoiceIdentifier = PiperVoiceCatalog.voices[1].identifier
        XCTAssertEqual(piper.locator, utterance.locator)
        XCTAssertEqual(piper.selectedVoiceIdentifier, PiperVoiceCatalog.voices[1].identifier)
        piper.emit(.playing(utterance))
        piper.emit(.failed("Stopped explicitly"))
        service.selectedVoiceIdentifier = nil
        XCTAssertEqual(system.locator, utterance.locator)
        XCTAssertNil(system.selectedVoiceIdentifier)
    }

    func testInlineCatalogOnlyExposesPiperWhenActuallyAvailable() {
        XCTAssertEqual(PiperVoiceProvider.availableVoices, PiperVoiceCatalog.voices)
        XCTAssertFalse(InlineVoiceCatalog.choices([]).contains { PiperVoiceCatalog.contains($0.voice?.identifier) })
        XCTAssertEqual(InlineVoiceCatalog.choices(PiperVoiceCatalog.voices).filter { PiperVoiceCatalog.contains($0.voice?.identifier) }.count, 3)
        XCTAssertFalse(PiperVoiceCatalog.supports(language: "en", text: "Hello 世界"))
        XCTAssertFalse(PiperVoiceCatalog.supports(language: "fr", text: "Bonjour"))
    }

    private func piece(_ index: Int) -> SpeechUtterance {
        .init(text: "Sentence \(index).", locator: Locator(href: AnyURL(string: "chapter.xhtml")!, mediaType: .xhtml,
            locations: .init(progression: Double(index) / 10), text: .init(highlight: "Sentence \(index).")))
    }
    @MainActor private func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<100 { if condition() { return }; try await Task.sleep(nanoseconds: 5_000_000) }
        XCTFail("Piper state did not settle")
    }
}

private actor TestPiperSynthesizer: PiperSynthesizing {
    let sampleCount: Int
    init(sampleCount: Int = 100) { self.sampleCount = sampleCount }
    func generate(text: String, voice: String) -> PiperPCM { .init(samples: Array(repeating: 0.1, count: sampleCount), sampleRate: 100) }
}
private actor SuspendedPiperSynthesizer: PiperSynthesizing {
    private var continuation: CheckedContinuation<PiperPCM, Never>?
    var waiting: Bool { continuation != nil }
    func generate(text: String, voice: String) async -> PiperPCM {
        await withCheckedContinuation { continuation = $0 }
    }
    func finish() { continuation?.resume(returning: .init(samples: [0.1], sampleRate: 1)); continuation = nil }
}
private actor GenerationControlledPiperSynthesizer: PiperSynthesizing {
    private var requestedVoices: [String] = []
    private var continuations: [Int: CheckedContinuation<PiperPCM, Never>] = [:]
    func voices() -> [String] { requestedVoices }
    func generate(text: String, voice: String) async -> PiperPCM {
        let index = requestedVoices.count
        requestedVoices.append(voice)
        return await withCheckedContinuation { continuations[index] = $0 }
    }
    func finish(index: Int, sample: Float) {
        continuations.removeValue(forKey: index)?.resume(returning: .init(samples: Array(repeating: sample, count: 100), sampleRate: 100))
    }
}
@MainActor private final class TestPiperSource: PiperSentenceSource {
    var pieces: [SpeechUtterance]
    let language: String
    let waitsAtEnd: Bool
    init(_ pieces: [SpeechUtterance], language: String = "en-US", waitsAtEnd: Bool = false) {
        self.pieces = pieces; self.language = language; self.waitsAtEnd = waitsAtEnd
    }
    func next() async throws -> (SpeechUtterance, String)? {
        if pieces.isEmpty, waitsAtEnd { try await Task.sleep(nanoseconds: 10_000_000_000) }
        return pieces.isEmpty ? nil : (pieces.removeFirst(), language)
    }
}
@MainActor private final class TestPiperPlayer: PiperPCMPlaying {
    var position = 0.0
    var rate = 1.0
    var enqueued = 0
    var enqueuedSamples: [Float] = []
    var stopCount = 0
    func enqueue(_ pcm: PiperPCM) { enqueued += 1; if let sample = pcm.samples.first { enqueuedSamples.append(sample) } }
    func play() {}
    func pause() {}
    func stop() { stopCount += 1; position = 0 }
}
@MainActor private final class RoutingTestSpeechService: SpeechService {
    var state: SpeechPlaybackState = .stopped
    var onStateChange: ((SpeechPlaybackState) -> Void)?
    let voices: [SpeechVoice]
    var rate = 1.0
    var selectedVoiceIdentifier: String?
    var locator: Locator?
    var startCount = 0
    init(voices: [SpeechVoice]) { self.voices = voices }
    func start(from locator: Locator?) { self.locator = locator; startCount += 1; emit(.loading) }
    func pause() { if let value = state.utterance { emit(.paused(value)) } else { emit(.stopped) } }
    func resume() {}
    func stop() { emit(.stopped) }
    func previous() {}
    func next() {}
    func emit(_ value: SpeechPlaybackState) { state = value; onStateChange?(value) }
}
@MainActor private final class TestPiperAudioSession: AudioSessionActivating {
    func prepareForBackgroundSpeech() {}
    func activate() async {}
}
