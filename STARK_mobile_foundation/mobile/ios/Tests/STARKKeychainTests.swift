import Foundation
import XCTest
import Security

final class BrainDeviceCredentialStoreKeychainTests: XCTestCase {
    func testCredentialCreateReadReplaceAndDelete() throws {
        let service = "com.vireonlabs.stark.simulator-tests." + UUID().uuidString
        let account = "device-" + UUID().uuidString
        let store = BrainDeviceCredentialStore(service: service)
        defer { try? store.delete(account: account) }

        XCTAssertNil(try store.load(account: account))
        let first = Data(repeating: 0x31, count: 32)
        try store.save(first, account: account)
        XCTAssertEqual(try store.load(account: account), first)

        let replacement = Data(repeating: 0x52, count: 32)
        try store.save(replacement, account: account)
        XCTAssertEqual(try store.load(account: account), replacement)

        XCTAssertThrowsError(try store.save(Data(repeating: 0, count: 31), account: account))
        XCTAssertThrowsError(try store.save(Data(repeating: 0, count: 33), account: account))
        try store.delete(account: account)
        XCTAssertNil(try store.load(account: account))
        try store.delete(account: account)
    }

    func testCredentialIsNotSynchronizableAndUsesDeviceOnlyAccessibility() throws {
        let service = "com.vireonlabs.stark.simulator-attributes." + UUID().uuidString
        let account = "device-" + UUID().uuidString
        let store = BrainDeviceCredentialStore(service: service)
        defer { try? store.delete(account: account) }
        try store.save(Data(repeating: 0x41, count: 32), account: account)

        var result: CFTypeRef?
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        XCTAssertEqual(SecItemCopyMatching(query as CFDictionary, &result), errSecSuccess)
        let attributes = try XCTUnwrap(result as? [String: Any])
        XCTAssertEqual(attributes[kSecAttrSynchronizable as String] as? Bool, false)
        XCTAssertEqual(attributes[kSecAttrAccessible as String] as? String,
                       kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String)
    }
}

final class BrainOwnerTokenStoreKeychainTests: XCTestCase {
    func testOwnerTokenCreateReadReplaceAndDelete() throws {
        let service = "com.vireonlabs.stark.owner-tests." + UUID().uuidString
        let account = "host-owner"
        let store = BrainOwnerTokenStore(service: service)
        defer { try? store.delete(account: account) }

        XCTAssertNil(try store.load(account: account))
        let first = "stark-owner-token-" + String(repeating: "a", count: 32)
        try store.save(first, account: account)
        XCTAssertEqual(try store.load(account: account), first)

        let replacement = "stark-owner-token-" + String(repeating: "b", count: 32)
        try store.save(replacement, account: account)
        XCTAssertEqual(try store.load(account: account), replacement)
        XCTAssertThrowsError(try store.save("too-short", account: account))
        try store.delete(account: account)
        XCTAssertNil(try store.load(account: account))
        try store.delete(account: account)
    }
}
