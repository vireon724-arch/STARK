import Foundation

/// A deliberately small, device-local representation of chat history.
/// Only user and assistant messages are persisted; transient status messages are not.
struct LocalStoredChatLine: Codable, Identifiable {
    enum Kind: String, Codable {
        case user
        case assistant
    }

    let id: UUID
    let kind: Kind
    let text: String

    init(id: UUID = UUID(), kind: Kind, text: String) {
        self.id = id
        self.kind = kind
        self.text = text
    }
}

/// Deterministic recovery rules for the latest persisted chat turn.
/// System/status lines are intentionally absent from persisted history.
enum LocalChatTurnRecovery {
    static func unansweredMessage(in lines: [LocalStoredChatLine]) -> String? {
        guard let lastUserIndex = lines.lastIndex(where: { $0.kind == .user }) else {
            return nil
        }
        guard !lines[lastUserIndex...].contains(where: { $0.kind == .assistant }) else {
            return nil
        }
        let message = lines[lastUserIndex].text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty,
              message.lengthOfBytes(using: .utf8) <= 4_000 else {
            return nil
        }
        return message
    }
}

enum LocalChatHistoryStore {
    private static let maximumLines = 120
    private static let maximumTextBytes = 8_192
    private static let maximumFileBytes = 2 * 1_024 * 1_024

    static func load() -> [LocalStoredChatLine] {
        guard let url = try? historyURL(),
              let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? NSNumber,
              size.intValue <= maximumFileBytes,
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([LocalStoredChatLine].self, from: data)
        else {
            return []
        }

        return Array(decoded.suffix(maximumLines)).filter {
            !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            $0.text.lengthOfBytes(using: .utf8) <= maximumTextBytes
        }
    }

    static func save(_ lines: [LocalStoredChatLine]) throws {
        let bounded = Array(lines.suffix(maximumLines)).filter {
            !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            $0.text.lengthOfBytes(using: .utf8) <= maximumTextBytes
        }
        let url = try historyURL()
        let data = try JSONEncoder().encode(bounded)
        guard data.count <= maximumFileBytes else {
            throw LocalChatHistoryError.historyTooLarge
        }
        try data.write(to: url, options: .atomic)
        #if os(iOS)
        try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.complete],
            ofItemAtPath: url.path
        )
        #endif
    }

    static func clear() throws {
        let url = try historyURL()
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    private static func historyURL() throws -> URL {
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let directory = support.appendingPathComponent("STARK/Private", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        #if os(iOS)
        try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.complete],
            ofItemAtPath: directory.path
        )
        #endif
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var mutableDirectory = directory
        try mutableDirectory.setResourceValues(values)
        return directory.appendingPathComponent("ChatHistory.json")
    }
}

enum LocalChatHistoryError: LocalizedError {
    case historyTooLarge

    var errorDescription: String? {
        "Local chat history exceeded its safe storage limit."
    }
}
