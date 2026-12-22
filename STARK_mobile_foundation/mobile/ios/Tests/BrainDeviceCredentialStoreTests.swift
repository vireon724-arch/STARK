import Foundation
import Security

@main
struct BrainDeviceCredentialStoreTests {
    static func main() throws {
        let service = "com.vireonlabs.stark.tests." + UUID().uuidString
        let store = BrainDeviceCredentialStore(service: service)
        let account = "test-device-" + UUID().uuidString
        defer { try? store.delete(account: account) }

        try expect(try store.load(account: account) == nil, "A new account should not have a credential.")

        let first = Data(repeating: 0x31, count: 32)
        try store.save(first, account: account)
        try expect(try store.load(account: account) == first, "The stored credential did not round-trip.")

        let replacement = Data(repeating: 0x52, count: 32)
        try store.save(replacement, account: account)
        try expect(try store.load(account: account) == replacement, "Credential replacement failed.")

        do {
            try store.save(Data(repeating: 0, count: 48), account: account)
            fatalError("Credentials longer than 256 bits must be rejected.")
        } catch BrainDeviceCredentialError.invalidCredential {
            // Expected.
        }

        try store.delete(account: account)
        try expect(try store.load(account: account) == nil, "Deleted credential was still present.")
        try store.delete(account: account) // deletion is idempotent

        do {
            try store.save(Data(repeating: 0, count: 31), account: account)
            fatalError("Credentials shorter than 256 bits must be rejected.")
        } catch BrainDeviceCredentialError.invalidCredential {
            // Expected.
        }

        do {
            try store.save(Data(repeating: 0, count: 32), account: "")
            fatalError("Empty account identifiers must be rejected.")
        } catch BrainDeviceCredentialError.invalidAccount {
            // Expected.
        }

        print("STARK device credential Keychain tests passed.")
    }

    private static func expect(_ condition: @autoclosure () throws -> Bool, _ message: String) rethrows {
        if try !condition() { fatalError(message) }
    }
}
