import Foundation

@main
struct BrainOwnerTokenStoreTests {
    static func main() throws {
        let store = BrainOwnerTokenStore(service: "com.vireonlabs.stark.owner-token.tests")
        let token = "test-owner-token-" + String(repeating: "0", count: 32)
        try store.delete()
        try expectThrowsInvalidToken {
            try store.save("too-short")
        }
        try store.save(token)
        try expect(try store.load() == token, "Owner token did not round-trip through Keychain.")
        let replacement = "replacement-owner-token-" + String(repeating: "a", count: 32)
        try store.save(replacement)
        try expect(try store.load() == replacement, "Owner token replacement failed.")
        try store.delete()
        try expect(try store.load() == nil, "Deleted owner token remained in Keychain.")
        try store.delete()
        print("STARK owner token Keychain tests passed.")
    }

    private static func expectThrowsInvalidToken(_ operation: () throws -> Void) throws {
        do {
            try operation()
            fatalError("Invalid owner token should be rejected.")
        } catch BrainOwnerTokenError.invalidToken {
            // Expected.
        }
    }

    private static func expect(_ condition: Bool, _ message: String) throws {
        if !condition { throw TestFailure(message: message) }
    }
}

struct TestFailure: Error {
    let message: String
}
