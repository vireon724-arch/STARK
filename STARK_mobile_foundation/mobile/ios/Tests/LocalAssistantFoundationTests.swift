import Foundation

@main
enum LocalAssistantFoundationTests {
    static func main() throws {
        try testLocalChatHistoryRoundTrip()
        testInterruptedTurnRecovery()
        testToolPermissionsDefaultDeny()
        print("Local assistant foundation tests passed.")
    }

    private static func testLocalChatHistoryRoundTrip() throws {
        try LocalChatHistoryStore.clear()
        let expected = [
            LocalStoredChatLine(kind: .user, text: "Hello STARK"),
            LocalStoredChatLine(kind: .assistant, text: "Hello. I am running locally.")
        ]
        try LocalChatHistoryStore.save(expected)
        let restored = LocalChatHistoryStore.load()
        precondition(restored.count == 2, "Chat history count did not round-trip.")
        precondition(restored[0].id == expected[0].id, "Chat history identity changed.")
        precondition(restored[0].kind == .user && restored[0].text == expected[0].text)
        precondition(restored[1].kind == .assistant && restored[1].text == expected[1].text)

        let longHistory = (0..<140).map { index in
            LocalStoredChatLine(kind: index.isMultiple(of: 2) ? .user : .assistant,
                                text: "Message \(index)")
        }
        try LocalChatHistoryStore.save(longHistory)
        let bounded = LocalChatHistoryStore.load()
        precondition(bounded.count == 120, "History must remain bounded to 120 messages.")
        precondition(bounded.first?.id == longHistory[20].id, "History should retain the newest messages.")

        try LocalChatHistoryStore.clear()
        precondition(LocalChatHistoryStore.load().isEmpty, "Clear must remove persisted chat history.")
    }

    private static func testInterruptedTurnRecovery() {
        let unanswered = [
            LocalStoredChatLine(kind: .user, text: "Continue after restart")
        ]
        precondition(
            LocalChatTurnRecovery.unansweredMessage(in: unanswered) == "Continue after restart",
            "A trailing unanswered user turn should be recoverable."
        )

        let completed = unanswered + [
            LocalStoredChatLine(kind: .assistant, text: "Recovered response")
        ]
        precondition(
            LocalChatTurnRecovery.unansweredMessage(in: completed) == nil,
            "A completed turn must not be offered for retry."
        )

        let multipleTurns = completed + [
            LocalStoredChatLine(kind: .user, text: "Second question")
        ]
        precondition(
            LocalChatTurnRecovery.unansweredMessage(in: multipleTurns) == "Second question",
            "Recovery must select only the latest unanswered user turn."
        )

        precondition(
            LocalChatTurnRecovery.unansweredMessage(in: []) == nil,
            "An empty conversation has no turn to recover."
        )

        let whitespaceOnly = [LocalStoredChatLine(kind: .user, text: "  \\n\\t ")]
        precondition(
            LocalChatTurnRecovery.unansweredMessage(in: whitespaceOnly) == nil,
            "Whitespace-only interrupted turns must not be retried."
        )

        let oversized = [LocalStoredChatLine(kind: .user, text: String(repeating: "x", count: 4_001))]
        precondition(
            LocalChatTurnRecovery.unansweredMessage(in: oversized) == nil,
            "Oversized interrupted turns must not be retried."
        )

        let padded = [LocalStoredChatLine(kind: .user, text: "  retry me  ")]
        precondition(
            LocalChatTurnRecovery.unansweredMessage(in: padded) == "retry me",
            "Recovered messages should be normalized before retry."
        )
    }

    private static func testToolPermissionsDefaultDeny() {
        let broker = STARKToolPermissionBroker()
        for capability in STARKToolCapability.allCases {
            guard let request = STARKToolActionRequest(
                capability: capability,
                summary: "Test action for \(capability.title)"
            ) else {
                preconditionFailure("Valid test action request was rejected.")
            }
            if case .some = broker.approve(request, userConfirmed: true) {
                preconditionFailure("A disabled tool capability received approval.")
            }
        }

        let invalidRequest = STARKToolActionRequest(capability: .webLookup, summary: "   ")
        if case .some = invalidRequest {
            preconditionFailure("Empty action summaries must be rejected.")
        }
    }
}
