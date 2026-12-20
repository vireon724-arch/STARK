import Foundation
import CoreFoundation

enum BrainEndpoint {
    static func validate(_ rawValue: String) throws -> URL {
        let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)

        guard
            let components = URLComponents(string: value),
            let scheme = components.scheme?.lowercased(),
            scheme == "ws" || scheme == "wss",
            let host = components.host,
            !host.isEmpty,
            (components.path == "/v1/session" || components.path == "/v1/mobile-session" || components.path == "/v1/mobile-admin" || components.path == "/v1/mobile-pairing"),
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

/// Envelope-level validation for the Freefall v1 JSON wire contract.
/// Payload-specific validation remains in each event handler.
struct BrainEnvelope {
    let type: String
    let id: String
    let timestamp: Double
    let data: [String: Any]
    let session: String?

    private static let allowedTypes: Set<String> = [
        "session.create", "input.text.append", "input.audio.end",
        "computer.command.results", "computer.input.nack",
        "task.activate", "task.dismiss", "task.finish", "confirm.reply",
        "client.state", "media.frame.meta", "live.start", "live.stop",
        "ax.result", "ax.elements", "memory.set", "answer.insert",
        "draw.event", "routines.set", "session.created",
        "computer.label.updated", "computer.commands",
        "computer.safety.started", "computer.safety.finished",
        "confirm.request", "ink.draw", "say", "task.updated",
        "clock.report", "error", "live.state", "live.transcript",
        "live.activity", "ax.query"
    ]

    static func decode(_ bytes: Data) -> BrainEnvelope? {
        guard
            let object = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
            Set(object.keys).isSubset(of: ["type", "id", "session", "ts", "data"]),
            let type = object["type"] as? String,
            allowedTypes.contains(type),
            let id = object["id"] as? String,
            !id.isEmpty,
            id.lengthOfBytes(using: .utf8) <= 128,
            let timestampNumber = object["ts"] as? NSNumber,
            CFGetTypeID(timestampNumber) != CFBooleanGetTypeID(),
            timestampNumber.doubleValue.isFinite,
            timestampNumber.doubleValue >= 0,
            object.keys.contains("session"),
            let payload = object["data"] as? [String: Any]
        else {
            return nil
        }

        let session: String?
        if let rawSession = object["session"] as? String {
            guard
                !rawSession.isEmpty,
                rawSession.lengthOfBytes(using: .utf8) <= 128
            else {
                return nil
            }
            session = rawSession
        } else if object["session"] is NSNull {
            session = nil
        } else {
            return nil
        }

        return BrainEnvelope(
            type: type,
            id: id,
            timestamp: timestampNumber.doubleValue,
            data: payload,
            session: session
        )
    }
}

enum EndpointError: LocalizedError {
    case invalid
    case insecureRemote

    var errorDescription: String? {
        switch self {
        case .invalid:
            return "Enter a valid WebSocket URL ending in /v1/session or /v1/mobile-session. Credentials, query strings, and fragments are not allowed."
        case .insecureRemote:
            return "Unencrypted WebSocket connections are allowed only on loopback addresses. Remote connections require the secure gateway."
        }
    }
}
