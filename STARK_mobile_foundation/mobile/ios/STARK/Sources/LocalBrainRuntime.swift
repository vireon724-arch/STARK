import Foundation
import Combine
import CryptoKit
import LlamaSwift

enum LocalModelCatalog {
    static let name = "Qwen3 1.7B · Q4_K_M"
    static let fileName = "Qwen3-1.7B-Q4_K_M.gguf"
    static let downloadURL = URL(string: "https://huggingface.co/ggml-org/Qwen3-1.7B-GGUF/resolve/main/Qwen3-1.7B-Q4_K_M.gguf")!
    static let sha256 = "d2387ca2dbfee2ffabce7120d3770dadca0b293052bc2f0e138fdc940d9bc7b5"
    static let approximateSize = "1.28 GB"
    static let contextLength: UInt32 = 2048
    static let maximumOutputTokens: Int32 = 192
}

enum LocalBrainError: LocalizedError {
    case invalidDownload
    case checksumMismatch
    case modelLoadFailed
    case contextCreateFailed
    case tokenizationFailed
    case inferenceFailed
    case modelNotInstalled
    case promptTooLong
    case insufficientStorage

    var errorDescription: String? {
        switch self {
        case .invalidDownload: return "Model download did not return a valid file."
        case .checksumMismatch: return "The downloaded model failed its SHA-256 integrity check."
        case .modelLoadFailed: return "The local AI model could not be loaded on this iPad."
        case .contextCreateFailed: return "STARK could not allocate enough memory for the local AI context."
        case .tokenizationFailed: return "STARK could not prepare the prompt for the local model."
        case .inferenceFailed: return "Local AI generation failed. Try a shorter message."
        case .modelNotInstalled: return "Download the local model once before starting offline Brain."
        case .promptTooLong: return "This message and its context exceed the local model's context window. Clear the chat or send a shorter message."
        case .insufficientStorage: return "Not enough free iPad storage for the local model. Free up space and try again."
        }
    }
}

