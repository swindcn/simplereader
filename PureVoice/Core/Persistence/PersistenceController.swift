import CoreData
import Foundation

final class PersistenceController {
    let container: NSPersistentContainer

    init(
        storeDescription: NSPersistentStoreDescription? = nil,
        fileManager: FileManager = .default
    ) async throws {
        container = NSPersistentContainer(
            name: "PureVoice",
            managedObjectModel: Self.makeModel()
        )

        if let storeDescription {
            container.persistentStoreDescriptions = [storeDescription]
        } else {
            container.persistentStoreDescriptions = [try Self.productionStoreDescription(fileManager: fileManager)]
        }

        for description in container.persistentStoreDescriptions where description.type == NSSQLiteStoreType {
            if let url = description.url {
                try Self.migrateLegacyStoreIfNeeded(at: url, destination: container.managedObjectModel)
            }
        }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            container.loadPersistentStores { _, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }

        let viewContext = container.viewContext
        await viewContext.perform {
            viewContext.automaticallyMergesChangesFromParent = true
            viewContext.mergePolicy = NSMergePolicy(
                merge: .mergeByPropertyObjectTrumpMergePolicyType
            )
        }
    }

    static func makeModel() -> NSManagedObjectModel {
        let model = makeCatalogModel()
        let receipt = NSEntityDescription()
        receipt.name = "CatalogCompletionReceiptEntity"
        receipt.managedObjectClassName = NSStringFromClass(NSManagedObject.self)
        receipt.properties = [
            attribute("environment", type: .stringAttributeType, optional: false),
            attribute("reservationID", type: .UUIDAttributeType, optional: false),
            attribute("nextAttemptAt", type: .dateAttributeType, optional: false),
            attribute("payload", type: .binaryDataAttributeType, optional: false)
        ]
        receipt.uniquenessConstraints = [["environment", "reservationID"]]
        model.entities.append(receipt)
        return model
    }

    static func makeCatalogModel() -> NSManagedObjectModel {
        let model = makeLegacyModel()
        for name in ["CatalogDownloadTaskEntity", "CatalogBindingEntity"] {
            let entity = NSEntityDescription()
            entity.name = name
            entity.managedObjectClassName = NSStringFromClass(NSManagedObject.self)
            entity.properties = [
                attribute("environment", type: .stringAttributeType, optional: false),
                attribute("catalogBookID", type: .stringAttributeType, optional: false),
                attribute("localBookID", type: .UUIDAttributeType, optional: false),
                attribute("payload", type: .binaryDataAttributeType, optional: false)
            ]
            entity.uniquenessConstraints = [["environment", "catalogBookID"]]
            model.entities.append(entity)
        }
        return model
    }

    static func makeLegacyModel() -> NSManagedObjectModel {
        let model = NSManagedObjectModel()
        let entity = NSEntityDescription()
        entity.name = "BookEntity"
        entity.managedObjectClassName = NSStringFromClass(NSManagedObject.self)

        entity.properties = [
            attribute("id", type: .UUIDAttributeType, optional: false),
            attribute("title", type: .stringAttributeType, optional: false),
            attribute("author", type: .stringAttributeType, optional: false),
            attribute("format", type: .stringAttributeType, optional: false),
            attribute("originalFileURL", type: .URIAttributeType, optional: false),
            attribute("canonicalFileURL", type: .URIAttributeType, optional: false),
            attribute("coverFileURL", type: .URIAttributeType, optional: true),
            attribute("position", type: .binaryDataAttributeType, optional: true),
            attribute("lastOpenedAt", type: .dateAttributeType, optional: true),
            attribute("createdAt", type: .dateAttributeType, optional: false)
        ]
        entity.uniquenessConstraints = [["id"]]
        model.entities = [entity]
        return model
    }

    private static func migrateLegacyStoreIfNeeded(at url: URL, destination: NSManagedObjectModel) throws {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let metadata = try NSPersistentStoreCoordinator.metadataForPersistentStore(ofType: NSSQLiteStoreType, at: url)
        guard !destination.isConfiguration(withName: nil, compatibleWithStoreMetadata: metadata) else { return }
        guard let source = [makeCatalogModel(), makeLegacyModel()].first(where: {
            $0.isConfiguration(withName: nil, compatibleWithStoreMetadata: metadata)
        }) else {
            throw CocoaError(.persistentStoreIncompatibleVersionHash)
        }
        let temporary = url.deletingLastPathComponent().appendingPathComponent("catalog-migration-\(UUID().uuidString).sqlite")
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: destination)
        defer { try? coordinator.destroyPersistentStore(at: temporary, ofType: NSSQLiteStoreType) }
        let mapping = try NSMappingModel.inferredMappingModel(forSourceModel: source, destinationModel: destination)
        let manager = NSMigrationManager(sourceModel: source, destinationModel: destination)
        try manager.migrateStore(from: url, sourceType: NSSQLiteStoreType, options: nil,
            with: mapping, toDestinationURL: temporary, destinationType: NSSQLiteStoreType, destinationOptions: nil)
        try coordinator.replacePersistentStore(at: url, destinationOptions: nil,
            withPersistentStoreFrom: temporary, sourceOptions: nil, ofType: NSSQLiteStoreType)
    }

    private static func attribute(
        _ name: String,
        type: NSAttributeType,
        optional: Bool
    ) -> NSAttributeDescription {
        let attribute = NSAttributeDescription()
        attribute.name = name
        attribute.attributeType = type
        attribute.isOptional = optional
        return attribute
    }

    private static func productionStoreDescription(
        fileManager: FileManager
    ) throws -> NSPersistentStoreDescription {
        let applicationSupport = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let directory = applicationSupport.appendingPathComponent("PureVoice", isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)

        let description = NSPersistentStoreDescription(
            url: directory.appendingPathComponent("PureVoice.sqlite")
        )
        description.shouldMigrateStoreAutomatically = true
        description.shouldInferMappingModelAutomatically = true
        return description
    }
}
