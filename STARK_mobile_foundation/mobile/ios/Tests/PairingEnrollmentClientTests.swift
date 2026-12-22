import Foundation

@MainActor
final class FakeEnrollmentSocket: BrainSocket {
    private let response: [String: Any]
    private(set) var sent: [String] = []
    private(set) var cancelled = false

    init(response: [String: Any]) {
        self.response = response
    }

    func send(_ text: String) async throws {
        sent.append(text)
    }

    func receive() async throws -> BrainSocketMessage {
        let bytes = try JSONSerialization.data(withJSONObject: response, options: [.sortedKeys])
        return .text(String(decoding: bytes, as: UTF8.self))
    }

    func cancel() { cancelled = true }
}

@main
struct PairingEnrollmentClientTests {
    @MainActor
    static func main() async throws {
        let ticket = "A" + String(repeating: "b", count: 42)
        let deviceID = "ipad_enrollment_test"
        let store = BrainDeviceCredentialStore(service: "com.vireonlabs.stark.enrollment.tests")
        try store.delete(account: deviceID)

        let requestSocket = FakeEnrollmentSocket(response: [
            "type": "pairing.pending",
            "data": ["device_id": deviceID, "status": "pending"]
        ])
        let credential = Data((0..<32).map { UInt8($0) })
        let redeemSocket = FakeEnrollmentSocket(response: [
            "type": "pairing.credential",
            "data": ["device_id": deviceID, "credential": credential.map { String(format: "%02x", $0) }.joined()]
        ])
        var sockets = [requestSocket, redeemSocket]
        let client = PairingEnrollmentClient(
            socketFactory: { _ in sockets.removeFirst() },
            credentialStore: store
        )

        try await client.requestPairing(
            endpoint: "ws://localhost:8765/v1/mobile-pairing",
            ticket: ticket,
            deviceID: deviceID,
            deviceName: "STARK iPad"
        )
        try await client.redeemApprovedCredential(
            endpoint: "ws://localhost:8765/v1/mobile-pairing",
            ticket: ticket,
            deviceID: deviceID
        )
        try expect(try store.load(account: deviceID) == credential, "Redeemed credential was not stored.")
        try expect(requestSocket.cancelled && redeemSocket.cancelled, "Enrollment sockets were not closed.")
        try store.delete(account: deviceID)

        let mismatchSocket = FakeEnrollmentSocket(response: [
            "type": "pairing.credential",
            "data": ["device_id": "another_device", "credential": String(repeating: "00", count: 32)]
        ])
        let mismatchClient = PairingEnrollmentClient(
            socketFactory: { _ in mismatchSocket },
            credentialStore: store
        )
        do {
            try await mismatchClient.redeemApprovedCredential(
                endpoint: "ws://localhost:8765/v1/mobile-pairing",
                ticket: ticket,
                deviceID: deviceID
            )
            fatalError("Credential for another device must be rejected.")
        } catch PairingEnrollmentError.notApproved {
            // Expected.
        }
        print("STARK pairing enrollment client tests passed.")
    }

    private static func expect(_ condition: Bool, _ message: String) throws {
        if !condition { throw TestFailure(message: message) }
    }
}

struct TestFailure: Error {
    let message: String
}
