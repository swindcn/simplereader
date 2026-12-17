import Foundation
import SwiftSoup
@preconcurrency import ReadiumShared
@preconcurrency import ReadiumStreamer

enum PublicationServiceError: Error, Equatable, LocalizedError {
    case invalidFileURL
    case invalidPublication
    case protectedPublication
    case coverPersistenceFailed
    case invalidReadingPosition

    var errorDescription: String? {
        switch self {
        case .invalidFileURL:
            return "无法访问所选 EPUB 文件。"
        case .invalidPublication:
            return "无法打开此 EPUB，文件可能已损坏或格式不受支持。"
        case .protectedPublication:
            return "此 EPUB 受 DRM 保护，暂不支持打开。"
        case .coverPersistenceFailed:
            return "无法保存 EPUB 封面。"
        case .invalidReadingPosition:
            return "无法恢复上次阅读位置。"
        }
    }
}

struct PublicationTOCItem: Equatable, Sendable {
    let title: String
    let href: String
    let children: [PublicationTOCItem]

    init(title: String, href: String, children: [PublicationTOCItem] = []) {
        self.title = title
        self.href = href
        self.children = children
    }
}

struct ContinuousReaderChapterReference: Equatable, Identifiable, Sendable {
    let index: Int
    let title: String
    let href: String

    var id: String { href }
}

struct ContinuousReaderChapter: Equatable, Identifiable, Sendable {
    let index: Int
    let title: String
    let href: String
    let paragraphs: [String]
    var paragraphSelectors: [String] = []

    var id: String { href }
}

/// Resolves exact and unambiguous relative resource paths without scanning the publication.
struct PublicationResourceLookup<Value> {
    private var exact: [String: Value] = [:]
    private var aliases: [String: String] = [:]
    private var ambiguous = Set<String>()

    mutating func insert(_ value: Value, for href: String) {
        let key = PublicationReadingFilter.normalizedResourceHREF(href)
        guard !key.isEmpty else { return }
        let isNew = exact[key] == nil
        exact[key] = value
        guard isNew else { return }
        for suffix in Self.suffixes(key) {
            if let previous = aliases[suffix], previous != key { ambiguous.insert(suffix) }
            else { aliases[suffix] = key }
        }
    }

    func value(for href: String) -> Value? {
        let key = PublicationReadingFilter.normalizedResourceHREF(href)
        if let value = exact[key] { return value }
        if !ambiguous.contains(key), let canonical = aliases[key] { return exact[canonical] }
        // Only accept actual suffix relationships, never two different folders with the same filename.
        for suffix in Self.suffixes(key).dropFirst() {
            if let value = exact[suffix] { return value }
        }
        return nil
    }

    func containsMatch(for href: String) -> Bool {
        let key = PublicationReadingFilter.normalizedResourceHREF(href)
        return exact[key] != nil || aliases[key] != nil
            || Self.suffixes(key).dropFirst().contains { exact[$0] != nil }
    }

    private static func suffixes(_ key: String) -> [String] {
        let components = key.split(separator: "/")
        return components.indices.map { components[$0...].joined(separator: "/") }
    }
}

@MainActor
final class PublicationChapterIndex {
    struct PlaybackChapter: Equatable {
        let id: String
        let title: String
        let percent: Int?
    }
    let entries: [ReaderTOCEntry]
    private var documents = PublicationResourceLookup<ChapterDocument>()
    private var resourceLinks = PublicationResourceLookup<Link>()
    private var resourceChapters = PublicationResourceLookup<[Int]>()

    init(entries: [ReaderTOCEntry]) {
        self.entries = PublicationReadingFilter.readableTopLevelChapters(in: entries)
        rebuildResourceGroups()
    }

    private func rebuildResourceGroups() {
        var groups: [String: [Int]] = [:]
        for (index, entry) in entries.enumerated() {
            let resource = resourceLinks.value(for: entry.href)?.href ?? entry.href
            groups[PublicationReadingFilter.normalizedResourceHREF(resource), default: []].append(index)
        }
        resourceChapters = PublicationResourceLookup<[Int]>()
        for (href, indices) in groups { resourceChapters.insert(indices, for: href) }
    }

