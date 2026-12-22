import SwiftUI

private enum PairingAdminConfirmation: String, Identifiable {
    case revokeDevice
    case retirePreviousKey
    case rotateKey
    case removeOwnerToken

    var id: String { rawValue }

    var title: String {
        switch self {
        case .revokeDevice: return "Revoke this paired device?"
        case .retirePreviousKey: return "Retire the previous encryption key?"
        case .rotateKey: return "Rotate the pairing encryption key?"
        case .removeOwnerToken: return "Remove the saved owner token?"
        }
    }

    var message: String {
        switch self {
        case .revokeDevice:
            return "This invalidates the device credential and closes its active Gateway session. The device will need to pair again."
        case .retirePreviousKey:
            return "Only continue if the host confirms no active credential still depends on this key. The host will enforce that check."
        case .rotateKey:
            return "The host will re-encrypt active device credentials with a new key. Keep the host available until rotation completes. The previous key will remain available until it is safely retired."
        case .removeOwnerToken:
            return "Owner administration on this iPad will require saving the token again."
        }
    }
}

struct PairingAdminView: View {
    @State private var endpoint = ""
    @State private var enrollmentEndpoint = ""
    @State private var ownerTokenInput = ""
    @State private var hasStoredOwnerToken = false
    @State private var pending: [PairingPendingRequest] = []
    @State private var activeDevices: [PairedDevice] = []
    @State private var newTicket: String?
    @State private var pairingTicket = ""
    @State private var revokeDeviceID = ""
    @State private var pendingRevocationDeviceID: String?
    @State private var activeConfirmation: PairingAdminConfirmation?
    @AppStorage("com.vireonlabs.stark.previous-pairing-key-id") private var previousKeyID = ""
    @AppStorage("com.vireonlabs.stark.active-pairing-key-id") private var activeKeyID = ""
    @State private var status = "Pairing administration is available only when the host admin route is configured."
    @State private var isBusy = false
    @State private var client = PairingAdminClient()
    @State private var enrollmentClient = PairingEnrollmentClient()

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

