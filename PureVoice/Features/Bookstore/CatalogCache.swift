import Foundation

actor CatalogCache {
    struct Entry: Codable, Sendable {
        let data: Data
        let etag: String?
    }
    private let directory: URL
    init(directory: URL) { self.directory = directory }

    func load() throws -> Entry? {
        let url = directory.appendingPathComponent("catalog-cache.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        guard (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) <= 7 * 1_024 * 1_024 else {
            throw CatalogError.invalidDocument
        }
        let entry = try JSONDecoder().decode(Entry.self, from: Data(contentsOf: url))
        _ = try CatalogDocument.decode(entry.data)
        return entry
    }

    func store(_ data: Data, etag: String?) throws {
        _ = try CatalogDocument.decode(data)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let entry = Entry(data: data, etag: etag.flatMap { $0.count <= 256 ? $0 : nil })
        try JSONEncoder().encode(entry).write(to: directory.appendingPathComponent("catalog-cache.json"), options: .atomic)
    }
}

struct CatalogClient: Sendable {
    let url: URL
    let cache: CatalogCache
    var transport: any WebTransferTransport = CatalogHTTPTransport.shared

    func cached() async -> CatalogDocument? {
        guard let entry = try? await cache.load() else { return nil }
        return try? CatalogDocument.decode(entry.data)
    }

    func refresh() async throws -> CatalogDocument {
        let cached = try? await cache.load()
        var request = URLRequest(url: url)
        request.timeoutInterval = 25
        request.cachePolicy = .reloadIgnoringLocalCacheData
        if let etag = cached?.etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        let (data, response) = try await transport.data(for: request)
        guard let http = response as? HTTPURLResponse, http.url == url else { throw CatalogError.invalidResponse }
        if http.statusCode == 304, let cached { return try CatalogDocument.decode(cached.data) }
        guard http.statusCode == 200 else { throw CatalogError.invalidResponse }
        let value = try CatalogDocument.decode(data)
        try await cache.store(data, etag: http.value(forHTTPHeaderField: "ETag"))
        return value
    }
}

struct CatalogResponseBuffer {
    private(set) var data = Data()
    private let limit: Int
    init(expectedBytes: Int64, limit: Int = 5 * 1_024 * 1_024) throws {
        guard limit > 0, expectedBytes <= Int64(limit) else { throw CatalogError.invalidResponse }
        self.limit = limit
    }
    mutating func append(_ chunk: Data) throws {
        guard chunk.count <= limit - data.count else { throw CatalogError.invalidResponse }
        data.append(chunk)
    }
}

final class CatalogHTTPTransport: NSObject, WebTransferTransport, URLSessionTaskDelegate, @unchecked Sendable {
    static let shared = CatalogHTTPTransport()
    private var session: URLSession!
    override init() {
        super.init()
        session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
    }
    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let (bytes, response) = try await session.bytes(for: request)
        defer { bytes.task.cancel() }
        var buffer = try CatalogResponseBuffer(expectedBytes: response.expectedContentLength)
        var chunk = Data()
        chunk.reserveCapacity(16_384)
        for try await byte in bytes {
            chunk.append(byte)
            if chunk.count == 16_384 {
                try Task.checkCancellation()
                try buffer.append(chunk)
                chunk.removeAll(keepingCapacity: true)
            }
        }
        try buffer.append(chunk)
        return (buffer.data, response)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
