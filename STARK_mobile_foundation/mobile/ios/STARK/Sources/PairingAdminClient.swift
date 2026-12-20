import Foundation

struct PairedDevice: Identifiable, Hashable {
    let deviceID: String
    let deviceName: String
    let createdAt: Double

    var id: String { deviceID }
}

struct PairingPendingRequest: Identifiable, Hashable {
    let requestID: String
    let deviceName: String
    let deviceID: String

    var id: String { requestID }
}

@MainActor
final class PairingAdminClient {
    private let socketFactory: (URL) -> any BrainSocket
    private let tokenStore: BrainOwnerTokenStore

    init(
        socketFactory: ((URL) -> any BrainSocket)? = nil,
        tokenStore: BrainOwnerTokenStore = BrainOwnerTokenStore()
    ) {
        self.socketFactory = socketFactory ?? { URLSessionBrainSocket(url: $0) }
        self.tokenStore = tokenStore
    }

    func listDevices(endpoint: String) async throws -> [PairedDevice] {
        let result = try await perform(
            endpoint: endpoint,
            action: "device.list",
            resourceID: "active",
            fields: [:]
        )
        guard let rows = result["devices"] as? [[String: Any]] else {
            throw PairingAdminError.invalidResponse
        }
        return try rows.map { row in
            guard let deviceID = row["device_id"] as? String,
                  let deviceName = row["device_name"] as? String,
                  let createdAt = row["created_at"] as? Double,
                  deviceID.range(of: "^[A-Za-z0-9_-]{1,128}$", options: .regularExpression) != nil else {
                throw PairingAdminError.invalidResponse
            }
            return PairedDevice(
                deviceID: deviceID,
                deviceName: String(deviceName.prefix(64)),
                createdAt: createdAt
            )
        }
    }

    func createTicket(endpoint: String) async throws -> String {
        let result = try await perform(
            endpoint: endpoint,
            action: "ticket.create",
            resourceID: "new",
            fields: [:]
        )
        guard let ticket = result["ticket"] as? String, !ticket.isEmpty else {
            throw PairingAdminError.invalidResponse
        }
        return ticket
    }

    func listPending(endpoint: String) async throws -> [PairingPendingRequest] {
        let result = try await perform(
            endpoint: endpoint,
            action: "pairing.list",
            resourceID: "pending",
            fields: [:]
        )
        guard let rows = result["pending"] as? [[String: Any]] else {
            throw PairingAdminError.invalidResponse
        }
        return try rows.map { row in
            guard let requestID = row["request_id"] as? String,
                  let deviceName = row["device_name"] as? String,
                  let deviceID = row["device_id"] as? String,
                  requestID.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil,
                  deviceID.range(of: "^[A-Za-z0-9_-]{1,128}$", options: .regularExpression) != nil else {
                throw PairingAdminError.invalidResponse
            }
            return PairingPendingRequest(
                requestID: requestID,
                deviceName: String(deviceName.prefix(64)),
                deviceID: deviceID
            )
        }
    }

    func approve(endpoint: String, request: PairingPendingRequest) async throws {
        _ = try await perform(
            endpoint: endpoint,
            action: "pairing.approve",
            resourceID: request.requestID + ":" + request.deviceID,
            fields: ["request_id": request.requestID, "device_id": request.deviceID]
        )
    }

    func reject(endpoint: String, request: PairingPendingRequest) async throws {
        _ = try await perform(
            endpoint: endpoint,
            action: "pairing.reject",
            resourceID: request.requestID,
            fields: ["request_id": request.requestID]
        )
    }

    func revoke(endpoint: String, deviceID: String) async throws {
        guard deviceID.range(of: "^[A-Za-z0-9_-]{1,128}$", options: .regularExpression) != nil else {
            throw PairingAdminError.invalidRequest
        }
        _ = try await perform(
            endpoint: endpoint,
            action: "device.revoke",
            resourceID: deviceID,
            fields: ["device_id": deviceID]
        )
    }