enum LocalModelStore {
    static func modelURL() throws -> URL {
        let root = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let directory = root.appendingPathComponent("STARK/Models", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var mutableDirectory = directory
        try mutableDirectory.setResourceValues(values)
        #if os(iOS)
        try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.complete],
            ofItemAtPath: directory.path
        )
        #endif
        return directory.appendingPathComponent(LocalModelCatalog.fileName)
    }

    static func installIfNeeded(progress: @escaping (Double) -> Void) async throws -> URL {
        let destination = try modelURL()
        if FileManager.default.fileExists(atPath: destination.path) {
            let digest = try await Task.detached(priority: .utility) {
                try sha256(of: destination)
            }.value
            if digest == LocalModelCatalog.sha256 { return destination }
            try FileManager.default.removeItem(at: destination)
        }

        let partialURL = destination.appendingPathExtension("download-part")
        let validatorURL = destination.appendingPathExtension("download-etag")
        let manager = FileManager.default
        let partialSize = ((try? manager.attributesOfItem(atPath: partialURL.path)[.size]) as? NSNumber)?.int64Value ?? 0
        var partialIsComplete = false
        if partialSize > 1_000_000_000 {
            let partialDigest = try await Task.detached(priority: .utility) {
                try sha256(of: partialURL)
            }.value
            partialIsComplete = partialDigest == LocalModelCatalog.sha256
            if !partialIsComplete {
                try? manager.removeItem(at: partialURL)
                try? manager.removeItem(at: validatorURL)
            }
        }
        let validator = try? String(contentsOf: validatorURL, encoding: .utf8)
        let resumableBytes = partialSize > 0 && validator?.isEmpty == false ? partialSize : 0
        if partialSize > 0 && resumableBytes == 0 && !partialIsComplete {
            try? manager.removeItem(at: partialURL)
            try? manager.removeItem(at: validatorURL)
        }
        let filesystem = try manager.attributesOfFileSystem(
            forPath: destination.deletingLastPathComponent().path
        )
        let availableBytes = (filesystem[.systemFreeSize] as? NSNumber)?.int64Value ?? 0
        let requiredBytes = partialIsComplete ? 0 : max(0, 1_600_000_000 - resumableBytes)
        guard availableBytes >= requiredBytes else {
            throw LocalBrainError.insufficientStorage
        }

        if partialIsComplete {
            progress(1)
        } else {
            try await downloadModel(
                to: partialURL,
                validatorURL: validatorURL,
                progress: progress,
                allowRestart: true
            )
        }
        let digest = try await Task.detached(priority: .utility) {
            try sha256(of: partialURL)
        }.value
        guard digest == LocalModelCatalog.sha256 else {
            try? FileManager.default.removeItem(at: partialURL)
            try? FileManager.default.removeItem(at: validatorURL)
            throw LocalBrainError.checksumMismatch
        }
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.moveItem(at: partialURL, to: destination)
        try? FileManager.default.removeItem(at: validatorURL)
        return destination
    }

    private static func downloadModel(
        to partialURL: URL,
        validatorURL: URL,
        progress: @escaping (Double) -> Void,
        allowRestart: Bool
    ) async throws {
        let manager = FileManager.default
        let existingSize = ((try? manager.attributesOfItem(atPath: partialURL.path)[.size]) as? NSNumber)?.int64Value ?? 0
        let storedETag = try? String(contentsOf: validatorURL, encoding: .utf8)
        let canResume = existingSize > 0 && storedETag?.isEmpty == false

        if existingSize > 0 && !canResume {
            try? manager.removeItem(at: partialURL)
        }

        var request = URLRequest(url: LocalModelCatalog.downloadURL)
        if canResume, let storedETag {
            request.setValue("bytes=\(existingSize)-", forHTTPHeaderField: "Range")
            request.setValue(storedETag, forHTTPHeaderField: "If-Range")
        }

        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw LocalBrainError.invalidDownload
        }

        let responseETag = http.value(forHTTPHeaderField: "ETag")
        let append: Bool
        let startingOffset: Int64
        if canResume && http.statusCode == 206 {
            let contentRange = http.value(forHTTPHeaderField: "Content-Range") ?? ""
            guard contentRange.hasPrefix("bytes \(existingSize)-"),
                  let storedETag, responseETag == storedETag else {
                if allowRestart {
                    try? manager.removeItem(at: partialURL)
                    try? manager.removeItem(at: validatorURL)
                    return try await downloadModel(
                        to: partialURL,
                        validatorURL: validatorURL,
                        progress: progress,
                        allowRestart: false
                    )
                }
                throw LocalBrainError.invalidDownload
            }
            append = true
            startingOffset = existingSize
        } else if http.statusCode == 200 {
            append = false
            startingOffset = 0
            try? manager.removeItem(at: partialURL)
            if let responseETag, !responseETag.isEmpty {
                try Data(responseETag.utf8).write(to: validatorURL, options: .atomic)
            } else {
                try? manager.removeItem(at: validatorURL)
            }
        } else {
            throw LocalBrainError.invalidDownload
        }

        if !manager.fileExists(atPath: partialURL.path) {
            guard manager.createFile(atPath: partialURL.path, contents: nil) else {
                throw LocalBrainError.invalidDownload
            }
        }
        #if os(iOS)
        try manager.setAttributes(
            [.protectionKey: FileProtectionType.complete],
            ofItemAtPath: partialURL.path
        )
        var partialValues = URLResourceValues()
        partialValues.isExcludedFromBackup = true
        var protectedPartialURL = partialURL
        try protectedPartialURL.setResourceValues(partialValues)
        #endif
        let handle = try FileHandle(forWritingTo: partialURL)
        defer { try? handle.close() }
        if append {
            try handle.seekToEnd()
        } else {
            try handle.truncate(atOffset: 0)
        }

        let expectedLength = http.expectedContentLength > 0
            ? Int64(http.expectedContentLength) + startingOffset
            : 0
        var received = startingOffset
        var lastReportedProgress = 0.0
        var buffer = Data()
        buffer.reserveCapacity(64 * 1024)
        for try await byte in bytes {
            buffer.append(byte)
            if buffer.count >= 64 * 1024 {
                try handle.write(contentsOf: buffer)
                received += Int64(buffer.count)
                buffer.removeAll(keepingCapacity: true)
                if expectedLength > 0 {
                    let fraction = min(1, Double(received) / Double(expectedLength))
                    if fraction - lastReportedProgress >= 0.01 {
                        lastReportedProgress = fraction
                        progress(fraction)
                    }
                }
            }
        }
        if !buffer.isEmpty {
            try handle.write(contentsOf: buffer)
            received += Int64(buffer.count)
        }
        if expectedLength > 0 && received != expectedLength {
            throw LocalBrainError.invalidDownload
        }
        progress(1)
    }

    static func isInstalled() -> Bool {
        guard let url = try? modelURL(),
              let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
              let size = values.fileSize else { return false }
        return size > 1_000_000_000
    }

    private static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 8 * 1024 * 1024) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

