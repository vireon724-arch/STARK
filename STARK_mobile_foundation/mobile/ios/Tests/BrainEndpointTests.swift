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
        let valid = Data(#"{"type":"session.created","data":{"session":"s-1","brain":"test-brain"},"session":"s-1"}"#.utf8)
        guard let envelope = BrainEnvelope.decode(valid) else {
            fatalError("Expected a valid session.created envelope to decode.")
        }
        expect(envelope.type == "session.created", "Envelope type was not preserved.")
        expect(envelope.session == "s-1", "Envelope session was not preserved.")
        expect(envelope.data["brain"] as? String == "test-brain", "Envelope data was not preserved.")

        let noOptionalSession = Data(#"{"type":"say","data":{"text":"hello"}}"#.utf8)
        guard let message = BrainEnvelope.decode(noOptionalSession) else {
            fatalError("Expected an envelope without an optional session to decode.")
        }
        expect(message.session == nil, "Missing optional session should decode as nil.")

        expectEnvelopeInvalid(#"{"type":"say"}"#)
        expectEnvelopeInvalid(#"{"data":{"text":"hello"}}"#)
        expectEnvelopeInvalid(#"{"type":"say","data":[]}"#)
        expectEnvelopeInvalid(#"{"type":"say","data":{},"session":""}"#)
        expectEnvelopeInvalid(#"{"type":"say","data":{},"session":7}"#)
        let oversizedSessionObject: [String: Any] = [
            "type": "say",
            "data": [String: Any](),
            "session": String(repeating: "x", count: 257)
        ]
        let oversizedSessionData = try! JSONSerialization.data(withJSONObject: oversizedSessionObject)
        expect(
            BrainEnvelope.decode(oversizedSessionData) == nil,
            "Session identifiers longer than 256 UTF-8 bytes must be rejected."
        )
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
