import Foundation
import SwiftSoup
@preconcurrency import ReadiumShared
@preconcurrency import ReadiumStreamer

@MainActor
protocol ReadiumPublicationOpening {
    func openPublication(at fileURL: URL) async throws -> Publication
}

@MainActor
final class ReadiumContainer: ReadiumPublicationOpening {
    func openPublication(at fileURL: URL) async throws -> Publication {
        let httpClient: HTTPClient = DefaultHTTPClient()
        let assetRetriever = AssetRetriever(httpClient: httpClient)
        let publicationOpener = PublicationOpener(
            parser: DefaultPublicationParser(
                httpClient: httpClient,
                assetRetriever: assetRetriever,
                pdfFactory: DefaultPDFDocumentFactory()
            ),
            contentProtections: []
        )
        guard let absoluteURL = FileURL(url: fileURL) else {
            throw PublicationServiceError.invalidFileURL
        }
        let asset = try await assetRetriever.retrieve(url: absoluteURL).get()
        let publication = try await publicationOpener.open(
            asset: asset,
            allowUserInteraction: false,
            onCreatePublication: Self.contentTransform(),
            sender: nil
        ).get()
        return publication
    }

    nonisolated private static func contentTransform() -> Publication.Builder.Transform {
        { _, _, services in
            services.setContentServiceFactory(DefaultContentService.makeFactory(
                resourceContentIteratorFactories: [LargeHTMLSpeechIteratorFactory(), HTMLResourceContentIterator.Factory()]))
        }
    }
}

// Large, paragraph-based XHTML needs linear selector construction. Unsupported
// markup still uses Readium's normal parser; navigation and TTS remain Readium-owned.
struct LargeHTMLSpeechIteratorFactory: ResourceContentIteratorFactory {
    func make(publication: Publication, readingOrderIndex: Int, resource: Resource, locator: Locator) -> ContentIterator? {
        guard publication.readingOrder[readingOrderIndex].mediaType?.isHTML == true,
              let fallback = HTMLResourceContentIterator.Factory().make(publication: publication,
                readingOrderIndex: readingOrderIndex, resource: resource, locator: locator) else { return nil }
        return LargeHTMLSpeechIterator(publication: publication, index: readingOrderIndex,
            resource: resource, locator: locator, fallback: fallback)
    }
}

private final class LargeHTMLSpeechIterator: ContentIterator {
    private let publication: Publication
    private let index: Int
    private let resource: Resource
    private let locator: Locator
    private let fallback: ContentIterator
    private var loaded = false
    private var parsed: FastSpeechText.Parsed?
    private var cursor: Int?
    private var progressionRange: ClosedRange<Double> = 0...1

    init(publication: Publication, index: Int, resource: Resource, locator: Locator, fallback: ContentIterator) {
        self.publication = publication; self.index = index; self.resource = resource
        self.locator = locator; self.fallback = fallback
    }

    private func load() async throws {
        guard !loaded else { return }
        try Task.checkCancellation()
        guard case let .success(length?) = await resource.estimatedLength(),
              (262_144...4_194_304).contains(length) else { loaded = true; return }
        let read = await resource.read(range: 0..<4_194_305)
        try Task.checkCancellation()
        guard case let .success(data) = read, data.count <= 4_194_304 else { loaded = true; return }
        let selector = locator.locations.cssSelector
        let fragment = locator.locations.fragments.first
            ?? locator.href.string.split(separator: "#", maxSplits: 1).dropFirst().first.map(String.init)
        let task = Task.detached(priority: .userInitiated) {
            try FastSpeechText.parse(data, selector: selector, fragment: fragment?.removingPercentEncoding ?? fragment)
        }
        parsed = try await withTaskCancellationHandler {
            let value = try await task.value
            try Task.checkCancellation()
            return value
        } onCancel: { task.cancel() }
        if parsed != nil {
            let positions = await publication.positionsByReadingOrder().getOrNil() ?? []
            let start = positions.indices.contains(index) ? positions[index].first?.locations.totalProgression ?? 0 : 0
            let end = positions.indices.contains(index + 1) ? positions[index + 1].first?.locations.totalProgression ?? 1 : 1
            progressionRange = min(start, end)...max(start, end)
        }
        loaded = true
    }

    func next() async throws -> ContentElement? { try await step(1) }
    func previous() async throws -> ContentElement? { try await step(-1) }

