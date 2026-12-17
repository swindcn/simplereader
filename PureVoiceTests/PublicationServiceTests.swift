@preconcurrency import ReadiumShared
import CryptoKit
import enum ReadiumStreamer.PublicationOpenError
import XCTest
@testable import PureVoice

@MainActor
final class PublicationServiceTests: XCTestCase {
    func testFourBundledF2BooksHaveExactSourcesCoversAndReadableChapters() async throws {
        XCTAssertEqual(BundledStarterBook.all.count, 4)
        let bundle = Bundle.main
        XCTAssertNil(bundle.url(forResource: "pg79182-images-3", withExtension: "epub"))
        var totalBytes = 0
        for entry in BundledStarterBook.all {
            let url = try XCTUnwrap(bundle.url(forResource: entry.resource, withExtension: "epub", subdirectory: "StarterF2"))
            let data = try Data(contentsOf: url)
            totalBytes += data.count
            XCTAssertEqual(SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(), entry.sha256)
            let opened = try await PublicationService().open(at: url)
            let cover = try await opened.readiumPublication.cover().get()
            XCTAssertNotNil(cover, entry.resource)
            XCTAssertGreaterThan(opened.chapterIndex.entries.count, 0, entry.resource)
            for index in Set([0, opened.chapterIndex.entries.count - 1]) {
                let locator = try XCTUnwrap(opened.chapterIndex.locator(at: index))
                let iterator = try XCTUnwrap(opened.readiumPublication.content(from: locator)?.iterator())
                let element = try await iterator.next()
                XCTAssertNotNil(element, entry.resource)
            }
        }
        XCTAssertEqual(totalBytes, 1_426_682)
    }

