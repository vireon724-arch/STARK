import SwiftUI
import UIKit

struct ToolPermissionsView: View {
    @State private var linkDraft = ""
    @State private var copyDraft = ""
    @State private var pendingAction: STARKToolActionRequest?
    @State private var statusMessage: String?
    @State private var auditEntries = STARKToolActionAudit.load()
    private let broker = STARKToolPermissionBroker()

    var body: some View {
        NavigationStack {
            List {
                Section("Approved basic actions") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Open HTTPS link")
                            .font(.body.weight(.semibold))
                        TextField("https://example.com", text: $linkDraft)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .textFieldStyle(.roundedBorder)
                        Button("Review link before opening") {
                            pendingAction = STARKToolActionRequest(
                                capability: .openHTTPSLink,
                                payload: linkDraft
                            )
                            if pendingAction == nil {
                                statusMessage = "Enter a valid HTTPS URL without embedded credentials."
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(linkDraft.isEmpty)
                    }
                    .padding(.vertical, 4)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Copy text")
                            .font(.body.weight(.semibold))
                        TextEditor(text: $copyDraft)
                            .frame(minHeight: 90, maxHeight: 150)
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(.quaternary))
                        Text("\(copyDraft.utf8.count)/4,000 bytes")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Button("Review text before copying") {
                            pendingAction = STARKToolActionRequest(
                                capability: .copyText,
                                payload: copyDraft
                            )
                            if pendingAction == nil {
                                statusMessage = "Enter non-empty text within the 4,000-byte limit."
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(copyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || copyDraft.utf8.count > 4_000)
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

                Section("Disabled capabilities") {
                    ForEach(STARKToolCapability.allCases.filter { !$0.isEnabledInThisBuild }) { capability in
                        Label(capability.title, systemImage: "lock")
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Safety model") {
                    Text("Each action requires a separate confirmation showing the exact URL or text. Approval expires after 30 seconds and can be consumed once. The audit log records action type, time, and outcome only—not the URL or copied content.")
                    Text("Only HTTPS links without embedded usernames or passwords are accepted. No arbitrary scripts, shell commands, file changes, purchases, messages, hidden automation, or unrestricted cross-app control are enabled.")
                }
            }
            .navigationTitle("Tool permissions")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $pendingAction) { request in
                STARKToolActionConfirmationView(
                    request: request,
                    onCancel: { pendingAction = nil },
                    onConfirm: { confirm(request) }
                )
                .presentationDetents([.medium, .large])
            }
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
        case .openHTTPSLink:
            guard let url = STARKToolActionRequest.validHTTPSURL(request.payload) else {
                record(request, succeeded: false)
                statusMessage = "The HTTPS link failed validation."
                pendingAction = nil
                return
            }
            UIApplication.shared.open(url, options: [:]) { success in
                DispatchQueue.main.async {
                    record(request, succeeded: success)
                    statusMessage = success ? "The HTTPS link was handed to iPadOS." : "iPadOS could not open this link."
                }
            }
        default:
            statusMessage = "This action is not enabled."
        }
        pendingAction = nil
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

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Label("Review this action", systemImage: "hand.raised.fill")
                    .font(.title3.weight(.semibold))
                Text(request.capability == .openHTTPSLink
                     ? "STARK will ask iPadOS to open this HTTPS address:"
                     : "STARK will place this exact text on the system clipboard:")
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
                    Button(request.capability == .openHTTPSLink ? "Approve & Open" : "Approve & Copy", action: onConfirm)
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
