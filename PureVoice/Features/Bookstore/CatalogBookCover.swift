import CryptoKit
import ImageIO
import SwiftUI

private final class CatalogCoverImage: @unchecked Sendable {
    let image: UIImage
    init(_ image: UIImage) { self.image = image }
}
private actor CatalogCoverCache {
    static let shared = CatalogCoverCache()
    private let memory = NSCache<NSURL, CatalogCoverImage>()
    private var inFlight: [URL: Task<CatalogCoverImage?, Never>] = [:]
    private let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("LucidRead/BookstoreCovers")
    init() { memory.totalCostLimit = 32 * 1_024 * 1_024; memory.countLimit = 80 }
    func image(_ url: URL) async -> CatalogCoverImage? {
        if let value = memory.object(forKey: url as NSURL) { return value }
        if let task = inFlight[url] { return await task.value }
        let task = Task { await load(url) }
        inFlight[url] = task
        defer { inFlight[url] = nil }
        return await task.value
    }
    private func load(_ url: URL) async -> CatalogCoverImage? {
        let filename = SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
        let file = directory.appendingPathComponent(filename)
        let data: Data
        if let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 4 * 1_024 * 1_024,
           let cached = try? Data(contentsOf: file) { data = cached }
        else {
            guard let result = try? await CatalogHTTPTransport.shared.data(for: URLRequest(url: url)),
                  let http = result.1 as? HTTPURLResponse, http.statusCode == 200, http.url == url,
                  result.0.count <= 4 * 1_024 * 1_024 else { return nil }
            data = result.0
        }
        let decoded = await Task.detached(priority: .utility) { () -> CatalogCoverImage? in
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: 900,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCacheImmediately: true
                  ] as CFDictionary) else { return nil }
            return CatalogCoverImage(UIImage(cgImage: image))
        }.value
        guard let decoded else { return nil }
        memory.setObject(decoded, forKey: url as NSURL,
            cost: Int(decoded.image.size.width * decoded.image.size.height * 4))
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
        trimDisk()
        return decoded
    }
    private func trimDisk() {
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]) else { return }
        let entries = files.compactMap { url -> (URL, Int, Date)? in
            guard let value = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else { return nil }
            return (url, value.fileSize ?? 0, value.contentModificationDate ?? .distantPast)
        }.sorted { $0.2 < $1.2 }
        var size = entries.reduce(0) { $0 + $1.1 }
        for entry in entries where size > 64 * 1_024 * 1_024 {
            try? FileManager.default.removeItem(at: entry.0); size -= entry.1
        }
    }
}

struct CatalogBookCover: View {
    let url: URL?
    let title: String
    var thumbnailURL: URL? = nil
    @State private var image: UIImage?
    var body: some View {
        ZStack {
            DesignTokens.fieldBackground
            if let image { Image(uiImage: image).resizable().scaledToFit() }
            else {
                VStack(spacing: 12) {
                    Image(systemName: "book.closed").font(.title)
                    Text(title).font(.caption.weight(.semibold)).multilineTextAlignment(.center).lineLimit(5)
                }.padding(12).foregroundStyle(DesignTokens.onSurfaceVariant)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .accessibilityHidden(true)
        .task(id: url) {
            image = nil
            if let thumbnailURL, let preview = await CatalogCoverCache.shared.image(thumbnailURL), !Task.isCancelled {
                image = preview.image
            }
            guard let url, let value = await CatalogCoverCache.shared.image(url), !Task.isCancelled else { return }
            image = value.image
        }
    }
}
