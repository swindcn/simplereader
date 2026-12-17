import CoreData
import Foundation

final class CoreDataCatalogRepository: CatalogRepository, @unchecked Sendable {
    private let context: NSManagedObjectContext

    init(container: NSPersistentContainer) { context = container.viewContext }

    func enqueue(_ record: CatalogDownloadRecord) async throws -> CatalogDownloadRecord {
        try record.validate()
        return try await context.perform { [self] in
            do {
                let object = try find("CatalogDownloadTaskEntity", environment: record.environment, book: record.catalogBookID)
                if let object {
                    var existing: CatalogDownloadRecord = try decode(object)
                    if [.cancelled, .failed, .interrupted].contains(existing.phase) {
                        guard existing.generation < Int64.max else { throw CatalogRepositoryError.invalidRecord }
                        if existing.editionVersion != record.editionVersion || existing.expectedSHA256 != record.expectedSHA256 || existing.phase == .cancelled {
                            existing.resumeData = nil
                        }
                        existing.editionVersion = record.editionVersion
                        existing.expectedBytes = record.expectedBytes
                        existing.expectedSHA256 = record.expectedSHA256
                        existing.bookSnapshot = record.bookSnapshot ?? existing.bookSnapshot
                        existing.failureCode = nil
                        existing.generation += 1
                        existing.phase = .queued
                        existing.receivedBytes = 0
                        existing.backgroundTaskID = nil
                        existing.stagingRelativePath = nil
                        existing.serverReservationID = nil
                        try write(existing, to: object)
                        try context.save()
                    }
                    return existing
                }
                guard record.phase == .queued, record.generation == 0 else { throw CatalogRepositoryError.invalidRecord }
                let inserted = NSEntityDescription.insertNewObject(forEntityName: "CatalogDownloadTaskEntity", into: context)
                try write(record, to: inserted)
                try context.save()
                return record
            } catch { context.rollback(); throw error }
        }
    }

    func allTasks(environment: String) async throws -> [CatalogDownloadRecord] {
        try validateEnvironment(environment)
        return try await context.perform { [self] in
            let request = NSFetchRequest<NSManagedObject>(entityName: "CatalogDownloadTaskEntity")
            request.predicate = NSPredicate(format: "environment == %@", environment)
            return try context.fetch(request).map { try decode($0) as CatalogDownloadRecord }
                .sorted { $0.createdAt == $1.createdAt ? $0.localBookID.uuidString < $1.localBookID.uuidString : $0.createdAt > $1.createdAt }
        }
    }

    func binding(environment: String, catalogBookID: String) async throws -> CatalogBinding? {
        try validateEnvironment(environment)
        return try await context.perform { [self] in
            try find("CatalogBindingEntity", environment: environment, book: catalogBookID).map { try decode($0) }
        }
    }

    func allBindings(environment: String) async throws -> [CatalogBinding] {
        try validateEnvironment(environment)
        return try await context.perform { [self] in
            let request = NSFetchRequest<NSManagedObject>(entityName: "CatalogBindingEntity")
            request.predicate = NSPredicate(format: "environment == %@", environment)
            return try context.fetch(request).map { try decode($0) as CatalogBinding }.sorted { $0.catalogBookID < $1.catalogBookID }
        }
    }

    func bindExisting(_ binding: CatalogBinding) async throws {
        try validateEnvironment(binding.environment)
        guard !binding.catalogBookID.isEmpty, !binding.editionVersion.isEmpty,
              binding.actualSHA256.count == 64,
              binding.actualSHA256.allSatisfy({ $0.isHexDigit && !$0.isUppercase }) else { throw CatalogRepositoryError.invalidRecord }
        try await context.perform { [self] in
            if let existing = try find("CatalogBindingEntity", environment: binding.environment, book: binding.catalogBookID) {
                let previous: CatalogBinding = try decode(existing)
                guard previous == binding else { throw CatalogRepositoryError.invalidRecord }
                return
            }
            let previousTask = try find("CatalogDownloadTaskEntity", environment: binding.environment, book: binding.catalogBookID)
            if let previousTask {
                let record: CatalogDownloadRecord = try decode(previousTask)
                guard record.phase == .cancelled else { throw CatalogRepositoryError.invalidRecord }
            }
            let request = NSFetchRequest<NSManagedObject>(entityName: "BookEntity")
            request.predicate = NSPredicate(format: "id == %@", binding.localBookID as NSUUID)
            guard try context.count(for: request) == 1 else { throw CatalogRepositoryError.invalidRecord }
            do {
                if let previousTask { context.delete(previousTask) }
                let relation = NSEntityDescription.insertNewObject(forEntityName: "CatalogBindingEntity", into: context)
                try write(binding, to: relation)
                try context.save()
            } catch { context.rollback(); throw error }
        }
    }

