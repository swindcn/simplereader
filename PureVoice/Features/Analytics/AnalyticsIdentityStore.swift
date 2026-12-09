import Foundation
import Security

final class KeychainAnalyticsIdentityStore: AnalyticsIdentityStoring, @unchecked Sendable {
    private let lock = NSLock()
    private let service: String

    init(service: String = "com.simplevoice.reader.analytics") {
        self.service = service
    }

    func identity() throws -> AnalyticsIdentity {
        lock.lock()
        defer { lock.unlock() }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "independent-analytics-identity"
        ]
        var read = query
        read[kSecReturnData as String] = true
        read[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(read as CFDictionary, &item)
        if status == errSecSuccess, let data = item as? Data {
            return try JSONDecoder().decode(AnalyticsIdentity.self, from: data)
        }
        guard status == errSecItemNotFound else { throw IdentityError.unavailable }
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw IdentityError.unavailable
        }
        let value = AnalyticsIdentity(id: UUID(), token: bytes.map { String(format: "%02x", $0) }.joined())
        var insert = query
        insert[kSecValueData as String] = try JSONEncoder().encode(value)
        insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        guard SecItemAdd(insert as CFDictionary, nil) == errSecSuccess else { throw IdentityError.unavailable }
        return value
    }

    private enum IdentityError: Error { case unavailable }
}
