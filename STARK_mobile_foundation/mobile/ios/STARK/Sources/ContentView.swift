import SwiftUI
import UIKit
import AVFoundation
import Speech
import PhotosUI
import Vision

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var brain = LocalBrainService()
    @StateObject private var screenSession = ScreenBroadcastSession()
    @State private var draft = ""
    @AppStorage("stark.hasSeenLocalOnboarding") private var hasSeenLocalOnboarding = false
    @State private var showOnboarding = false
    @State private var showPermissions = false
    @State private var showPairingAdmin = false
    @State private var showRemoteBrain = false
    @State private var showClearConfirmation = false
    @State private var speechSynthesizer = AVSpeechSynthesizer()
    @State private var audioEngine = AVAudioEngine()
    @State private var speechRecognizer = SFSpeechRecognizer(locale: Locale.current)
    @State private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    @State private var recognitionTask: SFSpeechRecognitionTask?
    @State private var isListening = false
    @State private var isAudioTapInstalled = false
    @State private var voiceInputStatus: String?
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var photoImportStatus: String?
    @State private var showCameraCapture = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                localBrainPanel
                screenUnderstandingPanel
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

    private var screenUnderstandingPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                STARKScreenBroadcastPicker()
                    .frame(width: 48, height: 48)
                    .accessibilityLabel("Start or stop STARK screen broadcast")
                VStack(alignment: .leading, spacing: 3) {
                    Text("Live Screen Understanding")
                        .font(.subheadline.weight(.semibold))
                    Text(screenSession.status)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Button("Stop monitor") {
                    screenSession.stopMonitoring()
                }
                .font(.caption)
                .buttonStyle(.bordered)
            }
            if !screenSession.latestText.isEmpty {
                Text(screenSession.latestText)
                    .font(.caption)
                    .lineLimit(5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                Text("\(screenSession.regions.count) located text regions · on-device OCR")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                ForEach(Array(screenSession.regions.prefix(3))) { region in
                    HStack(alignment: .top, spacing: 8) {
                        Text(region.text)
                            .font(.caption2)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text("\(Int(region.confidence * 100))% · x \(Int(region.x * 100))%")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                Button("Add latest screen text to draft") {
                    let prefix = "\n\n[Latest screen text — extracted on this iPad; review before sending]\n"
                    draft = String((draft + prefix + screenSession.latestText).prefix(4_000))
                }
                .font(.caption)
                .buttonStyle(.bordered)
            }
            Text("Tap the broadcast control and confirm Apple's system prompt. STARK processes a low-rate screen snapshot on-device; stop sharing from the iPad's system broadcast controls.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .onAppear { screenSession.startMonitoring() }
        .onDisappear { screenSession.stopMonitoring() }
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
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .bottom, spacing: 10) {
                PhotosPicker(selection: $selectedPhoto, matching: .images, photoLibrary: .shared()) {
                    Image(systemName: "photo")
                        .font(.title3)
                }
                .accessibilityLabel("Choose a photo or screenshot for on-device text extraction")
                .disabled(!brain.isReady || brain.isGenerating)
                .onChange(of: selectedPhoto) { _, item in
                    guard let item else { return }
                    Task { await extractText(from: item) }
                }
                Button {
                    guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
                        photoImportStatus = "Camera is unavailable on this device."
                        return
                    }
                    showCameraCapture = true
                } label: {
                    Image(systemName: "camera")
                        .font(.title3)
                }
                .accessibilityLabel("Capture a photo for on-device text extraction")
                .disabled(!brain.isReady || brain.isGenerating)
                Button {
                    if isListening {
                        stopListening()
                    } else {
                        startListening()
                    }
                } label: {
                    Image(systemName: isListening ? "stop.circle.fill" : "mic.circle")
                        .font(.title)
                }
                .accessibilityLabel(isListening ? "Stop voice input" : "Start voice input")
                .accessibilityHint("Uses on-device speech recognition when supported.")
                .disabled(!brain.isReady || brain.isGenerating)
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
            if let voiceInputStatus {
                Text(voiceInputStatus)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let photoImportStatus {
                Text(photoImportStatus)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
        .onDisappear { stopListening() }
        .sheet(isPresented: $showCameraCapture) {
            CameraCaptureView(
                onImage: { image in
                    showCameraCapture = false
                    Task { await extractText(from: image) }
                },
                onCancel: { showCameraCapture = false }
            )
        }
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

    private func extractText(from item: PhotosPickerItem) async {
        photoImportStatus = "Reading selected image on this iPad…"
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                photoImportStatus = "Selected image could not be loaded."
                return
            }
            await extractText(from: data)
        } catch {
            photoImportStatus = "Could not read image: \(error.localizedDescription)"
        }
    }

    private func extractText(from image: UIImage) async {
        guard let data = image.jpegData(compressionQuality: 0.82) else {
            photoImportStatus = "Camera image could not be prepared."
            return
        }
        await extractText(from: data)
    }

    private func extractText(from data: Data) async {
        guard data.count <= 20_000_000 else {
            photoImportStatus = "Image exceeds the 20 MB limit."
            return
        }
        photoImportStatus = "Reading image on this iPad…"
        do {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.automaticallyDetectsLanguage = true
            try VNImageRequestHandler(data: data).perform([request])
            let lines = (request.results ?? []).compactMap {
                $0.topCandidates(1).first?.string
            }
            guard !lines.isEmpty else {
                photoImportStatus = "No readable text found. This build extracts text; it does not interpret objects or scenes."
                return
            }
            let extracted = lines.joined(separator: "\n")
            let prefix = "\n\n[Text extracted on-device from selected image — review before sending]\n"
            let combined = draft + prefix + extracted
            draft = String(combined.prefix(4_000))
            photoImportStatus = "Text extracted locally. Review the draft before sending it to Local Brain."
        } catch {
            photoImportStatus = "Could not read image: \(error.localizedDescription)"
        }
    }

    private func startListening() {
        guard let speechRecognizer, speechRecognizer.isAvailable,
              speechRecognizer.supportsOnDeviceRecognition else {
            voiceInputStatus = "On-device speech recognition is unavailable for the current language."
            return
        }

        SFSpeechRecognizer.requestAuthorization { authorization in
            guard authorization == .authorized else {
                DispatchQueue.main.async {
                    voiceInputStatus = "Speech recognition permission was not granted."
                }
                return
            }

            AVAudioApplication.requestRecordPermission { granted in
                guard granted else {
                    DispatchQueue.main.async {
                        voiceInputStatus = "Microphone permission was not granted."
                    }
                    return
                }
                DispatchQueue.main.async {
                    beginOnDeviceRecognition(using: speechRecognizer)
                }
            }
        }
    }

    private func beginOnDeviceRecognition(using recognizer: SFSpeechRecognizer) {
        stopListening()
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = true
        recognitionRequest = request

        let input = audioEngine.inputNode
        let format = input.outputFormat(forBus: 0)
        input.installTap(onBus: 0, bufferSize: 1_024, format: format) { buffer, _ in
            request.append(buffer)
        }
        isAudioTapInstalled = true

        do {
            try AVAudioSession.sharedInstance().setCategory(.record, mode: .measurement)
            try AVAudioSession.sharedInstance().setActive(true)
            audioEngine.prepare()
            try audioEngine.start()
            isListening = true
            voiceInputStatus = "Listening on this iPad…"
            recognitionTask = recognizer.recognitionTask(with: request) { result, error in
                DispatchQueue.main.async {
                    if let result {
                        draft = String(result.bestTranscription.formattedString.prefix(4_000))
                    }
                    if let error {
                        voiceInputStatus = "Voice input stopped: \(error.localizedDescription)"
                        stopListening()
                    } else if result?.isFinal == true {
                        voiceInputStatus = "Voice input ready."
                        stopListening()
                    }
                }
            }
        } catch {
            voiceInputStatus = "Could not start microphone: \(error.localizedDescription)"
            stopListening()
        }
    }

    private func stopListening() {
        if audioEngine.isRunning {
            audioEngine.stop()
        }
        if isAudioTapInstalled {
            audioEngine.inputNode.removeTap(onBus: 0)
            isAudioTapInstalled = false
        }
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest = nil
        isListening = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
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

private struct CameraCaptureView: UIViewControllerRepresentable {
    let onImage: (UIImage) -> Void
    let onCancel: () -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.allowsEditing = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onImage: onImage, onCancel: onCancel)
    }

    final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        private let onImage: (UIImage) -> Void
        private let onCancel: () -> Void

        init(onImage: @escaping (UIImage) -> Void, onCancel: @escaping () -> Void) {
            self.onImage = onImage
            self.onCancel = onCancel
        }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage {
                onImage(image)
            } else {
                onCancel()
            }
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            onCancel()
        }
    }
}
}