    func prepare(in publication: Publication) async {
        for link in publication.readingOrder { resourceLinks.insert(link, for: link.href) }
        rebuildResourceGroups()
        var remaining = 16 * 1_024 * 1_024
        for link in publication.readingOrder {
            let matching = resourceChapters.value(for: link.href) ?? []
            guard matching.count > 1, matching.contains(where: { entries[$0].href.contains("#") }),
                  let resource = publication.get(link), remaining > 0 else { continue }
            do {
                try Task.checkCancellation()
                let limit = min(4 * 1_024 * 1_024, remaining)
                let data = try await resource.read(range: 0..<UInt64(limit + 1)).get()
                guard data.count <= limit else { continue }
                remaining -= data.count
                try installHTML(data, resource: link.href)
            } catch is CancellationError { break }
            catch { continue }
        }
    }

    func installHTML(_ data: Data, resource: String) throws {
        guard data.count <= 4 * 1_024 * 1_024, let html = String(data: data, encoding: .utf8) else { return }
        documents.insert(try ChapterDocument(html: html), for: resource)
    }

    private func document(for href: String) -> ChapterDocument? {
        documents.value(for: href)
    }

    func currentIndex(for locator: Locator?) -> Int? {
        guard let locator else { return nil }
        let candidates = resourceChapters.value(for: locator.href.string) ?? []
        guard !candidates.isEmpty else { return nil }
        if let document = document(for: locator.href.string),
           let ordinal = document.ordinal(selector: locator.locations.cssSelector,
                                          fragment: locator.locations.fragments.first ?? Self.fragment(locator.href.string)) {
            return candidates.last { index in
                guard let fragment = Self.fragment(entries[index].href) else { return true }
                guard let start = document.ordinal(selector: nil, fragment: fragment) else { return false }
                return start <= ordinal
            }
        }
        if let fragment = locator.locations.fragments.first ?? Self.fragment(locator.href.string),
           let exact = candidates.first(where: { Self.fragment(entries[$0].href) == fragment }) { return exact }
        return candidates.first
    }

    func targetIndex(for direction: ReaderChapterDirection, locator: Locator?) -> Int? {
        guard !entries.isEmpty else { return nil }
        guard let current = currentIndex(for: locator) else { return direction == .next ? 0 : nil }
        let target = current + (direction == .next ? 1 : -1)
        return entries.indices.contains(target) ? target : nil
    }

    func playbackChapter(for locator: Locator?) -> PlaybackChapter? {
        guard let locator, let index = currentIndex(for: locator) else { return nil }
        let entry = entries[index]
        let candidates = resourceChapters.value(for: locator.href.string) ?? []
        let progress: Double?
        if candidates.count == 1, Self.fragment(entry.href) == nil {
            progress = locator.locations.progression
        } else if let document = document(for: locator.href.string),
                  let position = document.ordinal(selector: locator.locations.cssSelector,
                      fragment: locator.locations.fragments.first ?? Self.fragment(locator.href.string)),
                  let start = document.ordinal(selector: nil, fragment: Self.fragment(entry.href))
                    ?? (Self.fragment(entry.href) == nil ? 0 : nil) {
            let next = candidates.first { $0 > index }
            let end: Int?
            if let next, let fragment = Self.fragment(entries[next].href) {
                end = document.ordinal(selector: nil, fragment: fragment)
            } else { end = next == nil ? document.elementCount : nil }
            progress = end.flatMap { document.progress(at: position, from: start, to: $0) }
        } else { progress = nil }
        let percent = progress.flatMap { value -> Int? in
            guard value.isFinite, (0...1).contains(value) else { return nil }
            return min(100, Int((value * 100 + 1e-9).rounded(.down)))
        }
        return PlaybackChapter(id: entry.href, title: entry.title, percent: percent)
    }

