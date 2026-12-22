import Foundation

/// Capabilities are explicit and default-deny. A capability becomes available
/// only when a reviewed tool implementation is added to this build.
enum STARKToolCapability: String, CaseIterable, Identifiable {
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
        // No tool executor is connected in this build. Keep every capability
        // disabled until its implementation and privacy/security review pass.
        false
    }
}

struct STARKToolActionRequest: Identifiable {
    let id: UUID
    let capability: STARKToolCapability
    let summary: String

    init?(id: UUID = UUID(), capability: STARKToolCapability, summary: String) {
        let clean = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.utf8.count <= 240 else { return nil }
        self.id = id
        self.capability = capability
        self.summary = clean
    }
}

struct STARKOneTimeToolApproval {
    fileprivate let id: UUID
    fileprivate let requestID: UUID
    let capability: STARKToolCapability
}

/// Issues short-lived, single-use approvals only after explicit UI consent.
/// There are no persistent grants and no capability is enabled by default.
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

    /// Call only from a user-confirmation interaction, never from model output.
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

    /// Consumes the token even on a mismatched capability; approvals cannot be replayed.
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