actor LocalLlamaEngine {
    private var model: OpaquePointer?
    private var context: OpaquePointer?
    private var vocabulary: OpaquePointer?
    private var sampler: UnsafeMutablePointer<llama_sampler>?
    private var batch: OpaquePointer?
    private var backendStarted = false

    func load(path: String) throws {
        guard model == nil else { return }
        if !backendStarted {
            llama_backend_init()
            backendStarted = true
        }

        var modelParameters = llama_model_default_params()
        modelParameters.n_gpu_layers = 99
        guard let loadedModel = llama_model_load_from_file(path, modelParameters) else {
            releaseBackendAfterFailedLoad()
            throw LocalBrainError.modelLoadFailed
        }

        var contextParameters = llama_context_default_params()
        contextParameters.n_ctx = LocalModelCatalog.contextLength
        contextParameters.n_batch = LocalModelCatalog.contextLength
        let threads = Int32(max(1, min(4, ProcessInfo.processInfo.processorCount - 2)))
        contextParameters.n_threads = threads
        contextParameters.n_threads_batch = threads

        guard let loadedContext = llama_init_from_model(loadedModel, contextParameters) else {
            llama_model_free(loadedModel)
            releaseBackendAfterFailedLoad()
            throw LocalBrainError.contextCreateFailed
        }
        guard let loadedVocabulary = llama_model_get_vocab(loadedModel) else {
            llama_free(loadedContext)
            llama_model_free(loadedModel)
            releaseBackendAfterFailedLoad()
            throw LocalBrainError.modelLoadFailed
        }
        let samplerParameters = llama_sampler_chain_default_params()
        guard let loadedSampler = llama_sampler_chain_init(samplerParameters) else {
            llama_free(loadedContext)
            llama_model_free(loadedModel)
            releaseBackendAfterFailedLoad()
            throw LocalBrainError.inferenceFailed
        }
        llama_sampler_chain_add(loadedSampler, llama_sampler_init_temp(0.7))
        llama_sampler_chain_add(loadedSampler, llama_sampler_init_dist(1234))
        guard let loadedBatch = llama_batch_ext_init(loadedContext) else {
            llama_sampler_free(loadedSampler)
            llama_free(loadedContext)
            llama_model_free(loadedModel)
            releaseBackendAfterFailedLoad()
            throw LocalBrainError.inferenceFailed
        }

        model = loadedModel
        context = loadedContext
        vocabulary = loadedVocabulary
        sampler = loadedSampler
        batch = loadedBatch
    }

    private func releaseBackendAfterFailedLoad() {
        if backendStarted {
            llama_backend_free()
            backendStarted = false
        }
    }

    /// Releases llama.cpp allocations so the app can return model memory to iPadOS.
    /// The GGUF file remains installed and can be loaded again without downloading it.
    func unload() {
        if let batch {
            llama_batch_ext_free(batch)
            self.batch = nil
        }
        if let sampler {
            llama_sampler_free(sampler)
            self.sampler = nil
        }
        if let context {
            llama_free(context)
            self.context = nil
        }
        if let model {
            llama_model_free(model)
            self.model = nil
        }
        vocabulary = nil
        if backendStarted {
            llama_backend_free()
            backendStarted = false
        }
    }

    func generate(prompt: String) throws -> String {
        guard let context, let vocabulary, let sampler, let batch else {
            throw LocalBrainError.modelNotInstalled
        }
        llama_memory_clear(llama_get_memory(context), true)
        llama_batch_ext_clear(batch)

        let bytes = prompt.utf8.count
        let capacity = bytes + 8
        let tokens = UnsafeMutablePointer<llama_token>.allocate(capacity: capacity)
        defer { tokens.deallocate() }
        let tokenCount = llama_tokenize(
            vocabulary,
            prompt,
            Int32(bytes),
            tokens,
            Int32(capacity),
            true,
            true
        )
        guard tokenCount > 0, tokenCount <= Int32(capacity) else {
            throw LocalBrainError.tokenizationFailed
        }
        guard tokenCount <= Int32(LocalModelCatalog.contextLength) - LocalModelCatalog.maximumOutputTokens else {
            throw LocalBrainError.promptTooLong
        }

        for index in 0..<Int(tokenCount) {
            let batchIndex = llama_batch_ext_add_token(batch, 0, tokens[index])
            guard batchIndex >= 0 else { throw LocalBrainError.inferenceFailed }
            var position = Int32(index)
            llama_batch_ext_set_pos(batch, batchIndex, &position)
            llama_batch_ext_set_output_logits(batch, batchIndex, index == Int(tokenCount) - 1)
        }
        guard llama_process(context, LLAMA_PROCESS_TYPE_DECODE, batch) == 0 else {
            throw LocalBrainError.inferenceFailed
        }

        var result = ""
        for generatedIndex in 0..<LocalModelCatalog.maximumOutputTokens {
            let next = llama_sampler_sample(sampler, context, -1)
            if llama_vocab_is_eog(vocabulary, next) { break }
            result += tokenPiece(next, vocabulary: vocabulary)

            llama_batch_ext_clear(batch)
            let batchIndex = llama_batch_ext_add_token(batch, 0, next)
            guard batchIndex >= 0 else { throw LocalBrainError.inferenceFailed }
            var position = tokenCount + generatedIndex
            llama_batch_ext_set_pos(batch, batchIndex, &position)
            llama_batch_ext_set_output_logits(batch, batchIndex, true)
            guard llama_process(context, LLAMA_PROCESS_TYPE_DECODE, batch) == 0 else {
                throw LocalBrainError.inferenceFailed
            }
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func tokenPiece(_ token: llama_token, vocabulary: OpaquePointer) -> String {
        let initialCapacity = 64
        let buffer = UnsafeMutablePointer<Int8>.allocate(capacity: initialCapacity)
        defer { buffer.deallocate() }
        let count = llama_token_to_piece(vocabulary, token, buffer, Int32(initialCapacity), 0, false)
        if count >= 0 {
            let bytes = UnsafeBufferPointer(start: buffer, count: Int(count))
            return String(decoding: bytes.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        }

        let required = Int(-count)
        let expanded = UnsafeMutablePointer<Int8>.allocate(capacity: required)
        defer { expanded.deallocate() }
        let expandedCount = llama_token_to_piece(vocabulary, token, expanded, Int32(required), 0, false)
        guard expandedCount > 0 else { return "" }
        let bytes = UnsafeBufferPointer(start: expanded, count: Int(expandedCount))
        return String(decoding: bytes.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    deinit {
        if let batch { llama_batch_ext_free(batch) }
        if let sampler { llama_sampler_free(sampler) }
        if let context { llama_free(context) }
        if let model { llama_model_free(model) }
        if backendStarted { llama_backend_free() }
    }
}

@MainActor
final class LocalBrainService: ObservableObject {
    @Published private(set) var lines: [ChatLine] = LocalBrainService.restoreLines()
    @Published private(set) var isModelInstalled = LocalModelStore.isInstalled()
    @Published private(set) var isPreparing = false
    @Published private(set) var isReady = false
    @Published private(set) var isGenerating = false
    @Published private(set) var status = "Local model not installed"
    @Published private(set) var historyStorageWarning: String?
    @Published private(set) var downloadProgress: Double?

    private let engine = LocalLlamaEngine()
    private var shouldUnloadAfterGeneration = false
    private var shouldUnloadAfterPreparation = false

    func prepareLocalBrain() async {
        guard !isPreparing, !isReady else { return }
        isPreparing = true
        defer {
            isPreparing = false
            if shouldUnloadAfterPreparation {
                shouldUnloadAfterPreparation = false
                if isReady {
                    Task { await self.unloadLocalBrain() }
                }
            }
        }
        do {
            status = isModelInstalled ? "Verifying local model…" : "Downloading \(LocalModelCatalog.name)…"
            downloadProgress = isModelInstalled ? nil : 0
            let url = try await LocalModelStore.installIfNeeded { [weak self] fraction in
                Task { @MainActor in self?.downloadProgress = fraction }
            }
            downloadProgress = nil
            isModelInstalled = true
            status = "Loading model into iPad memory…"
            try await engine.load(path: url.path)
            isReady = true
            status = "Offline Brain ready · no internet required"
            append(.system, "Local model ready. Internet can now be turned off; prompts are processed on this iPad.")
        } catch {
            downloadProgress = nil
            status = error.localizedDescription
            append(.system, status)
        }
    }

    /// Responds to iPadOS memory pressure or app suspension. If inference is active,
    /// defer unloading until the current generation exits rather than freeing llama.cpp
    /// memory while it is in use.
    func handleMemoryPressureOrBackgrounding() async {
        if isPreparing {
            shouldUnloadAfterPreparation = true
            status = "iPadOS requested memory relief; STARK will unload the model after setup."
            return
        }
        if isGenerating {
            shouldUnloadAfterGeneration = true
            status = "Memory relief requested; STARK will unload the model after this reply."
            return
        }
        await unloadLocalBrain()
    }

    /// Unloads the in-memory model without deleting the verified on-device model file.
    /// Calling prepareLocalBrain() later reloads it without another download.
    func unloadLocalBrain() async {
        guard isReady, !isGenerating, !isPreparing else { return }
        await engine.unload()
        isReady = false
        status = "Local model unloaded · saved model remains on this iPad"
        append(.system, "Local model unloaded from memory. Use Start offline Brain to reload it.")
    }

    func sendText(_ text: String) async {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isReady, !isGenerating, !clean.isEmpty,
              clean.lengthOfBytes(using: .utf8) <= 4_000 else { return }

        append(.user, clean)
        isGenerating = true
        status = "Thinking locally…"
        var generationFailed = false
        defer {
            isGenerating = false
            if shouldUnloadAfterGeneration {
                shouldUnloadAfterGeneration = false
                Task { await self.unloadLocalBrain() }
            } else if !generationFailed {
                status = "Offline Brain ready"
            }
        }

        let historyCandidates = lines.suffix(8).compactMap { line -> String? in
            switch line.kind {
            case .user: return "<|im_start|>user\n\(line.text)<|im_end|>"
            case .assistant: return "<|im_start|>assistant\n\(line.text)<|im_end|>"
            case .system: return nil
            }
        }
        // Keep the newest turns first within a conservative byte budget. The
        // engine also checks the actual token count before decoding.
        var selectedHistory: [String] = []
        var historyBytes = 0
        for entry in historyCandidates.reversed() {
            let entryBytes = entry.utf8.count + 1
            guard historyBytes + entryBytes <= 4_096 else { break }
            selectedHistory.insert(entry, at: 0)
            historyBytes += entryBytes
        }
        let history = selectedHistory.joined(separator: "\n")
        let prompt = """
        <|im_start|>system
        You are STARK, a helpful offline-first assistant. Reply in the user's language, including Hindi or Hinglish when appropriate. Be accurate, practical, and concise. You cannot access the internet or control devices in local mode. Never claim to have performed actions outside this app. Do not provide instructions that enable real-world violence, self-harm, dangerous substances, or other unsafe activities; respond with brief, age-appropriate safety guidance instead.
        <|im_end|>
        \(history)
        <|im_start|>assistant
        /no_think
        """
        do {
            let answer = try await engine.generate(prompt: prompt)
            append(.assistant, answer.isEmpty ? "I couldn't generate a response. Please try again." : answer)
        } catch {
            generationFailed = true
            status = error.localizedDescription
            append(.system, status)
        }
    }

    /// Returns true when the latest persisted user turn has no assistant reply.
    var canRetryLastUnansweredTurn: Bool {
        LocalChatTurnRecovery.unansweredMessage(in: persistedChatLines) != nil
    }

    /// Re-queues the most recent unanswered user message without retaining a
    /// duplicate copy of the interrupted turn in local history.
    func retryLastUnansweredTurn() async {
        guard isReady, !isGenerating, !isPreparing,
              let message = LocalChatTurnRecovery.unansweredMessage(in: persistedChatLines),
              let lastUserIndex = lines.lastIndex(where: { $0.kind == .user }) else {
            return
        }
        lines.removeSubrange(lastUserIndex..<lines.count)
        append(.system, "Retrying your last unanswered message locally…")
        await sendText(message)
    }

    private var persistedChatLines: [LocalStoredChatLine] {
        lines.compactMap { line in
            switch line.kind {
            case .user: return LocalStoredChatLine(kind: .user, text: line.text)
            case .assistant: return LocalStoredChatLine(kind: .assistant, text: line.text)
            case .system: return nil
            }
        }
    }

    func clearConversation() {
        // Do not clear while inference is active: its eventual assistant reply
        // would otherwise be written into a conversation with no user turn.
        guard !isGenerating else { return }
        do {
            try LocalChatHistoryStore.clear()
            historyStorageWarning = nil
            lines = [ChatLine(kind: .system, text: "Conversation cleared. STARK Local Brain remains on this iPad.")]
        } catch {
            historyStorageWarning = "STARK could not securely clear the saved chat history. Please retry before sharing this iPad."
        }
    }

    private static func restoreLines() -> [ChatLine] {
        let restored = LocalChatHistoryStore.load().map { item in
            switch item.kind {
            case .user: return ChatLine(kind: .user, text: item.text)
            case .assistant: return ChatLine(kind: .assistant, text: item.text)
            }
        }
        guard !restored.isEmpty else {
            return [ChatLine(kind: .system, text: "STARK Local Brain · conversations stay on this iPad.")]
        }
        if restored.last?.kind == .user {
            return restored + [
                ChatLine(
                    kind: .system,
                    text: "STARK was closed before the previous reply finished. Resend your last message to continue."
                )
            ]
        }
        return restored
    }

    private func append(_ kind: ChatLine.Kind, _ text: String) {
        lines.append(ChatLine(kind: kind, text: text))
        if lines.count > 120 { lines.removeFirst(lines.count - 120) }
        let stored = lines.compactMap { line -> LocalStoredChatLine? in
            switch line.kind {
            case .user: return LocalStoredChatLine(kind: .user, text: line.text)
            case .assistant: return LocalStoredChatLine(kind: .assistant, text: line.text)
            case .system: return nil
            }
        }
        do {
            try LocalChatHistoryStore.save(stored)
            historyStorageWarning = nil
        } catch {
            historyStorageWarning = "Chat history could not be saved securely. This conversation may not persist."
        }
    }
}
