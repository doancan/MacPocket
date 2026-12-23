import AVFoundation
import CoreGraphics
import MacPocketCore

/// Turns a finished recording into a GIF, frame by frame, following `RecordingGIFPlan`.
enum ScreenRecordingGIFExport {
    enum Failure: Error, LocalizedError {
        case noPicture

        var errorDescription: String? {
            switch self {
            case .noPicture: String(localized: "Kayıtta görüntü yok.")
            }
        }
    }

    /// How long the export may go without finishing a frame before it is given up.
    static let stallLimit = Duration.seconds(30)

    /// Writes the GIF to `destination`; on failure or cancellation nothing is left there. `progress` gets 0…1 from a
    /// background thread. Runs off the main actor.
    static func export(video: URL, to destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let asset = AVURLAsset(url: video)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw Failure.noPicture }
        // The video track's own range, so every requested moment has a frame (an audio track can run longer).
        let (range, naturalSize, transform) = try await (track.load(.timeRange), track.load(.naturalSize), track.load(.preferredTransform))
        let shown = naturalSize.applying(transform)
        guard let plan = RecordingGIFPlan.plan(duration: range.duration.seconds, videoSize: CGSize(width: abs(shown.width), height: abs(shown.height))) else {
            throw Failure.noPicture
        }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: plan.width, height: plan.height)
        // The frame on screen at the wanted moment, or one shown up to half a GIF frame before it: exact seeking is
        // much slower, and never looking ahead keeps the frames in order, so motion doesn't stutter.
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.5 / Double(RecordingGIFPlan.framesPerSecond), preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = .zero

        do {
            let writer = try RecordingGIFWriter(url: destination)
            for (index, time) in plan.frameTimes.enumerated() {
                try Task.checkCancellation()
                let image = try await generator.image(at: range.start + CMTime(seconds: time, preferredTimescale: 600)).image
                try writer.add(image, delay: plan.frameDelays[index])
                progress(Double(index + 1) / Double(plan.frameTimes.count))
            }
            try writer.finish()
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }
}
