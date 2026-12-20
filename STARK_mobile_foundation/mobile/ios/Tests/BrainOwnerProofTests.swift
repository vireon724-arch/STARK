import Foundation

@main
struct BrainOwnerProofTests {
    static func main() throws {
        try testFreefallCompatibilityVectors()
        try testNonceGeneration()
        testRejectsInvalidInputs()
        print("STARK owner proof compatibility tests passed.")
    }

    private static func testFreefallCompatibilityVectors() throws {
        let token = "test-owner-token-" + String(repeating: "0", count: 32)
        let nonce = String(repeating: "a", count: 64)

        let appProof = BrainOwnerProof.makeAppProof(token: token, nonce: nonce)
        expect(
            appProof == "1b6eb962d95494d4712c796c898066a7626264280b22d8eab4fa4b22c12e4ce3",
            "STARK app proof does not match the Freefall compatibility vector."
        )

        let brainProof = "02c9bd5550fe1b089e3b6ff2dc02a3ff44b893def12c493848e5d6ac654f0ec0"
        expect(
            BrainOwnerProof.verifyBrainProof(brainProof, token: token, nonce: nonce),
            "STARK did not verify the Freefall Brain proof compatibility vector."
        )
        expect(
            !BrainOwnerProof.verifyBrainProof(appProof!, token: token, nonce: nonce),
            "An app-role proof must never be accepted as a Brain-role proof."
        )
    }

    private static func testNonceGeneration() throws {
        let first = try BrainOwnerProof.makeNonce()
        let second = try BrainOwnerProof.makeNonce()
        expect(first.count == 64, "A pairing nonce must contain 64 hexadecimal characters.")
        expect(first != second, "Two generated pairing nonces must not repeat.")
        expect(first.allSatisfy(\.isHexDigit), "A pairing nonce must be hexadecimal.")
    }

    private static func testRejectsInvalidInputs() {
        expect(BrainOwnerProof.makeAppProof(token: "short", nonce: String(repeating: "a", count: 64)) == nil,
               "Short owner tokens must be rejected.")
        expect(BrainOwnerProof.makeAppProof(token: String(repeating: "x", count: 32), nonce: "short") == nil,
               "Short nonces must be rejected.")
        expect(!BrainOwnerProof.verifyBrainProof("not-a-proof", token: String(repeating: "x", count: 32),
                                                 nonce: String(repeating: "a", count: 64)),
               "Malformed Brain proofs must be rejected.")
        expect(!BrainOwnerProof.verifyBrainProof(
            "02c9bd5550fe1b089e3b6ff2dc02a3ff44b893def12c493848e5d6ac654f0ec0",
            token: String(repeating: "x", count: 32),
            nonce: String(repeating: "b", count: 64)
        ), "A proof for another nonce must be rejected.")
    }

    private static func expect(_ condition: Bool, _ message: String) {
        if !condition { fatalError(message) }
    }
}
