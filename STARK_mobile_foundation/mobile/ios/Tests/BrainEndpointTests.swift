import Foundation

@main
struct BrainEndpointTests {
    static func main() {
        expectValid("ws://localhost:8765/v1/session")
        expectValid("ws://127.0.0.1:8765/v1/session")
        expectValid("ws://[::1]:8765/v1/session")
        // WSS syntax is valid here; the app's connection layer still gates
        // remote gateway use until authenticated pairing is implemented.
        expectValid("wss://brain.example.com/v1/session")

        expectInvalid("http://localhost:8765/v1/session")
        expectInvalid("ws://example.com:8765/v1/session")
        expectInvalid("ws://localhost:8765/")
        expectInvalid("ws://user:pass@localhost:8765/v1/session")
        expectInvalid("ws://localhost:8765/v1/session?token=secret")
        expectInvalid("ws://localhost:8765/v1/session#fragment")
        expectInvalid("not a URL")

        print("STARK BrainEndpoint tests passed.")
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
}
