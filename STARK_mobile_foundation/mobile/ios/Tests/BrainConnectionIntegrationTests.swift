import Foundation

@MainActor
final class FakeBrainSocket: BrainSocket {
    private(set) var sentMessages: [String] = []
    private(set) var wasCancelled = false
    private var queued: [BrainSocketMessage] = []
    private var waiter: CheckedContinuation<BrainSocketMessage, Error>?

    func send(_ text: String) async throws {
        sentMessages.append(text)
    }

    func receive() async throws -> BrainSocketMessage {
        if !queued.isEmpty { return queued.removeFirst() }
        return try await withCheckedThrowingContinuation { continuation in
            waiter = continuation
        }
    }

    func push(_ text: String) {
        let message = BrainSocketMessage.text(text)
        if let waiter {
            self.waiter = nil
            waiter.resume(returning: message)
        } else {
            queued.append(message)
        }
    }

    func cancel() {
        wasCancelled = true
        if let waiter {
            self.waiter = nil
            waiter.resume(throwing: CancellationError())
        }
    }
}

@main
@MainActor
struct BrainConnectionIntegrationTests {
    static func main() async {
        await testRealConnectionHandshakeSendAndDisconnect()
        await testHandshakeTimeoutCancelsSocket()
        await testReconnectUsesFreshTransport()
        print("STARK BrainConnection integration tests passed.")
    }

    private static func testRealConnectionHandshakeSendAndDisconnect() async {
        let fake = FakeBrainSocket()
        let connection = BrainConnection(
            handshakeTimeoutNanoseconds: 2_000_000_000,
            socketFactory: { _ in fake }
        )
        let connecting = Task { await connection.connect(to: "ws://127.0.0.1:8765/v1/session") }
        await waitUntil("session.create was not sent") { !fake.sentMessages.isEmpty }
        expect(decode(fake.sentMessages[0])["type"] as? String == "session.create", "Expected session.create.")

        fake.push(#"{"type":"session.created","id":"integration-event-1","ts":1,"session":"integration-session","data":{"session":"integration-session","brain":"fake-brain"}}"#)
        await waitUntil("BrainConnection did not complete handshake") { connection.isConnected }
        expect(!connection.isConnecting, "Connecting flag should clear after handshake.")
        expect(connection.status == "Connected · Dry-run only", "Expected dry-run connected status.")

        await connection.sendText("integration hello")
        await waitUntil("input.text.append was not sent") { fake.sentMessages.count >= 2 }
        let outgoing = decode(fake.sentMessages[1])
        expect(outgoing["type"] as? String == "input.text.append", "Expected text append event.")
        expect((outgoing["data"] as? [String: Any])?["text"] as? String == "integration hello", "Text payload mismatch.")

        connection.disconnect()
        expect(!connection.isConnected && !connection.isConnecting, "Disconnect should clear connection state.")
        expect(fake.wasCancelled, "Disconnect should cancel the transport.")
        await connecting.value
    }

    private static func testHandshakeTimeoutCancelsSocket() async {
        let fake = FakeBrainSocket()
        let connection = BrainConnection(
            handshakeTimeoutNanoseconds: 40_000_000,
            socketFactory: { _ in fake }
        )
        await connection.connect(to: "ws://localhost:8765/v1/session")
        await waitUntil("Handshake timeout did not fire") { connection.status.contains("Timed out") }
        expect(!connection.isConnected && !connection.isConnecting, "Timeout should clear connection state.")
        expect(fake.wasCancelled, "Timeout should cancel the transport.")
    }

    private static func testReconnectUsesFreshTransport() async {
        let first = FakeBrainSocket()
        let second = FakeBrainSocket()
        var count = 0
        let connection = BrainConnection(
            handshakeTimeoutNanoseconds: 2_000_000_000,
            socketFactory: { _ in
                count += 1
                return count == 1 ? first : second
            }
        )

        let firstConnect = Task { await connection.connect(to: "ws://127.0.0.1:8765/v1/session") }
        await waitUntil("First transport did not start") { !first.sentMessages.isEmpty }
        first.push(#"{"type":"session.created","id":"first-event","ts":1,"session":"first-session","data":{"session":"first-session","brain":"fake-brain"}}"#)
        await waitUntil("First handshake did not complete") { connection.isConnected }
        connection.disconnect()
        await firstConnect.value

        let secondConnect = Task { await connection.connect(to: "ws://127.0.0.1:8765/v1/session") }
        await waitUntil("Reconnect did not create a second transport") { !second.sentMessages.isEmpty }
        second.push(#"{"type":"session.created","id":"second-event","ts":2,"session":"second-session","data":{"session":"second-session","brain":"fake-brain"}}"#)
        await waitUntil("Second handshake did not complete") { connection.isConnected && connection.status == "Connected · Dry-run only" }
        expect(first.wasCancelled, "First transport should be cancelled.")
        expect(!second.wasCancelled, "Second transport should remain active.")
        connection.disconnect()
        await secondConnect.value
    }

    private static func decode(_ text: String) -> [String: Any] {
        guard let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            fatalError("Expected valid outgoing JSON.")
        }
        return object
    }

    private static func waitUntil(
        _ failure: String,
        condition: @escaping @MainActor () -> Bool
    ) async {
        for _ in 0..<200 {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        fatalError(failure)
    }

    private static func expect(_ condition: Bool, _ message: String) {
        if !condition { fatalError(message) }
    }
}
