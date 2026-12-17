import Foundation

enum SystemVoiceMigration {
    nonisolated static func isRetired(_ identifier: String?) -> Bool {
        identifier?.hasPrefix("lucidread.kokoro.") == true
    }

    nonisolated static func removeRetiredResources(applicationSupport: URL, temporaryDirectory: URL? = nil) throws {
        let retired = applicationSupport.appendingPathComponent("LucidRead/OfflineVoices", isDirectory: true)
        if FileManager.default.fileExists(atPath: retired.path) {
            try FileManager.default.removeItem(at: retired)
        }
        if let temporaryDirectory {
            for file in try FileManager.default.contentsOfDirectory(at: temporaryDirectory,
                includingPropertiesForKeys: nil) {
                for (prefix, suffix) in [("kokoro-bank-", ".bin"), ("ort-config-", ".txt")] {
                    let name = file.lastPathComponent
                    guard name.hasPrefix(prefix), name.hasSuffix(suffix) else { continue }
                    let id = String(name.dropFirst(prefix.count).dropLast(suffix.count))
                    guard UUID(uuidString: id) != nil else { continue }
                    try FileManager.default.removeItem(at: file)
                }
            }
        }
    }
}
