import Foundation

struct ApplePurchaseProof: Equatable, Sendable {
    let productID: String
    let jws: String
}

protocol AppleEntitlementSynchronizing: Sendable {
    func synchronize(_ signedTransactions: [String]) async throws
}

struct URLSessionAppleEntitlementSync: AppleEntitlementSynchronizing {
    let baseURL: URL
    let identityStore: any TransferIdentityStoring
    var transport: any WebTransferTransport = URLSession.shared
    var registrationClient: (any WebTransferClient)?

    func synchronize(_ signedTransactions: [String]) async throws {
        guard (1...3).contains(signedTransactions.count) else { throw URLError(.badURL) }
        let identity = try identityStore.identity()
        var request = URLRequest(url: baseURL.appendingPathComponent("transactions"))
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(identity.deviceID.uuidString.lowercased(), forHTTPHeaderField: "x-transfer-device-id")
        request.setValue(identity.deviceSecret, forHTTPHeaderField: "x-transfer-device-secret")
        request.httpBody = try JSONEncoder().encode(["signed_transactions": signedTransactions])
        let (_, first) = try await transport.data(for: request)
        if (first as? HTTPURLResponse)?.statusCode == 401, let registrationClient {
            try Task.checkCancellation()
            try await registrationClient.register(identity: identity)
            let (_, retried) = try await transport.data(for: request)
            guard (retried as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        } else {
            guard (first as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        }
    }
}

@MainActor
final class AppleEntitlementSyncQueue {
    enum State: Equatable { case idle, syncing, synced, failed }
    private(set) var state: State = .idle
    private let client: any AppleEntitlementSynchronizing
    private var proofs: [String: String] = [:]
    private var successful: [String: String] = [:]
    private var task: Task<Void, Never>?

    init(client: any AppleEntitlementSynchronizing) { self.client = client }
    deinit { task?.cancel() }

    func submit(_ values: [ApplePurchaseProof]) {
        for value in values where PurchaseProductKind(rawValue: value.productID) != nil {
            proofs[value.productID] = value.jws
        }
        guard !proofs.isEmpty, proofs != successful else { return }
        // Finish an in-flight proof before sending its replacement (including revocations).
        guard state != .syncing else { return }
        let snapshot = proofs
        state = .syncing
        let client = client
        task = Task { [weak self] in
            var snapshot = snapshot
            do {
                while true {
                    try await client.synchronize(snapshot.sorted { $0.key < $1.key }.map(\.value))
                    try Task.checkCancellation()
                    guard let self else { return }
                    self.successful = snapshot
                    if self.proofs == snapshot {
                        self.state = .synced
                        return
                    }
                    snapshot = self.proofs
                }
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.state = .failed
            }
        }
    }

    func flush() async { await task?.value }
}
