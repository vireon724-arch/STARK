import SwiftUI

struct PairingAdminView: View {
    @State private var endpoint = ""
    @State private var ownerTokenInput = ""
    @State private var hasStoredOwnerToken = false
    @State private var pending: [PairingPendingRequest] = []
    @State private var newTicket: String?
    @State private var revokeDeviceID = ""
    @State private var status = "Pairing administration is available only when the host admin route is configured."
    @State private var isBusy = false
    @State private var client = PairingAdminClient()

    var body: some View {
        NavigationStack {
            Form {
                Section("Secure host connection") {
                    TextField(
                        "wss://host.example:8765/v1/mobile-admin",
                        text: $endpoint
                    )
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)

                    SecureField("Host owner token", text: $ownerTokenInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Button("Save owner token to Keychain") {
                        saveOwnerToken()
                    }
                    .disabled(isBusy || ownerTokenInput.isEmpty)

                    Label(
                        hasStoredOwnerToken ? "Owner token saved on this iPad" : "No owner token saved",
                        systemImage: hasStoredOwnerToken ? "checkmark.shield.fill" : "lock"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)

                    Text("The owner token is stored separately from the mobile-device credential, using non-synchronizable, device-only Keychain storage. It is never sent to the host; STARK sends a fresh action-bound HMAC proof.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("Create pairing ticket") {
                    Button {
                        Task { await createTicket() }
                    } label: {
                        Label("Create one-time ticket", systemImage: "ticket")
                    }
                    .disabled(isBusy || !canConnect)

                    if let newTicket {
                        Text(newTicket)
                            .font(.system(.footnote, design: .monospaced))
                            .textSelection(.enabled)
                        Text("Share this ticket only with the device you intend to pair. It expires and can be used once.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Section {
                    Button {
                        Task { await refreshPending() }
                    } label: {
                        Label("Refresh pending requests", systemImage: "arrow.clockwise")
                    }
                    .disabled(isBusy || !canConnect)

                    if pending.isEmpty {
                        Text("No pending requests loaded.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(pending) { request in
                            VStack(alignment: .leading, spacing: 8) {
                                Text(request.deviceName)
                                    .font(.headline)
                                Text(request.deviceID)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                HStack {
                                    Button("Approve") {
                                        Task { await approve(request) }
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .disabled(isBusy)
                                    Button("Reject", role: .destructive) {
                                        Task { await reject(request) }
                                    }
                                    .buttonStyle(.bordered)
                                    .disabled(isBusy)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                } header: {
                    Text("Pending device requests")
                } footer: {
                    Text("Approval is bound to the exact request and device ID. A mobile device cannot approve itself.")
                }

                Section("Revoke a paired device") {
                    TextField("Device ID", text: $revokeDeviceID)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Revoke device", role: .destructive) {
                        Task { await revokeDevice() }
                    }
                    .disabled(isBusy || !canConnect || revokeDeviceID.isEmpty)
                }

                Section("Status") {
                    if isBusy { ProgressView() }
                    Text(status)
                        .font(.footnote)
                        .textSelection(.enabled)
                }
            }
            .navigationTitle("Pairing administration")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                hasStoredOwnerToken = (try? BrainOwnerTokenStore().load()) != nil
            }
        }
    }

    private var canConnect: Bool {
        !endpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && hasStoredOwnerToken
    }

    private func saveOwnerToken() {
        do {
            try BrainOwnerTokenStore().save(ownerTokenInput)
            ownerTokenInput = ""
            hasStoredOwnerToken = true
            status = "Owner token saved securely on this iPad."
        } catch {
            status = error.localizedDescription
        }
    }

    private func createTicket() async {
        await runOperation {
            newTicket = try await client.createTicket(endpoint: endpoint)
            status = "A one-time pairing ticket was created."
        }
    }

    private func refreshPending() async {
        await runOperation {
            pending = try await client.listPending(endpoint: endpoint)
            status = "Loaded \(pending.count) pending pairing request(s)."
        }
    }

    private func approve(_ request: PairingPendingRequest) async {
        await runOperation {
            try await client.approve(endpoint: endpoint, request: request)
            pending.removeAll { $0.id == request.id }
            status = "Approved \(request.deviceName). The device can now redeem its credential once."
        }
    }

    private func reject(_ request: PairingPendingRequest) async {
        await runOperation {
            try await client.reject(endpoint: endpoint, request: request)
            pending.removeAll { $0.id == request.id }
            status = "Rejected \(request.deviceName)."
        }
    }

    private func revokeDevice() async {
        let deviceID = revokeDeviceID.trimmingCharacters(in: .whitespacesAndNewlines)
        await runOperation {
            try await client.revoke(endpoint: endpoint, deviceID: deviceID)
            revokeDeviceID = ""
            status = "Revocation request completed for \(deviceID)."
        }
    }

    private func runOperation(_ operation: () async throws -> Void) async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            try await operation()
        } catch {
            status = error.localizedDescription
        }
    }
}
