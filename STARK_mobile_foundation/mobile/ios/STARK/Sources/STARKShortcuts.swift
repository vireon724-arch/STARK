import AppIntents
import Foundation

extension Notification.Name {
    static let starkShortcutTaskRequested = Notification.Name("STARKShortcutTaskRequested")
}

/// A short-lived local handoff from Siri/Shortcuts to STARK's normal review UI.
/// The handoff stores only the pending action type and user-provided payload.
enum STARKShortcutHandoff {
    private static let handoffKey = "stark.shortcut.pendingHandoff.v1"

    private struct PendingHandoff: Codable {
        let kind: String
        let payload: String
    }

    static func stage(kind: String, payload: String) {
        guard (kind == "search" || kind == "open"),
              !payload.isEmpty,
              payload.utf8.count <= 4_000,
              let encoded = try? JSONEncoder().encode(PendingHandoff(kind: kind, payload: payload)) else {
            return
        }
        // Store one encoded value so kind/payload cannot be observed as a mismatched pair.
        UserDefaults.standard.set(encoded, forKey: handoffKey)
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .starkShortcutTaskRequested, object: nil)
        }
    }

    static func consume() -> (kind: String, payload: String)? {
        guard let encoded = UserDefaults.standard.data(forKey: handoffKey),
              let handoff = try? JSONDecoder().decode(PendingHandoff.self, from: encoded),
              (handoff.kind == "search" || handoff.kind == "open"),
              !handoff.payload.isEmpty,
              handoff.payload.utf8.count <= 4_000 else {
            UserDefaults.standard.removeObject(forKey: handoffKey)
            return nil
        }
        UserDefaults.standard.removeObject(forKey: handoffKey)
        return (handoff.kind, handoff.payload)
    }
}

struct STARKPrepareWebSearchIntent: AppIntent {
    static var title: LocalizedStringResource = "Prepare web search in STARK"
    static var description = IntentDescription("Opens STARK with a search query ready for your review.")
    @available(iOS, deprecated: 26.0)
    static var openAppWhenRun: Bool = true

    @Parameter(title: "Search query") var query: String
    func perform() async throws -> some IntentResult {
        guard let request = STARKToolActionRequest(capability: .searchWeb, payload: query) else {
            return .result(dialog: "That search query is empty or exceeds STARK's 500-byte limit.")
        }
        STARKShortcutHandoff.stage(kind: "search", payload: request.payload)
        return .result(dialog: "STARK is ready. Review and approve the exact search query in the app.")
    }
}

struct STARKPrepareOpenLinkIntent: AppIntent {
    static var title: LocalizedStringResource = "Prepare link in STARK"
    static var description = IntentDescription("Opens STARK with an HTTPS link ready for your review.")
    @available(iOS, deprecated: 26.0)
    static var openAppWhenRun: Bool = true

    @Parameter(title: "HTTPS link") var link: String
    func perform() async throws -> some IntentResult {
        guard let request = STARKToolActionRequest(capability: .openHTTPSLink, payload: link) else {
            return .result(dialog: "Enter a valid HTTPS link. STARK will not open other URL schemes.")
        }
        STARKShortcutHandoff.stage(kind: "open", payload: request.payload)
        return .result(dialog: "STARK is ready. Review and approve the exact HTTPS link in the app.")
    }
}

struct STARKAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: STARKPrepareWebSearchIntent(),
            phrases: ["Prepare a search with \(.applicationName)"],
            shortTitle: "Search with STARK",
            systemImageName: "magnifyingglass"
        )
        AppShortcut(
            intent: STARKPrepareOpenLinkIntent(),
            phrases: ["Prepare a link with \(.applicationName)"],
            shortTitle: "Open link with STARK",
            systemImageName: "link"
        )
    }
}
