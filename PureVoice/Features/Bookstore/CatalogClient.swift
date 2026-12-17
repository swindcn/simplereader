import Foundation

enum CatalogServiceError: Error, Equatable {
    case subscriptionRequired, unavailable, invalidAuthorization, reservationNotFound, reservationInactive
}

struct CatalogDownloadAuthorization: Decodable, Sendable {
    let reservationID: UUID
    let catalogBookID: String
    let editionVersion: String
    let byteSize: Int64
    let sha256: String
    let download: Download
    struct Download: Decodable, Sendable { let url: URL }
    enum CodingKeys: String, CodingKey {
        case reservationID = "reservation_id", catalogBookID = "catalog_book_id"
        case editionVersion = "edition_version", byteSize = "byte_size", sha256, download
    }
    static func validateURL(_ url: URL, root: URL) throws {
        guard url.scheme == "https", url.host == root.host, url.port == nil,
              url.user == nil, url.password == nil, url.fragment == nil,
              url.path.hasPrefix("/storage/v1/object/sign/book-catalog/books/"),
              url.path.hasSuffix("/book.epub"), !url.path.contains(".."),
              URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.contains(where: { $0.name == "token" && !($0.value ?? "").isEmpty }) == true
        else { throw CatalogServiceError.invalidAuthorization }
    }
    func validate(for book: CatalogBook, root: URL) throws {
        guard catalogBookID == book.id, editionVersion == book.editionVersion,
              byteSize == book.assets.epub.bytes, sha256 == book.assets.epub.sha256 else {
            throw CatalogServiceError.invalidAuthorization
        }
        try Self.validateURL(download.url, root: root)
        guard download.url.path == "/storage/v1/object/sign/book-catalog/" + book.assets.epub.path else {
            throw CatalogServiceError.invalidAuthorization
        }
    }
}

protocol CatalogDownloadAuthorizing: Sendable {
    func authorize(_ book: CatalogBook) async throws -> CatalogDownloadAuthorization
    func finish(_ id: UUID, cancelled: Bool) async throws
}

struct CatalogServiceClient: CatalogDownloadAuthorizing {
    let environment: AppServiceEnvironment
    let identityStore: any TransferIdentityStoring
    var transport: any WebTransferTransport = CatalogHTTPTransport.shared
    var registrationClient: (any WebTransferClient)?

    func authorize(_ book: CatalogBook) async throws -> CatalogDownloadAuthorization {
        let data = try await send("downloads", method: "POST", body: ["catalog_book_id": book.id])
        let value = try JSONDecoder().decode(CatalogDownloadAuthorization.self, from: data)
        try value.validate(for: book, root: environment.serviceRoot)
        return value
    }
    func finish(_ id: UUID, cancelled: Bool) async throws {
        _ = try await send("downloads/\(id.uuidString.lowercased())" + (cancelled ? "" : "/complete"),
            method: cancelled ? "DELETE" : "POST", body: nil)
    }
    private func send(_ path: String, method: String, body: [String: String]?) async throws -> Data {
        let identity = try identityStore.identity()
        var request = URLRequest(url: environment.serviceRoot.appendingPathComponent("functions/v1/bookstore").appendingPathComponent(path))
        request.httpMethod = method
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(identity.deviceID.uuidString.lowercased(), forHTTPHeaderField: "x-transfer-device-id")
        request.setValue(identity.deviceSecret, forHTTPHeaderField: "x-transfer-device-secret")
        if let body { request.httpBody = try JSONEncoder().encode(body) }
        var result = try await transport.data(for: request)
        if (result.1 as? HTTPURLResponse)?.statusCode == 401, let registrationClient {
            try await registrationClient.register(identity: identity)
            try Task.checkCancellation()
            result = try await transport.data(for: request)
        }
        guard result.0.count <= 65_536, let response = result.1 as? HTTPURLResponse,
              response.url == request.url else { throw CatalogError.invalidResponse }
        if response.statusCode == 402 { throw CatalogServiceError.subscriptionRequired }
        if path.hasSuffix("/complete") {
            struct Failure: Decodable { struct Detail: Decodable { let code: String }; let error: Detail }
            let code = (try? JSONDecoder().decode(Failure.self, from: result.0))?.error.code
            if response.statusCode == 404, code == "reservation_not_found" { throw CatalogServiceError.reservationNotFound }
            if response.statusCode == 409, code == "reservation_inactive" { throw CatalogServiceError.reservationInactive }
        }
        guard response.statusCode == 200 else { throw CatalogServiceError.unavailable }
        return result.0
    }
}

enum CatalogDownloadScheduling {
    static func next(_ tasks: [CatalogDownloadRecord], activeIDs: Set<UUID>, limit: Int = 2) -> [CatalogDownloadRecord] {
        Array(tasks.filter { $0.phase == .queued && !activeIDs.contains($0.id) }
            .sorted { $0.createdAt < $1.createdAt }.prefix(max(0, limit - activeIDs.count)))
    }
}
