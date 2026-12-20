import Foundation
import Combine

struct ChatLine: Identifiable {
    enum Kind { case user, assistant, system }
    let id = UUID()
    let kind: Kind
    let text: String
}

@MainActor
final class BrainConnection: ObservableObject {
    private static let maximumInboundBytes = 1_048_576
    private static let maximumOutboundBytes = 16_384
    private static let maximumLines = 500
    private static let maximumDisplayedTextBytes = 8_192
    private static let maximumIdentifierBytes = 256
    private static let handshakeTimeoutSeconds: UInt64 = 12

    @Published private(set) var isConnected = false
    @Published private(set) var isConnecting = false
    @Published private(set) var status = "Not connected"
    @Published private(set) var lines: [ChatLine] = [
        ChatLine(kind: .system, text: "STARK mobile foundation is running in safe dry-run mode.")
    ]

    private var socket: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var handshakeTask: Task<Void, Never>?
    private var sessionID: String?
    private var connectionAttemptID: UUID?

    func connect(to rawAddress: String) async {
        // Ignore repeated taps while an earlier attempt is validating or handshaking.
        guard !isConnecting, !isConnected else { return }
        disconnect()
        isConnecting = true
        let attemptID = UUID()
        connectionAttemptID = attemptID
        status = "Checking endpoint…"

        do {
            let url = try BrainEndpoint.validate(rawAddress)

            // Remote WSS is intentionally unavailable until authenticated pairing
            // and a secure mobile gateway have been implemented.
            guard url.scheme?.lowercased() == "ws",
                  BrainEndpoint.isLoopback(url.host) else {
                throw BrainConnectionError.gatewayNotReady
            }

            let task = URLSession.shared.webSocketTask(with: url)
            socket = task
            task.resume()

            receiveTask = Task { [weak self, weak task] in
                guard let self, let task else { return }
                await self.receiveMessages(from: task)
            }

            try await sendEnvelope(
                type: "session.create",
                data: [
                    "client": "STARK-iOS/0.2.0",
                    "modes": ["dry-run"],
                    "mode": "dry-run",
                    "input_backend": "dry-run",
                    "capabilities": []
                ],
                using: task
            )

            // The receive loop may process a very fast session.created before send returns.
            // In that case, do not overwrite the connected state or start a stale timeout.
            guard connectionAttemptID == attemptID, socket === task, !isConnected else { return }
            status = "Waiting for Brain handshake…"
            handshakeTask = Task { [weak self, weak task] in
                do {
                    try await Task.sleep(nanoseconds: Self.handshakeTimeoutSeconds * 1_000_000_000)
                } catch {
                    return
                }

                guard let self, let task,
                      self.socket === task,
                      !self.isConnected else { return }

                self.disconnect(keepStatus: true)
                self.status = "Timed out: Brain did not send session.created within 12 seconds."
                self.appendLine(.system, self.status)
            }
        } catch {
            guard connectionAttemptID == attemptID else { return }
            disconnect(keepStatus: true)
            status = error.localizedDescription
            appendLine(.system, status)
        }
    }

    func sendText(_ text: String) async {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let task = socket, isConnected else { return }

        let byteCount = clean.lengthOfBytes(using: .utf8)
        guard byteCount <= Self.maximumOutboundBytes else {
            status = "Message not sent: text exceeds the 16 KB limit."
            appendLine(.system, status)
            return
        }

        do {
            try await sendEnvelope(
                type: "input.text.append",
                data: ["text": clean],
                using: task
            )
            guard socket === task else { return }
            appendLine(.user, clean)
        } catch {
            guard socket === task else { return }
            let message = "Send failed: \(error.localizedDescription)"
            disconnect(keepStatus: true)
            status = message
            appendLine(.system, message)
        }
    }

    func disconnect(keepStatus: Bool = false) {
        handshakeTask?.cancel()
        handshakeTask = nil

        receiveTask?.cancel()
        receiveTask = nil

        socket?.cancel(with: .normalClosure, reason: nil)
        socket = nil
        connectionAttemptID = nil
        sessionID = nil
        isConnected = false
        isConnecting = false

        if !keepStatus {
            status = "Not connected"
        }
    }

    private func receiveMessages(from task: URLSessionWebSocketTask) async {
        while !Task.isCancelled {
            do {
                let incoming = try await task.receive()
                guard socket === task else { return }

                let data: Data
                switch incoming {
                case .string(let string):
                    data = Data(string.utf8)
                case .data:
                    disconnect(keepStatus: true)
                    status = "Unsupported binary frame. This mobile foundation currently accepts text JSON only."
                    appendLine(.system, status)
                    return
                @unknown default:
                    continue
                }

                guard data.count <= Self.maximumInboundBytes else {
                    disconnect(keepStatus: true)
                    status = "Rejected incoming frame: it exceeds the 1 MB limit."
                    appendLine(.system, status)
                    return
                }

                guard
                    let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                    let type = object["type"] as? String,
                    let payload = object["data"] as? [String: Any]
                else {
                    disconnect(keepStatus: true)
                    status = "Rejected malformed protocol envelope. Required fields: type and data."
                    appendLine(.system, status)
                    return
                }

                let envelopeSession: String?
                if let rawSession = object["session"] {
                    guard let value = rawSession as? String,
                          !value.isEmpty,
                          value.lengthOfBytes(using: .utf8) <= Self.maximumIdentifierBytes else {
                        disconnect(keepStatus: true)
                        status = "Rejected malformed protocol envelope: invalid session identifier."
                        appendLine(.system, status)
                        return
                    }
                    envelopeSession = value
                } else {
                    envelopeSession = nil
                }

                await handle(type: type, data: payload, envelopeSession: envelopeSession, using: task)
            } catch {
                guard socket === task else { return }
                let message = "Connection ended: \(error.localizedDescription)"
                disconnect(keepStatus: true)
                status = message
                appendLine(.system, message)
                return
            }
        }
    }

