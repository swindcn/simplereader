import Foundation

struct CatalogCompletionReceipt: Codable, Equatable, Sendable {
    let environment: String
    let reservationID: UUID
    let createdAt: Date
    var attempts: Int = 0
    var nextAttemptAt: Date

    init(environment: String, reservationID: UUID, now: Date = Date()) {
        self.environment = environment
        self.reservationID = reservationID
        self.createdAt = now
        self.nextAttemptAt = now
    }

    func validate() throws {
        guard ["test", "production"].contains(environment), attempts >= 0, attempts <= 1_000,
              createdAt.timeIntervalSinceReferenceDate.isFinite,
              nextAttemptAt.timeIntervalSinceReferenceDate.isFinite else { throw CatalogRepositoryError.invalidRecord }
    }

    func expired(at now: Date) -> Bool { now.timeIntervalSince(createdAt) >= 30 * 86_400 }

    mutating func postpone(after now: Date) {
        attempts = min(attempts + 1, 1_000)
        nextAttemptAt = now.addingTimeInterval(min(3_600, 60 * pow(2, Double(min(attempts - 1, 6)))))
    }
}

enum CatalogDownloadPhase: String, Codable, Sendable {
    case queued, waitingForNetwork, downloading, verifying, importing
    case interrupted, failed, ready, cancelled
}

struct CatalogDownloadRecord: Codable, Equatable, Identifiable, Sendable {
    var environment: String
    var catalogBookID: String
    var localBookID: UUID
    var editionVersion: String
    var expectedBytes: Int64
    var expectedSHA256: String
    var receivedBytes: Int64 = 0
    var phase: CatalogDownloadPhase = .queued
    var generation: Int64 = 0
    var backgroundTaskID: Int?
    var stagingRelativePath: String?
    var serverReservationID: String?
    var bookSnapshot: CatalogBook?
    var resumeData: Data?
    var failureCode: String?
    var createdAt = Date()
    var id: UUID { localBookID }

    init(environment: String, catalogBookID: String, localBookID: UUID = UUID(),
         editionVersion: String, expectedBytes: Int64, expectedSHA256: String) {
        self.environment = environment
        self.catalogBookID = catalogBookID
        self.localBookID = localBookID
        self.editionVersion = editionVersion
        self.expectedBytes = expectedBytes
        self.expectedSHA256 = expectedSHA256
    }

    func validate() throws {
        guard ["test", "production"].contains(environment), !catalogBookID.isEmpty,
              catalogBookID.count <= 100, !editionVersion.isEmpty,
              expectedBytes > 0, expectedBytes <= 262_144_000,
              expectedSHA256.utf8.count == 64,
              expectedSHA256.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              receivedBytes >= 0, receivedBytes <= expectedBytes, generation >= 0,
              backgroundTaskID.map({ $0 >= 0 }) ?? true else { throw CatalogRepositoryError.invalidRecord }
        guard resumeData.map({ $0.count <= 1_048_576 }) ?? true,
              bookSnapshot.map({ $0.id == catalogBookID && $0.editionVersion == editionVersion }) ?? true else {
            throw CatalogRepositoryError.invalidRecord
        }
        if let path = stagingRelativePath { _ = try CatalogAssetPath.validated(path) }
    }
}

struct CatalogBinding: Codable, Equatable, Sendable {
    let environment: String
    let catalogBookID: String
    let localBookID: UUID
    let editionVersion: String
    let actualSHA256: String
}
