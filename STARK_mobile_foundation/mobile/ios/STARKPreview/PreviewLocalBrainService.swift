import Foundation
import Combine

/// Simulator-only fixture: this target previews SwiftUI and never downloads or runs a model.
@MainActor
final class LocalBrainService: ObservableObject {
    @Published private(set) var lines: [ChatLine] = [
        ChatLine(kind: .system, text: "STARK Local Brain · simulator UI preview only. No model is loaded.")
    ]
    @Published private(set) var isModelInstalled = false
    @Published private(set) var isPreparing = false
    @Published private(set) var isReady = false
    @Published private(set) var isGenerating = false
    @Published private(set) var status = "Simulator preview · local inference disabled"
    @Published private(set) var historyStorageWarning: String?
    @Published private(set) var downloadProgress: Double?
    var canRetryLastUnansweredTurn: Bool { false }
    func prepareLocalBrain() async { status = "Local inference is disabled in this UI-only preview." }
    func handleMemoryPressureOrBackgrounding() async {}
    func unloadLocalBrain() async {}
    func sendText(_ text: String) async {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        lines.append(ChatLine(kind: .user, text: clean))
        lines.append(ChatLine(kind: .system, text: "Preview only: no AI model processed this message."))
    }
    func retryLastUnansweredTurn() async {}
    func clearConversation() {
        lines = [ChatLine(kind: .system, text: "Preview conversation cleared. No local model is running.")]
    }
}
