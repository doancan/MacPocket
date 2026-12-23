import AVFoundation
import Synchronization

/// Mixes a recording's system sound and microphone tracks into one, copying the picture as it is.
///
/// The writer records them as separate tracks. QuickTime plays both, but many players and upload sites play only
/// the first sound track, so the voice would be lost there; the recording output this replaced also mixed them.
enum ScreenRecordingAudioMixdown {
    /// How long mixing may go without copying a sample or writing a byte before it is given up.
    static let stallLimit = Duration.seconds(20)

    /// Rewrites `file` in place when it has more than one sound track; otherwise leaves it alone. On failure, or when
    /// mixing stops making progress, `file` is unchanged. Tests pass `pause` (see `withStallLimit`) and `started`,
    /// which runs before the first sample is copied.
    static func mixSoundTracks(of file: URL, pause: (@Sendable () async throws -> Void)? = nil,
                               started: @escaping @Sendable () async -> Void = {}) async throws {
        let mixed = file.deletingLastPathComponent()
            .appendingPathComponent(".\(file.deletingPathExtension().lastPathComponent) mixing \(UUID().uuidString).mov")
        let copied = ProgressCount()
        let hasMixed = try await withStallLimit(stallLimit, pause: pause,
                                                progress: { copied.count + FileManager.default.writtenSize(of: mixed) }) {
            do {
                let asset = AVURLAsset(url: file)
                let soundTracks = try await asset.loadTracks(withMediaType: .audio)
                guard soundTracks.count > 1, let pictureTrack = try await asset.loadTracks(withMediaType: .video).first else { return false }
                await started()
                try Task.checkCancellation()
                try await write(picture: pictureTrack, sound: soundTracks, of: asset, to: mixed, copied: copied)
                // Given up on meanwhile: nobody will use the file.
                try Task.checkCancellation()
                return true
            } catch {
                try? FileManager.default.removeItem(at: mixed)
                throw error
            }
        }
        guard hasMixed else { return }
        do {
            // Only here, after the mixing is known to be complete and in time, does the recording itself change.
            _ = try FileManager.default.replaceItemAt(file, withItemAt: mixed)
        } catch {
            try? FileManager.default.removeItem(at: mixed)
            throw error
        }
    }

    private static func write(picture: AVAssetTrack, sound: [AVAssetTrack], of asset: AVAsset, to destination: URL,
                              copied: ProgressCount) async throws {
        let reader = try AVAssetReader(asset: asset)
        let pictureOutput = AVAssetReaderTrackOutput(track: picture, outputSettings: nil)
        let soundOutput = AVAssetReaderAudioMixOutput(audioTracks: sound, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false,
        ])
        for output in [pictureOutput, soundOutput] as [AVAssetReaderOutput] {
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output) else { throw CocoaError(.fileReadUnknown) }
            reader.add(output)
        }
        let writer = try AVAssetWriter(outputURL: destination, fileType: .mov)
        let formatHint = try await picture.load(.formatDescriptions).first
        let pictureInput = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: formatHint)
        pictureInput.transform = try await picture.load(.preferredTransform)
        let soundInput = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 128_000,
        ])
        for input in [pictureInput, soundInput] {
            guard writer.canAdd(input) else { throw CocoaError(.fileWriteUnknown) }
            writer.add(input)
        }
        guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadUnknown) }
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)

        let copy = TrackCopy(reader: reader, writer: writer, pairs: [(pictureOutput, pictureInput), (soundOutput, soundInput)], copied: copied)
        await copy.run()
        await copy.drain()
        guard !Task.isCancelled, reader.status == .completed, writer.status == .writing else {
            let error: any Error = Task.isCancelled ? CancellationError() : reader.error ?? writer.error ?? CocoaError(.fileWriteUnknown)
            reader.cancelReading()
            writer.cancelWriting()
            throw error
        }
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    }

    /// Copies samples from each reader output to its writer input whenever the input can take more, all tracks at
    /// once, as an interleaved movie needs. AVFoundation stops asking for samples when the writer fails, so one
    /// track's failure or a cancelled task ends the copy for all of them instead of waiting for the others.
    private final class TrackCopy: @unchecked Sendable {
        private struct State {
            var ended = false
            var unfinishedTracks: Int
            var waiting: CheckedContinuation<Void, Never>?
        }

        private let reader: AVAssetReader
        private let writer: AVAssetWriter
        private let pairs: [(output: AVAssetReaderOutput, input: AVAssetWriterInput)]
        private let queues: [DispatchQueue]
        private let copied: ProgressCount
        private let state: Mutex<State>

        init(reader: AVAssetReader, writer: AVAssetWriter, pairs: [(output: AVAssetReaderOutput, input: AVAssetWriterInput)],
             copied: ProgressCount) {
            self.reader = reader
            self.writer = writer
            self.pairs = pairs
            self.copied = copied
            queues = pairs.indices.map { DispatchQueue(label: "MacPocket.screenRecording.mixdown.\($0)") }
            state = Mutex(State(unfinishedTracks: pairs.count))
        }

        /// Returns when every track is copied, or at once when one fails or the task is cancelled.
        func run() async {
            await withTaskCancellationHandler {
                await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                    let ended = state.withLock { state in
                        if !state.ended { state.waiting = done }
                        return state.ended
                    }
                    guard !ended else { return done.resume() }
                    for index in pairs.indices {
                        pairs[index].input.requestMediaDataWhenReady(on: queues[index]) { [self] in copySamples(of: index) }
                    }
                }
            } onCancel: {
                // Also frees a track that is waiting inside the reader.
                reader.cancelReading()
                end()
            }
        }

        /// Waits for a copy that is under way on a track's queue, so the writer isn't closed under it.
        func drain() async {
            for queue in queues {
                await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in queue.async { done.resume() } }
            }
        }

        private func copySamples(of index: Int) {
            let pair = pairs[index]
            while pair.input.isReadyForMoreMediaData {
                guard !state.withLock({ $0.ended }), reader.status == .reading, let sample = pair.output.copyNextSampleBuffer() else {
                    // Always marked, or AVFoundation would keep asking for more and hold up the other track.
                    pair.input.markAsFinished()
                    return trackEnded()
                }
                guard pair.input.append(sample) else {
                    pair.input.markAsFinished()
                    return end()
                }
                copied.add()
            }
            if writer.status == .failed { end() }
        }

        private func trackEnded() {
            let isLast = state.withLock { state in
                state.unfinishedTracks -= 1
                return state.unfinishedTracks == 0
            }
            if isLast || reader.status == .failed { end() }
        }

        private func end() {
            let waiting = state.withLock { state in
                state.ended = true
                defer { state.waiting = nil }
                return state.waiting
            }
            waiting?.resume()
        }
    }
}
