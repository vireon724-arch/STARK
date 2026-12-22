import Foundation
import Security

/// Stores the host owner token separately from per-device mobile credentials.
/// The token is never synchronized, backed up, or written to app preferences.
struct BrainOwnerTokenStore {
    private let service: String

    init(service: String = "com.vireonlabs.stark.owner-token") {
        self.service = service
    }

    func save(_ token: String, account: String = "host-owner") throws {
        guard Self.isValid(token), !account.isEmpty, account.utf8.count <= 128 else {
            throw BrainOwnerTokenError.invalidToken
        }
        let query = baseQuery(account: account)
        let attributes: [String: Any] = [
            kSecValueData as String: Data(token.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            kSecAttrSynchronizable as String: false
        ]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var insertion = query
            attributes.forEach { insertion[$0.key] = $0.value }
            let addStatus = SecItemAdd(insertion as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw BrainOwnerTokenError.keychainStatus(addStatus)
            }
        } else if status != errSecSuccess {
            throw BrainOwnerTokenError.keychainStatus(status)
        }
    }

    func load(account: String = "host-owner") throws -> String? {
        guard !account.isEmpty, account.utf8.count <= 128 else {
            throw BrainOwnerTokenError.invalidToken
        }
        var query = baseQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data,
              let token = String(data: data, encoding: .utf8) else {
            throw BrainOwnerTokenError.keychainStatus(status)
        }
        guard Self.isValid(token) else {
            throw BrainOwnerTokenError.invalidToken
        }
        return token
    }

    func delete(account: String = "host-owner") throws {
        guard !account.isEmpty, account.utf8.count <= 128 else {
            throw BrainOwnerTokenError.invalidToken
        }
        let status = SecItemDelete(baseQuery(account: account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw BrainOwnerTokenError.keychainStatus(status)
        }
    }

    private func baseQuery(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false
        ]
    }

    private static func isValid(_ token: String) -> Bool {
        let bytes = Array(token.utf8)
        return (32...512).contains(bytes.count)
            && bytes.allSatisfy { (0x21...0x7E).contains($0) }
    }
}

enum BrainOwnerTokenError: LocalizedError {
    case invalidToken
    case keychainStatus(OSStatus)

    var errorDescription: String? {
        switch self {
        case .invalidToken:
            return "The host owner token is invalid."
        case .keychainStatus:
            return "The owner-token Keychain operation failed."
        }
    }
}