    private func step(_ direction: Int) async throws -> ContentElement? {
        try await load()
        try Task.checkCancellation()
        guard let parsed else {
            if direction > 0 { return try await fallback.next() }
            return try await fallback.previous()
        }
        let initial: Int
        if locator.locations.progression == 1 { initial = parsed.records.count - 1 }
        else if locator.locations.cssSelector == nil, locator.locations.fragments.isEmpty,
                locator.href.string.contains("#") == false, let progression = locator.locations.progression,
                progression.isFinite {
            initial = max(0, min(parsed.records.count - 1, Int(progression * Double(parsed.records.count))))
        } else { initial = parsed.startIndex }
        let next = cursor.map { $0 + direction } ?? (direction > 0 ? initial : initial - 1)
        guard parsed.records.indices.contains(next) else { return nil }
        cursor = next
        let record = parsed.records[next]
        let progression = Double(next) / Double(parsed.records.count)
        let total = progressionRange.lowerBound + progression * (progressionRange.upperBound - progressionRange.lowerBound)
        let location = Locator(href: AnyURL(string: locator.href.string.resourceHREF)!, mediaType: locator.mediaType,
            title: locator.title, locations: .init(progression: progression, totalProgression: total,
                otherLocations: ["cssSelector": record.selector]),
            text: .init(highlight: record.text))
        var attributes: [ContentAttribute] = []
        if let language = record.language { attributes.append(.init(key: .language, value: Language(code: .bcp47(language)))) }
        return TextContentElement(locator: location, role: .body,
            segments: [.init(locator: location, text: record.text, attributes: attributes)])
    }
}

enum FastSpeechText {
    struct Record: Sendable {
        let text: String
        let selector: String
        let language: String?
    }
    struct Parsed: Sendable { let records: [Record]; let startIndex: Int }
    private enum Unsupported: Error { case markup }

    nonisolated static func parse(_ data: Data, selector: String?, fragment: String?) throws -> Parsed? {
        guard data.count <= 4_194_304, let html = String(data: data, encoding: .utf8) else { return nil }
        do {
            try Task.checkCancellation()
            let document = try SwiftSoup.parse(html)
            guard let body = document.body() else { return nil }
            let target: Element?
            if let selector { target = try document.select(selector.replacingOccurrences(of: ":root > ", with: "")).first() }
            else if let fragment { target = try document.getElementById(fragment) }
            else { target = nil }
            if (selector != nil || fragment != nil), target == nil { return nil }
            let visitor = Visitor(target: target)
            try body.traverse(visitor)
            guard !visitor.records.isEmpty,
                  target == nil || visitor.startIndex.map({ visitor.records.indices.contains($0) }) == true else { return nil }
            return Parsed(records: visitor.records, startIndex: visitor.startIndex ?? 0)
        } catch is CancellationError { throw CancellationError() }
        catch { return nil }
    }

    private final class Visitor: NodeVisitor {
        struct Frame { let selector: String; var children = 0; let language: String? }
        let target: Element?
        var records: [Record] = []
        var startIndex: Int?
        private var frames: [Frame] = []
        private var activeDepth: Int?
        private var activeIndex: Int?
        private var visited = 0
        init(target: Element?) { self.target = target }

        func head(_ node: Node, _ depth: Int) throws {
            visited += 1
            if visited % 256 == 0 { try Task.checkCancellation() }
            guard visited < 100_000, depth < 64 else { throw Unsupported.markup }
            guard let element = node as? Element else {
                if let text = node as? TextNode, activeDepth == nil,
                   !text.getWholeText().trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { throw Unsupported.markup }
                return
            }
            let tag = element.tagNameNormal()
            guard tag.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }) else {
                throw Unsupported.markup
            }
            guard !["table", "svg", "math", "nav", "audio", "video"].contains(tag) else { throw Unsupported.markup }
            if tag == "img" {
                let alt = try element.attr("alt")
                guard activeDepth == nil, alt.isEmpty else { throw Unsupported.markup }
            }
            let inheritedLanguage = frames.last?.language
            let ownLanguage = try element.attr("xml:lang").trimmedNonEmpty ?? element.attr("lang").trimmedNonEmpty
            if activeDepth != nil, let ownLanguage, ownLanguage != inheritedLanguage { throw Unsupported.markup }
            let path: String
            if frames.isEmpty { path = "body" }
            else {
                frames[frames.count - 1].children += 1
                path = frames[frames.count - 1].selector + " > \(tag):nth-child(\(frames[frames.count - 1].children))"
            }
            frames.append(.init(selector: path, language: ownLanguage ?? inheritedLanguage))
            if element === target { startIndex = activeIndex ?? records.count }
            if tag == "p" || ["h1", "h2", "h3", "h4", "h5", "h6"].contains(tag) {
                guard activeDepth == nil, records.count < 20_000 else { throw Unsupported.markup }
                let text = try element.text().trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    activeDepth = depth
                    activeIndex = records.count
                    records.append(.init(text: text, selector: path, language: ownLanguage ?? inheritedLanguage))
                }
            }
        }

        func tail(_ node: Node, _ depth: Int) throws {
            guard node is Element else { return }
            frames.removeLast()
            if activeDepth == depth { activeDepth = nil; activeIndex = nil }
        }
    }
}