    private func handle(
        type: String,
        data: [String: Any],
        envelopeSession: String?,
        using task: URLSessionWebSocketTask
    ) async {
        guard socket === task else { return }

        // Ignore application events until the handshake is complete.
        // If an envelope session is supplied, it must match the active session.
        if type != "session.created" {
            guard isConnected, let activeSessionID = sessionID else { return }
            if let envelopeSession, envelopeSession != activeSessionID {
                disconnect(keepStatus: true)
                status = "Disconnected: incoming event belongs to a different Brain session."
                appendLine(.system, status)
                return
            }
        }

        switch type {
        case "session.created":
            guard !isConnected else {
                disconnect(keepStatus: true)
                status = "Rejected unexpected duplicate session.created event."
                appendLine(.system, status)
                return
            }

            guard
                let newSessionID = data["session"] as? String,
                !newSessionID.isEmpty,
                newSessionID.lengthOfBytes(using: .utf8) <= Self.maximumIdentifierBytes,
                let brainName = data["brain"] as? String,
                !brainName.isEmpty,
                brainName.lengthOfBytes(using: .utf8) <= Self.maximumIdentifierBytes,
                envelopeSession == nil || envelopeSession == newSessionID
            else {
                disconnect(keepStatus: true)
                status = "Rejected invalid session.created: invalid or mismatched session and brain fields."
                appendLine(.system, status)
                return
            }

            sessionID = newSessionID
            isConnected = true
            handshakeTask?.cancel()
            handshakeTask = nil
            isConnecting = false
            status = "Connected · Dry-run only"
            appendLine(.system, "Brain session established (\(brainName)). Computer actions remain disabled on this mobile client.")

        case "say":
            guard let text = data["text"] as? String else {
                appendLine(.system, "Ignored malformed say event: missing text.")
                return
            }
            appendLine(.assistant, text)

        case "task.updated":
            guard
                let taskID = data["task_id"],
                let title = data["title"] as? String,
                let state = data["state"] as? String
            else {
                appendLine(.system, "Ignored malformed task.updated event.")
                return
            }
            appendLine(.system, "Task \(taskID) · \(state): \(title)")

        case "computer.commands":
            let commands = data["cmds"] as? [[String: Any]] ?? []
            let commandIDs = commands.compactMap { $0["cmd_id"] as? String }
            let allCommandsHaveIDs = commands.count == commandIDs.count

            // Never execute commands on iPad. Reject every command with a valid ID.
            if !commandIDs.isEmpty {
                do {
                    try await sendEnvelope(
                        type: "computer.input.nack",
                        data: [
                            "scope": "permission",
                            "cmd_ids": commandIDs,
                            "released": []
                        ],
                        using: task
                    )
                } catch {
                    guard socket === task else { return }
                    let message = "Could not reject proposed commands: \(error.localizedDescription)"
                    disconnect(keepStatus: true)
                    status = message
                    appendLine(.system, message)
                    return
                }
            }

            if !allCommandsHaveIDs {
                appendLine(.system, "Rejected malformed computer command data. No computer actions were performed.")
            } else if !commands.isEmpty {
                appendLine(.system, "The Brain proposed computer actions. STARK iPad rejected them; no device actions were performed.")
            }

        case "error":
            let code = data["code"] as? String ?? "unknown"
            let message = data["message"] as? String ?? "Unknown Brain error"
            appendLine(.system, "Brain error [\(code)]: \(message)")

        default:
            // Unknown protocol events are ignored rather than acted upon.
            break
        }
    }

    private func sendEnvelope(
        type: String,
        data: [String: Any],
        using task: URLSessionWebSocketTask
    ) async throws {
        var envelope: [String: Any] = [
            "type": type,
            "id": UUID().uuidString,
            "ts": Date().timeIntervalSince1970,
            "data": data
        ]

        if let sessionID {
            envelope["session"] = sessionID
        }

        let bytes = try JSONSerialization.data(withJSONObject: envelope, options: [.sortedKeys])
        guard bytes.count <= Self.maximumOutboundBytes else {
            throw BrainConnectionError.outboundFrameTooLarge
        }

        guard let json = String(data: bytes, encoding: .utf8) else {
            throw BrainConnectionError.encoding
        }

        try await task.send(.string(json))
    }

    private func appendLine(_ kind: ChatLine.Kind, _ text: String) {
        // Bound retained UI text independently of the inbound frame-size limit.
        let prefix = text.utf8.prefix(Self.maximumDisplayedTextBytes)
        let boundedText = String(bytes: prefix, encoding: .utf8)
            ?? String(text.prefix(2_048))
        let displayText = boundedText.utf8.count < text.utf8.count
            ? boundedText + "… [message truncated]"
            : boundedText

        lines.append(ChatLine(kind: kind, text: displayText))
        if lines.count > Self.maximumLines {
            lines.removeFirst(lines.count - Self.maximumLines)
        }
    }
}

enum BrainConnectionError: LocalizedError {
    case gatewayNotReady
    case encoding
    case outboundFrameTooLarge

    var errorDescription: String? {
        switch self {
        case .gatewayNotReady:
            return "Secure mobile gateway is not implemented yet. Only a loopback development Brain is allowed. Do not expose the current Brain server to the internet."
        case .encoding:
            return "Could not encode the protocol message."
        case .outboundFrameTooLarge:
            return "The outgoing protocol frame exceeds the 16 KB limit."
        }
    }
}