    func testLocalFCatalogAll120BooksOpenAndRestoreChapterTargets() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let source = root.appendingPathComponent("docs/book-catalog/catalog-us-120.json")
        guard FileManager.default.fileExists(atPath: source.path),
              FileManager.default.fileExists(atPath: root.appendingPathComponent("output/book-catalog-v1.2.0/books").path) else {
            throw XCTSkip("Local F catalog assets are not bundled into the test target")
        }
        let document = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: source)) as? [String: Any])
        let books = try XCTUnwrap(document["books"] as? [[String: Any]])
        XCTAssertEqual(books.count, 120)
        let service = PublicationService()
        var report: [String] = []
        for book in books {
            let id = try XCTUnwrap(book["id"] as? String)
            let metadata = try XCTUnwrap(book["file"] as? [String: Any])
            let relative = try CatalogAssetPath.validated(XCTUnwrap(metadata["path"] as? String))
            let started = ProcessInfo.processInfo.systemUptime
            let opened = try await service.open(at: root.appendingPathComponent(relative))
            let count = opened.chapterIndex.entries.count
            XCTAssertGreaterThan(count, 0, id)
            for index in Set([0, count / 2, count - 1]).sorted() where index >= 0 {
                let locator = try XCTUnwrap(opened.chapterIndex.locator(at: index), id)
                XCTAssertEqual(opened.chapterIndex.currentIndex(for: locator), index, id)
                let iterator = try XCTUnwrap(opened.readiumPublication.content(from: locator)?.iterator(), id)
                let content = try await iterator.next()
                XCTAssertNotNil(content, "\(id), chapter \(index)")
                let position = try opened.readingPosition(from: locator)
                let restored = try await opened.locator(from: position)
                XCTAssertEqual(opened.chapterIndex.currentIndex(for: restored), index, id)
            }
            report.append("\(id): \(count) chapters; \(ProcessInfo.processInfo.systemUptime - started) seconds")
        }
        let attachment = XCTAttachment(string: report.joined(separator: "\n"))
        attachment.name = "F-Catalog-120-Readium-Chapter-Verification"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
    func testContinuousParagraphTargetsStartSpeechAtSelectedParagraph() async throws {
        let url = temporaryDirectory.appendingPathComponent("paragraphs.epub")
        try await EPUBBuilder().build(chapters: [.init(index: 0, title: "One", body: "First paragraph.\nSecond paragraph.")],
                                      title: "Positions", language: "en-US", destinationURL: url)
        let publication = try await PublicationService().open(at: url)
        let reference = try XCTUnwrap(publication.continuousChapterReferences().first)
        let chapter = try await publication.continuousChapter(for: reference)
        XCTAssertEqual(chapter.paragraphSelectors, ["body > p:nth-child(2)", "body > p:nth-child(3)"])
        let locator = Locator(href: AnyURL(string: reference.href)!, mediaType: .xhtml,
                              locations: .init(otherLocations: ["cssSelector": chapter.paragraphSelectors[1]]),
                              text: .init(highlight: chapter.paragraphs[1]))
        let iterator = try XCTUnwrap(publication.readiumPublication.content(from: locator)?.iterator())
        let element = try await iterator.next()
        XCTAssertEqual(element?.locator.text.highlight, "Second paragraph.")
    }
    func testResourceLookupKeepsRelativeAliasesWithoutMixingDifferentFolders() {
        var lookup = PublicationResourceLookup<Int>()
        lookup.insert(1, for: "EPUB/one/chapter.xhtml")
        XCTAssertEqual(lookup.value(for: "one/chapter.xhtml#title"), 1)
        XCTAssertNil(lookup.value(for: "two/chapter.xhtml"))
        lookup.insert(2, for: "EPUB/two/chapter.xhtml")
        XCTAssertNil(lookup.value(for: "chapter.xhtml"))
        XCTAssertTrue(lookup.containsMatch(for: "chapter.xhtml"))
        XCTAssertEqual(lookup.value(for: "EPUB/two/chapter.xhtml"), 2)
        var short = PublicationResourceLookup<Int>()
        short.insert(3, for: "chapter.xhtml")
        XCTAssertEqual(short.value(for: "EPUB/chapter.xhtml"), 3)
    }

    func testIndexMergesRelativeAndCanonicalTargetsForOneResource() async throws {
        let index = PublicationChapterIndex(entries: ReaderViewModel.flatten([
            PublicationTOCItem(title: "One", href: "story.xhtml#one"),
            PublicationTOCItem(title: "Two", href: "EPUB/story.xhtml#two")
        ]))
        await index.prepare(in: Publication(manifest: Manifest(readingOrder: [Link(href: "EPUB/story.xhtml", mediaType: .xhtml)])))
        try index.installHTML(Data("<html><body><h1 id='one'>One</h1><p>First.</p><h1 id='two'>Two</h1></body></html>".utf8), resource: "EPUB/story.xhtml")
        XCTAssertEqual(index.currentIndex(for: index.locator(at: 0)), 0)
        XCTAssertEqual(index.currentIndex(for: index.locator(at: 1)), 1)
    }

    func testThirteenThousandChapterIndexAndScrollReferencesRemainBounded() async throws {
        let toc = (0..<13_100).map {
            PublicationTOCItem(title: "Chapter \($0)", href: "EPUB/chapter-\($0).xhtml")
        }
        let publication = Publication(manifest: Manifest(readingOrder: toc.map { Link(href: $0.href, mediaType: .xhtml) }))
        let start = ProcessInfo.processInfo.systemUptime
        let opened = OpenedPublication(publication: publication, title: "Large fixture", author: nil, coverURL: nil, tableOfContents: toc)
        await opened.chapterIndex.prepare(in: publication)
        let references = opened.continuousChapterReferences()
        XCTAssertEqual(references.count, toc.count)
        for index in [0, 6_500, 13_099] {
            let locator = try XCTUnwrap(opened.chapterIndex.locator(at: index))
            XCTAssertEqual(opened.chapterIndex.currentIndex(for: locator), index)
            XCTAssertEqual(references[index].title, toc[index].title)
        }
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 3)
    }

    func testOptInLargeTXTConversionAndOpening() async throws {
        guard let name = UserDefaults(suiteName: "com.lucidread.import-diagnostics")?.string(forKey: "fileName"),
              name == URL(fileURLWithPath: name).lastPathComponent else { throw XCTSkip("Opt-in local large TXT diagnostic") }
        let source = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Inbox").appendingPathComponent(name)
        let output = temporaryDirectory.appendingPathComponent("diagnostic.epub")
        let start = ProcessInfo.processInfo.systemUptime
        try await Task.detached(priority: .userInitiated) {
            try await TXTCanonicalPublicationConverter().convert(originalURL: source, format: .txt,
                suggestedTitle: "Local TXT diagnostic", destinationURL: output)
        }.value
        let converted = ProcessInfo.processInfo.systemUptime
        let conversion = XCTAttachment(string: "conversionSeconds=\(converted - start)")
        conversion.lifetime = .keepAlways
        add(conversion)
        let publication = try await PublicationService().open(at: output)
        let opened = ProcessInfo.processInfo.systemUptime
        XCTAssertGreaterThan(publication.chapterIndex.entries.count, 10_000)
        let scrollStart = ProcessInfo.processInfo.systemUptime
        XCTAssertEqual(publication.continuousChapterReferences().count, publication.readiumPublication.readingOrder.count)
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - scrollStart, 3)
        for index in [0, publication.chapterIndex.entries.count / 2, publication.chapterIndex.entries.count - 1] {
            let locator = try XCTUnwrap(publication.chapterIndex.locator(at: index))
            XCTAssertEqual(publication.chapterIndex.currentIndex(for: locator), index)
            let iterator = try XCTUnwrap(publication.readiumPublication.content(from: locator)?.iterator())
            let content = try await iterator.next()
            XCTAssertNotNil(content)
            let position = try publication.readingPosition(from: locator)
            let restored = try await publication.locator(from: position)
            XCTAssertEqual(restored.href, locator.href)
        }
        let timing = XCTAttachment(string: "openSeconds=\(opened - converted) chapterCount=\(publication.chapterIndex.entries.count)")
        timing.lifetime = .keepAlways
        add(timing)
        XCTAssertLessThan(opened - converted, 10)
    }

    func testManySeparateChapterResourcesPrepareWithoutQuadraticScans() async throws {
        let entries = (0..<1_200).map {
            ReaderTOCEntry(id: "\($0)", title: "Chapter \($0)", href: "chapter-\($0).xhtml", level: 0)
        }
        let publication = Publication(manifest: Manifest(readingOrder: entries.map {
            Link(href: "EPUB/\($0.href)", mediaType: .xhtml)
        }))
        let start = ProcessInfo.processInfo.systemUptime
        let index = PublicationChapterIndex(entries: entries)
        await index.prepare(in: publication)
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        XCTAssertEqual(index.entries.count, 1_200)
        XCTAssertLessThan(elapsed, 2, "Opening chapter-per-file publications must not scan every TOC entry for every resource")
        let timing = XCTAttachment(string: "chapterCount=1200 indexSeconds=\(elapsed)")
        timing.lifetime = .keepAlways
        add(timing)
    }

    func testLogicalChaptersResolveNestedSameResourceAnchorsAndBodySelectors() throws {
        let index = PublicationChapterIndex(entries: ReaderViewModel.flatten([
            PublicationTOCItem(title: "Book", href: "story.xhtml#one", children: [
                PublicationTOCItem(title: "One", href: "story.xhtml#one"),
                PublicationTOCItem(title: "Two", href: "story.xhtml#two"),
                PublicationTOCItem(title: "Three", href: "story.xhtml#three")
            ])
        ]))
        try index.installHTML(Data("<html><body><h1 id='one'>One</h1><p>First.</p><h1 id='two'>Two</h1><p>Second.</p><h1 id='three'>Three</h1><p>Third.</p></body></html>".utf8), resource: "story.xhtml")
        XCTAssertEqual(index.entries.map(\.title), ["One", "Two", "Three"])
        let body = Locator(href: AnyURL(string: "story.xhtml")!, mediaType: .xhtml,
                           locations: .init(otherLocations: ["cssSelector": "body > p:nth-child(4)"]))
        XCTAssertEqual(index.currentIndex(for: body), 1)
        XCTAssertEqual(index.targetIndex(for: .next, locator: body), 2)
        XCTAssertEqual(index.targetIndex(for: .previous, locator: body), 0)
        let target = try XCTUnwrap(index.locator(at: 2))
        XCTAssertEqual(target.locations.cssSelector, "body > h1:nth-child(5)")
        XCTAssertEqual(target.locations.fragments, ["three"])
        XCTAssertEqual(index.currentIndex(for: target), 2)
        XCTAssertNil(index.targetIndex(for: .next, locator: target))
    }

    func testLockScreenChapterProgressUsesLogicalBoundariesNotWholeResourceProgress() throws {
        let index = PublicationChapterIndex(entries: ReaderViewModel.flatten([
            PublicationTOCItem(title: "One", href: "story.xhtml#one"),
            PublicationTOCItem(title: "Two", href: "story.xhtml#two")
        ]))
        let body = Locator(href: AnyURL(string: "story.xhtml")!, mediaType: .xhtml,
                           locations: .init(progression: 0.9, otherLocations: ["cssSelector": "body > p:nth-child(4)"]))
        XCTAssertNil(index.playbackChapter(for: body)?.percent)
        try index.installHTML(Data("<html><body><h1 id='one'>One</h1><p>A.</p><h1 id='two'>Two</h1><p>B.</p></body></html>".utf8), resource: "story.xhtml")
        let progress = try XCTUnwrap(index.playbackChapter(for: body))
        XCTAssertEqual(progress.title, "Two")
        XCTAssertEqual(progress.percent, 50)
        let start = try XCTUnwrap(index.locator(at: 1))
        XCTAssertEqual(index.playbackChapter(for: start)?.percent, 0)
        XCTAssertNil(index.playbackChapter(for: nil))
    }

    func testSingleResourceChapterProgressRejectsInvalidValues() throws {
        let index = PublicationChapterIndex(entries: ReaderViewModel.flatten([
            PublicationTOCItem(title: "One", href: "one.xhtml"),
            PublicationTOCItem(title: "Two", href: "two.xhtml")
        ]))
        var locator = try XCTUnwrap(index.locator(at: 0))
        locator.locations.progression = 0.359
        XCTAssertEqual(index.playbackChapter(for: locator)?.percent, 35)
        locator.locations.progression = .nan
        XCTAssertNil(index.playbackChapter(for: locator)?.percent)
    }

    func testChapterIndexPreservesParentTextAndRejectsMissingAnchor() throws {
        let index = PublicationChapterIndex(entries: ReaderViewModel.flatten([
            PublicationTOCItem(title: "Prologue", href: "story.xhtml", children: [
                PublicationTOCItem(title: "One", href: "story.xhtml#one"),
                PublicationTOCItem(title: "Broken", href: "story.xhtml#missing")
            ])
        ]))
        try index.installHTML(Data("<html><body><p>Introduction.</p><h1 id='one'>One</h1><p>Body.</p></body></html>".utf8), resource: "story.xhtml")
        XCTAssertEqual(index.entries.map(\.title), ["Prologue", "One", "Broken"])
        XCTAssertNil(index.locator(at: 2))
        let first = try XCTUnwrap(index.locator(at: 0))
        XCTAssertEqual(index.currentIndex(for: first), 0)
        let body = Locator(href: AnyURL(string: "story.xhtml")!, mediaType: .xhtml,
                           locations: .init(otherLocations: ["cssSelector": "body > p:nth-child(3)"]))
        XCTAssertEqual(index.currentIndex(for: body), 1)
    }

    func testNavigationAnchorDoesNotExcludeSharedBodyResource() {
        let entries = ReaderViewModel.flatten([
            PublicationTOCItem(title: "Contents", href: "story.xhtml#toc"),
            PublicationTOCItem(title: "One", href: "story.xhtml#one")
        ])
        XCTAssertTrue(PublicationReadingFilter.navigationResourceHREFs(in: entries).isEmpty)
        XCTAssertEqual(PublicationReadingFilter.readableTopLevelChapters(in: entries).map(\.title), ["One"])
    }

    func testChapterAnchorInsideHeadingMatchesParagraphLevelSpeechPosition() throws {
        let index = PublicationChapterIndex(entries: ReaderViewModel.flatten([
            PublicationTOCItem(title: "One", href: "story.xhtml#one"),
            PublicationTOCItem(title: "Two", href: "story.xhtml#two")
        ]))
        try index.installHTML(Data("<html><body><h1 id='one'>One</h1><p>Body.</p><h1><span id='two'>Two</span></h1><p>Second.</p></body></html>".utf8), resource: "story.xhtml")
        let locator = Locator(href: AnyURL(string: "story.xhtml")!, mediaType: .xhtml,
                              locations: .init(otherLocations: ["cssSelector": "body > h1:nth-child(3)"]))
        XCTAssertEqual(index.currentIndex(for: locator), 1)
    }

    func testFastSpeechTextResolvesLegacySelectorsAndPreservesParagraphOrder() throws {
        let html = "<html><body><div id='story'><p class='para'>First <em>sentence.</em></p><!-- comment --><p class='para'>Second sentence.</p></div></body></html>"
        let parsed = try XCTUnwrap(FastSpeechText.parse(Data(html.utf8),
            selector: "#story > p.para:nth-child(2)", fragment: nil))
        XCTAssertEqual(parsed.records.map(\.text), ["First sentence.", "Second sentence."])
        XCTAssertEqual(parsed.startIndex, 1)
        XCTAssertEqual(parsed.records[1].selector, "body > div:nth-child(1) > p:nth-child(2)")
    }

    func testFastSpeechTextKeepsAnchorsAndFallsBackForUnsupportedContent() throws {
        let html = "<html><body><h1 id='chapter-two'>Chapter Two</h1><p>Body.</p></body></html>"
        let parsed = try XCTUnwrap(FastSpeechText.parse(Data(html.utf8), selector: nil, fragment: "chapter-two"))
        XCTAssertEqual(parsed.startIndex, 0)
        XCTAssertEqual(parsed.records.map(\.text), ["Chapter Two", "Body."])
        XCTAssertNil(try FastSpeechText.parse(Data("<html><body><div>Unwrapped text</div></body></html>".utf8), selector: nil, fragment: nil))
        XCTAssertNil(try FastSpeechText.parse(Data("<html><body><p>Hello <span lang='fr'>bonjour</span></p></body></html>".utf8), selector: nil, fragment: nil))
        XCTAssertNil(try FastSpeechText.parse(Data(html.utf8), selector: "#missing", fragment: nil))
    }

    func testFastSpeechTextHandlesManySiblingsWithoutGeneratingExpensiveSelectors() throws {
        let html = "<html><body><div>" + (0..<8_000).map { "<p>Sentence \($0).</p>" }.joined() + "</div></body></html>"
        let start = ProcessInfo.processInfo.systemUptime
        let parsed = try XCTUnwrap(FastSpeechText.parse(Data(html.utf8), selector: nil, fragment: nil))
        XCTAssertEqual(parsed.records.count, 8_000)
        XCTAssertEqual(parsed.records.last?.text, "Sentence 7999.")
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 5)
    }
    nonisolated(unsafe) private var temporaryDirectory: URL!

    override func setUpWithError() throws {
        temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PublicationServiceTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let temporaryDirectory {
            try? FileManager.default.removeItem(at: temporaryDirectory)
        }
        temporaryDirectory = nil
    }

    func testOpensEPUBAndNormalizesMetadataAndStableCover() async throws {
        let epubURL = try copyFixture("minimal.epub")
        let service = PublicationService()

        let metadata = try await service.openPublication(at: epubURL)

        XCTAssertEqual(metadata.title, "无障碍阅读示例")
        XCTAssertEqual(metadata.author, "示例作者")
        let coverURL = try XCTUnwrap(metadata.coverURL)
        XCTAssertEqual(coverURL, epubURL.deletingLastPathComponent().appendingPathComponent("cover"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: coverURL.path))
        XCTAssertFalse(try Data(contentsOf: coverURL).isEmpty)

        let opened = try await service.open(at: epubURL)
        XCTAssertEqual(opened.coverURL, coverURL)
        XCTAssertTrue(opened.readiumPublication.conforms(to: .epub))
    }

    func testReaderOpenDoesNotCreateOrRewriteStableCover() async throws {
        let withoutCover = try copyFixture("minimal.epub")
        let service = PublicationService()

        let firstOpened = try await service.open(at: withoutCover)

        XCTAssertNil(firstOpened.coverURL)
        let coverURL = withoutCover.deletingLastPathComponent().appendingPathComponent("cover")
        XCTAssertFalse(FileManager.default.fileExists(atPath: coverURL.path))

        let sentinel = Data("existing cover".utf8)
        try sentinel.write(to: coverURL)
        let secondOpened = try await service.open(at: withoutCover)

        XCTAssertEqual(secondOpened.coverURL, coverURL)
        XCTAssertEqual(try Data(contentsOf: coverURL), sentinel)
    }

    func testReaderOpenSucceedsWithoutCoverInReadOnlyDirectory() async throws {
        let readOnlyDirectory = temporaryDirectory.appendingPathComponent("read-only", isDirectory: true)
        try FileManager.default.createDirectory(at: readOnlyDirectory, withIntermediateDirectories: true)
        let epubURL = readOnlyDirectory.appendingPathComponent("minimal.epub")
        try FileManager.default.copyItem(at: fixtureURL("minimal.epub"), to: epubURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: readOnlyDirectory.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: readOnlyDirectory.path)
        }

        let opened = try await PublicationService().open(at: epubURL)

        XCTAssertEqual(opened.title, "无障碍阅读示例")
        XCTAssertNil(opened.coverURL)
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: readOnlyDirectory.appendingPathComponent("cover").path
            )
        )
    }

    func testExtractsNestedTableOfContents() async throws {
        let opened = try await PublicationService().open(at: try copyFixture("minimal.epub"))

        XCTAssertEqual(opened.tableOfContents, [
            PublicationTOCItem(
                title: "第一章 起点",
                href: "EPUB/chapter-1.xhtml",
                children: [PublicationTOCItem(title: "第一节", href: "EPUB/chapter-1.xhtml#section-1")]
            ),
            PublicationTOCItem(title: "第二章 继续", href: "EPUB/chapter-2.xhtml")
        ])
    }

    func testLoadsContinuousReaderChapterTextFromReadingOrder() async throws {
        let opened = try await PublicationService().open(at: try copyFixture("minimal.epub"))

        let references = opened.continuousChapterReferences()
        let first = try await opened.continuousChapter(for: references[0])
        let second = try await opened.continuousChapter(for: references[1])

        XCTAssertEqual(references.map(\.href), ["EPUB/chapter-1.xhtml", "EPUB/chapter-2.xhtml"])
        XCTAssertEqual(first.title, "第一章 起点")
        XCTAssertEqual(first.paragraphs, ["第一节内容。"])
        XCTAssertEqual(second.title, "第二章 继续")
        XCTAssertEqual(second.paragraphs, ["后续内容。"])
    }

    func testLocatorAndReadingPositionRoundTrip() async throws {
        let opened = try await PublicationService().open(at: try copyFixture("minimal.epub"))
        let locator = Locator(
            href: AnyURL(string: "EPUB/chapter-1.xhtml")!,
            mediaType: .xhtml,
            title: "第一章 起点",
            locations: .init(fragments: ["section-1"], progression: 0.25, totalProgression: 0.125, position: 1)
        )

        let position = try opened.readingPosition(from: locator)
        XCTAssertEqual(position.href, "EPUB/chapter-1.xhtml")
        XCTAssertEqual(position.progression, 0.125)
        XCTAssertNotNil(position.locationsJSON)

        let restored = try await opened.locator(from: position)
        XCTAssertEqual(restored.href.string, locator.href.string)
        XCTAssertEqual(restored.mediaType, locator.mediaType)
        XCTAssertEqual(restored.locations, locator.locations)
    }

    func testRestoresMissingLocationsFromWholePublicationProgression() async throws {
        let opened = try await PublicationService().open(at: try copyFixture("minimal.epub"))
        let position = ReadingPosition(
            href: "EPUB/chapter-1.xhtml",
            locationsJSON: nil,
            progression: 0.75
        )

        let restored = try await opened.locator(from: position)

        XCTAssertEqual(restored.href.string, "EPUB/chapter-2.xhtml")
        XCTAssertEqual(restored.locations.totalProgression, 0.75)
        XCTAssertNotEqual(restored.locations.progression, 0.75)
    }

    func testNormalizesLegacyPackagedHREFBeforeValidation() async throws {
        let opened = try await PublicationService().open(at: try copyFixture("minimal.epub"))
        let legacy = ReadingPosition(
            href: "/EPUB/chapter-2.xhtml",
            locationsJSON: "{\"progression\":0.2}",
            progression: 0.6
        )

        let restored = try await opened.locator(from: legacy)

        XCTAssertEqual(restored.href.string, "EPUB/chapter-2.xhtml")
        XCTAssertEqual(restored.locations.progression, 0.2)
        XCTAssertEqual(restored.locations.totalProgression, 0.6)
    }

    func testMalformedEPUBMapsToLocalizedUserError() async throws {
        do {
            _ = try await PublicationService().open(at: fixtureURL("malformed.epub"))
            XCTFail("Expected malformed EPUB to be rejected")
        } catch let error as PublicationServiceError {
            XCTAssertEqual(error, .invalidPublication)
            XCTAssertEqual(error.errorDescription, "无法打开此 EPUB，文件可能已损坏或格式不受支持。")
        }
    }

    func testProtectedEPUBIsRejectedWithoutCredentialInteraction() async throws {
        do {
            _ = try await PublicationService().open(at: fixtureURL("protected.epub"))
            XCTFail("Expected protected EPUB to be rejected")
        } catch let error as PublicationServiceError {
            XCTAssertEqual(error, .protectedPublication)
            XCTAssertEqual(error.errorDescription, "此 EPUB 受 DRM 保护，暂不支持打开。")
        }
    }

    func testMapsTypedReadiumOpenFailuresWithoutInspectingMessages() async {
        let cases: [(Error, PublicationServiceError)] = [
            (
                PublicationOpenError.reading(
                    .decoding(ContentProtectionSchemeNotSupportedError(scheme: .lcp))
                ),
                .protectedPublication
            ),
            (AssetRetrieveURLError.reading(.access(.fileSystem(.fileNotFound(nil)))), .invalidFileURL),
            (PublicationOpenError.formatNotSupported, .invalidPublication)
        ]

        for (readiumError, expected) in cases {
            let service = PublicationService(container: FailingReadiumContainer(error: readiumError))
            do {
                _ = try await service.open(at: fixtureURL("minimal.epub"))
                XCTFail("Expected typed Readium error to be mapped")
            } catch {
                XCTAssertEqual(error as? PublicationServiceError, expected)
            }
        }
    }

    private func copyFixture(_ name: String) throws -> URL {
        let destination = temporaryDirectory.appendingPathComponent(name)
        try FileManager.default.copyItem(at: fixtureURL(name), to: destination)
        return destination
    }

    private func fixtureURL(_ name: String) -> URL {
        Bundle(for: Self.self).url(
            forResource: name.replacingOccurrences(of: ".epub", with: ""),
            withExtension: "epub"
        )!
    }
}

@MainActor
private final class FailingReadiumContainer: ReadiumPublicationOpening {
    private let error: Error

    init(error: Error) {
        self.error = error
    }

    func openPublication(at fileURL: URL) async throws -> Publication {
        throw error
    }
}
