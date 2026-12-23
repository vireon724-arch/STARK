import Foundation

/// Capabilities are explicit and default-deny. Only user-mediated, low-impact
/// actions are enabled; every action needs a fresh confirmation.
enum STARKToolCapability: String, CaseIterable, Identifiable {
    case openHTTPSLink
    case copyText
    case searchWeb
    case shareText
    case webLookup
    case readLocalFiles
    case writeLocalFiles
    case shareDataExternally
    case deviceAutomation
    case screenCapture
    case audioCapture

    var id: String { rawValue }

    var title: String {
        switch self {
        case .openHTTPSLink: return "Open app or website link"
        case .copyText: return "Copy text"
        case .searchWeb: return "Search the web"
        case .shareText: return "Share text to another app"
        case .webLookup: return "Internet lookup"
        case .readLocalFiles: return "Read local files"
        case .writeLocalFiles: return "Modify local files"
        case .shareDataExternally: return "Send data outside this iPad"
        case .deviceAutomation: return "Device or computer actions"
        case .screenCapture: return "Screen capture"
        case .audioCapture: return "Microphone access for model tools"
        }
    }

    var isEnabledInThisBuild: Bool {
        switch self {
        case .openHTTPSLink, .copyText, .searchWeb, .shareText: return true
        default: return false
        }
    }
}

struct STARKToolActionRequest: Identifiable {
    let id: UUID
    let capability: STARKToolCapability
    /// Exact value shown to the user and used by the approved executor.
    let payload: String

    var title: String { capability.title }

    init?(id: UUID = UUID(), capability: STARKToolCapability, payload: String) {
        let maximumBytes: Int
        switch capability {
        case .openHTTPSLink: maximumBytes = 2_048
        case .searchWeb: maximumBytes = 500
        case .copyText, .shareText: maximumBytes = 4_000
        default: return nil
        }

        guard capability.isEnabledInThisBuild,
              !payload.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              payload.utf8.count <= maximumBytes
        else { return nil }

        if capability == .openHTTPSLink {
            guard Self.validHTTPSURL(payload) != nil else { return nil }
        }

        self.id = id
        self.capability = capability
        self.payload = payload
    }

    static func validHTTPSURL(_ value: String) -> URL? {
        guard value == value.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.contains(where: { $0.isWhitespace }),
              let components = URLComponents(string: value),
              components.scheme?.lowercased() == "https",
              let host = components.host,
              !host.isEmpty,
              components.user == nil,
              components.password == nil,
              let url = components.url,
              url.scheme?.lowercased() == "https"
        else { return nil }
        return url
    }

    static func webSearchURL(for query: String) -> URL? {
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              query.utf8.count <= 500 else { return nil }
        var components = URLComponents(string: "https://www.google.com/search")
        components?.queryItems = [URLQueryItem(name: "q", value: query)]
        return components?.url
    }
}

struct STARKOneTimeToolApproval {
    fileprivate let id: UUID
    fileprivate let requestID: UUID
    let capability: STARKToolCapability
}

/// Issues short-lived, single-use approvals only after explicit UI consent.
final class STARKToolPermissionBroker {
    private struct Grant {
        let requestID: UUID
        let capability: STARKToolCapability
        let expiresAt: Date
    }

    private let lock = NSLock()
    private var grants: [UUID: Grant] = [:]
    private let lifetime: TimeInterval

    init(approvalLifetime: TimeInterval = 30) {
        lifetime = min(max(approvalLifetime, 1), 60)
    }

    /// Call only from the confirmation button's direct user interaction.
    func approve(_ request: STARKToolActionRequest, userConfirmed: Bool) -> STARKOneTimeToolApproval? {
        guard userConfirmed, request.capability.isEnabledInThisBuild else { return nil }
        let token = UUID()
        let now = Date()
        lock.lock()
        grants = grants.filter { $0.value.expiresAt > now }
        grants[token] = Grant(
            requestID: request.id,
            capability: request.capability,
            expiresAt: now.addingTimeInterval(lifetime)
        )
        lock.unlock()
        return STARKOneTimeToolApproval(
            id: token,
            requestID: request.id,
            capability: request.capability
        )
    }

    /// Consumes the token even on a mismatch; approvals cannot be replayed.
    func consume(_ approval: STARKOneTimeToolApproval, for request: STARKToolActionRequest) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let grant = grants.removeValue(forKey: approval.id) else { return false }
        return grant.requestID == request.id &&
            approval.requestID == request.id &&
            grant.capability == request.capability &&
            approval.capability == request.capability &&
            grant.expiresAt > Date()
    }

    func revokeAllPendingApprovals() {
        lock.lock()
        grants.removeAll()
        lock.unlock()
    }
}
/// Routes a small, explicit set of natural-language command prefixes to
/// reviewable action requests. It never executes an action itself.
enum STARKTaskCommandParser {
    static func parse(_ input: String) -> STARKToolActionRequest? {
        let command = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = command.lowercased()

        if normalized.hasPrefix("open ") {
            let value = String(command.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines)
            return STARKToolActionRequest(capability: .openHTTPSLink, payload: value)
        }

        for prefix in ["search web for ", "search for ", "search "] {
            if normalized.hasPrefix(prefix) {
                let query = String(command.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                return STARKToolActionRequest(capability: .searchWeb, payload: query)
            }
        }

        for prefix in ["share text: ", "send text: "] {
            if normalized.hasPrefix(prefix) {
                let text = String(command.dropFirst(prefix.count))
                return STARKToolActionRequest(capability: .shareText, payload: text)
            }
        }

        if normalized.hasPrefix("copy text: ") {
            let text = String(command.dropFirst("copy text: ".count))
            return STARKToolActionRequest(capability: .copyText, payload: text)
        }

        return nil
    }
}


/// A bounded, deterministic plan made only from already-supported actions.
/// Plans never execute themselves; every step still uses the normal approval UI.
struct STARKTaskPlan: Identifiable {
    let id: UUID
    let steps: [STARKToolActionRequest]

    init?(id: UUID = UUID(), steps: [STARKToolActionRequest]) {
        guard (2...5).contains(steps.count) else { return nil }
        self.id = id
        self.steps = steps
    }

    static func parse(_ input: String) -> STARKTaskPlan? {
        let source = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard source.lowercased().hasPrefix("plan:") else { return nil }
        let body = String(source.dropFirst("plan:".count))
        let commands = body
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard (2...5).contains(commands.count) else { return nil }
        let requests = commands.compactMap { STARKTaskCommandParser.parse($0) }
        guard requests.count == commands.count else { return nil }
        return STARKTaskPlan(steps: requests)
    }
}
