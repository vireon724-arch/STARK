import SwiftUI
import UIKit

private struct STARKPendingShare: Identifiable {
    let id = UUID()
    let text: String
}

struct ToolPermissionsView: View {
    let initialRequest: STARKToolActionRequest?

    init(initialRequest: STARKToolActionRequest? = nil) {
        self.initialRequest = initialRequest
    }

    @State private var linkDraft = ""
    @State private var searchDraft = ""
    @State private var copyDraft = ""
    @State private var shareDraft = ""
    @State private var pendingAction: STARKToolActionRequest?
    @State private var pendingShare: STARKPendingShare?
    @State private var statusMessage: String?
    @State private var auditEntries = STARKToolActionAudit.load()
    private let broker = STARKToolPermissionBroker()

    var body: some View {
        NavigationStack {
            List {
                Section("User-approved task actions") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Open an app or website link")
                            .font(.body.weight(.semibold))
                        TextField("https://example.com", text: $linkDraft)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .textFieldStyle(.roundedBorder)
                        Text("A universal link may open its associated app if installed and supported; otherwise iPadOS may open the website.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("Review link") {
                            stage(.openHTTPSLink, payload: linkDraft)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(linkDraft.isEmpty)
                    }
                    .padding(.vertical, 4)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Search the web")
                            .font(.body.weight(.semibold))
                        TextField("What should STARK search?", text: $searchDraft, axis: .vertical)
                            .lineLimit(2...4)
                            .textFieldStyle(.roundedBorder)
                        Button("Review search") {
                            stage(.searchWeb, payload: searchDraft)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(searchDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    .padding(.vertical, 4)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Copy text")
                            .font(.body.weight(.semibold))
                        TextEditor(text: $copyDraft)
                            .frame(minHeight: 80, maxHeight: 130)
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(.quaternary))
                        Text("\(copyDraft.utf8.count)/4,000 bytes")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Button("Review text before copying") {
                            stage(.copyText, payload: copyDraft)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(copyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || copyDraft.utf8.count > 4_000)
                    }
                    .padding(.vertical, 4)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Share text to another app")
                            .font(.body.weight(.semibold))
                        TextEditor(text: $shareDraft)
                            .frame(minHeight: 80, maxHeight: 130)
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(.quaternary))
                        Text("After approval, choose the destination app in Apple's share sheet. STARK cannot silently send the message.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("Review text to share") {
                            stage(.shareText, payload: shareDraft)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(shareDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || shareDraft.utf8.count > 4_000)
                    }
                    .padding(.vertical, 4)
                }

                if let statusMessage {
                    Section("Latest result") {
                        Text(statusMessage)
                            .font(.footnote)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Section("Recent action audit") {
                    if auditEntries.isEmpty {
                        Text("No actions recorded yet.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(auditEntries) { entry in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(entry.action)
                                        .font(.subheadline.weight(.medium))
                                    Spacer()
                                    Text(entry.succeeded ? "Completed" : "Failed")
                                        .font(.caption)
                                        .foregroundStyle(entry.succeeded ? .green : .secondary)
                                }
                                Text(entry.date.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Section("Not enabled") {
                    ForEach(STARKToolCapability.allCases.filter { !$0.isEnabledInThisBuild }) { capability in
                        Label(capability.title, systemImage: "lock")
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Chat command shortcuts") {
                    Text("search web for JEE Advanced syllabus")
                    Text("open https://www.youtube.com")
                    Text("copy text: your exact text")
                    Text("share text: your message")
                    Text("These exact prefixes are recognized locally in the chat composer. All matching commands open the same confirmation screen.")
                }

                Section("Platform and safety limits") {
                    Text("Every action shows its exact URL, search query, or text and requires a separate confirmation. Approval expires after 30 seconds and can be consumed once.")
                    Text("Opening an HTTPS universal link can launch its associated app only when that app and link support it. Searching opens a browser search. Sharing uses Apple's system share sheet, where you choose the destination and complete any send yourself.")
                    Text("STARK cannot arbitrarily tap or type inside other apps, bypass their permissions, or silently send messages. The in-app browser supports user-visible navigation and visible-text extraction. App-specific App Intents/Shortcuts and richer form assistance are separate future milestones.")
                    Text("The audit log records action type, time, and outcome only—not the URL, query, or text content.")
                }
            }
            .navigationTitle("Tool permissions")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                if let initialRequest {
                    pendingAction = initialRequest
                }
            }
            .sheet(item: $pendingAction) { request in
                STARKToolActionConfirmationView(
                    request: request,
                    onCancel: { pendingAction = nil },
                    onConfirm: { confirm(request) }
                )
                .presentationDetents([.medium, .large])
            }
            .sheet(item: $pendingShare) { item in
                NavigationStack {
                    VStack(spacing: 18) {
                        Text("Choose an app to receive this text.")
                            .font(.headline)
                        ScrollView {
                            Text(item.text)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                                .padding()
                                .background(.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                        }
                        ShareLink(item: item.text) {
                            Label("Open iPad share sheet", systemImage: "square.and.arrow.up")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        Text("Review the destination app and finish sending there. STARK does not send automatically.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding()
                    .navigationTitle("Share approved text")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { pendingShare = nil }
                        }
                    }
                }
                .presentationDetents([.medium, .large])
            }
        }
    }

    private func stage(_ capability: STARKToolCapability, payload: String) {
        pendingAction = STARKToolActionRequest(capability: capability, payload: payload)
        if pendingAction == nil {
            statusMessage = capability == .openHTTPSLink
                ? "Enter a valid HTTPS URL without embedded credentials."
                : "Enter valid non-empty content within the action's size limit."
        }
    }

    private func confirm(_ request: STARKToolActionRequest) {
        guard let approval = broker.approve(request, userConfirmed: true),
              broker.consume(approval, for: request) else {
            statusMessage = "Approval expired or could not be validated. Review the action again."
            pendingAction = nil
            return
        }

        switch request.capability {
        case .copyText:
            UIPasteboard.general.string = request.payload
            record(request, succeeded: true)
            statusMessage = "Text copied to the iPad clipboard."
        case .shareText:
            record(request, succeeded: true)
            pendingShare = STARKPendingShare(text: request.payload)
            statusMessage = "Approved. Choose a destination app in the iPad share sheet."
        case .searchWeb:
            guard let url = STARKToolActionRequest.webSearchURL(for: request.payload) else {
                record(request, succeeded: false)
                statusMessage = "The search query could not be prepared."
                pendingAction = nil
                return
            }
            open(url, request: request)
        case .openHTTPSLink:
            guard let url = STARKToolActionRequest.validHTTPSURL(request.payload) else {
                record(request, succeeded: false)
                statusMessage = "The HTTPS link failed validation."
                pendingAction = nil
                return
            }
            open(url, request: request)
        default:
            statusMessage = "This action is not enabled."
        }
        pendingAction = nil
    }

    private func open(_ url: URL, request: STARKToolActionRequest) {
        UIApplication.shared.open(url, options: [:]) { success in
            DispatchQueue.main.async {
                record(request, succeeded: success)
                statusMessage = success
                    ? "iPadOS accepted the request to open the link."
                    : "iPadOS could not open this link."
            }
        }
    }

    private func record(_ request: STARKToolActionRequest, succeeded: Bool) {
        STARKToolActionAudit.append(action: request.title, succeeded: succeeded)
        auditEntries = STARKToolActionAudit.load()
    }
}

private struct STARKToolActionConfirmationView: View {
    let request: STARKToolActionRequest
    let onCancel: () -> Void
    let onConfirm: () -> Void

    private var explanation: String {
        switch request.capability {
        case .openHTTPSLink: return "STARK will ask iPadOS to open this HTTPS link. An associated app may open if it supports this universal link."
        case .searchWeb: return "STARK will open a browser search for this exact query:"
        case .copyText: return "STARK will place this exact text on the system clipboard:"
        case .shareText: return "STARK will prepare this exact text for Apple's share sheet. You choose the destination app:"
        default: return "Review this action:"
        }
    }

    private var confirmationTitle: String {
        switch request.capability {
        case .openHTTPSLink: return "Approve & Open"
        case .searchWeb: return "Approve & Search"
        case .copyText: return "Approve & Copy"
        case .shareText: return "Approve & Share"
        default: return "Approve"
        }
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Label("Review this action", systemImage: "hand.raised.fill")
                    .font(.title3.weight(.semibold))
                Text(explanation)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                ScrollView {
                    Text(request.payload)
                        .font(.body.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                }
                Text("This approval is single-use and expires in 30 seconds.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                HStack {
                    Button("Cancel", role: .cancel, action: onCancel)
                        .buttonStyle(.bordered)
                    Spacer()
                    Button(confirmationTitle, action: onConfirm)
                        .buttonStyle(.borderedProminent)
                }
            }
            .padding()
            .navigationTitle(request.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel", action: onCancel)
                }
            }
        }
    }
}

private struct STARKToolActionAudit: Codable, Identifiable {
    let id: UUID
    let action: String
    let date: Date
    let succeeded: Bool

    private static let key = "stark.toolActionAudit.v1"

    static func load() -> [STARKToolActionAudit] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let entries = try? JSONDecoder().decode([STARKToolActionAudit].self, from: data)
        else { return [] }
        return entries
    }

    static func append(action: String, succeeded: Bool) {
        var entries = load()
        entries.insert(
            STARKToolActionAudit(id: UUID(), action: action, date: Date(), succeeded: succeeded),
            at: 0
        )
        entries = Array(entries.prefix(20))
        if let data = try? JSONEncoder().encode(entries) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}
