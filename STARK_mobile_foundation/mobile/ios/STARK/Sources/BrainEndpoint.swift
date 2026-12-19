import Foundation

enum BrainEndpoint {
    static func validate(_ rawValue: String) throws -> URL {
        let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: value),
              let scheme = url.scheme?.lowercased(),
              ["ws", "wss"].contains(scheme),
              url.host != nil,
              url.path == "/v1/session" else {
            throw EndpointError.invalid
        }
        if scheme == "ws" && !isLoopback(url.host) {
            throw EndpointError.insecureRemote
        }
        return url
    }

    static func isLoopback(_ host: String?) -> Bool {
        guard let host = host?.lowercased() else { return false }
        return ["localhost", "127.0.0.1", "::1"].contains(host)
    }
}

enum EndpointError: LocalizedError {
    case invalid
    case insecureRemote

    var errorDescription: String? {
        switch self {
        case .invalid:
            return "Enter a valid WebSocket URL ending in /v1/session."
        case .insecureRemote:
            return "Unencrypted WebSocket connections are allowed only on loopback addresses. Use WSS for remote or LAN connections after the secure gateway is available."
        }
    }
}
