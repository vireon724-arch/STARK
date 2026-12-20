import Foundation

/// Shared state gate used by BrainConnection and its lifecycle tests.
struct BrainConnectionLifecycle {
    enum Phase: Equatable {
        case idle
        case connecting(UUID)
        case connected(UUID, String)
    }

    private(set) var phase: Phase = .idle

    mutating func beginAttempt() -> UUID? {
        guard phase == .idle else { return nil }
        let id = UUID()
        phase = .connecting(id)
        return id
    }

    mutating func establish(attemptID: UUID, sessionID: String) -> Bool {
        guard case .connecting(let activeID) = phase,
              activeID == attemptID,
              !sessionID.isEmpty,
              sessionID.lengthOfBytes(using: .utf8) <= 256 else {
            return false
        }
        phase = .connected(attemptID, sessionID)
        return true
    }

    func isCurrent(_ attemptID: UUID) -> Bool {
        switch phase {
        case .connecting(let activeID), .connected(let activeID, _):
            return activeID == attemptID
        case .idle:
            return false
        }
    }

    mutating func endAttempt(_ attemptID: UUID? = nil) {
        if let attemptID, !isCurrent(attemptID) { return }
        phase = .idle
    }
}
