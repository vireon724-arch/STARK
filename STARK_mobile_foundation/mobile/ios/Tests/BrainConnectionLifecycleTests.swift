import Foundation

@main
struct BrainConnectionLifecycleTests {
    static func main() {
        testConnectHandshakeAndDisconnect()
        testDuplicateAttemptIsRejected()
        testStaleAttemptCannotEstablishOrEndNewAttempt()
        testReconnectAfterDisconnect()
        testInvalidSessionCannotEstablish()
        print("STARK BrainConnection lifecycle tests passed.")
    }

    private static func testConnectHandshakeAndDisconnect() {
        var lifecycle = BrainConnectionLifecycle()
        guard let attempt = lifecycle.beginAttempt() else { fatalError("Initial connect should start.") }
        expect(lifecycle.phase == .connecting(attempt), "Expected connecting phase.")
        expect(lifecycle.establish(attemptID: attempt, sessionID: "session-1"), "Valid handshake should establish.")
        expect(lifecycle.phase == .connected(attempt, "session-1"), "Expected connected phase.")
        lifecycle.endAttempt(attempt)
        expect(lifecycle.phase == .idle, "Disconnect should return to idle.")
    }

    private static func testDuplicateAttemptIsRejected() {
        var lifecycle = BrainConnectionLifecycle()
        guard lifecycle.beginAttempt() != nil else { fatalError("First attempt should start.") }
        expect(lifecycle.beginAttempt() == nil, "A second attempt must not replace an active attempt.")
    }

    private static func testStaleAttemptCannotEstablishOrEndNewAttempt() {
        var lifecycle = BrainConnectionLifecycle()
        guard let first = lifecycle.beginAttempt() else { fatalError("First attempt should start.") }
        lifecycle.endAttempt(first)
        guard let second = lifecycle.beginAttempt() else { fatalError("Reconnect should start.") }
        expect(!lifecycle.establish(attemptID: first, sessionID: "stale"), "Stale handshake must be rejected.")
        lifecycle.endAttempt(first)
        expect(lifecycle.phase == .connecting(second), "Stale disconnect must not cancel the new attempt.")
    }

    private static func testReconnectAfterDisconnect() {
        var lifecycle = BrainConnectionLifecycle()
        guard let first = lifecycle.beginAttempt() else { fatalError("First attempt should start.") }
        lifecycle.endAttempt(first)
        guard let second = lifecycle.beginAttempt() else { fatalError("Reconnect should be allowed.") }
        expect(first != second, "Reconnect must use a new attempt identifier.")
        expect(lifecycle.isCurrent(second), "New attempt should be current.")
    }

    private static func testInvalidSessionCannotEstablish() {
        var lifecycle = BrainConnectionLifecycle()
        guard let attempt = lifecycle.beginAttempt() else { fatalError("Attempt should start.") }
        expect(!lifecycle.establish(attemptID: attempt, sessionID: ""), "Empty session must be rejected.")
        expect(!lifecycle.establish(attemptID: attempt, sessionID: String(repeating: "x", count: 257)), "Oversized session must be rejected.")
        expect(lifecycle.phase == .connecting(attempt), "Invalid handshake must not change phase.")
    }

    private static func expect(_ condition: Bool, _ message: String) {
        if !condition { fatalError(message) }
    }
}