                    TextField(
                        "wss://host.example:8765/v1/mobile-pairing",
                        text: $enrollmentEndpoint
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

                    if hasStoredOwnerToken {
                        Button("Remove saved owner token", role: .destructive) {
                            activeConfirmation = .removeOwnerToken
                        }
                        .disabled(isBusy)
                    }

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

                Section("Enroll this iPad") {
                    TextField("One-time pairing ticket", text: $pairingTicket)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if let newTicket {
                        Button("Use newly created ticket") {
                            pairingTicket = newTicket
                        }
                    }
                    Text("Device ID: \\(BrainMobileIdentity.loadOrCreate())")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                    Button("Request pairing approval") {
                        Task { await requestPairing() }
                    }
                    .disabled(isBusy || !canEnroll || pairingTicket.isEmpty)
                    Button("Redeem approved credential") {
                        Task { await redeemCredential() }
                    }
                    .disabled(isBusy || !canEnroll || pairingTicket.isEmpty)
                    Text("The host owner must approve this exact device before the credential can be redeemed. The credential is stored only in this iPad's device-only Keychain.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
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

                Section("Paired devices") {
                    Button {
                        Task { await refreshDevices() }
                    } label: {
                        Label("Refresh paired devices", systemImage: "arrow.clockwise")
                    }
                    .disabled(isBusy || !canConnect)

                    if activeDevices.isEmpty {
                        Text("No active paired devices loaded.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(activeDevices) { device in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(device.deviceName)
                                    .font(.headline)
                                Text(device.deviceID)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                Button("Revoke this device", role: .destructive) {
                                    pendingRevocationDeviceID = device.deviceID
                                    activeConfirmation = .revokeDevice
                                }
                                .disabled(isBusy)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }

                Section("Revoke a paired device") {
                    TextField("Device ID", text: $revokeDeviceID)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Revoke device", role: .destructive) {
                        pendingRevocationDeviceID = revokeDeviceID.trimmingCharacters(in: .whitespacesAndNewlines)
                        activeConfirmation = .revokeDevice
                    }
                    .disabled(isBusy || !canConnect || revokeDeviceID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                Section("Pairing encryption keys") {
                    Button("Rotate pairing encryption key") {
                        activeConfirmation = .rotateKey
                    }
                    .disabled(isBusy || !canConnect || !previousKeyID.isEmpty)

                    if !activeKeyID.isEmpty {
                        Text("Active key: " + activeKeyID)
                            .font(.caption.monospaced())
                    }
                    if !previousKeyID.isEmpty {
                        Text("Previous key: " + previousKeyID)
                            .font(.caption.monospaced())
                        Button("Retire previous key", role: .destructive) {
                            activeConfirmation = .retirePreviousKey
                        }
                        .disabled(isBusy || !canConnect)
                    }
                    Text("Rotation re-encrypts active device credentials before the old key can be retired. Retirement is refused while any active credential still depends on that key.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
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
            .confirmationDialog(
                activeConfirmation?.title ?? "Confirm action",
                isPresented: Binding(
                    get: { activeConfirmation != nil },
                    set: { if !$0 { activeConfirmation = nil } }
                ),
                titleVisibility: .visible
            ) {
                switch activeConfirmation {
                case .revokeDevice:
                    Button("Revoke device", role: .destructive) {
                        if let deviceID = pendingRevocationDeviceID, !deviceID.isEmpty {
                            Task { await revoke(deviceID: deviceID) }
                        }
                        pendingRevocationDeviceID = nil
                        activeConfirmation = nil
                    }
                case .rotateKey:
                    Button("Rotate encryption key") {
                        Task { await rotateKey() }
                        activeConfirmation = nil
                    }
                case .retirePreviousKey:
                    Button("Retire previous key", role: .destructive) {
                        Task { await retirePreviousKey() }
                        activeConfirmation = nil
                    }
                case .removeOwnerToken:
                    Button("Remove owner token", role: .destructive) {
                        removeOwnerToken()
                        activeConfirmation = nil
                    }
                case .none:
                    EmptyView()
                }
                Button("Cancel", role: .cancel) {
                    pendingRevocationDeviceID = nil
                    activeConfirmation = nil
                }
            } message: {
                Text(activeConfirmation?.message ?? "")
            }
            .onAppear {
                hasStoredOwnerToken = (try? BrainOwnerTokenStore().load()) != nil
            }
        }
    }

    private var canConnect: Bool {
        !endpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && hasStoredOwnerToken
    }

    private var canEnroll: Bool {
        !enrollmentEndpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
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

    private func removeOwnerToken() {
        do {
            try BrainOwnerTokenStore().delete()
            hasStoredOwnerToken = false
            status = "Saved owner token removed from this iPad."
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

    private func requestPairing() async {
        let deviceID = BrainMobileIdentity.loadOrCreate()
        await runOperation {
            try await enrollmentClient.requestPairing(
                endpoint: enrollmentEndpoint,
                ticket: pairingTicket.trimmingCharacters(in: .whitespacesAndNewlines),
                deviceID: deviceID,
                deviceName: "STARK iPad"
            )
            status = "Pairing request sent. Approve it in Pending device requests, then redeem the credential."
        }
    }

    private func redeemCredential() async {
        let deviceID = BrainMobileIdentity.loadOrCreate()
        await runOperation {
            do {
                try await enrollmentClient.redeemApprovedCredential(
                    endpoint: enrollmentEndpoint,
                    ticket: pairingTicket.trimmingCharacters(in: .whitespacesAndNewlines),
                    deviceID: deviceID
                )
                pairingTicket = ""
                newTicket = nil
                if hasStoredOwnerToken,
                   let refreshedDevices = try? await client.listDevices(endpoint: endpoint) {
                    activeDevices = refreshedDevices
                }
                status = "Credential stored in this iPad's Keychain. The device is paired."
            } catch PairingEnrollmentError.credentialStorageFailed {
                if hasStoredOwnerToken {
                    do {
                        try await client.revoke(endpoint: endpoint, deviceID: deviceID)
                        activeDevices.removeAll { $0.deviceID == deviceID }
                        status = "Keychain storage failed; host revocation succeeded. Create a new ticket and retry pairing."
                    } catch {
                        status = "Keychain storage failed and host revocation was not confirmed. Do not connect this device; revoke it manually from the host."
                    }
                } else {
                    status = "Keychain storage failed. Do not connect this device; an owner must revoke it and issue a new ticket."
                }
            }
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
            if let refreshedDevices = try? await client.listDevices(endpoint: endpoint) {
                activeDevices = refreshedDevices
            }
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

    private func rotateKey() async {
        await runOperation {
            let rotated = try await client.rotateKey(endpoint: endpoint)
            previousKeyID = rotated.previous
            activeKeyID = rotated.active
            status = "Pairing credentials were re-encrypted under the new active key."
        }
    }

    private func retirePreviousKey() async {
        guard !previousKeyID.isEmpty else { return }
        let keyID = previousKeyID
        await runOperation {
            try await client.retireKey(endpoint: endpoint, keyID: keyID)
            previousKeyID = ""
            status = "The unused previous pairing key was retired."
        }
    }

    private func refreshDevices() async {
        await runOperation {
            activeDevices = try await client.listDevices(endpoint: endpoint)
            status = "Loaded \\(activeDevices.count) active paired device(s)."
        }
    }

    private func revoke(deviceID: String) async {
        await runOperation {
            try await client.revoke(endpoint: endpoint, deviceID: deviceID)
            activeDevices.removeAll { $0.deviceID == deviceID }
            status = "Revoked \\(deviceID); its active Gateway socket is closed."
        }
    }

    private func revokeDevice() async {
        let deviceID = revokeDeviceID.trimmingCharacters(in: .whitespacesAndNewlines)
        await runOperation {
            try await client.revoke(endpoint: endpoint, deviceID: deviceID)
            activeDevices.removeAll { $0.deviceID == deviceID }
            revokeDeviceID = ""
            status = "Revoked \(deviceID); its active Gateway socket is closed."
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