    func rotateKey(endpoint: String) async throws -> (previous: String, active: String) {
        let result = try await perform(
            endpoint: endpoint,
            action: "key.rotate",
            resourceID: "active",
            fields: [:]
        )
        guard let previous = result["previous_key_id"] as? String,
              let active = result["active_key_id"] as? String else {
            throw PairingAdminError.invalidResponse
        }
        return (previous, active)
    }

    func retireKey(endpoint: String, keyID: String) async throws {
        guard keyID.range(of: "^[A-Za-z0-9._-]{1,64}$", options: .regularExpression) != nil else {
            throw PairingAdminError.invalidRequest
        }
        _ = try await perform(
            endpoint: endpoint,
            action: "key.retire",
            resourceID: keyID,
            fields: ["key_id": keyID]
        )
    }

    private func perform(
        endpoint: String,
        action: String,
        resourceID: String,
        fields: [String: Any]
    ) async throws -> [String: Any] {
        let url = try BrainEndpoint.validate(endpoint)
        guard url.path == "/v1/mobile-admin" else {
            throw PairingAdminError.invalidEndpoint
        }
        guard let ownerToken = try tokenStore.load() else {
            throw PairingAdminError.ownerTokenMissing
        }

        let socket = socketFactory(url)
        defer { socket.cancel() }

        var startData = fields
        startData["action"] = action
        try await send(type: "admin.start", data: startData, using: socket)

        guard case .text(let challengeText) = try await socket.receive(),
              let challenge = decode(challengeText),
              challenge["type"] as? String == "admin.challenge",
              let challengeData = challenge["data"] as? [String: Any],
              challengeData["action"] as? String == action,
              challengeData["resource_id"] as? String == resourceID,
              let nonce = challengeData["nonce"] as? String,
              nonce.range(of: "^[A-Za-z0-9]{32,128}$", options: .regularExpression) != nil,
              let proof = BrainOwnerProof.makePairingAdminProof(
                token: ownerToken, nonce: nonce, action: action, resourceID: resourceID
              ) else {
            throw PairingAdminError.invalidChallenge
        }

        try await send(
            type: "admin.proof",
            data: [
                "nonce": nonce,
                "action": action,
                "resource_id": resourceID,
                "proof": proof
            ],
            using: socket
        )

        guard case .text(let resultText) = try await socket.receive(),
              let response = decode(resultText),
              response["type"] as? String == "admin.result",
              let data = response["data"] as? [String: Any],
              data["ok"] as? Bool == true,
              data["action"] as? String == action,
              let result = data["result"] as? [String: Any] else {
            throw PairingAdminError.operationRejected
        }
        return result
    }

    private func send(type: String, data: [String: Any], using socket: any BrainSocket) async throws {
        let bytes = try JSONSerialization.data(
            withJSONObject: ["type": type, "data": data],
            options: [.sortedKeys]
        )
        guard bytes.count <= 16_384, let value = String(data: bytes, encoding: .utf8) else {
            throw PairingAdminError.invalidRequest
        }
        try await socket.send(value)
    }

    private func decode(_ text: String) -> [String: Any]? {
        guard text.utf8.count <= 16_384,
              let bytes = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
              Set(object.keys) == ["type", "data"],
              object["data"] is [String: Any] else {
            return nil
        }
        return object
    }
}

enum PairingAdminError: LocalizedError {
    case invalidEndpoint
    case ownerTokenMissing
    case invalidChallenge
    case invalidRequest
    case invalidResponse
    case operationRejected

    var errorDescription: String? {
        switch self {
        case .invalidEndpoint:
            return "Enter a valid /v1/mobile-admin endpoint. Remote connections require WSS."
        case .ownerTokenMissing:
            return "Save the host owner token in the secure Keychain before managing pairings."
        case .invalidChallenge:
            return "The host returned an invalid owner authorization challenge."
        case .invalidRequest:
            return "The pairing administration request is invalid."
        case .invalidResponse:
            return "The host returned an invalid pairing response."
        case .operationRejected:
            return "The host rejected the owner-authorized pairing operation."
        }
    }
}
