import CoreMedia
import CoreVideo
import Foundation
import ReplayKit
import Vision

/// Receives only the system-approved ReplayKit broadcast stream.
/// OCR is performed on-device in the extension; only bounded text is shared
/// with the containing app. Screen images are never written to disk or uploaded.
final class SampleHandler: RPBroadcastSampleHandler {
    private let appGroup = "group.com.vireonlabs.stark"
    private let textName = "latest-screen-text.txt"
    private var lastFrameAt = Date.distantPast
    private let frameInterval: TimeInterval = 1.0
    private let maximumCharacters = 4_000

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        lastFrameAt = .distantPast
        clearPreviousText()
    }

    override func broadcastPaused() {}

    override func broadcastResumed() {
        lastFrameAt = .distantPast
    }

    override func broadcastFinished() {
        clearPreviousText()
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer,
                                      with sampleBufferType: RPSampleBufferType) {
        guard sampleBufferType == .video else { return }
        let now = Date()
        guard now.timeIntervalSince(lastFrameAt) >= frameInterval,
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer),
              let container = FileManager.default.containerURL(
                forSecurityApplicationGroupIdentifier: appGroup
              ) else { return }

        do {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            request.minimumTextHeight = 0.012
            try VNImageRequestHandler(cvPixelBuffer: pixelBuffer, options: [:]).perform([request])
            let lines = (request.results ?? []).compactMap {
                $0.topCandidates(1).first?.string
            }
            let text = String(lines.joined(separator: "\n").prefix(maximumCharacters))
            let destination = container.appendingPathComponent(textName)
            try Data(text.utf8).write(to: destination, options: .atomic)
            lastFrameAt = now
        } catch {
            // A transient frame or shared-container failure is non-fatal; next frame retries.
        }
    }

    private func clearPreviousText() {
        guard let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroup
        ) else { return }
        try? FileManager.default.removeItem(at: container.appendingPathComponent(textName))
    }
}
