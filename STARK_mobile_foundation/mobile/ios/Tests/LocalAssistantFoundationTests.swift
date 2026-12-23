import Foundation

@main
enum LocalAssistantFoundationTests {
    static func main() throws {
        try testLocalChatHistoryRoundTrip()
        testInterruptedTurnRecovery()
        testToolPermissionsAndOneTimeApproval()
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
                                text: "Message \\(index)")
        }
        try LocalChatHistoryStore.save(longHistory)
        let bounded = LocalChatHistoryStore.load()
        precondition(bounded.count == 120, "History must remain bounded to 120 messages.")
        precondition(bounded.first?.id == longHistory[20].id, "History should retain the newest messages.")

        try LocalChatHistoryStore.clear()
        precondition(LocalChatHistoryStore.load().isEmpty, "Clear must remove persisted chat history.")
    }

    private static func testInterruptedTurnRecovery() {
        let unanswered = [LocalStoredChatLine(kind: .user, text: "Continue after restart")]
        precondition(LocalChatTurnRecovery.unansweredMessage(in: unanswered) == "Continue after restart")
        let completed = unanswered + [LocalStoredChatLine(kind: .assistant, text: "Recovered response")]
        precondition(LocalChatTurnRecovery.unansweredMessage(in: completed) == nil)
        let multipleTurns = completed + [LocalStoredChatLine(kind: .user, text: "Second question")]
        precondition(LocalChatTurnRecovery.unansweredMessage(in: multipleTurns) == "Second question")
        precondition(LocalChatTurnRecovery.unansweredMessage(in: []) == nil)
        let whitespaceOnly = [LocalStoredChatLine(kind: .user, text: "  \\n\\t ")]
        precondition(LocalChatTurnRecovery.unansweredMessage(in: whitespaceOnly) == nil)
        let oversized = [LocalStoredChatLine(kind: .user, text: String(repeating: "x", count: 4_001))]
        precondition(LocalChatTurnRecovery.unansweredMessage(in: oversized) == nil)
        let padded = [LocalStoredChatLine(kind: .user, text: "  retry me  ")]
        precondition(LocalChatTurnRecovery.unansweredMessage(in: padded) == "retry me")
    }

    private static func testToolPermissionsAndOneTimeApproval() {
        let broker = STARKToolPermissionBroker()
        let openRequest = STARKToolActionRequest(
            capability: .openHTTPSLink,
            payload: "https://example.com/path?q=1"
        )!
        let copyRequest = STARKToolActionRequest(capability: .copyText, payload: "Copy this exact text")!

        precondition(STARKToolActionRequest(capability: .openHTTPSLink, payload: "http://example.com") == nil,
                     "HTTP must be rejected.")
        precondition(STARKToolActionRequest(capability: .openHTTPSLink, payload: "javascript:alert(1)") == nil,
                     "Non-HTTPS schemes must be rejected.")
        precondition(STARKToolActionRequest(capability: .openHTTPSLink, payload: "https://user:pass@example.com") == nil,
                     "URLs with embedded credentials must be rejected.")
        precondition(STARKToolActionRequest(capability: .openHTTPSLink, payload: " https://example.com") == nil,
                     "URLs with leading whitespace must be rejected.")
        precondition(STARKToolActionRequest(capability: .copyText, payload: "  ") == nil,
                     "Empty copied text must be rejected.")
        precondition(STARKToolActionRequest(capability: .copyText, payload: String(repeating: "x", count: 4_001)) == nil,
                     "Oversized copied text must be rejected.")

        for capability in STARKToolCapability.allCases where !capability.isEnabledInThisBuild {
            precondition(
                STARKToolActionRequest(capability: capability, payload: "not enabled") == nil,
                "Disabled capabilities must not create requests."
            )
        }

        precondition(broker.approve(openRequest, userConfirmed: false) == nil,
                     "Approval without explicit confirmation must fail.")
        let approval = broker.approve(openRequest, userConfirmed: true)!
        precondition(broker.consume(approval, for: openRequest),
                     "Fresh approval should authorize its exact request.")
        precondition(!broker.consume(approval, for: openRequest),
                     "Approval must be single-use.")

        let wrongRequestApproval = broker.approve(openRequest, userConfirmed: true)!
        precondition(!broker.consume(wrongRequestApproval, for: copyRequest),
                     "Approval must be bound to the exact request.")
        let disabled = STARKToolActionRequest(capability: .webLookup, payload: "search") 
        precondition(disabled == nil, "Unapproved capability must remain disabled.")

        let expiringBroker = STARKToolPermissionBroker(approvalLifetime: 1)
        let expiringApproval = expiringBroker.approve(copyRequest, userConfirmed: true)!
        Thread.sleep(forTimeInterval: 1.1)
        precondition(!expiringBroker.consume(expiringApproval, for: copyRequest),
                     "Expired approval must fail.")
    }
}
