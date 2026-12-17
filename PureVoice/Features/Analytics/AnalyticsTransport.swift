import Foundation

struct URLSessionAnalyticsTransport: AnalyticsTransport {
    let endpoint: URL
    var session: URLSession = .shared

    func send(_ events: [AnalyticsEvent], identity: AnalyticsIdentity) async throws -> [AnalyticsReceipt] {
        guard endpoint.scheme == "https" else { throw URLError(.unsupportedURL) }
        struct Envelope: Encodable { let events: [AnalyticsEvent] }
        struct Response: Decodable { let results: [AnalyticsReceipt] }
        var request = URLRequest(url: endpoint, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(identity.id.uuidString, forHTTPHeaderField: "X-Analytics-ID")
        request.setValue(identity.token, forHTTPHeaderField: "X-Analytics-Token")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        request.httpBody = try encoder.encode(Envelope(events: events))
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode),
              data.count <= 128 * 1_024 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(Response.self, from: data).results
    }
}
