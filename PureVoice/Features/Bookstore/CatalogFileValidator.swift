import CryptoKit
import Foundation

enum CatalogFileValidationError: Error { case invalidFile, wrongSize, wrongDigest }

enum CatalogFileValidator {
    static func validate(_ url: URL, bytes: Int64, sha256: String) async throws {
        let work = Task.detached(priority: .utility) {
            try Task.checkCancellation()
            guard url.isFileURL, try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                throw CatalogFileValidationError.invalidFile
            }
            let values = try url.resourceValues(forKeys: [.fileSizeKey])
            guard values.fileSize.map(Int64.init) == bytes else { throw CatalogFileValidationError.wrongSize }
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            var hash = SHA256()
            var received: Int64 = 0
            while true {
                try Task.checkCancellation()
                let chunk = try handle.read(upToCount: 65_536) ?? Data()
                if chunk.isEmpty { break }
                received += Int64(chunk.count)
                guard received <= bytes else { throw CatalogFileValidationError.wrongSize }
                hash.update(data: chunk)
            }
            guard received == bytes else { throw CatalogFileValidationError.wrongSize }
            let digest = hash.finalize().map { String(format: "%02x", $0) }.joined()
            guard digest == sha256 else { throw CatalogFileValidationError.wrongDigest }
        }
        try await withTaskCancellationHandler(operation: { try await work.value }, onCancel: { work.cancel() })
    }
}
