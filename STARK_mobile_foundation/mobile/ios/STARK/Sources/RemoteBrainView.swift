import SwiftUI

struct RemoteBrainView: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var connection = BrainConnection()
    @State private var endpoint = ""
    @State private var draft = ""

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    TextField(
                        "wss://host.example:8765/v1/mobile-session",
                        text: $endpoint
                    )
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .textFieldStyle(.roundedBorder)

                    HStack {
                        Button {
                            if connection.isConnected || connection.isConnecting || connection.isReconnecting {
                                connection.disconnect()
                            } else {
                                Task { await connection.connect(to: endpoint) }
                            }
                        } label: {
                            Label(
                                connection.isConnected ? "Disconnect" : ((connection.isConnecting || connection.isReconnecting) ? "Cancel" : "Connect"),
                                systemImage: connection.isConnected ? "xmark.circle" : "bolt.horizontal.circle"
                            )
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(endpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                  && !connection.isConnected && !connection.isConnecting && !connection.isReconnecting)

                        Text(connection.status)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal)

                Text("Pair this iPad in Pairing Admin first. Remote Gateway is optional; STARK's local model continues to work offline. This connection is text-only and dry-run; computer actions remain disabled.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)

                Divider()

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(connection.lines) { line in
                            HStack {
                                if line.kind == .user { Spacer(minLength: 30) }
                                Text(line.text)
                                    .font(.body)
                                    .padding(10)
                                    .background(line.kind == .user ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.10))
                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                                if line.kind != .user { Spacer(minLength: 30) }
                            }
                        }
                    }
                    .padding()
                }

                HStack(spacing: 8) {
                    TextField("Message the remote Brain", text: $draft, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(1...4)
                    Button {
                        let text = draft
                        draft = ""
                        Task { await connection.sendText(text) }
                    } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.title2)
                    }
                    .disabled(!connection.isConnected || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityLabel("Send message")
                }
                .padding(.horizontal)
                .padding(.bottom, 8)
            }
            .navigationTitle("Remote Brain")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { connection.disconnect() }
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background {
                    connection.suspendForBackground()
                } else if phase == .active {
                    connection.resumeAfterForeground()
                }
            }
            .onDisappear {
                connection.disconnect()
            }
        }
    }
}
