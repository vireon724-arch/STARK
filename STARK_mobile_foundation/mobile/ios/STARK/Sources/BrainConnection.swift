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
    @Published private(set) var isConnected = false
    @Published private(set) var status = "Not connected"
    @Published private(set) var lines: [ChatLine] = [
        ChatLine(kind: .system, text: "STARK mobile foundation is running in safe dry-run mode.")
    ]

    private var socket: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var sessionID: String?

    func connect(to rawAddress: String) async {
        disconnect()
        status = "Checking endpoint…"

        do {
            let url = try BrainEndpoint.validate(rawAddress)
            guard url.scheme == "ws", BrainEndpoint.isLoopback(url.host) else {
                throw BrainConnectionError.gatewayNotReady
            }

            let task = URLSession.shared.webSocketTask(with: url)
            socket = task
            task.resume()
            try await sendEnvelope(
                type: "session.create",
                data: [
                    "client": "STARK-iOS/0.1.0",
                    "modes": ["dry-run"],
                    "mode": "dry-run",
                    "input_backend": "dry-run",
                    "capabilities": []
                ],
                using: task
            )
            status = "Waiting for Brain…"
            receiveTask = Task { [weak self, weak task] in
                guard let self, let task else { return }
                await self.receiveMessages(from: task)
            }
        } catch {
            status = error.localizedDescription
            disconnect(keepStatus: true)
        }
    }

    func sendText(_ text: String) async {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let socket, isConnected else { return }
        lines.append(ChatLine(kind: .user, text: clean))
        do {
            try await sendEnvelope(type: "input.text.append", data: ["text": clean], using: socket)
        } catch {
            status = "Send failed: \(error.localizedDescription)"
        }
    }

    func disconnect(keepStatus: Bool = false) {
        receiveTask?.cancel()
        receiveTask = nil
        socket?.cancel(with: .normalClosure, reason: nil)
        socket = nil
        sessionID = nil
        isConnected = false
        if !keepStatus { status = "Not connected" }
    }

    private func receiveMessages(from task: URLSessionWebSocketTask) async {
        while !Task.isCancelled {
            do {
                let incoming = try await task.receive()
                let data: Data
                switch incoming {
                case .string(let string): data = Data(string.utf8)
                case .data(let bytes): data = bytes
                @unknown default: continue
                }
                guard let envelope = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                await handle(envelope, using: task)
            } catch {
                isConnected = false
                if !Task.isCancelled { status = "Connection ended: \(error.localizedDescription)" }
                return
            }
        }
    }

    private func handle(_ envelope: [String: Any], using task: URLSessionWebSocketTask) async {
        let type = envelope["type"] as? String ?? "unknown"
        let data = envelope["data"] as? [String: Any] ?? [:]

        switch type {
        case "session.created":
            sessionID = envelope["session"] as? String ?? data["session"] as? String
            isConnected = true
            status = "Connected · Dry-run only"
            lines.append(ChatLine(kind: .system, text: "Brain session established. Computer actions remain disabled on this mobile client."))
        case "say":
            if let text = data["text"] as? String {
                lines.append(ChatLine(kind: .assistant, text: text))
            }
        case "task.updated":
            let title = data["title"] as? String ?? "Task"
            let state = data["state"] as? String ?? "updated"
            lines.append(ChatLine(kind: .system, text: "Task \(state): \(title)"))
        case "computer.commands":
            let commands = data["cmds"] as? [[String: Any]] ?? []
            let ids = commands.compactMap { $0["cmd_id"] as? String }
            if !ids.isEmpty {
                do {
                    try await sendEnvelope(
                        type: "computer.input.nack",
                        data: ["scope": "permission", "cmd_ids": ids, "released": []],
                        using: task
                    )
                } catch {
                    status = "Could not reject unsupported commands: \(error.localizedDescription)"
                }
            }
            lines.append(ChatLine(kind: .system, text: "The Brain proposed computer actions. STARK iPad currently rejects execution; no device actions were performed."))
        case "error":
            let message = data["message"] as? String ?? data["code"] as? String ?? "Unknown Brain error"
            lines.append(ChatLine(kind: .system, text: "Brain error: \(message)"))
        default:
            break
        }
    }

    private func sendEnvelope(type: String, data: [String: Any], using task: URLSessionWebSocketTask) async throws {
        var envelope: [String: Any] = [
            "type": type,
            "id": UUID().uuidString,
            "ts": Date().timeIntervalSince1970,
            "data": data
        ]
        if let sessionID { envelope["session"] = sessionID }
        let bytes = try JSONSerialization.data(withJSONObject: envelope, options: [.sortedKeys])
        guard let json = String(data: bytes, encoding: .utf8) else { throw BrainConnectionError.encoding }
        try await task.send(.string(json))
    }
}

enum BrainConnectionError: LocalizedError {
    case gatewayNotReady
    case encoding

    var errorDescription: String? {
        switch self {
        case .gatewayNotReady:
            return "Secure mobile gateway is not implemented yet. For this foundation build, only a loopback development Brain is allowed. Do not expose the current Brain server to the internet."
        case .encoding:
            return "Could not encode the protocol message."
        }
    }
}