    func locator(at index: Int) -> Locator? {
        guard entries.indices.contains(index) else { return nil }
        let entry = entries[index]
        let link = resourceLinks.value(for: entry.href)
        let resource = link?.href.resourceHREF ?? entry.href.resourceHREF
        let fragment = Self.fragment(entry.href)
        guard let href = AnyURL(string: resource) else { return nil }
        var locations = Locator.Locations(progression: fragment == nil ? 0 : nil)
        if let fragment {
            locations.fragments = [fragment]
            if let document = document(for: resource) {
                guard let selector = document.selector(for: fragment) else { return nil }
                locations.otherLocations["cssSelector"] = selector
            } else {
                // The native HTML iterator consumes CSS selectors, not href fragments.
                let escaped = fragment.replacingOccurrences(of: "\\", with: "\\\\")
                    .replacingOccurrences(of: "\"", with: "\\\"")
                locations.otherLocations["cssSelector"] = "[id=\"\(escaped)\"]"
            }
        }
        return Locator(href: href, mediaType: link?.mediaType ?? .xhtml, title: entry.title, locations: locations)
    }

    private static func fragment(_ href: String) -> String? {
        guard let value = href.split(separator: "#", maxSplits: 1).dropFirst().first else { return nil }
        return String(value).removingPercentEncoding ?? String(value)
    }

    func title(forResource href: String) -> String? {
        guard let indices = resourceChapters.value(for: href) else { return nil }
        return indices.first(where: { !entries[$0].href.contains("#") }).map { entries[$0].title }
            ?? indices.first.map { entries[$0].title }
    }

    private final class ChapterDocument: NodeVisitor {
        let document: Document
        private var frames: [(path: String, children: Int, blockOrdinal: Int?)] = []
        private var paths: [String: Int] = [:]
        private var elements: [ObjectIdentifier: Int] = [:]
        private var anchors: [String: (ordinal: Int, selector: String)] = [:]
        private var selectorCache: [String: Int] = [:]
        private var count = 0
        private var textBlockOrdinals: [Int] = []
        var elementCount: Int { count }

        init(html: String) throws {
            document = try SwiftSoup.parse(html)
            if let body = document.body() { try NodeTraversor(self).traverse(body) }
        }

        func head(_ node: Node, _ depth: Int) throws {
            guard let element = node as? Element else { return }
            if count % 256 == 0 { try Task.checkCancellation() }
            guard count < 100_000, depth < 128 else { throw PublicationServiceError.invalidPublication }
            let path: String
            if frames.isEmpty { path = "body" }
            else {
                frames[frames.count - 1].children += 1
                path = frames[frames.count - 1].path + " > \(element.tagNameNormal()):nth-child(\(frames[frames.count - 1].children))"
            }
            let tag = element.tagNameNormal()
            let isTextBlock = ["p", "h1", "h2", "h3", "h4", "h5", "h6"].contains(tag)
            if isTextBlock { textBlockOrdinals.append(count) }
            let blockOrdinal = isTextBlock ? count : frames.last?.blockOrdinal
            frames.append((path, 0, blockOrdinal))
            paths[path] = count
            elements[ObjectIdentifier(element)] = count
            let id = try element.attr("id")
            if !id.isEmpty, anchors[id] == nil { anchors[id] = (blockOrdinal ?? count, path) }
            count += 1
        }

        func tail(_ node: Node, _ depth: Int) throws {
            if node is Element { frames.removeLast() }
        }

        func selector(for fragment: String) -> String? { anchors[fragment]?.selector }

        func progress(at position: Int, from start: Int, to end: Int) -> Double? {
            func lowerBound(_ ordinal: Int) -> Int {
                var lower = 0, upper = textBlockOrdinals.count
                while lower < upper {
                    let middle = (lower + upper) / 2
                    if textBlockOrdinals[middle] < ordinal { lower = middle + 1 }
                    else { upper = middle }
                }
                return lower
            }
            let first = lowerBound(start), last = lowerBound(end)
            guard last > first, position >= start, position < end else { return nil }
            let block = max(first, lowerBound(position + 1) - 1)
            return Double(min(last, block) - first) / Double(last - first)
        }

