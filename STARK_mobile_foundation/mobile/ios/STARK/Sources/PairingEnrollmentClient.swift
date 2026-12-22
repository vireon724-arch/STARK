import Foundation

@MainActor
final class PairingEnrollmentClient {
    private let socketFactory: (URL) -> any BrainSocket
    private let credentialStore: BrainDeviceCredentialStore

    init(
        socketFactory: ((URL) -> any BrainSocket)? = nil,
        credentialStore: BrainDeviceCredentialStore = BrainDeviceCredentialStore()
    ) {
        self.socketFactory = socketFactory ?? { URLSessionBrainSocket(url: $0) }
        self.credentialStore = credentialStore
    }

    func requestPairing(
        endpoint: String,
        ticket: String,
        deviceID: String,
        deviceName: String
    ) async throws {
        guard ticket.range(of: "^[A-Za-z0-9_-]{40,64}$", options: .regularExpression) != nil,
              deviceID.range(of: "^[A-Za-z0-9_-]{1,128}$", options: .regularExpression) != nil,
              !deviceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              deviceName.utf8.count <= 64 else {
            throw PairingEnrollmentError.invalidRequest
        }
        let response = try await exchange(
            endpoint: endpoint,
            type: "pairing.request",
            data: [
                "ticket": ticket,
                "device_id": deviceID,
                "device_name": deviceName.trimmingCharacters(in: .whitespacesAndNewlines)
            ]
        )
        guard response["type"] as? String == "pairing.pending",
              let payload = response["data"] as? [String: Any],
              payload["device_id"] as? String == deviceID,
              payload["status"] as? String == "pending" else {
            throw PairingEnrollmentError.requestRejected
        }
    }

    func redeemApprovedCredential(
        endpoint: String,
        ticket: String,
        deviceID: String
    ) async throws {
        guard ticket.range(of: "^[A-Za-z0-9_-]{40,64}$", options: .regularExpression) != nil,
              deviceID.range(of: "^[A-Za-z0-9_-]{1,128}$", options: .regularExpression) != nil else {
            throw PairingEnrollmentError.invalidRequest
        }
        let response = try await exchange(
            endpoint: endpoint,
            type: "pairing.redeem",
            data: ["ticket": ticket, "device_id": deviceID]
        )
        guard response["type"] as? String == "pairing.credential",
              let payload = response["data"] as? [String: Any],
              payload["device_id"] as? String == deviceID,
              let encoded = payload["credential"] as? String,
              let credential = Self.decodeHex(encoded),
              credential.count == 32 else {
            throw PairingEnrollmentError.notApproved
        }

        // Do not report pairing success unless device-only Keychain storage succeeds.
        do {
            try credentialStore.save(credential, account: deviceID)
        } catch {
            throw PairingEnrollmentError.credentialStorageFailed
        }
    }

    private func exchange(
        endpoint: String,
        type: String,
        data: [String: Any]
    ) async throws -> [String: Any] {
        let url = try BrainEndpoint.validate(endpoint)
        guard url.path == "/v1/mobile-pairing" else {
            throw PairingEnrollmentError.invalidEndpoint
        }
        let socket = socketFactory(url)
        defer { socket.cancel() }

        let bytes = try JSONSerialization.data(
            withJSONObject: ["type": type, "data": data],
            options: [.sortedKeys]
        )
        guard bytes.count <= 16_384, let text = String(data: bytes, encoding: .utf8) else {
            throw PairingEnrollmentError.invalidRequest
        }
        try await socket.send(text)
        guard case .text(let responseText) = try await socket.receive(),
              responseText.utf8.count <= 16_384,
              let responseData = responseText.data(using: .utf8),
              let response = try? JSONSerialization.jsonObject(with: responseData) as? [String: Any],
              Set(response.keys) == ["type", "data"],
              response["data"] is [String: Any] else {
            throw PairingEnrollmentError.invalidResponse
        }
        return response
    }

    private static func decodeHex(_ value: String) -> Data? {
        let bytes = Array(value.utf8)
        guard bytes.count == 64 else { return nil }
        var output = Data()
        output.reserveCapacity(32)
        for index in stride(from: 0, to: bytes.count, by: 2) {
            guard let high = hexValue(bytes[index]), let low = hexValue(bytes[index + 1]) else {
                return nil
            }
            output.append((high << 4) | low)
        }
        return output
    }

    private static func hexValue(_ value: UInt8) -> UInt8? {
        switch value {
        case 48...57: return value - 48
        case 65...70: return value - 55
        case 97...102: return value - 87
        default: return nil
        }
    }
}

enum PairingEnrollmentError: LocalizedError {
    case invalidEndpoint
    case invalidRequest
    case invalidResponse
    case requestRejected
    case notApproved
    case credentialStorageFailed

    var errorDescription: String? {
        switch self {
        case .invalidEndpoint:
            return "Enter a valid /v1/mobile-pairing endpoint. Remote connections require WSS."
        case .invalidRequest:
            return "The pairing ticket, device ID, or device name is invalid."
        case .invalidResponse:
            return "The host returned an invalid pairing response."
        case .requestRejected:
            return "The host rejected this pairing request. Check the ticket and try again."
        case .notApproved:
            return "The pairing request is not approved yet, or the ticket is unavailable."
        case .credentialStorageFailed:
            return "The host issued a credential, but Keychain storage failed. Do not use this device yet; revoke it from owner administration and pair again."
        }
    }
}
