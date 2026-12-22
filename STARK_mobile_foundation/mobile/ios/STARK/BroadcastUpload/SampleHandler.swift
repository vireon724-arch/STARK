import CoreImage
import CoreMedia
import Foundation
import ReplayKit
import UIKit

/// Receives only the system-approved ReplayKit broadcast stream.
/// Publishes a bounded, low-rate JPEG snapshot into the app-group container.
final class SampleHandler: RPBroadcastSampleHandler {
    private let appGroup = "group.com.vireonlabs.stark"
    private let frameName = "latest-screen-frame.jpg"
    private let context = CIContext(options: [.cacheIntermediates: false])
    private var lastFrameAt = Date.distantPast
    private let frameInterval: TimeInterval = 1.0

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        lastFrameAt = .distantPast
        removePreviousFrame()
    }

    override func broadcastPaused() {
        // Do not publish frames while the system broadcast is paused.
    }

    override func broadcastResumed() {
        lastFrameAt = .distantPast
    }

    override func broadcastFinished() {
        removePreviousFrame()
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer,
                                      with sampleBufferType: RPSampleBufferType) {
        guard sampleBufferType == .video else { return }
        let now = Date()
        guard now.timeIntervalSince(lastFrameAt) >= frameInterval else { return }
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer),
              let container = FileManager.default.containerURL(
                forSecurityApplicationGroupIdentifier: appGroup
              ) else { return }

        let image = CIImage(cvPixelBuffer: pixelBuffer)
        let extent = image.extent.integral
        guard extent.width > 0, extent.height > 0 else { return }
        let scale = min(1.0, 1024.0 / max(extent.width, extent.height))
        let resized = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let cgImage = context.createCGImage(resized, from: resized.extent),
              let data = UIImage(cgImage: cgImage).jpegData(compressionQuality: 0.48),
              data.count <= 1_500_000 else { return }

        let destination = container.appendingPathComponent(frameName)
        do {
            try data.write(to: destination, options: .atomic)
            lastFrameAt = now
        } catch {
            // A transient shared-container write failure is non-fatal; next frame retries.
        }
    }

    private func removePreviousFrame() {
        guard let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroup
        ) else { return }
        try? FileManager.default.removeItem(at: container.appendingPathComponent(frameName))
    }
}
