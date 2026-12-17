import Foundation

@MainActor
final class CatalogImportCoordinator {
    private let repository: any CatalogRepository
    private let prepare: (URL, UUID) async throws -> Book
    private let discard: (UUID) async throws -> Void
    private var activeIDs: Set<UUID> = []

    init(repository: any CatalogRepository,
         prepare: @escaping (URL, UUID) async throws -> Book,
         discard: @escaping (UUID) async throws -> Void) {
        self.repository = repository
        self.prepare = prepare
        self.discard = discard
    }

    func importDownloadedFile(_ url: URL, record: CatalogDownloadRecord) async throws -> Bool {
        guard activeIDs.insert(record.localBookID).inserted else { throw ImportCoordinatorError.importInProgress }
        defer { activeIDs.remove(record.localBookID) }
        var task = record
        var beganPreparation = false
        do {
            task.phase = .verifying
            guard try await repository.transition(task, expectedGeneration: record.generation) else { return false }
            try await CatalogFileValidator.validate(url, bytes: task.expectedBytes, sha256: task.expectedSHA256)
            try Task.checkCancellation()
            task.phase = .importing
            guard try await repository.transition(task, expectedGeneration: record.generation) else { return false }
            beganPreparation = true
            let book = try await prepare(url, task.localBookID)
            try Task.checkCancellation()
            let committed = try await repository.commit(book: book, record: task, expectedGeneration: record.generation)
            if !committed {
                beganPreparation = false
                try await discard(task.localBookID)
            }
            return committed
        } catch {
            task.phase = error is CancellationError ? .interrupted : .failed
            _ = try? await repository.transition(task, expectedGeneration: record.generation)
            if beganPreparation { try await discard(task.localBookID) }
            throw error
        }
    }
}
