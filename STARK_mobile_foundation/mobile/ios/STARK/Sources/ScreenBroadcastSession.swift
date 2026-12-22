import Combine
import Foundation
import Vision
import UIKit

@MainActor
final class ScreenBroadcastSession: ObservableObject {
    @Published private(set) var status = "Screen sharing is off"
    @Published private(set) var latestText = ""
    @Published private(set) var lastFrameAt: Date?

    private let appGroup = "group.com.vireonlabs.stark"
    private let frameName = "latest-screen-frame.jpg"
    private var timer: Timer?
    private var lastModifiedAt: Date?

    func startMonitoring() {
        guard timer == nil else { return }
        status = "Waiting for the system broadcast to start…"
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.readLatestFrameIfChanged() }
        }
        if let timer { RunLoop.main.add(timer, forMode: .common) }
    }

    func stopMonitoring() {
        timer?.invalidate()
        timer = nil
        status = "Screen sharing monitor stopped"
        lastModifiedAt = nil
        lastFrameAt = nil
    }

    private func readLatestFrameIfChanged() {
        guard let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroup
        ) else {
            status = "App Group is unavailable. Check signing and App Group capability."
            return
        }
        let url = container.appendingPathComponent(frameName)
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let modified = attributes[.modificationDate] as? Date,
              modified != lastModifiedAt,
              let size = attributes[.size] as? NSNumber,
              size.intValue > 0, size.intValue <= 1_500_000,
              let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
            if let lastFrameAt, Date().timeIntervalSince(lastFrameAt) > 3 {
                latestText = ""
                status = "No recent screen frames · broadcast may have stopped"
                self.lastFrameAt = nil
                lastModifiedAt = nil
            }
            return
        }

        lastModifiedAt = modified
        do {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            request.minimumTextHeight = 0.012
            try VNImageRequestHandler(data: data).perform([request])
            let lines = (request.results ?? []).compactMap {
                $0.topCandidates(1).first?.string
            }
            latestText = String(lines.joined(separator: "\n").prefix(4_000))
            lastFrameAt = modified
            status = latestText.isEmpty
                ? "Screen broadcast active · no readable text in latest frame"
                : "Screen broadcast active · on-device OCR"
        } catch {
            status = "Could not analyse the latest screen frame"
        }
    }
}
