import Foundation

@main
struct BrainMobileAuthTests {
    static func main() throws {
        let credential = Data((0..<32).map(UInt8.init))
        let proof = try BrainMobileAuth.makeProof(
            credential: credential,
            deviceID: "ipad-device-01",
            sessionID: "session_123",
            nonce: String(repeating: "a", count: 64)
        )
        expect(
            proof == "fd1469117f61c95ab366fb5481d62a398b9e59f81d3608ac4131c8bc3e729fc3",
            "Swift HMAC must match the Python mobile-device proof contract."
        )
        do {
            _ = try BrainMobileAuth.makeProof(
                credential: Data("weak".utf8),
                deviceID: "ipad-device-01",
                sessionID: "session_123",
                nonce: String(repeating: "a", count: 64)
            )
            fatalError("Weak credential should be rejected.")
        } catch BrainMobileAuthError.invalidInput {
            // Expected.
        }

        do {
            _ = try BrainMobileAuth.makeProof(
                credential: Data(repeating: 0x42, count: 48),
                deviceID: "ipad-device-01",
                sessionID: "session_123",
                nonce: String(repeating: "a", count: 64)
            )
            fatalError("Oversized credential should be rejected.")
        } catch BrainMobileAuthError.invalidInput {
            // Expected.
        }
        print("STARK mobile authentication proof tests passed.")
    }

    private static func expect(_ condition: Bool, _ message: String) {
        if !condition { fatalError(message) }
    }
}
