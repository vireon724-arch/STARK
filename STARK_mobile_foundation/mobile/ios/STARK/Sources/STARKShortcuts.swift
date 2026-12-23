import AppIntents
import Foundation

extension Notification.Name {
    static let starkShortcutTaskRequested = Notification.Name("STARKShortcutTaskRequested")
}

/// A short-lived local handoff from Siri/Shortcuts to STARK's normal review UI.
/// The handoff stores only the pending action type and user-provided payload.
enum STARKShortcutHandoff {
    private static let kindKey = "stark.shortcut.pendingKind.v1"
    private static let payloadKey = "stark.shortcut.pendingPayload.v1"

    static func stage(kind: String, payload: String) {
        UserDefaults.standard.set(kind, forKey: kindKey)
        UserDefaults.standard.set(payload, forKey: payloadKey)
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .starkShortcutTaskRequested, object: nil)
        }
    }

    static func consume() -> (kind: String, payload: String)? {
        guard let kind = UserDefaults.standard.string(forKey: kindKey),
              let payload = UserDefaults.standard.string(forKey: payloadKey) else {
            return nil
        }
        UserDefaults.standard.removeObject(forKey: kindKey)
        UserDefaults.standard.removeObject(forKey: payloadKey)
        return (kind, payload)
    }
}

struct STARKPrepareWebSearchIntent: AppIntent {
    static var title: LocalizedStringResource = "Prepare web search in STARK"
    static var description = IntentDescription("Opens STARK with a search query ready for your review.")
    @available(iOS, deprecated: 26.0)
    static var openAppWhenRun: Bool = true
    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { .foreground }

    @Parameter(title: "Search query") var query: String
    static var parameterSummary: some ParameterSummary {
        Summary("Prepare a web search for \\(.$query)")
    }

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
    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { .foreground }

    @Parameter(title: "HTTPS link") var link: String
    static var parameterSummary: some ParameterSummary {
        Summary("Prepare this link in STARK: \\(.$link)")
    }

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
            phrases: ["Prepare a search with \\(.applicationName)"],
            shortTitle: "Search with STARK",
            systemImageName: "magnifyingglass"
        )
        AppShortcut(
            intent: STARKPrepareOpenLinkIntent(),
            phrases: ["Prepare a link with \\(.applicationName)"],
            shortTitle: "Open link with STARK",
            systemImageName: "link"
        )
    }
}
