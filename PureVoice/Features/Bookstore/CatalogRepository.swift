import Foundation

enum CatalogRepositoryError: Error { case invalidRecord, invalidStoredData }

protocol CatalogRepository: Sendable {
    func enqueue(_ record: CatalogDownloadRecord) async throws -> CatalogDownloadRecord
    func allTasks(environment: String) async throws -> [CatalogDownloadRecord]
    func binding(environment: String, catalogBookID: String) async throws -> CatalogBinding?
    func allBindings(environment: String) async throws -> [CatalogBinding]
    func bindExisting(_ binding: CatalogBinding) async throws
    func transition(_ record: CatalogDownloadRecord, expectedGeneration: Int64) async throws -> Bool
    func restartInterrupted(_ record: CatalogDownloadRecord) async throws -> Bool
    func cancel(environment: String, catalogBookID: String) async throws -> CatalogDownloadRecord?
    func commit(book: Book, record: CatalogDownloadRecord, expectedGeneration: Int64) async throws -> Bool
}
