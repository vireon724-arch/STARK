import SwiftUI

struct ContentView: View {
    @StateObject private var brain = BrainConnection()
    @State private var endpoint = "ws://127.0.0.1:8765/v1/session"
    @State private var draft = ""

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                connectionPanel
                Divider()
                conversation
                Divider()
                composer
            }
            .navigationTitle("STARK")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Disconnect") { brain.disconnect() }
                        .disabled(!brain.isConnected)
                }
            }
        }
    }

    private var connectionPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Circle()
                    .fill(brain.isConnected ? .green : .secondary)
                    .frame(width: 9, height: 9)
                Text(brain.status).font(.footnote).foregroundStyle(.secondary)
                Spacer()
                Text("DRY-RUN")
                    .font(.caption.bold())
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(.orange.opacity(0.14), in: Capsule())
            }
            TextField("Brain WebSocket URL", text: $endpoint)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .textFieldStyle(.roundedBorder)
            Button {
                Task { await brain.connect(to: endpoint) }
            } label: {
                Label(brain.isConnecting ? "Connecting…" : "Connect to local development Brain", systemImage: "bolt.horizontal.circle")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(brain.isConnected || brain.isConnecting)
            Text("Remote and LAN connections stay disabled until the authenticated WSS gateway is implemented.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding()
    }

    private var conversation: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(brain.lines) { line in
                        HStack {
                            if line.kind == .user { Spacer(minLength: 36) }
                            Text(line.text)
                                .font(line.kind == .system ? .caption : .body)
                                .padding(12)
                                .background(background(for: line.kind), in: RoundedRectangle(cornerRadius: 14))
                            if line.kind != .user { Spacer(minLength: 36) }
                        }
                        .id(line.id)
                    }
                }
                .padding()
            }
            .onChange(of: brain.lines.count) { _, _ in
                if let last = brain.lines.last { proxy.scrollTo(last.id, anchor: .bottom) }
            }
        }
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 10) {
            TextField("Message the Brain…", text: $draft, axis: .vertical)
                .lineLimit(1...4)
                .textFieldStyle(.roundedBorder)
                .disabled(!brain.isConnected)
            Button {
                let text = draft
                draft = ""
                Task { await brain.sendText(text) }
            } label: {
                Image(systemName: "arrow.up.circle.fill").font(.title)
            }
            .disabled(!brain.isConnected || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding()
    }

    private func background(for kind: ChatLine.Kind) -> Color {
        switch kind {
        case .user: return .blue.opacity(0.14)
        case .assistant: return .secondary.opacity(0.12)
        case .system: return .orange.opacity(0.10)
        }
    }
}
