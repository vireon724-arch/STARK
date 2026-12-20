import Foundation

@main
struct BrainWebSocketSmokeTest {
    static func main() async throws {
        let url = URL(string: "ws://127.0.0.1:8765/v1/session")!
        let socket = URLSession.shared.webSocketTask(with: url)
        socket.resume()
        defer { socket.cancel(with: .normalClosure, reason: nil) }

        try await socket.send(.string(#"{"type":"session.create","id":"ci-create","ts":1,"data":{"mode":"dry-run","modes":["dry-run"],"capabilities":[]}}"#))
        let handshake = try await receiveJSON(from: socket)
        guard
            handshake["type"] as? String == "session.created",
            handshake["session"] as? String == "stark-smoke-session"
        else {
            fatalError("Mock Brain returned an invalid session.created event.")
        }

        try await socket.send(.string(#"{"type":"input.text.append","id":"ci-text","ts":2,"session":"stark-smoke-session","data":{"text":"STARK smoke test"}}"#))
        let reply = try await receiveJSON(from: socket)
        guard
            reply["type"] as? String == "say",
            (reply["data"] as? [String: Any])?["text"] as? String == "mock reply received"
        else {
            fatalError("Mock Brain returned an invalid say event.")
        }

        print("STARK WebSocket client: session handshake and text exchange passed.")
    }

    private static func receiveJSON(from socket: URLSessionWebSocketTask) async throws -> [String: Any] {
        let message = try await socket.receive()
        let data: Data
        switch message {
        case .string(let value): data = Data(value.utf8)
        case .data(let value): data = value
        @unknown default: throw SmokeTestError.unsupportedFrame
        }
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SmokeTestError.invalidJSON
        }
        return object
    }
}

enum SmokeTestError: Error {
    case unsupportedFrame
    case invalidJSON
}
