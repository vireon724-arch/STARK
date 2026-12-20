import CryptoKit
import Foundation

/// Mobile-role proof only. Never accepts or derives the desktop Freefall owner token.
enum BrainMobileAuth {
    static func makeProof(
        credential: Data,
        deviceID: String,
        sessionID: String,
        nonce: String
    ) throws -> String {
        guard credential.count == 32,
              isIdentifier(deviceID),
              isIdentifier(sessionID),
              nonce.range(of: "^[A-Za-z0-9]{32,128}$", options: .regularExpression) != nil
        else {
            throw BrainMobileAuthError.invalidInput
        }

        let message = Data(
            ("stark mobile device\n" + deviceID + "\n" + sessionID + "\n" + nonce)
                .utf8
        )
        let key = SymmetricKey(data: credential)
        let digest = HMAC<SHA256>.authenticationCode(for: message, using: key)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func isIdentifier(_ value: String) -> Bool {
        value.range(of: "^[A-Za-z0-9_-]{1,128}$", options: .regularExpression) != nil
    }
}

enum BrainMobileAuthError: Error {
    case invalidInput
}