    func transition(_ record: CatalogDownloadRecord, expectedGeneration: Int64) async throws -> Bool {
        try record.validate()
        return try await context.perform { [self] in
            guard let object = try find("CatalogDownloadTaskEntity", environment: record.environment, book: record.catalogBookID) else { return false }
            let current: CatalogDownloadRecord = try decode(object)
            guard matches(current, record, generation: expectedGeneration),
                  ![.ready, .cancelled].contains(current.phase),
                  ![.ready, .cancelled].contains(record.phase) else { return false }
            do { try write(record, to: object); try context.save(); return true }
            catch { context.rollback(); throw error }
        }
    }

    func restartInterrupted(_ record: CatalogDownloadRecord) async throws -> Bool {
        try record.validate()
        return try await context.perform { [self] in
            guard let object = try find("CatalogDownloadTaskEntity", environment: record.environment, book: record.catalogBookID) else { return false }
            var current: CatalogDownloadRecord = try decode(object)
            guard matches(current, record, generation: record.generation), current.phase == .interrupted,
                  current.generation < Int64.max else { return false }
            current.generation += 1
            current.phase = .queued
            current.receivedBytes = 0
            current.backgroundTaskID = nil
            current.resumeData = nil
            current.stagingRelativePath = nil
            current.serverReservationID = nil
            do { try write(current, to: object); try context.save(); return true }
            catch { context.rollback(); throw error }
        }
    }

    func cancel(environment: String, catalogBookID: String) async throws -> CatalogDownloadRecord? {
        try validateEnvironment(environment)
        return try await context.perform { [self] in
            guard let object = try find("CatalogDownloadTaskEntity", environment: environment, book: catalogBookID) else { return nil }
            var current: CatalogDownloadRecord = try decode(object)
            guard current.phase != .ready else { return nil }
            if current.phase == .cancelled { return current }
            guard current.generation < Int64.max else { throw CatalogRepositoryError.invalidRecord }
            current.generation += 1
            current.phase = .cancelled
            current.resumeData = nil
            do { try write(current, to: object); try context.save(); return current }
            catch { context.rollback(); throw error }
        }
    }

    func commit(book: Book, record: CatalogDownloadRecord, expectedGeneration: Int64) async throws -> Bool {
        try record.validate()
        return try await context.perform { [self] in
            guard book.id == record.localBookID,
                  let object = try find("CatalogDownloadTaskEntity", environment: record.environment, book: record.catalogBookID) else { return false }
            var current: CatalogDownloadRecord = try decode(object)
            guard matches(current, record, generation: expectedGeneration), ![.ready, .cancelled].contains(current.phase),
                  try find("CatalogBindingEntity", environment: record.environment, book: record.catalogBookID) == nil else { return false }
            let existingBook = NSFetchRequest<NSManagedObject>(entityName: "BookEntity")
            existingBook.predicate = NSPredicate(format: "id == %@", book.id as NSUUID)
            guard try context.count(for: existingBook) == 0 else { return false }
            do {
                try CoreDataBookRepository.write(book, in: context)
                let binding = CatalogBinding(environment: record.environment, catalogBookID: record.catalogBookID,
                    localBookID: book.id, editionVersion: record.editionVersion, actualSHA256: record.expectedSHA256)
                let relation = NSEntityDescription.insertNewObject(forEntityName: "CatalogBindingEntity", into: context)
                try write(binding, to: relation)
                current.phase = .ready
                current.receivedBytes = current.expectedBytes
                current.backgroundTaskID = nil
                current.stagingRelativePath = nil
                try write(current, to: object)
                if let reservationID = current.serverReservationID.flatMap(UUID.init(uuidString:)),
                   try findReceipt(environment: current.environment, reservationID: reservationID) == nil {
                    let receipt = CatalogCompletionReceipt(environment: current.environment, reservationID: reservationID)
                    let pending = NSEntityDescription.insertNewObject(forEntityName: "CatalogCompletionReceiptEntity", into: context)
                    try writeReceipt(receipt, to: pending)
                }
                try context.save()
                return true
            } catch { context.rollback(); throw error }
        }
    }

