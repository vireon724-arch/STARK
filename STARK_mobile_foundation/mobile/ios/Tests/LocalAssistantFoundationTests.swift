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
        let unanswered = [LocalStoredChatLine(kind: .user, text: "Continue after restart")]
        precondition(LocalChatTurnRecovery.unansweredMessage(in: unanswered) == "Continue after restart")
        let completed = unanswered + [LocalStoredChatLine(kind: .assistant, text: "Recovered response")]
        precondition(LocalChatTurnRecovery.unansweredMessage(in: completed) == nil)
        let multipleTurns = completed + [LocalStoredChatLine(kind: .user, text: "Second question")]
        precondition(LocalChatTurnRecovery.unansweredMessage(in: multipleTurns) == "Second question")
        precondition(LocalChatTurnRecovery.unansweredMessage(in: []) == nil)
        let whitespaceOnly = [LocalStoredChatLine(kind: .user, text: "  \n\t ")]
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
        let searchRequest = STARKToolActionRequest(capability: .searchWeb, payload: "weather in Dehradun")!
        let shareRequest = STARKToolActionRequest(capability: .shareText, payload: "Please review this message")!

        let parsedSearch = STARKTaskCommandParser.parse("Search web for STARK Skydive parity")
        precondition(parsedSearch?.capability == .searchWeb)
        precondition(parsedSearch?.payload == "STARK Skydive parity")
        let parsedOpen = STARKTaskCommandParser.parse("open https://example.com")
        precondition(parsedOpen?.capability == .openHTTPSLink)
        let parsedShare = STARKTaskCommandParser.parse("send text: Hello from STARK")
        precondition(parsedShare?.capability == .shareText)
        precondition(parsedShare?.payload == "Hello from STARK")
        let parsedCopy = STARKTaskCommandParser.parse("copy text: Copy this")
        precondition(parsedCopy?.capability == .copyText)
        precondition(STARKTaskCommandParser.parse("please search for STARK") == nil)
        precondition(STARKTaskCommandParser.parse("open Settings") == nil)

        precondition(STARKToolActionRequest(capability: .openHTTPSLink, payload: "http://example.com") == nil)
        precondition(STARKToolActionRequest(capability: .openHTTPSLink, payload: "javascript:alert(1)") == nil)
        precondition(STARKToolActionRequest(capability: .openHTTPSLink, payload: "https://user:pass@example.com") == nil)
        precondition(STARKToolActionRequest(capability: .openHTTPSLink, payload: " https://example.com") == nil)
        precondition(STARKToolActionRequest(capability: .copyText, payload: "  ") == nil)
        precondition(STARKToolActionRequest(capability: .copyText, payload: String(repeating: "x", count: 4_001)) == nil)
        precondition(STARKToolActionRequest(capability: .searchWeb, payload: "   ") == nil)
        precondition(STARKToolActionRequest(capability: .searchWeb, payload: String(repeating: "q", count: 501)) == nil)
        precondition(STARKToolActionRequest(capability: .shareText, payload: String(repeating: "x", count: 4_001)) == nil)

        let searchURL = STARKToolActionRequest.webSearchURL(for: "STARK & Skydive")
        let searchComponents = searchURL.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }
        precondition(searchComponents?.host == "www.google.com")
        precondition(searchComponents?.queryItems?.first(where: { $0.name == "q" })?.value == "STARK & Skydive")

        for capability in STARKToolCapability.allCases where !capability.isEnabledInThisBuild {
            precondition(
                STARKToolActionRequest(capability: capability, payload: "not enabled") == nil,
                "Disabled capabilities must not create requests."
            )
        }

        precondition(broker.approve(openRequest, userConfirmed: false) == nil)
        let approval = broker.approve(openRequest, userConfirmed: true)!
        precondition(broker.consume(approval, for: openRequest))
        precondition(!broker.consume(approval, for: openRequest))

        let wrongRequestApproval = broker.approve(openRequest, userConfirmed: true)!
        precondition(!broker.consume(wrongRequestApproval, for: copyRequest))

        let searchApproval = broker.approve(searchRequest, userConfirmed: true)!
        precondition(broker.consume(searchApproval, for: searchRequest))
        let shareApproval = broker.approve(shareRequest, userConfirmed: true)!
        precondition(broker.consume(shareApproval, for: shareRequest))

        let plan = STARKTaskPlan.parse("""
        plan:
        search web for STARK iPad automation
        copy text: review each step before continuing
        """)
        precondition(plan?.steps.count == 2, "A valid plan must contain two bounded actions.")
        precondition(plan?.steps[0].capability == .searchWeb)
        precondition(plan?.steps[1].capability == .copyText)
        precondition(STARKTaskPlan.parse("""
        plan:
        search web for one step
        """) == nil, "A one-step plan must be rejected.")
        precondition(STARKTaskPlan.parse("""
        plan:
        search web for valid
        arbitrary command: must fail
        """) == nil, "Unknown commands must invalidate the entire plan.")
        precondition(STARKTaskPlan.parse("""
        plan:
        search web for one
        search web for two
        search web for three
        search web for four
        search web for five
        search web for six
        """) == nil, "Plans must be capped at five steps.")

        let expiringBroker = STARKToolPermissionBroker(approvalLifetime: 1)
        let expiringApproval = expiringBroker.approve(copyRequest, userConfirmed: true)!
        Thread.sleep(forTimeInterval: 1.1)
        precondition(!expiringBroker.consume(expiringApproval, for: copyRequest))
    }
}
