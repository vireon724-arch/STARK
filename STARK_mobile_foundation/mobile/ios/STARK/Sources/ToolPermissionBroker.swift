import Foundation

/// Capabilities are explicit and default-deny. Only two low-impact actions are
/// enabled in this build, and each execution needs a fresh user confirmation.
enum STARKToolCapability: String, CaseIterable, Identifiable {
    case openHTTPSLink
    case copyText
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
        case .openHTTPSLink: return "Open HTTPS link"
        case .copyText: return "Copy text"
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
        case .openHTTPSLink, .copyText: return true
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
        guard capability.isEnabledInThisBuild,
              !payload.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              payload.utf8.count <= (capability == .openHTTPSLink ? 2_048 : 4_000)
        else { return nil }

        switch capability {
        case .openHTTPSLink:
            guard Self.validHTTPSURL(payload) != nil else { return nil }
        case .copyText:
            break
        default:
            return nil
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
