import Foundation

@MainActor
final class FakePairingAdminSocket: BrainSocket {
    private let token: String
    private let mismatchedResource: Bool
    private var incoming: [BrainSocketMessage] = []
    private(set) var cancelled = false
    private var action = ""
    private var resourceID = ""
    private let nonce = String(repeating: "b", count: 64)

    init(token: String, mismatchedResource: Bool = false) {
        self.token = token
        self.mismatchedResource = mismatchedResource
    }

    func send(_ text: String) async throws {
        guard let data = text.data(using: .utf8),
              let event = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = event["type"] as? String,
              let payload = event["data"] as? [String: Any] else {
            throw PairingAdminError.invalidRequest
        }
        if type == "admin.start" {
            action = payload["action"] as? String ?? ""
            resourceID = action == "ticket.create" ? "new" : ""
            let advertised = mismatchedResource ? "wrong-resource" : resourceID
            incoming.append(.text(try encode([
                "type": "admin.challenge",
                "data": [
                    "action": action,
                    "resource_id": advertised,
                    "nonce": nonce
                ]
            ])))
        } else if type == "admin.proof" {
            let expected = BrainOwnerProof.makePairingAdminProof(
                token: token, nonce: nonce, action: action, resourceID: resourceID
            )
            guard payload["proof"] as? String == expected else {
                throw PairingAdminError.operationRejected
            }
            incoming.append(.text(try encode([
                "type": "admin.result",
                "data": [
                    "ok": true,
                    "action": action,
                    "result": ["ticket": "test-ticket-once"]
                ]
            ])))
        } else {
            throw PairingAdminError.invalidRequest
        }
    }

    func receive() async throws -> BrainSocketMessage {
        guard !incoming.isEmpty else { throw PairingAdminError.invalidResponse }
        return incoming.removeFirst()
    }

    func cancel() { cancelled = true }

    private func encode(_ value: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }
}

@main
struct PairingAdminClientTests {
    @MainActor
    static func main() async throws {
        let token = "test-owner-token-" + String(repeating: "0", count: 32)
        let store = BrainOwnerTokenStore(service: "com.vireonlabs.stark.owner-token.client-tests")
        try store.delete()
        try store.save(token)

        let socket = FakePairingAdminSocket(token: token)
        let client = PairingAdminClient(
            socketFactory: { _ in socket },
            tokenStore: store
        )
        let ticket = try await client.createTicket(endpoint: "ws://localhost:8765/v1/mobile-admin")
        try expect(ticket == "test-ticket-once", "Admin client did not return the ticket.")
        try expect(socket.cancelled, "Admin client did not close its socket.")

        let mismatched = FakePairingAdminSocket(token: token, mismatchedResource: true)
        let invalidClient = PairingAdminClient(
            socketFactory: { _ in mismatched },
            tokenStore: store
        )
        do {
            _ = try await invalidClient.createTicket(endpoint: "ws://localhost:8765/v1/mobile-admin")
            fatalError("Mismatched owner challenge should be rejected.")
        } catch PairingAdminError.invalidChallenge {
            // Expected.
        }

        try store.delete()
        print("STARK pairing admin client tests passed.")
    }

    private static func expect(_ condition: Bool, _ message: String) throws {
        if !condition { throw TestFailure(message: message) }
    }
}

struct TestFailure: Error {
    let message: String
}
