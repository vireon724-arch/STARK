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
    private let handshakeTimeoutNanoseconds: UInt64
    private let reconnectBaseNanoseconds: UInt64
    private let maximumReconnectAttempts: Int
    private let socketFactory: (URL) -> any BrainSocket
    private let deviceID: String
    private let credentialProvider: (String) throws -> Data?

    @Published private(set) var isConnected = false
    @Published private(set) var isConnecting = false
    @Published private(set) var isReconnecting = false
    @Published private(set) var status = "Not connected"
    @Published private(set) var lines: [ChatLine] = [
        ChatLine(kind: .system, text: "STARK mobile foundation is running in safe dry-run mode.")
    ]

    private var socket: (any BrainSocket)?
    private var receiveTask: Task<Void, Never>?
    private var handshakeTask: Task<Void, Never>?
    private var sessionID: String?
    private var connectionAttemptID: UUID?
    private var reconnectTask: Task<Void, Never>?
    private var reconnectEndpoint: String?
    private var reconnectAttempts = 0
    private var automaticReconnectEnabled = false
    private var isSuspendedForBackground = false
    private var lifecycle = BrainConnectionLifecycle()

    init(
        handshakeTimeoutNanoseconds: UInt64 = 12_000_000_000,
        reconnectBaseNanoseconds: UInt64 = 1_000_000_000,
        maximumReconnectAttempts: Int = 5,
        deviceID: String = BrainMobileIdentity.loadOrCreate(),
        credentialProvider: ((String) throws -> Data?)? = nil,
        socketFactory: ((URL) -> any BrainSocket)? = nil
    ) {
        self.handshakeTimeoutNanoseconds = handshakeTimeoutNanoseconds
        self.reconnectBaseNanoseconds = min(max(10_000_000, reconnectBaseNanoseconds), 30_000_000_000)
        self.maximumReconnectAttempts = min(max(maximumReconnectAttempts, 0), 10)
        self.deviceID = deviceID
        self.credentialProvider = credentialProvider ?? {
            try BrainDeviceCredentialStore().load(account: $0)
        }
        self.socketFactory = socketFactory ?? { URLSessionBrainSocket(url: $0) }
    }

    func connect(to rawAddress: String) async {
        // A user-initiated connect enables bounded automatic recovery.
        guard !isConnecting, !isConnected else { return }
        automaticReconnectEnabled = true
        isSuspendedForBackground = false
        reconnectEndpoint = rawAddress
        reconnectAttempts = 0
        reconnectTask?.cancel()
        reconnectTask = nil
        isReconnecting = false
        await startConnection(to: rawAddress)
    }

    private func startConnection(to rawAddress: String) async {
        guard !isConnecting, !isConnected else { return }
        endConnection(keepStatus: true)
        isReconnecting = false
        guard let attemptID = lifecycle.beginAttempt() else {
            failConnection("Could not start a new Brain connection attempt.", shouldReconnect: false)
            return
        }
        isConnecting = true
        connectionAttemptID = attemptID
        status = "Checking endpoint…"

        do {
            let url = try BrainEndpoint.validate(rawAddress)
            let scheme = url.scheme?.lowercased()
            let secureRemote = scheme == "wss"
            let safeLoopback = scheme == "ws" && BrainEndpoint.isLoopback(url.host)
            guard url.path == "/v1/mobile-session", secureRemote || safeLoopback else {
                throw BrainConnectionError.gatewayNotReady
            }
            let sessionID = UUID().uuidString
            self.sessionID = sessionID

            let task = socketFactory(url)
            socket = task

            receiveTask = Task { [weak self, weak task] in
                guard let self, let task else { return }
                await self.receiveMessages(from: task)
            }

            try await sendEnvelope(
                type: "auth.start",
                data: ["device_id": deviceID, "session_id": sessionID],
                using: task
            )

            guard connectionAttemptID == attemptID, socket === task, !isConnected else { return }
            status = "Waiting for host authentication challenge…"
            handshakeTask = Task { [weak self, weak task] in
                do {
                    try await Task.sleep(nanoseconds: self?.handshakeTimeoutNanoseconds ?? 12_000_000_000)
                } catch {
                    return
                }

                guard let self, let task,
                      self.socket === task,
                      self.lifecycle.isCurrent(attemptID),
                      !self.isConnected else { return }

                self.failConnection(
                    "Timed out: Brain did not send session.created within 12 seconds.",
                    shouldReconnect: true
                )
            }
        } catch {
            guard connectionAttemptID == attemptID else { return }
            let retry = !(error is EndpointError) && !(error is BrainConnectionError)
            failConnection(error.localizedDescription, shouldReconnect: retry)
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
            failConnection(message, shouldReconnect: task.closeCode != 1008)
        }
    }

    func disconnect(keepStatus: Bool = false) {
        automaticReconnectEnabled = false
        isSuspendedForBackground = false
        isReconnecting = false
        reconnectEndpoint = nil
        reconnectAttempts = 0
        reconnectTask?.cancel()
        reconnectTask = nil
        endConnection(keepStatus: keepStatus)
    }

    func suspendForBackground() {
        guard automaticReconnectEnabled else { return }
        isSuspendedForBackground = true
        reconnectTask?.cancel()
        reconnectTask = nil
        isReconnecting = false
        endConnection(keepStatus: true)
        status = "Paused while STARK is in the background."
    }

    func resumeAfterForeground() {
        guard isSuspendedForBackground else { return }
        isSuspendedForBackground = false
        guard automaticReconnectEnabled, let endpoint = reconnectEndpoint else { return }
        reconnectAttempts = 0
        Task { [weak self] in
            guard let self,
                  self.automaticReconnectEnabled,
                  !self.isSuspendedForBackground,
                  self.reconnectEndpoint == endpoint else { return }
            await self.startConnection(to: endpoint)
        }
    }

    private func endConnection(keepStatus: Bool) {
        handshakeTask?.cancel()
        handshakeTask = nil
        receiveTask?.cancel()
        receiveTask = nil
        socket?.cancel()
        socket = nil
        lifecycle.endAttempt()
        connectionAttemptID = nil
        sessionID = nil
        isConnected = false
        isConnecting = false
        if !keepStatus { status = "Not connected" }
    }

    private func failConnection(_ message: String, shouldReconnect: Bool) {
        endConnection(keepStatus: true)
        status = message
        appendLine(.system, message)
        guard shouldReconnect else {
            automaticReconnectEnabled = false
            isReconnecting = false
            reconnectEndpoint = nil
            reconnectAttempts = 0
            reconnectTask?.cancel()
            reconnectTask = nil
            return
        }
        scheduleReconnect()
    }

    private func scheduleReconnect() {
        guard automaticReconnectEnabled,
              !isSuspendedForBackground,
              let endpoint = reconnectEndpoint else { return }
        guard maximumReconnectAttempts > 0 else {
            automaticReconnectEnabled = false
            reconnectEndpoint = nil
            isReconnecting = false
            return
        }
        guard reconnectTask == nil else { return }
        guard reconnectAttempts < maximumReconnectAttempts else {
            automaticReconnectEnabled = false
            isReconnecting = false
            reconnectEndpoint = nil
            status = "Reconnect stopped after \(maximumReconnectAttempts) attempts. Tap Connect to retry."
            appendLine(.system, status)
            return
        }

        reconnectAttempts += 1
        isReconnecting = true
        let exponent = min(reconnectAttempts - 1, 5)
        let multiplier = UInt64(1 << exponent)
        let delay = min(reconnectBaseNanoseconds * multiplier, 30_000_000_000)
        let seconds = max(1, Int((delay + 999_999_999) / 1_000_000_000))
        let cause = String(status.prefix(160))
        status = "\(cause) Reconnecting in \(seconds)s (\(reconnectAttempts)/\(maximumReconnectAttempts)…"
        appendLine(.system, status)

        reconnectTask = Task { [weak self] in
            do {
                try await Task.sleep(nanoseconds: delay)
            } catch {
                return
            }
            guard let self,
                  self.automaticReconnectEnabled,
                  !self.isSuspendedForBackground,
                  self.reconnectEndpoint == endpoint else { return }
            self.reconnectTask = nil
            self.isReconnecting = false
            await self.startConnection(to: endpoint)
        }
    }

    private func receiveMessages(from task: any BrainSocket) async {
        while !Task.isCancelled {
            do {
                let incoming = try await task.receive()
                guard socket === task else { return }

                let data: Data
                switch incoming {
                case .text(let string):
                    data = Data(string.utf8)
                case .binary:
                    failConnection(
                        "Unsupported binary frame. This mobile foundation currently accepts text JSON only.",
                        shouldReconnect: false
                    )
                    return
                @unknown default:
                    continue
                }

                guard data.count <= Self.maximumInboundBytes else {
                    failConnection(
                        "Rejected incoming frame: it exceeds the 1 MB limit.",
                        shouldReconnect: false
                    )
                    return
                }

                if let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   raw["type"] as? String == "auth.challenge",
                   Set(raw.keys).isSubset(of: ["type", "data"]),
                   let challengeData = raw["data"] as? [String: Any] {
                    await handle(
                        type: "auth.challenge",
                        data: challengeData,
                        envelopeSession: nil,
                        using: task
                    )
                    continue
                }

                guard let envelope = BrainEnvelope.decode(data) else {
                    failConnection(
                        "Rejected malformed protocol envelope. Required fields: type and data; session must be a valid identifier when present.",
                        shouldReconnect: false
                    )
                    return
                }

                await handle(
                    type: envelope.type,
                    data: envelope.data,
                    envelopeSession: envelope.session,
                    using: task
                )
            } catch {
                guard socket === task else { return }
                let message = "Connection ended: \(error.localizedDescription)"
                failConnection(message, shouldReconnect: task.closeCode != 1008)
                return
            }
        }
    }

    private func handle(
        type: String,
        data: [String: Any],
        envelopeSession: String?,
        using task: any BrainSocket
    ) async {
        guard socket === task else { return }

        if type == "auth.challenge" {
            guard !isConnected,
                  let expectedSessionID = sessionID,
                  data["session_id"] as? String == expectedSessionID,
                  let nonce = data["nonce"] as? String,
                  nonce.range(of: "^[A-Za-z0-9]{32,128}$", options: .regularExpression) != nil
            else {
                failConnection("Rejected invalid mobile authentication challenge.", shouldReconnect: false)
                return
            }
            do {
                guard let credential = try credentialProvider(deviceID) else {
                    throw BrainConnectionError.pairingRequired
                }
                let proof = try BrainMobileAuth.makeProof(
                    credential: credential,
                    deviceID: deviceID,
                    sessionID: expectedSessionID,
                    nonce: nonce
                )
                try await sendEnvelope(
                    type: "auth.proof",
                    data: ["nonce": nonce, "proof": proof],
                    using: task
                )
                try await sendEnvelope(type: "session.create", data: [:], using: task)
                status = "Host approved proof; waiting for Brain session…"
            } catch {
                failConnection(error.localizedDescription, shouldReconnect: false)
            }
            return
        }

        // Ignore application events until the handshake is complete.
        // If an envelope session is supplied, it must match the active session.
        if type != "session.created" {
            guard isConnected, let activeSessionID = sessionID else { return }
            if let envelopeSession, envelopeSession != activeSessionID {
                failConnection(
                    "Disconnected: incoming event belongs to a different Brain session.",
                    shouldReconnect: false
                )
                return
            }
        }

        switch type {
        case "session.created":
            guard !isConnected else {
                failConnection("Rejected unexpected duplicate session.created event.", shouldReconnect: false)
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
                failConnection(
                    "Rejected invalid session.created: invalid or mismatched session and brain fields.",
                    shouldReconnect: false
                )
                return
            }

            guard let activeAttemptID = connectionAttemptID,
                  lifecycle.establish(attemptID: activeAttemptID, sessionID: newSessionID) else {
                failConnection("Rejected stale session.created event.", shouldReconnect: false)
                return
            }

            sessionID = newSessionID
            isConnected = true
            isReconnecting = false
            reconnectAttempts = 0
            reconnectTask = nil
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
                    failConnection(message, shouldReconnect: task.closeCode != 1008)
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
        using task: any BrainSocket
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

        try await task.send(json)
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
    case pairingRequired
    case encoding
    case outboundFrameTooLarge

    var errorDescription: String? {
        switch self {
        case .gatewayNotReady:
            return "Mobile sessions require loopback ws or certificate-validated remote wss at /v1/mobile-session."
        case .pairingRequired:
            return "This iPad is not paired with the host yet. Complete host-approved pairing before connecting."
        case .encoding:
            return "Could not encode the protocol message."
        case .outboundFrameTooLarge:
            return "The outgoing protocol frame exceeds the 16 KB limit."
        }
    }
}

 
enum BrainMobileIdentity {
    private static let key = "com.vireonlabs.stark.mobile-device-id"

    static func loadOrCreate() -> String {
        if let existing = UserDefaults.standard.string(forKey: key),
           existing.range(of: "^[A-Za-z0-9_-]{1,128}$", options: .regularExpression) != nil {
            return existing
        }
        let created = "ipad_" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        UserDefaults.standard.set(created, forKey: key)
        return created
    }
}