        func ordinal(selector: String?, fragment: String?) -> Int? {
            if let selector {
                if let ordinal = paths[selector] ?? selectorCache[selector] { return ordinal }
                if let element = try? document.select(selector).first(),
                   let ordinal = elements[ObjectIdentifier(element)] {
                    if selectorCache.count >= 512 { selectorCache.removeAll(keepingCapacity: true) }
                    selectorCache[selector] = ordinal
                    return ordinal
                }
            }
            return fragment.flatMap { anchors[$0]?.ordinal }
        }
    }
}

@MainActor
final class OpenedPublication {
    // Legacy preview editions moved title pages to the final license resource.
    // Keep them accessible in the TOC without treating them as the start of the book.
    var bodyStartIndex: Int? {
        let entries = chapterIndex.entries
        return entries.firstIndex { $0.href.resourceHREF.hasSuffix("/chapter-1.xhtml") }
            ?? entries.firstIndex { !PublicationReadingFilter.isPublicationNotes($0.href) }
    }

    func isCatalogNotes(_ href: String) -> Bool {
        PublicationReadingFilter.isPublicationNotes(href)
            && readiumPublication.readingOrder.last.map {
                PublicationReadingFilter.resourceHREFsMatch($0.href, href)
            } == true && chapterIndex.title(forResource: href) == nil
    }

    let title: String
    let author: String?
    let coverURL: URL?
    let tableOfContents: [PublicationTOCItem]
    let readiumPublication: Publication
    let chapterIndex: PublicationChapterIndex

    init(
        publication: Publication,
        title: String,
        author: String?,
        coverURL: URL?,
        tableOfContents: [PublicationTOCItem]
    ) {
        readiumPublication = publication
        self.title = Book.epubTitle(title)
        self.author = author
        self.coverURL = coverURL
        self.tableOfContents = tableOfContents
        chapterIndex = PublicationChapterIndex(entries: ReaderViewModel.flatten(tableOfContents))
    }

    func readingPosition(from locator: Locator) throws -> ReadingPosition {
        let locator = readiumPublication.normalizeLocator(locator)
        guard readiumPublication.linkWithHREF(locator.href) != nil else {
            throw PublicationServiceError.invalidReadingPosition
        }
        let locationsData = try JSONSerialization.data(
            withJSONObject: locator.locations.json,
            options: [.sortedKeys]
        )
        let locationsJSON = String(data: locationsData, encoding: .utf8)
        return ReadingPosition(
            href: locator.href.string,
            locationsJSON: locationsJSON,
            progression: locator.locations.totalProgression ?? 0
        )
    }

    func locator(from position: ReadingPosition) async throws -> Locator {
        if isCatalogNotes(position.href), let original = readiumPublication.metadata.title,
           Book.epubTitle(original) != original, let index = bodyStartIndex,
           let start = chapterIndex.locator(at: index) { return start }
        guard let json = position.locationsJSON else {
            guard let locator = await readiumPublication.locate(progression: position.progression) else {
                throw PublicationServiceError.invalidReadingPosition
            }
            return locator
        }

        do {
            guard let href = AnyURL(string: position.href) else {
                throw PublicationServiceError.invalidReadingPosition
            }
            let data = Data(json.utf8)
            let object = try JSONSerialization.jsonObject(with: data)
            var locations = try Locator.Locations(json: object)
            if locations.totalProgression == nil {
                locations.totalProgression = position.progression
            }
            let normalized = readiumPublication.normalizeLocator(
                Locator(href: href, mediaType: .xhtml, locations: locations)
            )
            guard let mediaType = readiumPublication.linkWithHREF(normalized.href)?.mediaType else {
                throw PublicationServiceError.invalidReadingPosition
            }
            return normalized.copy(mediaType: mediaType)
        } catch let error as PublicationServiceError {
            throw error
        } catch {
            throw PublicationServiceError.invalidReadingPosition
        }
    }

    func continuousChapterReferences() -> [ContinuousReaderChapterReference] {
        readiumPublication.readingOrder.enumerated().map { index, link in
            ContinuousReaderChapterReference(
                index: index,
                title: chapterIndex.title(forResource: link.href) ?? link.title?.trimmedNonEmpty ?? "第 \(index + 1) 章",
                href: link.href
            )
        }
    }

