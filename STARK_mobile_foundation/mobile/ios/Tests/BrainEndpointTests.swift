import Foundation

@main
struct BrainEndpointTests {
    static func main() {
        testEndpointValidation()
        testEnvelopeDecoding()
        print("STARK endpoint and protocol envelope tests passed.")
    }

    private static func testEndpointValidation() {
        expectValid("ws://localhost:8765/v1/session")
        expectValid("ws://localhost:8765/v1/mobile-session")
        expectValid("ws://localhost:8765/v1/mobile-admin")
        expectValid("wss://brain.example.com/v1/mobile-admin")
        expectValid("wss://brain.example.com/v1/mobile-pairing")
        expectValid("ws://localhost:8765/v1/mobile-pairing")
        expectValid("ws://127.0.0.1:8765/v1/session")
        expectValid("ws://[::1]:8765/v1/session")
        expectValid("wss://brain.example.com/v1/session")
        expectValid("  ws://localhost:8765/v1/session  ")

        expectInvalid("http://localhost:8765/v1/session")
        expectInvalid("ws://example.com:8765/v1/session")
        expectInvalid("ws://localhost:8765/")
        expectInvalid("ws://localhost:8765/v1/session/")
        expectInvalid("ws://user:pass@localhost:8765/v1/session")
        expectInvalid("ws://localhost:8765/v1/session?token=secret")
        expectInvalid("ws://localhost:8765/v1/session#fragment")
        expectInvalid("not a URL")
    }

    private static func testEnvelopeDecoding() {
        let valid = Data(#"{"type":"session.created","id":"event-1","ts":1.25,"data":{"session":"s-1","brain":"test-brain"},"session":"s-1"}"#.utf8)
        guard let envelope = BrainEnvelope.decode(valid) else {
            fatalError("Expected a valid v1 session.created envelope to decode.")
        }
        expect(envelope.type == "session.created", "Envelope type was not preserved.")
        expect(envelope.id == "event-1", "Envelope id was not preserved.")
        expect(envelope.timestamp == 1.25, "Envelope timestamp was not preserved.")
        expect(envelope.session == "s-1", "Envelope session was not preserved.")
        expect(envelope.data["brain"] as? String == "test-brain", "Envelope data was not preserved.")

        let nullSession = Data(#"{"type":"say","id":"event-2","ts":2,"data":{"text":"hello"},"session":null}"#.utf8)
        guard let message = BrainEnvelope.decode(nullSession) else {
            fatalError("A schema-valid null session should decode.")
        }
        expect(message.session == nil, "Null session should decode as nil.")

        expectEnvelopeInvalid(#"{"type":"say","id":"event-3","ts":3,"data":{"text":"hello"}}"#)
        expectEnvelopeInvalid(#"{"type":"say","ts":3,"data":{},"session":"s-1"}"#)
        expectEnvelopeInvalid(#"{"type":"say","id":"event-4","data":{},"session":"s-1"}"#)
        expectEnvelopeInvalid(#"{"type":"say","id":"event-5","ts":3,"session":"s-1"}"#)
        expectEnvelopeInvalid(#"{"type":"not.a.v1.event","id":"event-6","ts":3,"data":{},"session":"s-1"}"#)
        expectEnvelopeInvalid(#"{"type":"say","id":"event-7","ts":-1,"data":{},"session":"s-1"}"#)
        expectEnvelopeInvalid(#"{"type":"say","id":"event-8","ts":true,"data":{},"session":"s-1"}"#)
        expectEnvelopeInvalid(#"{"type":"say","id":"event-9","ts":3,"data":{},"session":"s-1","extra":true}"#)
        expectEnvelopeInvalid(#"{"type":"say","id":"","ts":3,"data":{},"session":"s-1"}"#)
        expectEnvelopeInvalid(#"{"type":"say","id":"event-10","ts":3,"data":{},"session":""}"#)
        expectEnvelopeInvalid(#"{"type":"say","id":"event-11","ts":3,"data":{},"session":7}"#)

        let oversizedID: [String: Any] = [
            "type": "say", "id": String(repeating: "i", count: 129),
            "ts": 3, "data": [String: Any](), "session": "s-1"
        ]
        let oversizedIDData = try! JSONSerialization.data(withJSONObject: oversizedID)
        expect(BrainEnvelope.decode(oversizedIDData) == nil, "IDs longer than 128 UTF-8 bytes must be rejected.")

        let oversizedSession: [String: Any] = [
            "type": "say", "id": "event-12", "ts": 3,
            "data": [String: Any](), "session": String(repeating: "s", count: 129)
        ]
        let oversizedSessionData = try! JSONSerialization.data(withJSONObject: oversizedSession)
        expect(BrainEnvelope.decode(oversizedSessionData) == nil, "Session identifiers longer than 128 UTF-8 bytes must be rejected.")

        expectEnvelopeInvalid("not JSON")
    }

    private static func expectValid(_ value: String) {
        do {
            _ = try BrainEndpoint.validate(value)
        } catch {
            fatalError("Expected valid endpoint: \(value); got \(error)")
        }
    }

    private static func expectInvalid(_ value: String) {
        do {
            _ = try BrainEndpoint.validate(value)
            fatalError("Expected invalid endpoint to be rejected: \(value)")
        } catch is EndpointError {
            // Expected rejection.
        } catch {
            fatalError("Unexpected error for \(value): \(error)")
        }
    }

    private static func expectEnvelopeInvalid(_ value: String) {
        expect(BrainEnvelope.decode(Data(value.utf8)) == nil, "Expected malformed envelope to be rejected: \(value)")
    }

    private static func expect(_ condition: Bool, _ message: String) {
        if !condition { fatalError(message) }
    }
}
