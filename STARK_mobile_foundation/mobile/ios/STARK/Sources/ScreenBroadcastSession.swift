import Combine
import Foundation

struct ScreenTextRegion: Decodable, Identifiable {
    let text: String
    let x: Double
    let y: Double
    let width: Double
    let height: Double
    let confidence: Double

    var id: String {
        "\(text)|\(x)|\(y)|\(width)|\(height)"
    }
}

@MainActor
final class ScreenBroadcastSession: ObservableObject {
    @Published private(set) var status = "Screen sharing is off"
    @Published private(set) var latestText = ""
    @Published private(set) var regions: [ScreenTextRegion] = []
    @Published private(set) var lastFrameAt: Date?

    private struct OCRSnapshot: Decodable {
        let version: Int
        let capturedAt: TimeInterval
        let regions: [ScreenTextRegion]
    }

    private let appGroup = "group.com.vireonlabs.stark"
    private let snapshotName = "latest-screen-context.json"
    private var timer: Timer?
    private var lastModifiedAt: Date?

    func startMonitoring() {
        guard timer == nil else { return }
        status = "Waiting for the system broadcast to start…"
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.readLatestSnapshotIfChanged() }
        }
        if let timer { RunLoop.main.add(timer, forMode: .common) }
    }

    func stopMonitoring() {
        timer?.invalidate()
        timer = nil
        status = "Screen sharing monitor stopped"
        lastModifiedAt = nil
        lastFrameAt = nil
        regions = []
        latestText = ""
    }

    private func readLatestSnapshotIfChanged() {
        guard let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroup
        ) else {
            status = "App Group is unavailable. Check signing and App Group capability."
            return
        }
        let url = container.appendingPathComponent(snapshotName)
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let modified = attributes[.modificationDate] as? Date,
              modified != lastModifiedAt,
              let size = attributes[.size] as? NSNumber,
              size.intValue <= 8_192,
              let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let snapshot = try? JSONDecoder().decode(OCRSnapshot.self, from: data),
              snapshot.version == 1,
              snapshot.capturedAt > 0,
              snapshot.capturedAt <= Date().timeIntervalSince1970 + 5 else {
            if let lastFrameAt, Date().timeIntervalSince(lastFrameAt) > 3 {
                latestText = ""
                regions = []
                status = "No recent screen frames · broadcast may have stopped"
                self.lastFrameAt = nil
                lastModifiedAt = nil
            }
            return
        }

        lastModifiedAt = modified
        regions = Array(snapshot.regions.filter { region in
            region.x.isFinite && region.y.isFinite &&
            region.width.isFinite && region.height.isFinite &&
            region.confidence.isFinite &&
            region.x >= 0 && region.y >= 0 &&
            region.width > 0 && region.height > 0 &&
            region.x + region.width <= 1.001 &&
            region.y + region.height <= 1.001 &&
            region.confidence >= 0 && region.confidence <= 1 &&
            region.text.count <= 320
        }.prefix(32))
        latestText = String(regions.map(\.text).joined(separator: "\n").prefix(4_000))
        lastFrameAt = Date(timeIntervalSince1970: snapshot.capturedAt)
        status = regions.isEmpty
            ? "Screen broadcast active · no readable text in latest frame"
            : "Screen broadcast active · \(regions.count) located text regions"
    }
}