    func continuousChapter(for reference: ContinuousReaderChapterReference) async throws -> ContinuousReaderChapter {
        guard let href = AnyURL(string: reference.href),
              let link = readiumPublication.linkWithHREF(href),
              let resource = readiumPublication.get(link)
        else {
            throw PublicationServiceError.invalidPublication
        }

        let data: Data
        do {
            data = try await resource.read().get()
        } catch {
            throw PublicationServiceError.invalidPublication
        }

        let extracted = XHTMLBodyTextExtractor.extract(from: data)
        let title = extracted.title?.trimmedNonEmpty ?? reference.title
        let paragraphs = extracted.paragraphs.filter { $0.trimmedNonEmpty != nil }
        return ContinuousReaderChapter(
            index: reference.index,
            title: title,
            href: reference.href,
            paragraphs: paragraphs,
            paragraphSelectors: extracted.paragraphSelectors
        )
    }

}

@MainActor
final class PublicationService: PublicationOpening {
    private let container: any ReadiumPublicationOpening

    init(container: any ReadiumPublicationOpening = ReadiumContainer()) {
        self.container = container
    }

    func open(at fileURL: URL) async throws -> OpenedPublication {
        let publication: Publication
        do {
            publication = try await container.openPublication(at: fileURL)
        } catch let error as PublicationServiceError {
            throw error
        } catch {
            throw mapOpenError(error)
        }

        guard publication.conforms(to: .epub) else {
            throw PublicationServiceError.invalidPublication
        }
        guard !publication.isProtected, !publication.isRestricted else {
            throw PublicationServiceError.protectedPublication
        }

        let title = normalized(publication.metadata.title)
            ?? fileURL.deletingPathExtension().lastPathComponent
        let authors = publication.metadata.authors.compactMap { normalized($0.name) }
        let author = authors.isEmpty ? nil : authors.joined(separator: ", ")

        let tocLinks: [Link]
        do {
            tocLinks = try await publication.tableOfContents().get()
        } catch {
            throw PublicationServiceError.invalidPublication
        }

        let opened = OpenedPublication(
            publication: publication,
            title: title,
            author: author,
            coverURL: existingCoverURL(beside: fileURL),
            tableOfContents: tocLinks.map(PublicationTOCItem.init(link:))
        )
        await opened.chapterIndex.prepare(in: publication)
        return opened
    }

    func openPublication(at canonicalURL: URL) async throws -> PublicationMetadata {
        let opened = try await open(at: canonicalURL)
        let coverURL: URL?
        do {
            coverURL = try await persistCover(of: opened.readiumPublication, beside: canonicalURL)
        } catch {
            throw PublicationServiceError.coverPersistenceFailed
        }
        return PublicationMetadata(title: opened.title, author: opened.author, coverURL: coverURL)
    }

    private func existingCoverURL(beside fileURL: URL) -> URL? {
        let coverURL = fileURL.deletingLastPathComponent().appendingPathComponent("cover")
        return FileManager.default.fileExists(atPath: coverURL.path) ? coverURL : nil
    }

    private func persistCover(of publication: Publication, beside fileURL: URL) async throws -> URL? {
        guard let image = try await publication.cover().get() else { return nil }
        guard let data = image.pngData() else {
            throw PublicationServiceError.coverPersistenceFailed
        }
        let destination = fileURL.deletingLastPathComponent().appendingPathComponent("cover")
        try data.write(to: destination, options: .atomic)
        return destination
    }

    private func mapOpenError(_ error: Error) -> PublicationServiceError {
        if error is ContentProtectionSchemeNotSupportedError {
            return .protectedPublication
        }
        if let error = error as? AssetRetrieveURLError {
            switch error {
            case .schemeNotSupported:
                return .invalidFileURL
            case .formatNotSupported:
                return .invalidPublication
            case let .reading(error):
                return mapReadError(error)
            }
        }
        if let error = error as? PublicationOpenError {
            switch error {
            case .formatNotSupported:
                return .invalidPublication
            case let .reading(error):
                return mapReadError(error)
            }
        }
        if let error = error as? ContentProtectionOpenError {
            switch error {
            case let .assetNotSupported(underlying):
                return underlying is ContentProtectionSchemeNotSupportedError
                    ? .protectedPublication
                    : .invalidPublication
            case let .reading(error):
                return mapReadError(error)
            }
        }
        return .invalidPublication
    }

