import Foundation

enum BrainSocketMessage {
    case text(String)
    case binary(Data)
}

/// Main-actor transport seam: production uses URLSession; CI injects a deterministic fake.
@MainActor
protocol BrainSocket: AnyObject {
    func send(_ text: String) async throws
    func receive() async throws -> BrainSocketMessage
    func cancel()
    var closeCode: Int? { get }
}

extension BrainSocket {
    var closeCode: Int? { nil }
}

@MainActor
final class URLSessionBrainSocket: BrainSocket {
    private let task: URLSessionWebSocketTask

    init(url: URL) {
        var request = URLRequest(url: url)
        request.setValue("https://stark.local", forHTTPHeaderField: "Origin")
        task = URLSession.shared.webSocketTask(with: request)
        task.resume()
    }

    func send(_ text: String) async throws {
        try await task.send(.string(text))
    }

    func receive() async throws -> BrainSocketMessage {
        switch try await task.receive() {
        case .string(let value): return .text(value)
        case .data(let value): return .binary(value)
        @unknown default: throw BrainSocketError.unsupportedMessage
        }
    }

    func cancel() {
        task.cancel(with: .normalClosure, reason: nil)
    }

    var closeCode: Int? {
        let code = task.closeCode
        return code == .invalid ? nil : code.rawValue
    }
}

enum BrainSocketError: Error {
    case unsupportedMessage
}
