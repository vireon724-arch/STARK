import CoreMedia
import CoreVideo
import Foundation
import ReplayKit
import Vision

/// Receives only the system-approved ReplayKit broadcast stream.
/// OCR is performed on-device; only bounded text and normalized geometry
/// are shared with the containing app. Screen images are never persisted or uploaded.
final class SampleHandler: RPBroadcastSampleHandler {
    private let appGroup = "group.com.vireonlabs.stark"
    private let snapshotName = "latest-screen-context.json"
    private var lastFrameAt = Date.distantPast
    private let frameInterval: TimeInterval = 1.0
    private let maximumCharacters = 4_000
    private let maximumRegions = 32
    private let maximumPayloadBytes = 8_192

    private struct OCRRegion: Codable {
        let text: String
        let x: Double
        let y: Double
        let width: Double
        let height: Double
        let confidence: Double
    }

    private struct OCRSnapshot: Codable {
        let version: Int
        let capturedAt: TimeInterval
        let regions: [OCRRegion]
    }

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        lastFrameAt = .distantPast
        clearPreviousSnapshot()
    }

    override func broadcastPaused() {}

    override func broadcastResumed() {
        lastFrameAt = .distantPast
    }

    override func broadcastFinished() {
        clearPreviousSnapshot()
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

            let observations = (request.results ?? []).sorted {
                if abs($0.boundingBox.midY - $1.boundingBox.midY) > 0.012 {
                    return $0.boundingBox.midY > $1.boundingBox.midY
                }
                return $0.boundingBox.minX < $1.boundingBox.minX
            }

            var remainingCharacters = maximumCharacters
            var regions: [OCRRegion] = []
            for observation in observations.prefix(maximumRegions) {
                guard let candidate = observation.topCandidates(1).first,
                      remainingCharacters > 0 else { continue }
                let text = String(candidate.string.prefix(remainingCharacters))
                guard !text.isEmpty else { continue }
                remainingCharacters -= text.count
                let rect = observation.boundingBox
                regions.append(OCRRegion(
                    text: text,
                    x: Double(rect.minX),
                    y: Double(rect.minY),
                    width: Double(rect.width),
                    height: Double(rect.height),
                    confidence: Double(candidate.confidence)
                ))
            }

            let snapshot = OCRSnapshot(
                version: 1,
                capturedAt: now.timeIntervalSince1970,
                regions: regions
            )
            let encoder = JSONEncoder()
            var payload = try encoder.encode(snapshot)
            while payload.count > maximumPayloadBytes && !regions.isEmpty {
                regions.removeLast()
                payload = try encoder.encode(OCRSnapshot(
                    version: 1,
                    capturedAt: now.timeIntervalSince1970,
                    regions: regions
                ))
            }
            guard payload.count <= maximumPayloadBytes else { return }
            let destination = container.appendingPathComponent(snapshotName)
            try payload.write(to: destination, options: .atomic)
            lastFrameAt = now
        } catch {
            // A transient frame or shared-container failure is non-fatal; next frame retries.
        }
    }

    private func clearPreviousSnapshot() {
        guard let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroup
        ) else { return }
        try? FileManager.default.removeItem(at: container.appendingPathComponent(snapshotName))
    }
}
