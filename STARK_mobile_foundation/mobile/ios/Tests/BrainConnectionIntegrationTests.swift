import Foundation

@MainActor
final class FakeBrainSocket: BrainSocket {
    private(set) var sentMessages: [String] = []
    private(set) var wasCancelled = false
    var closeCode: Int?
    private var queued: [BrainSocketMessage] = []
    private var waiter: CheckedContinuation<BrainSocketMessage, Error>?
    private var pendingError: Error?

    func send(_ text: String) async throws {
        sentMessages.append(text)
    }

    func receive() async throws -> BrainSocketMessage {
        if !queued.isEmpty { return queued.removeFirst() }
        if let pendingError {
            self.pendingError = nil
            throw pendingError
        }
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

    func failReceive(_ error: Error) {
        if let waiter {
            self.waiter = nil
            waiter.resume(throwing: error)
        } else {
            pendingError = error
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
        await testUnpairedDeviceFailsClosed()
        await testReconnectUsesFreshTransport()
        await testAutomaticReconnectAfterTransientDrop()
        await testPolicyCloseStopsAutomaticReconnect()
        await testBackgroundSuspendAndForegroundResume()
        await testManualDisconnectCancelsPendingReconnect()
        print("STARK BrainConnection integration tests passed.")
    }

    private static func testRealConnectionHandshakeSendAndDisconnect() async {
        let fake = FakeBrainSocket()
        let connection = BrainConnection(
            handshakeTimeoutNanoseconds: 2_000_000_000,
            deviceID: "ipad-device-01",
            credentialProvider: { _ in Data((0..<32).map(UInt8.init)) },
            socketFactory: { _ in fake }
        )
        let connecting = Task { await connection.connect(to: "ws://127.0.0.1:8765/v1/mobile-session") }
        await waitUntil("auth.start was not sent") { !fake.sentMessages.isEmpty }
        let start = decode(fake.sentMessages[0])
        expect(start["type"] as? String == "auth.start", "Expected auth.start.")
        let startData = start["data"] as? [String: Any] ?? [:]
        let sessionID = startData["session_id"] as? String ?? ""
        expect(startData["device_id"] as? String == "ipad-device-01", "Expected stable mobile device ID.")

        fake.push(#"{"type":"auth.challenge","data":{"session_id":"\#(sessionID)","nonce":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}}"#)
        await waitUntil("auth proof and session.create were not sent") { fake.sentMessages.count >= 3 }
        expect(decode(fake.sentMessages[1])["type"] as? String == "auth.proof", "Expected auth.proof.")
        expect(decode(fake.sentMessages[2])["type"] as? String == "session.create", "Expected session.create.")

        fake.push(#"{"type":"session.created","id":"integration-event-1","ts":1,"session":"\#(sessionID)","data":{"session":"\#(sessionID)","brain":"fake-brain"}}"#)
        await waitUntil("BrainConnection did not complete handshake") { connection.isConnected }
        expect(!connection.isConnecting, "Connecting flag should clear after handshake.")
        expect(connection.status == "Connected · Dry-run only", "Expected dry-run connected status.")

        await connection.sendText("integration hello")
        await waitUntil("input.text.append was not sent") { fake.sentMessages.count >= 2 }
        let outgoing = decode(fake.sentMessages[3])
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
            deviceID: "ipad-device-timeout",
            credentialProvider: { _ in Data((0..<32).map(UInt8.init)) },
            socketFactory: { _ in fake }
        )
        await connection.connect(to: "ws://localhost:8765/v1/mobile-session")
        await waitUntil("Handshake timeout did not fire") { connection.status.contains("Timed out") }
        expect(!connection.isConnected && !connection.isConnecting, "Timeout should clear connection state.")
        expect(fake.wasCancelled, "Timeout should cancel the transport.")
    }

    private static func testUnpairedDeviceFailsClosed() async {
        let fake = FakeBrainSocket()
        let connection = BrainConnection(
            handshakeTimeoutNanoseconds: 2_000_000_000,
            deviceID: "unpaired-ipad",
            credentialProvider: { _ in nil },
            socketFactory: { _ in fake }
        )
        let connecting = Task {
            await connection.connect(to: "ws://localhost:8765/v1/mobile-session")
        }
        await waitUntil("Unpaired auth.start was not sent") { !fake.sentMessages.isEmpty }
        let sessionID = (decode(fake.sentMessages[0])["data"] as? [String: Any])?["session_id"] as? String ?? ""
        fake.push(#"{"type":"auth.challenge","data":{"session_id":"\#(sessionID)","nonce":"cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc"}}"#)
        await waitUntil("Unpaired device was not rejected") { fake.wasCancelled && connection.status.contains("not paired") }
        expect(fake.sentMessages.count == 1, "Unpaired device must not send auth.proof or session.create.")
        expect(!connection.isConnected, "Unpaired device must never become connected.")
        await connecting.value
    }

    private static func testReconnectUsesFreshTransport() async {
        let first = FakeBrainSocket()
        let second = FakeBrainSocket()
        var count = 0
        let connection = BrainConnection(
            handshakeTimeoutNanoseconds: 2_000_000_000,
            deviceID: "ipad-device-reconnect",
            credentialProvider: { _ in Data((0..<32).map(UInt8.init)) },
            socketFactory: { _ in
                count += 1
                return count == 1 ? first : second
            }
        )

        let firstConnect = Task { await connection.connect(to: "ws://127.0.0.1:8765/v1/mobile-session") }
        await waitUntil("First transport did not start") { !first.sentMessages.isEmpty }
        let firstSession = (decode(first.sentMessages[0])["data"] as? [String: Any])?["session_id"] as? String ?? ""
        first.push(#"{"type":"auth.challenge","data":{"session_id":"\#(firstSession)","nonce":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}}"#)
        await waitUntil("First auth proof was not sent") { first.sentMessages.count >= 3 }
        first.push(#"{"type":"session.created","id":"first-event","ts":1,"session":"\#(firstSession)","data":{"session":"\#(firstSession)","brain":"fake-brain"}}"#)
        await waitUntil("First handshake did not complete") { connection.isConnected }
        connection.disconnect()
        await firstConnect.value

        let secondConnect = Task { await connection.connect(to: "ws://127.0.0.1:8765/v1/mobile-session") }
        await waitUntil("Reconnect did not create a second transport") { !second.sentMessages.isEmpty }
        let secondSession = (decode(second.sentMessages[0])["data"] as? [String: Any])?["session_id"] as? String ?? ""
        second.push(#"{"type":"auth.challenge","data":{"session_id":"\#(secondSession)","nonce":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"}}"#)
        await waitUntil("Second auth proof was not sent") { second.sentMessages.count >= 3 }
        second.push(#"{"type":"session.created","id":"second-event","ts":2,"session":"\#(secondSession)","data":{"session":"\#(secondSession)","brain":"fake-brain"}}"#)
        await waitUntil("Second handshake did not complete") { connection.isConnected && connection.status == "Connected · Dry-run only" }
        expect(first.wasCancelled, "First transport should be cancelled.")
        expect(!second.wasCancelled, "Second transport should remain active.")
        connection.disconnect()
        await secondConnect.value
    }

    private static func testAutomaticReconnectAfterTransientDrop() async {
        let first = FakeBrainSocket()
        let second = FakeBrainSocket()
        var count = 0
        let connection = BrainConnection(
            handshakeTimeoutNanoseconds: 2_000_000_000,
            reconnectBaseNanoseconds: 10_000_000,
            maximumReconnectAttempts: 2,
            deviceID: "ipad-device-auto-reconnect",
            credentialProvider: { _ in Data((0..<32).map(UInt8.init)) },
            socketFactory: { _ in
                count += 1
                return count == 1 ? first : second
            }
        )

        await connection.connect(to: "wss://brain.example.com/v1/mobile-session")
        await waitUntil("Initial secure remote transport did not start") { !first.sentMessages.isEmpty }
        let firstSession = (decode(first.sentMessages[0])["data"] as? [String: Any])?["session_id"] as? String ?? ""
        first.push(#"{"type":"auth.challenge","data":{"session_id":"\#(firstSession)","nonce":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}}"#)
        await waitUntil("Initial remote auth proof was not sent") { first.sentMessages.count >= 3 }
        first.push(#"{"type":"session.created","id":"auto-first","ts":1,"session":"\#(firstSession)","data":{"session":"\#(firstSession)","brain":"fake-brain"}}"#)
        await waitUntil("Initial remote session did not connect") { connection.isConnected }

        first.failReceive(URLError(.networkConnectionLost))
        await waitUntil("Automatic reconnect did not create a fresh transport") { !second.sentMessages.isEmpty }
        let secondSession = (decode(second.sentMessages[0])["data"] as? [String: Any])?["session_id"] as? String ?? ""
        expect(secondSession != firstSession, "Reconnect must use a fresh session identifier.")
        second.push(#"{"type":"auth.challenge","data":{"session_id":"\#(secondSession)","nonce":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"}}"#)
        await waitUntil("Reconnect auth proof was not sent") { second.sentMessages.count >= 3 }
        second.push(#"{"type":"session.created","id":"auto-second","ts":2,"session":"\#(secondSession)","data":{"session":"\#(secondSession)","brain":"fake-brain"}}"#)
        await waitUntil("Automatic reconnect did not complete") { connection.isConnected && connection.status == "Connected · Dry-run only" }
        expect(first.wasCancelled, "Failed transport should be cancelled.")
        expect(!second.wasCancelled, "Recovered transport should remain active.")
        connection.disconnect()
        expect(second.wasCancelled, "Manual disconnect should cancel recovered transport.")
    }

    private static func testPolicyCloseStopsAutomaticReconnect() async {
        let first = FakeBrainSocket()
        var count = 0
        let connection = BrainConnection(
            handshakeTimeoutNanoseconds: 2_000_000_000,
            reconnectBaseNanoseconds: 10_000_000,
            maximumReconnectAttempts: 3,
            deviceID: "ipad-device-revoked",
            credentialProvider: { _ in Data((0..<32).map(UInt8.init)) },
            socketFactory: { _ in
                count += 1
                return first
            }
        )
        await connection.connect(to: "ws://localhost:8765/v1/mobile-session")
        await waitUntil("Policy-close test transport did not start") { !first.sentMessages.isEmpty }
        let session = (decode(first.sentMessages[0])["data"] as? [String: Any])?["session_id"] as? String ?? ""
        first.push(#"{"type":"auth.challenge","data":{"session_id":"\#(session)","nonce":"cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc"}}"#)
        await waitUntil("Policy-close test proof was not sent") { first.sentMessages.count >= 3 }
        first.push(#"{"type":"session.created","id":"policy-event","ts":1,"session":"\#(session)","data":{"session":"\#(session)","brain":"fake-brain"}}"#)
        await waitUntil("Policy-close test did not connect") { connection.isConnected }

        first.closeCode = 1008
        first.failReceive(URLError(.networkConnectionLost))
        await waitUntil("Policy close was not handled") { connection.status.contains("Connection ended") }
        try? await Task.sleep(nanoseconds: 80_000_000)
        expect(count == 1, "Policy close (revoked/denied) must not trigger automatic reconnect.")
        connection.disconnect()
    }

    private static func testBackgroundSuspendAndForegroundResume() async {
        let first = FakeBrainSocket()
        let second = FakeBrainSocket()
        var count = 0
        let connection = BrainConnection(
            handshakeTimeoutNanoseconds: 2_000_000_000,
            deviceID: "ipad-device-lifecycle",
            credentialProvider: { _ in Data((0..<32).map(UInt8.init)) },
            socketFactory: { _ in
                count += 1
                return count == 1 ? first : second
            }
        )

        await connection.connect(to: "wss://brain.example.com/v1/mobile-session")
        await waitUntil("Foreground test transport did not start") { !first.sentMessages.isEmpty }
        let firstSession = (decode(first.sentMessages[0])["data"] as? [String: Any])?["session_id"] as? String ?? ""
        first.push(#"{"type":"auth.challenge","data":{"session_id":"\#(firstSession)","nonce":"dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd"}}"#)
        await waitUntil("Foreground test proof was not sent") { first.sentMessages.count >= 3 }
        first.push(#"{"type":"session.created","id":"lifecycle-first","ts":1,"session":"\#(firstSession)","data":{"session":"\#(firstSession)","brain":"fake-brain"}}"#)
        await waitUntil("Foreground test did not connect") { connection.isConnected }

        connection.suspendForBackground()
        expect(!connection.isConnected, "Background suspension must close the mobile session.")
        expect(first.wasCancelled, "Background suspension must cancel the previous transport.")
        connection.resumeAfterForeground()
        await waitUntil("Foreground resume did not create a fresh transport") { !second.sentMessages.isEmpty }
        let secondSession = (decode(second.sentMessages[0])["data"] as? [String: Any])?["session_id"] as? String ?? ""
        expect(secondSession != firstSession, "Foreground resume must use a fresh session identifier.")
        second.push(#"{"type":"auth.challenge","data":{"session_id":"\#(secondSession)","nonce":"eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee"}}"#)
        await waitUntil("Foreground resume proof was not sent") { second.sentMessages.count >= 3 }
        second.push(#"{"type":"session.created","id":"lifecycle-second","ts":2,"session":"\#(secondSession)","data":{"session":"\#(secondSession)","brain":"fake-brain"}}"#)
        await waitUntil("Foreground resume did not reconnect") { connection.isConnected }
        connection.disconnect()
    }

    private static func testManualDisconnectCancelsPendingReconnect() async {
        let first = FakeBrainSocket()
        var count = 0
        let connection = BrainConnection(
            handshakeTimeoutNanoseconds: 2_000_000_000,
            reconnectBaseNanoseconds: 150_000_000,
            maximumReconnectAttempts: 3,
            deviceID: "ipad-device-manual-cancel",
            credentialProvider: { _ in Data((0..<32).map(UInt8.init)) },
            socketFactory: { _ in
                count += 1
                return first
            }
        )
        await connection.connect(to: "wss://brain.example.com/v1/mobile-session")
        await waitUntil("Manual-cancel transport did not start") { !first.sentMessages.isEmpty }
        let session = (decode(first.sentMessages[0])["data"] as? [String: Any])?["session_id"] as? String ?? ""
        first.push(#"{"type":"auth.challenge","data":{"session_id":"\#(session)","nonce":"ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff"}}"#)
        await waitUntil("Manual-cancel proof was not sent") { first.sentMessages.count >= 3 }
        first.push(#"{"type":"session.created","id":"manual-cancel","ts":1,"session":"\#(session)","data":{"session":"\#(session)","brain":"fake-brain"}}"#)
        await waitUntil("Manual-cancel test did not connect") { connection.isConnected }

        first.failReceive(URLError(.networkConnectionLost))
        await waitUntil("Reconnect was not scheduled") { connection.isReconnecting }
        connection.disconnect()
        try? await Task.sleep(nanoseconds: 250_000_000)
        expect(count == 1, "Manual disconnect must cancel a pending reconnect.")
        expect(!connection.isReconnecting && !connection.isConnected, "Manual disconnect must clear reconnect state.")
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