    func pendingCompletionReceipts(environment: String, dueBefore: Date, limit: Int) async throws -> [CatalogCompletionReceipt] {
        try validateEnvironment(environment)
        guard limit > 0, limit <= 100 else { throw CatalogRepositoryError.invalidRecord }
        return try await context.perform { [self] in
            let request = NSFetchRequest<NSManagedObject>(entityName: "CatalogCompletionReceiptEntity")
            request.predicate = NSPredicate(format: "environment == %@ AND nextAttemptAt <= %@", environment, dueBefore as NSDate)
            request.sortDescriptors = [NSSortDescriptor(key: "nextAttemptAt", ascending: true)]
            request.fetchLimit = limit
            return try context.fetch(request).map { object in
                let receipt: CatalogCompletionReceipt = try decode(object)
                try receipt.validate()
                guard receipt.environment == environment,
                      object.value(forKey: "reservationID") as? UUID == receipt.reservationID else { throw CatalogRepositoryError.invalidStoredData }
                return receipt
            }
        }
    }

    func removeCompletionReceipt(_ receipt: CatalogCompletionReceipt) async throws {
        try receipt.validate()
        try await context.perform { [self] in
            guard let object = try findReceipt(environment: receipt.environment, reservationID: receipt.reservationID) else { return }
            do { context.delete(object); try context.save() }
            catch { context.rollback(); throw error }
        }
    }

    func postponeCompletionReceipt(_ receipt: CatalogCompletionReceipt, now: Date) async throws {
        try receipt.validate()
        try await context.perform { [self] in
            guard let object = try findReceipt(environment: receipt.environment, reservationID: receipt.reservationID) else { return }
            var current: CatalogCompletionReceipt = try decode(object)
            guard current.attempts == receipt.attempts else { return }
            current.postpone(after: now)
            do { try writeReceipt(current, to: object); try context.save() }
            catch { context.rollback(); throw error }
        }
    }

    private func findReceipt(environment: String, reservationID: UUID) throws -> NSManagedObject? {
        let request = NSFetchRequest<NSManagedObject>(entityName: "CatalogCompletionReceiptEntity")
        request.predicate = NSPredicate(format: "environment == %@ AND reservationID == %@", environment, reservationID as NSUUID)
        request.fetchLimit = 1
        return try context.fetch(request).first
    }

    private func writeReceipt(_ receipt: CatalogCompletionReceipt, to object: NSManagedObject) throws {
        try receipt.validate()
        object.setValue(receipt.environment, forKey: "environment")
        object.setValue(receipt.reservationID, forKey: "reservationID")
        object.setValue(receipt.nextAttemptAt, forKey: "nextAttemptAt")
        object.setValue(try JSONEncoder().encode(receipt), forKey: "payload")
    }

    private func matches(_ current: CatalogDownloadRecord, _ candidate: CatalogDownloadRecord, generation: Int64) -> Bool {
        current.generation == generation && candidate.generation == generation && current.localBookID == candidate.localBookID &&
        current.editionVersion == candidate.editionVersion && current.expectedSHA256 == candidate.expectedSHA256 &&
        current.expectedBytes == candidate.expectedBytes && current.createdAt == candidate.createdAt
    }
    private func validateEnvironment(_ value: String) throws {
        guard ["test", "production"].contains(value) else { throw CatalogRepositoryError.invalidRecord }
    }
    private func find(_ entity: String, environment: String, book: String) throws -> NSManagedObject? {
        let request = NSFetchRequest<NSManagedObject>(entityName: entity)
        request.predicate = NSPredicate(format: "environment == %@ AND catalogBookID == %@", environment, book)
        request.fetchLimit = 1
        return try context.fetch(request).first
    }
    private func decode<T: Decodable>(_ object: NSManagedObject) throws -> T {
        guard let data = object.value(forKey: "payload") as? Data else { throw CatalogRepositoryError.invalidStoredData }
        return try JSONDecoder().decode(T.self, from: data)
    }
    private func write<T: Encodable>(_ value: T, to object: NSManagedObject) throws {
        object.setValue(try JSONEncoder().encode(value), forKey: "payload")
        if let record = value as? CatalogDownloadRecord {
            object.setValue(record.environment, forKey: "environment")
            object.setValue(record.catalogBookID, forKey: "catalogBookID")
            object.setValue(record.localBookID, forKey: "localBookID")
        } else if let binding = value as? CatalogBinding {
            object.setValue(binding.environment, forKey: "environment")
            object.setValue(binding.catalogBookID, forKey: "catalogBookID")
            object.setValue(binding.localBookID, forKey: "localBookID")
        }
    }
}
