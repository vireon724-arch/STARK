import Foundation

@main
struct BrainOwnerProofTests {
    static func main() throws {
        try testFreefallCompatibilityVectors()
        try testPurposeBoundPairingAdminProof()
        try testMobileDeviceProofVector()
        try testNonceGeneration()
        testRejectsInvalidInputs()
        print("STARK owner and mobile proof compatibility tests passed.")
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

    private static func testPurposeBoundPairingAdminProof() throws {
        let token = "test-owner-token-" + String(repeating: "0", count: 32)
        let nonce = String(repeating: "a", count: 64)
        let action = "pairing.approve"
        let resource = "requesthash123:ipad_01"
        let proof = BrainOwnerProof.makePairingAdminProof(
            token: token, nonce: nonce, action: action, resourceID: resource
        )
        expect(
            proof == "d6de3f44f1ece5d9ca5450acae681e9a4f50db7b15d5057721bf0e03868bbdce",
            "Owner pairing-admin proof does not match the Python compatibility vector."
        )
        expect(
            BrainOwnerProof.makePairingAdminProof(
                token: token, nonce: nonce, action: "pairing.reject", resourceID: resource
            ) != proof,
            "Owner admin proofs must be bound to the requested action."
        )
        expect(
            BrainOwnerProof.makePairingAdminProof(
                token: token, nonce: nonce, action: action, resourceID: "requesthash123:ipad_02"
            ) != proof,
            "Owner admin proofs must be bound to the exact resource."
        )
        expect(
            BrainOwnerProof.makePairingAdminProof(
                token: token, nonce: "short", action: action, resourceID: resource
            ) == nil,
            "Invalid owner admin challenges must be rejected."
        )
    }

    private static func testMobileDeviceProofVector() throws {
        let credential = Data((0..<32).map { UInt8($0) })
        let nonce = "000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f"
        let proof = BrainMobileDeviceProof.makeProof(
            credential: credential,
            deviceID: "ipad_01",
            nonce: nonce,
            sessionID: "session_123"
        )
        expect(
            proof == "6b42819c8321425e176e83f468419c9c12f9559d487cc243102c4ed57ff6648b",
            "Mobile proof does not match the Python interoperability vector."
        )
        expect(
            BrainMobileDeviceProof.makeProof(
                credential: credential,
                deviceID: "ipad_01",
                nonce: nonce,
                sessionID: "session_124"
            ) != proof,
            "Mobile proof must be bound to the session identifier."
        )
        expect(
            BrainMobileDeviceProof.makeProof(
                credential: credential,
                deviceID: "ipad_01",
                nonce: "short",
                sessionID: "session_123"
            ) == nil,
            "Short mobile challenge nonces must be rejected."
        )
        expect(
            BrainMobileDeviceProof.makeProof(
                credential: Data(repeating: 0, count: 31),
                deviceID: "ipad_01",
                nonce: nonce,
                sessionID: "session_123"
            ) == nil,
            "Credentials shorter than 256 bits must be rejected."
        )
        expect(
            BrainMobileDeviceProof.makeProof(
                credential: Data(repeating: 0x42, count: 48),
                deviceID: "ipad_01",
                nonce: nonce,
                sessionID: "session_123"
            ) == nil,
            "Credentials longer than the fixed 256-bit format must be rejected."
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
