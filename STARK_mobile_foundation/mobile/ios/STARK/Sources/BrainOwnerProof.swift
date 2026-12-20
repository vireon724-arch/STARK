import CryptoKit
import Foundation
import Security

/// Implements the existing Freefall owner-token challenge/response.
/// This is only a proof primitive: it does not provision, persist, or transmit
/// owner tokens. Remote connections remain disabled until a reviewed pairing
/// service securely provisions a per-device credential.
enum BrainOwnerProof {
    enum Role {
        case app
        case brain

        fileprivate var messagePrefix: String {
            switch self {
            case .app: return "freefall owner app\n"
            case .brain: return "freefall owner brain\n"
            }
        }
    }

    static func makeNonce() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = bytes.withUnsafeMutableBytes { buffer in
            SecRandomCopyBytes(kSecRandomDefault, buffer.count, buffer.baseAddress!)
        }
        guard status == errSecSuccess else {
            throw BrainOwnerProofError.randomGenerationFailed(status)
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    static func makeAppProof(token: String, nonce: String) -> String? {
        makeProof(token: token, role: .app, nonce: nonce)
    }

    static func verifyBrainProof(_ proof: String, token: String, nonce: String) -> Bool {
        guard let supplied = decodeHex(proof), supplied.count == 32,
              let message = message(for: .brain, nonce: nonce),
              let key = validatedKey(token) else {
            return false
        }

        return HMAC<SHA256>.isValidAuthenticationCode(
            supplied,
            authenticating: message,
            using: key
        )
    }

    /// Creates an owner proof bound to one exact pairing-admin action and resource.
    /// This is intentionally separate from the Freefall session-owner proof.
    static func makePairingAdminProof(
        token: String,
        nonce: String,
        action: String,
        resourceID: String
    ) -> String? {
        guard let key = validatedKey(token),
              isValidNonce(nonce),
              isValidAdminAction(action),
              isValidAdminResource(resourceID) else {
            return nil
        }
        let message = Data(
            ("STARK owner pairing admin v1\\n" + nonce + "\\n" + action + "\\n" + resourceID).utf8
        )
        let code = HMAC<SHA256>.authenticationCode(for: message, using: key)
        return code.map { String(format: "%02x", $0) }.joined()
    }

    private static func isValidAdminAction(_ value: String) -> Bool {
        let bytes = Array(value.utf8)
        guard (2...64).contains(bytes.count),
              (97...122).contains(bytes[0]) else { return false }
        return bytes.allSatisfy {
            (97...122).contains($0) || (48...57).contains($0)
                || $0 == 45 || $0 == 46 || $0 == 95
        }
    }

    private static func isValidAdminResource(_ value: String) -> Bool {
        let bytes = Array(value.utf8)
        guard (1...256).contains(bytes.count) else { return false }
        return bytes.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0)
                || (97...122).contains($0) || $0 == 45 || $0 == 95
                || $0 == 46 || $0 == 58
        }
    }

    private static func makeProof(token: String, role: Role, nonce: String) -> String? {
        guard let message = message(for: role, nonce: nonce),
              let key = validatedKey(token) else {
            return nil
        }
        let code = HMAC<SHA256>.authenticationCode(for: message, using: key)
        return code.map { String(format: "%02x", $0) }.joined()
    }

    private static func message(for role: Role, nonce: String) -> Data? {
        guard isValidNonce(nonce) else { return nil }
        return Data((role.messagePrefix + nonce).utf8)
    }

    private static func isValidNonce(_ nonce: String) -> Bool {
        let bytes = Array(nonce.utf8)
        guard (32...128).contains(bytes.count) else { return false }
        return bytes.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
        }
    }

    private static func validatedKey(_ token: String) -> SymmetricKey? {
        let bytes = Array(token.utf8)
        guard bytes.count >= 32,
              bytes.allSatisfy({ (0x21...0x7E).contains($0) }) else {
            return nil
        }
        return SymmetricKey(data: Data(bytes))
    }

    private static func decodeHex(_ value: String) -> Data? {
        let bytes = Array(value.utf8)
        guard bytes.count == 64 else { return nil }
        var output = Data()
        output.reserveCapacity(32)

        for index in stride(from: 0, to: bytes.count, by: 2) {
            guard let high = hexValue(bytes[index]),
                  let low = hexValue(bytes[index + 1]) else {
                return nil
            }
            output.append((high << 4) | low)
        }
        return output
    }

    private static func hexValue(_ byte: UInt8) -> UInt8? {
        switch byte {
        case 48...57: return byte - 48
        case 65...70: return byte - 55
        case 97...102: return byte - 87
        default: return nil
        }
    }
}

enum BrainOwnerProofError: LocalizedError {
    case randomGenerationFailed(OSStatus)

    var errorDescription: String? {
        switch self {
        case .randomGenerationFailed:
            return "The secure random generator could not create a pairing nonce."
        }
    }
}


/// Implements the role-separated STARK mobile-device proof used by
/// /v1/mobile-session. This credential is not a Freefall desktop owner token.
enum BrainMobileDeviceProof {
    static func makeProof(
        credential: Data,
        deviceID: String,
        nonce: String,
        sessionID: String
    ) -> String? {
        guard credential.count == 32,
              isIdentifier(deviceID),
              isIdentifier(sessionID),
              isNonce(nonce) else {
            return nil
        }

        let message = Data(
            ("stark mobile device\n" + deviceID + "\n" + sessionID + "\n" + nonce).utf8
        )
        let key = SymmetricKey(data: credential)
        let code = HMAC<SHA256>.authenticationCode(for: message, using: key)
        return code.map { String(format: "%02x", $0) }.joined()
    }

    private static func isIdentifier(_ value: String) -> Bool {
        let bytes = Array(value.utf8)
        guard (1...128).contains(bytes.count) else { return false }
        return bytes.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0)
                || (97...122).contains($0) || $0 == 45 || $0 == 95
        }
    }

    private static func isNonce(_ value: String) -> Bool {
        let bytes = Array(value.utf8)
        guard (32...128).contains(bytes.count) else { return false }
        return bytes.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
        }
    }
}
