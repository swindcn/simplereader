import XCTest
@testable import PureVoice

@MainActor
final class AppleEntitlementSyncTests: XCTestCase {
    func testQueueRetriesFailureAndDeduplicatesSuccessfulSnapshot() async {
        let client = RecordingAppleSync()
        let queue = AppleEntitlementSyncQueue(client: client)
        let proof = ApplePurchaseProof(productID: PurchaseProductKind.annual.rawValue, jws: "signed-proof")
        queue.submit([proof])
        await queue.flush()
        XCTAssertEqual(queue.state, .failed)
        await client.allowSuccess()
        queue.submit([proof])
        await queue.flush()
        XCTAssertEqual(queue.state, .synced)
        queue.submit([proof])
        await queue.flush()
        let calls = await client.calls
        XCTAssertEqual(calls, 2)
    }

    func testQueueIgnoresUnknownProducts() async {
        let client = RecordingAppleSync()
        let queue = AppleEntitlementSyncQueue(client: client)
        queue.submit([ApplePurchaseProof(productID: "unknown", jws: "not-accepted")])
        await queue.flush()
        let calls = await client.calls
        XCTAssertEqual(calls, 0)
    }

    func testInFlightProofIsNotCancelledByNewerSnapshot() async {
        let client = SuspendedAppleSync()
        let queue = AppleEntitlementSyncQueue(client: client)
        queue.submit([ApplePurchaseProof(productID: PurchaseProductKind.annual.rawValue, jws: "revoked-proof")])
        await client.waitUntilStarted()
        queue.submit([ApplePurchaseProof(productID: PurchaseProductKind.annual.rawValue, jws: "current-proof")])
        await client.resume()
        await queue.flush()
        let values = await client.values
        XCTAssertEqual(values, [["revoked-proof"], ["current-proof"]])
    }

    func testHTTPClientSendsProofAndExistingDeviceAuthenticationOnly() async throws {
        let identity = TransferIdentity(deviceID: UUID(), deviceSecret: String(repeating: "a", count: 64))
        let transport = AppleSyncTransport()
        let client = URLSessionAppleEntitlementSync(
            baseURL: URL(string: "https://example.com/purchase-sync")!,
            identityStore: InMemoryTransferIdentityStore(stored: identity), transport: transport
        )
        try await client.synchronize(["signed-proof"])
        let requests = await transport.requests
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(requests[0].value(forHTTPHeaderField: "x-transfer-device-id"), identity.deviceID.uuidString.lowercased())
        let body = try JSONDecoder().decode([String: [String]].self, from: XCTUnwrap(requests[0].httpBody))
        XCTAssertEqual(body, ["signed_transactions": ["signed-proof"]])
    }
}

private actor RecordingAppleSync: AppleEntitlementSynchronizing {
    private(set) var calls = 0
    private var succeeds = false
    func allowSuccess() { succeeds = true }
    func synchronize(_ signedTransactions: [String]) async throws {
        calls += 1
        if !succeeds { throw URLError(.notConnectedToInternet) }
    }
}
private actor AppleSyncTransport: WebTransferTransport {
    private(set) var requests: [URLRequest] = []
    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        requests.append(request)
        return (Data("{\"active\":true}".utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}

private actor SuspendedAppleSync: AppleEntitlementSynchronizing {
    private(set) var values: [[String]] = []
    private var continuation: CheckedContinuation<Void, Never>?
    private var resumed = false
    private var started = false
    func waitUntilStarted() async { while !started { await Task.yield() } }
    func synchronize(_ signedTransactions: [String]) async throws {
        if !started, !resumed {
            started = true
            await withCheckedContinuation { continuation = $0 }
        }
        try Task.checkCancellation()
        values.append(signedTransactions)
    }
    func resume() { resumed = true; continuation?.resume(); continuation = nil }
}
