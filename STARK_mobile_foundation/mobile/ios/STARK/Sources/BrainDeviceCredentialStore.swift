import Foundation
import Security

/// Stores a restricted, per-device mobile credential.
/// This store must never be used for the desktop Freefall owner token.
struct BrainDeviceCredentialStore {
    private let service: String

    init(service: String = "com.vireonlabs.stark.mobile-device") {
        self.service = service
    }

    func save(_ credential: Data, account: String) throws {
        try validate(credential, account: account)
        let query = baseQuery(account: account)
        let attributes: [String: Any] = [
            kSecValueData as String: credential,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            kSecAttrSynchronizable as String: false
        ]

        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var insertion = query
            attributes.forEach { insertion[$0.key] = $0.value }
            let addStatus = SecItemAdd(insertion as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw BrainDeviceCredentialError.keychainStatus(addStatus)
            }
        } else if status != errSecSuccess {
            throw BrainDeviceCredentialError.keychainStatus(status)
        }
    }

    func load(account: String) throws -> Data? {
        guard !account.isEmpty, account.utf8.count <= 128 else {
            throw BrainDeviceCredentialError.invalidAccount
        }
        var query = baseQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw BrainDeviceCredentialError.keychainStatus(status)
        }
        guard data.count == 32 else {
            throw BrainDeviceCredentialError.invalidCredential
        }
        return data
    }

    func delete(account: String) throws {
        guard !account.isEmpty, account.utf8.count <= 128 else {
            throw BrainDeviceCredentialError.invalidAccount
        }
        let status = SecItemDelete(baseQuery(account: account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw BrainDeviceCredentialError.keychainStatus(status)
        }
    }

    private func validate(_ credential: Data, account: String) throws {
        guard !account.isEmpty, account.utf8.count <= 128 else {
            throw BrainDeviceCredentialError.invalidAccount
        }
        guard credential.count == 32 else {
            throw BrainDeviceCredentialError.invalidCredential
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
}

enum BrainDeviceCredentialError: LocalizedError {
    case invalidAccount
    case invalidCredential
    case keychainStatus(OSStatus)

    var errorDescription: String? {
        switch self {
        case .invalidAccount:
            return "The mobile device credential account identifier is invalid."
        case .invalidCredential:
            return "A mobile device credential must be exactly 256 bits (32 bytes)."
        case .keychainStatus(let status):
            return "The iOS Keychain operation failed (status \(status))."
        }
    }
}