    private func mapReadError(_ error: ReadError) -> PublicationServiceError {
        switch error {
        case .access:
            return .invalidFileURL
        case let .decoding(underlying):
            return underlying is ContentProtectionSchemeNotSupportedError
                ? .protectedPublication
                : .invalidPublication
        case .unsupportedOperation:
            return .invalidPublication
        }
    }

    private func normalized(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty
        else {
            return nil
        }
        return trimmed
    }
}

private extension PublicationTOCItem {
    init(link: Link) {
        let title = link.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.init(
            title: title.flatMap { $0.isEmpty ? nil : $0 } ?? link.href,
            href: link.href,
            children: link.children.map(PublicationTOCItem.init(link:))
        )
    }
}

private extension Array where Element == PublicationTOCItem {
    func flattened() -> [PublicationTOCItem] {
        flatMap { item in
            [item] + item.children.flattened()
        }
    }
}

extension String {
    var trimmedNonEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    var resourceHREF: String {
        split(separator: "#", maxSplits: 1).first.map(String.init) ?? self
    }
}

private struct XHTMLBodyTextExtractor {
    let title: String?
    let paragraphs: [String]
    let paragraphSelectors: [String]

    static func extract(from data: Data) -> XHTMLBodyTextExtractor {
        let parser = XMLParser(data: data)
        let delegate = Delegate()
        parser.delegate = delegate
        parser.parse()
        return XHTMLBodyTextExtractor(
            title: delegate.heading.trimmedNonEmpty ?? delegate.documentTitle.trimmedNonEmpty,
            paragraphs: delegate.paragraphs,
            paragraphSelectors: delegate.paragraphSelectors
        )
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        var documentTitle = ""
        var heading = ""
        var paragraphs: [String] = []
        var paragraphSelectors: [String] = []
        private var frames: [(path: String, children: Int)] = []
        private var paragraphSelector = ""

        private var isInBody = false
        private var captureTitle = false
        private var captureHeading = false
        private var captureParagraph = false
        private var buffer = ""

        func parser(
            _ parser: XMLParser,
            didStartElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?,
            attributes attributeDict: [String: String] = [:]
        ) {
            let tag = elementName.lowercased()
            let path: String
            if tag == "body" { path = "body" }
            else if frames.isEmpty { path = tag }
            else {
                frames[frames.count - 1].children += 1
                path = frames[frames.count - 1].path + " > \(tag):nth-child(\(frames[frames.count - 1].children))"
            }
            frames.append((path, 0))
            switch elementName.lowercased() {
            case "body":
                isInBody = true
            case "title":
                captureTitle = true
                buffer = ""
            case "h1", "h2":
                guard isInBody else { return }
                captureHeading = true
                buffer = ""
            case "p", "li", "blockquote":
                guard isInBody else { return }
                captureParagraph = true
                paragraphSelector = path
                buffer = ""
            default:
                break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            guard captureTitle || captureHeading || captureParagraph else { return }
            buffer += string
        }

        func parser(
            _ parser: XMLParser,
            didEndElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?
        ) {
            defer { if !frames.isEmpty { frames.removeLast() } }
            switch elementName.lowercased() {
            case "body":
                isInBody = false
            case "title":
                if captureTitle {
                    documentTitle = normalized(buffer)
                    captureTitle = false
                    buffer = ""
                }
            case "h1", "h2":
                if captureHeading {
                    if heading.isEmpty {
                        heading = normalized(buffer)
                    }
                    captureHeading = false
                    buffer = ""
                }
            case "p", "li", "blockquote":
                if captureParagraph {
                    if let paragraph = normalized(buffer).trimmedNonEmpty {
                        paragraphs.append(paragraph)
                        paragraphSelectors.append(paragraphSelector)
                    }
                    captureParagraph = false
                    buffer = ""
                }
            default:
                break
            }
        }

        private func normalized(_ value: String) -> String {
            value
                .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }
}
