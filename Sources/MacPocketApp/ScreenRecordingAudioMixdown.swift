import AVFoundation

/// Mixes a recording's system sound and microphone tracks into one, copying the picture as it is.
///
/// The writer records them as separate tracks. QuickTime plays both, but many players and upload sites play only
/// the first sound track, so the voice would be lost there; the recording output this replaced also mixed them.
enum ScreenRecordingAudioMixdown {
    /// Rewrites `file` in place when it has more than one sound track; otherwise leaves it alone. On failure `file`
    /// is unchanged.
    static func mixSoundTracks(of file: URL) async throws {
        let asset = AVURLAsset(url: file)
        let soundTracks = try await asset.loadTracks(withMediaType: .audio)
        guard soundTracks.count > 1, let pictureTrack = try await asset.loadTracks(withMediaType: .video).first else { return }
        let mixed = file.deletingLastPathComponent()
            .appendingPathComponent(".\(file.deletingPathExtension().lastPathComponent) mixing \(UUID().uuidString).mov")
        do {
            try await write(picture: pictureTrack, sound: soundTracks, of: asset, to: mixed)
            _ = try FileManager.default.replaceItemAt(file, withItemAt: mixed)
        } catch {
            try? FileManager.default.removeItem(at: mixed)
            throw error
        }
    }

    private static func write(picture: AVAssetTrack, sound: [AVAssetTrack], of asset: AVAsset, to destination: URL) async throws {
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

        await TrackCopy(reader: reader, pairs: [(pictureOutput, pictureInput), (soundOutput, soundInput)]).run()

        if reader.status == .failed { writer.cancelWriting(); throw reader.error ?? CocoaError(.fileReadUnknown) }
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    }

    /// Copies samples from each reader output to its writer input whenever the input can take more, all tracks at
    /// once, as an interleaved movie needs.
    private final class TrackCopy: @unchecked Sendable {
        private let reader: AVAssetReader
        private let pairs: [(output: AVAssetReaderOutput, input: AVAssetWriterInput)]

        init(reader: AVAssetReader, pairs: [(output: AVAssetReaderOutput, input: AVAssetWriterInput)]) {
            self.reader = reader
            self.pairs = pairs
        }

        func run() async {
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                let group = DispatchGroup()
                for index in pairs.indices {
                    group.enter()
                    pairs[index].input.requestMediaDataWhenReady(on: DispatchQueue(label: "MacPocket.screenRecording.mixdown.\(index)")) { [self] in
                        let pair = pairs[index]
                        while pair.input.isReadyForMoreMediaData {
                            guard reader.status == .reading, let sample = pair.output.copyNextSampleBuffer(), pair.input.append(sample) else {
                                pair.input.markAsFinished()
                                group.leave()
                                return
                            }
                        }
                    }
                }
                group.notify(queue: .global()) { done.resume() }
            }
        }
    }
}
