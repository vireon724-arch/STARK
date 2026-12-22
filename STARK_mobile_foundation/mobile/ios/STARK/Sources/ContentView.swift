import SwiftUI
import UIKit
import AVFoundation

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var brain = LocalBrainService()
    @State private var draft = ""
    @AppStorage("stark.hasSeenLocalOnboarding") private var hasSeenLocalOnboarding = false
    @State private var showOnboarding = false
    @State private var showPermissions = false
    @State private var showPairingAdmin = false
    @State private var showRemoteBrain = false
    @State private var showClearConfirmation = false
    @State private var speechSynthesizer = AVSpeechSynthesizer()

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                localBrainPanel
                Divider()
                conversation
                Divider()
                composer
            }
            .navigationTitle("STARK")
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        showPermissions = true
                    } label: {
                        Image(systemName: "lock.shield")
                    }
                    .accessibilityLabel("Tool permissions")
                    .sheet(isPresented: $showPermissions) {
                        ToolPermissionsView()
                    }
                    Button {
                        showPairingAdmin = true
                    } label: {
                        Image(systemName: "person.badge.key")
                    }
                    .accessibilityLabel("Pairing administration")
                    .sheet(isPresented: $showPairingAdmin) {
                        PairingAdminView()
                    }
                    Button {
                        showRemoteBrain = true
                    } label: {
                        Image(systemName: "network")
                    }
                    .accessibilityLabel("Remote Brain")
                    .sheet(isPresented: $showRemoteBrain) {
                        RemoteBrainView()
                    }
                    Button("Clear") { showClearConfirmation = true }
                        .disabled(brain.isGenerating)
                    if brain.isReady {
                        Button("Unload model") {
                            Task { await brain.unloadLocalBrain() }
                        }
                        .disabled(brain.isGenerating || brain.isPreparing)
                    }
                }
            }
            .sheet(isPresented: $showOnboarding) {
                onboarding
            }
            .alert("Clear this conversation?", isPresented: $showClearConfirmation) {
                Button("Cancel", role: .cancel) {}
                Button("Clear conversation", role: .destructive) {
                    brain.clearConversation()
                }
            } message: {
                Text("This permanently deletes the chat history stored by STARK on this iPad. The downloaded local model will remain installed.")
            }
            .onAppear {
                showOnboarding = !hasSeenLocalOnboarding
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background {
                    Task { await brain.handleMemoryPressureOrBackgrounding() }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                Task { await brain.handleMemoryPressureOrBackgrounding() }
            }
        }
    }

    private var onboarding: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 18) {
                Image(systemName: "brain.head.profile")
                    .font(.system(size: 42))
                    .foregroundStyle(.tint)
                Text("Welcome to STARK")
                    .font(.largeTitle.bold())
                Text("Your local-first assistant")
                    .font(.title3.weight(.semibold))
                Text("STARK's Local Brain runs on this iPad after you download its model once. Chat prompts are processed locally; the app does not silently switch to a cloud model.")
                Label("One-time model download: about 1.28 GB", systemImage: "arrow.down.circle")
                Label("After setup, local chat works without internet", systemImage: "wifi.slash")
                Label("Chat history is stored in this app's private local storage", systemImage: "lock.shield")
                Text("For a stable first download, keep STARK open. If the transfer is interrupted, start it again and STARK will resume from the saved partial file when the server supports it. Actual speed, memory use, heat, and battery impact still need to be checked on your iPad.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Continue") {
                    hasSeenLocalOnboarding = true
                    showOnboarding = false
                }
                .buttonStyle(.borderedProminent)
                .frame(maxWidth: .infinity)
            }
            .padding(24)
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.large])
    }

    private var localBrainPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Circle()
                    .fill(brain.isReady ? .green : .secondary)
                    .frame(width: 9, height: 9)
                Text(brain.status)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Local Brain status")
                    .accessibilityValue(brain.status)
                Spacer()
                Text("ON-DEVICE")
                    .font(.caption.bold())
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(.green.opacity(0.12), in: Capsule())
            }

            if let progress = brain.downloadProgress {
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text("Downloading local model")
                        Spacer()
                        Text("\(Int(progress * 100))%")
                            .monospacedDigit()
                    }
                    .font(.caption)
                    ProgressView(value: progress)
                        .accessibilityLabel("Local model download progress")
                        .accessibilityValue("\(Int(progress * 100)) percent")
                }
            }

            if let warning = brain.historyStorageWarning {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !brain.isReady {
                Button {
                    Task { await brain.prepareLocalBrain() }
                } label: {
                    Label(
                        brain.isPreparing ? "Preparing local Brain…" :
                            (brain.isModelInstalled ? "Start offline Brain" : "Download & start offline Brain"),
                        systemImage: "cpu"
                    )
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(brain.isPreparing)
            }

            Text("Model: Qwen3 1.7B · Q4_K_M · approx. 1.28 GB")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("Internet is needed only for the first model download. After setup, chat runs locally on this iPad. Interrupted downloads can resume when the server supports byte ranges.")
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
                            if line.kind == .assistant {
                                Button {
                                    if speechSynthesizer.isSpeaking {
                                        speechSynthesizer.stopSpeaking(at: .immediate)
                                    } else {
                                        speak(line.text)
                                    }
                                } label: {
                                    Image(systemName: speechSynthesizer.isSpeaking ? "stop.circle" : "speaker.wave.2")
                                        .font(.title3)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(speechSynthesizer.isSpeaking ? "Stop speaking" : "Speak response")
                                .accessibilityHint("Reads this assistant response aloud using the iPad's system voice.")
                            }
                            if line.kind != .user { Spacer(minLength: 36) }
                        }
                        .id(line.id)
                    }
                    if brain.canRetryLastUnansweredTurn && !brain.isGenerating && brain.isReady {
                        HStack {
                            Button {
                                Task { await brain.retryLastUnansweredTurn() }
                            } label: {
                                Label("Retry last message", systemImage: "arrow.clockwise")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .buttonStyle(.bordered)
                            Spacer()
                        }
                        .padding(.horizontal)
                    }
                    if brain.isGenerating {
                        HStack {
                            ProgressView()
                            Text("STARK is thinking locally…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                        .padding(.horizontal)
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
            TextField("Message STARK…", text: $draft, axis: .vertical)
                .lineLimit(1...4)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Message STARK")
                .accessibilityHint("Messages are processed locally on this iPad.")
                .disabled(!brain.isReady || brain.isGenerating)
            Button {
                let text = draft
                draft = ""
                Task { await brain.sendText(text) }
            } label: {
                Image(systemName: "arrow.up.circle.fill").font(.title)
            }
            .disabled(!brain.isReady || brain.isGenerating || !canSendDraft)
        }
        .padding()
        .overlay(alignment: .topLeading) {
            if draft.lengthOfBytes(using: .utf8) > 4_000 {
                Text("Message exceeds the 4,000-byte local input limit.")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding(.horizontal)
                    .offset(y: -18)
            }
        }
    }

    private var canSendDraft: Bool {
        let clean = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        return !clean.isEmpty && clean.lengthOfBytes(using: .utf8) <= 4_000
    }

    private func speak(_ text: String) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        speechSynthesizer.speak(utterance)
    }

    private func background(for kind: ChatLine.Kind) -> Color {
        switch kind {
        case .user: return .blue.opacity(0.14)
        case .assistant: return .secondary.opacity(0.12)
        case .system: return .orange.opacity(0.10)
        }
    }
}
