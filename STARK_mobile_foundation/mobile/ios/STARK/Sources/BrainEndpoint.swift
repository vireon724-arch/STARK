import Foundation

enum BrainEndpoint {
    static func validate(_ rawValue: String) throws -> URL {
        let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)

        guard
            let components = URLComponents(string: value),
            let scheme = components.scheme?.lowercased(),
            scheme == "ws" || scheme == "wss",
            let host = components.host,
            !host.isEmpty,
            components.path == "/v1/session",
            components.user == nil,
            components.password == nil,
            components.query == nil,
            components.fragment == nil,
            let url = components.url
        else {
            throw EndpointError.invalid
        }

        if scheme == "ws" && !isLoopback(host) {
            throw EndpointError.insecureRemote
        }

        return url
    }

    static func isLoopback(_ rawHost: String?) -> Bool {
        guard let rawHost = rawHost?.lowercased() else { return false }
        let host = rawHost.hasPrefix("[") && rawHost.hasSuffix("]")
            ? String(rawHost.dropFirst().dropLast())
            : rawHost

        return ["localhost", "127.0.0.1", "::1"].contains(host)
    }
}

/// Small, side-effect-free decoder shared by the live receive loop and CI tests.
struct BrainEnvelope {
    let type: String
    let data: [String: Any]
    let session: String?

    static func decode(_ bytes: Data) -> BrainEnvelope? {
        guard
            let object = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
            let type = object["type"] as? String,
            let payload = object["data"] as? [String: Any]
        else {
            return nil
        }

        let session: String?
        if let rawSession = object["session"] {
            guard
                let value = rawSession as? String,
                !value.isEmpty,
                value.lengthOfBytes(using: .utf8) <= 256
            else {
                return nil
            }
            session = value
        } else {
            session = nil
        }

        return BrainEnvelope(type: type, data: payload, session: session)
    }
}

enum EndpointError: LocalizedError {
    case invalid
    case insecureRemote

    var errorDescription: String? {
        switch self {
        case .invalid:
            return "Enter a valid WebSocket URL ending in /v1/session. Credentials, query strings, and fragments are not allowed."
        case .insecureRemote:
            return "Unencrypted WebSocket connections are allowed only on loopback addresses. Remote connections require the secure gateway."
        }
    }
}
