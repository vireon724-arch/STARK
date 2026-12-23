import CoreVideo
import Foundation
import ImageIO
import Vision

/// Bounded, on-device text extraction for frames supplied by an explicitly started
/// ReplayKit broadcast. This type does not capture, upload, or persist screen frames.
struct ScreenTextObservation: Equatable, Identifiable {
    let id: UUID
    let text: String
    let confidence: Float
    /// Normalized Vision coordinates (origin at bottom-left).
    let boundingBox: CGRect
}

struct ScreenFrameAnalysis: Equatable {
    let capturedAt: Date
    let observations: [ScreenTextObservation]
}

/// First processing stage for Live Screen Understanding.
/// The Broadcast Upload Extension will pass frames to this analyzer in a later step.
final class ScreenFrameAnalyzer {
    private let minimumInterval: TimeInterval
    private let maximumObservations: Int
    private let maximumCharactersPerLine: Int
    private var lastProcessedAt: Date?

    init(
        maximumFramesPerSecond: Double = 1,
        maximumObservations: Int = 100,
        maximumCharactersPerLine: Int = 512
    ) {
        let safeFPS = min(max(maximumFramesPerSecond, 0.2), 2.0)
        self.minimumInterval = 1.0 / safeFPS
        self.maximumObservations = min(max(maximumObservations, 1), 100)
        self.maximumCharactersPerLine = min(max(maximumCharactersPerLine, 32), 512)
    }

    /// Returns nil when the frame is intentionally skipped by the processing throttle.
    /// Pixel buffers are processed in memory and are not retained after this call.
    func analyze(
        pixelBuffer: CVPixelBuffer,
        capturedAt: Date = Date()
    ) throws -> ScreenFrameAnalysis? {
        if let lastProcessedAt,
           capturedAt.timeIntervalSince(lastProcessedAt) < minimumInterval {
            return nil
        }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.minimumTextHeight = 0.012

        let handler = VNImageRequestHandler(
            cvPixelBuffer: pixelBuffer,
            orientation: CGImagePropertyOrientation.up,
            options: [:]
        )
        try handler.perform([request])
        lastProcessedAt = capturedAt

        let items = (request.results ?? [])
            .compactMap { observation -> ScreenTextObservation? in
                guard let candidate = observation.topCandidates(1).first else {
                    return nil
                }
                let text = String(candidate.string.prefix(maximumCharactersPerLine))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { return nil }
                return ScreenTextObservation(
                    id: UUID(),
                    text: text,
                    confidence: candidate.confidence,
                    boundingBox: observation.boundingBox
                )
            }
            .sorted {
                if abs($0.boundingBox.maxY - $1.boundingBox.maxY) > 0.015 {
                    return $0.boundingBox.maxY > $1.boundingBox.maxY
                }
                return $0.boundingBox.minX < $1.boundingBox.minX
            }
            .prefix(maximumObservations)

        return ScreenFrameAnalysis(
            capturedAt: capturedAt,
            observations: Array(items)
        )
    }
}
