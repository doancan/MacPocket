import AVFoundation
import CoreMedia
import MacPocketCore

/// Writes a screen recording from captured sample buffers into a movie file, leaving out the time it was paused.
///
/// Everything happens on `queue`, which is also the queue ScreenCaptureKit delivers samples on, so samples, pauses
/// and the finish are handled in the order they happen. The writer knows nothing about ScreenCaptureKit: its stream
/// output (`ScreenRecordingStreamOutput`) hands it samples, and tests hand it synthetic ones.
final class ScreenRecordingWriter: @unchecked Sendable {
    enum Track: Sendable { case video, systemAudio, microphone }

    enum Failure: Error, LocalizedError, Equatable {
        case nothingRecorded
        /// AVFoundation stopped answering while the file was being closed.
        case notClosed
        /// Writing failed for `reason`, but what was written before it plays and is kept.
        case cutShort(reason: String)

        var errorDescription: String? {
            switch self {
            case .nothingRecorded: String(localized: "Kayıtta görüntü yok.")
            case .notClosed: String(localized: "Kayıt dosyası kapanmadan kayıt bitti; dosya eksik olabilir.")
            case .cutShort(let reason): String(localized: "\(reason). Kayıt yarıda kesildi; son saniyeleri dışında dosyada.")
            }
        }
    }

    let queue = DispatchQueue(label: "MacPocket.screenRecording.writer", qos: .userInitiated)
    let url: URL
    private let writer: AVAssetWriter
    private let video: AVAssetWriterInput
    private let systemAudio: AVAssetWriterInput?
    private let microphone: AVAssetWriterInput?
    private let failed: @Sendable (String) -> Void
    private let frameLength: CMTime
    /// Only in a live capture does sound that is ahead of the picture mean that the picture stands still.
    private let realTime: Bool
    /// How long closing the file may go without writing a byte before it is given up.
    static let stallLimit = Duration.seconds(20)

    /// The file is written in pieces of this length that each play on their own, so a full disk, a crash or a power
    /// cut costs the last piece and not the recording. Closing the file makes it one ordinary movie.
    private static let pieceLength = CMTime(value: 10, timescale: 1)
    /// A piece is only written once every track has gone past it, and a capture sends no frame while the picture stands
    /// still. After this long the last frame is written again, so the sound is not held back.
    private static let longestStill = CMTime(value: 5, timescale: 1)
    /// How far behind the sound a repeated frame goes: the next real frame may arrive a little after the sound.
    private static let repeatedFrameDelay = CMTime(value: 1, timescale: 1)
    /// A sound track that delivers nothing (a microphone that was unplugged, say) holds the pieces back too. After
    /// this long silence is written in its place, up to `silenceDelay` before the newest sample: its next real sample
    /// may still be on the way.
    private static let longestSoundGap = CMTime(value: 5, timescale: 1)
    private static let silenceDelay = CMTime(value: 1, timescale: 1)
    /// The encoder puts sound samples one after the other, whatever small gaps or overlaps their times have, and those
    /// add up. Once the sound in the file is this far behind the capture's clock silence makes up for it, and once it is
    /// this far ahead a sample is left out.
    private static let largestSoundDrift = CMTime(value: 1, timescale: 20)

    // Touched only on `queue`.
    private var timeline = RecordingPauseTimeline()
    /// The file time of the first frame; nil until a frame arrives. Sound before it has no picture to go with.
    private var sessionStart: CMTime?
    /// Where the last written sample ends in file time, for a stop that names no time.
    private var lastSampleEnd: CMTime?
    /// The last written frame, at its file time. ScreenCaptureKit sends no frames while the screen doesn't change.
    private var lastFrame: CMSampleBuffer?
    /// Where the sound written into each track ends, in file time, silence included.
    private var soundEnds: [Track: CMTime] = [:]
    private let systemAudioFormat = ScreenRecordingSoundFormat(), microphoneFormat = ScreenRecordingSoundFormat()
    /// When the last frame that came from the capture is shown; `lastFrame` may be a later repeat of it.
    private var capturedFrameTime: CMTime?
    private var failure: (any Error)?
    private var result: Result<Void, any Error>?
    private var waitingForResult: [@Sendable (Result<Void, any Error>) -> Void] = []
    /// Samples the encoder wasn't ready for; real-time capture drops them instead of falling behind.
    private(set) var droppedSamples = 0

    /// `failed` is called once, on `queue`, when writing fails during the recording. A capture delivers samples in
    /// real time and a sample the encoder can't take yet is dropped; tests write faster than real time, pass
    /// `realTime: false` and hand samples over with `feed`.
    init(url: URL, codec: ScreenRecordingSettings.Codec, width: Int, height: Int, framesPerSecond: Int,
         systemAudio: Bool, microphone: Bool, realTime: Bool = true, failed: @escaping @Sendable (String) -> Void) throws {
        self.url = url
        self.failed = failed
        self.realTime = realTime
        frameLength = CMTime(value: 1, timescale: CMTimeScale(max(1, framesPerSecond)))
        writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        writer.movieFragmentInterval = Self.pieceLength
        video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: codec == .hevc ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: codec.averageBitRate(width: width, height: height, framesPerSecond: framesPerSecond),
                AVVideoExpectedSourceFrameRateKey: framesPerSecond,
                // Frames are encoded as they come, without holding them back to reorder: a live capture can't wait.
                AVVideoAllowFrameReorderingKey: false,
            ],
        ])
        self.systemAudio = systemAudio ? Self.audioInput() : nil
        self.microphone = microphone ? Self.audioInput() : nil
        for input in [video, self.systemAudio, self.microphone].compactMap({ $0 }) {
            input.expectsMediaDataInRealTime = realTime
            guard writer.canAdd(input) else { throw CocoaError(.fileWriteUnknown) }
            writer.add(input)
        }
    }

    /// AAC at 48 kHz, two channels: what the recording output used for system sound and the microphone.
    private static func audioInput() -> AVAssetWriterInput {
        AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 128_000,
        ])
    }

    /// Call on `queue`.
    func append(_ sample: CMSampleBuffer, to track: Track) {
        dispatchPrecondition(condition: .onQueue(queue))
        // A sample can still arrive after the stop, when the stream takes long to end; the tracks are closed by then.
        guard result == nil, waitingForResult.isEmpty, failure == nil, sample.isValid,
              let time = timeline.outputTime(start: sample.presentationTimeStamp, duration: sample.duration) else { return }
        switch track {
        case .video:
            if sessionStart == nil {
                guard writer.startWriting() else { return fail(writer.error) }
                writer.startSession(atSourceTime: time)
                sessionStart = time
            }
            // The same picture was already written again after this moment; going back in time would end the file.
            if let lastFrame, let capturedFrameTime, time > capturedFrameTime, time <= lastFrame.presentationTimeStamp { return }
        case .systemAudio, .microphone:
            guard let sessionStart, time >= sessionStart else { return }
            // Silence was already written over this moment, or the sound's clock is faster than the capture's.
            if realTime, let end = soundEnds[track], end - time > Self.largestSoundDrift { return }
            if realTime, let lastFrame, time - lastFrame.presentationTimeStamp > Self.longestStill {
                repeatLastFrame(at: time - Self.repeatedFrameDelay)
            }
        }
        // A writer that failed by itself takes no more samples, which would look like an encoder falling behind.
        guard writer.status != .failed else { return fail(writer.error) }
        if realTime {
            fillSilentTracks(until: time)
            if let end = soundEnds[track], time - end > Self.largestSoundDrift { writeSilence(into: track, from: end, until: time) }
        }
        guard failure == nil, let input = input(for: track) else { return }
        guard input.isReadyForMoreMediaData else {
            droppedSamples += 1
            return
        }
        // Sound goes right after what its track already has.
        let start = realTime ? soundEnds[track] ?? time : time
        let offset = sample.presentationTimeStamp - start
        let retimed: CMSampleBuffer
        do {
            let moved = offset == .zero ? sample : try Self.retimed(sample, earlierBy: offset)
            guard let matching = try matching(moved, on: track) else { return }
            retimed = matching
        } catch {
            return fail(error)
        }
        guard input.append(retimed) else { return fail(writer.error) }
        if track == .video {
            lastFrame = retimed
            capturedFrameTime = time
        }
        let end = time + (sample.duration.isNumeric ? sample.duration : .zero)
        if track != .video { soundEnds[track] = start + (retimed.duration.isNumeric ? retimed.duration : .zero) }
        lastSampleEnd = lastSampleEnd.map { max($0, end) } ?? end
    }

    /// Whether writing already failed, for a capture that has just started.
    func hasFailed() async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: self.failure != nil) }
        }
    }

    /// `time` is on the capture clock, the host time clock that stamps the samples.
    func pause(at time: CMTime) {
        queue.async { self.timeline.pause(at: time) }
    }

    func resume(at time: CMTime) {
        queue.async { self.timeline.resume(at: time) }
    }

    /// Closes the file. `stoppedAt` is on the capture clock; nil ends the file after the last sample, for a stream
    /// that macOS stopped. Every later call gets the same result. Always returns: an encoder or a disk that stops
    /// answering ends in `Failure.notClosed`, and the file is left as it is. When writing failed, what already plays is
    /// kept (`Failure.cutShort`) and anything else is removed.
    func finish(stoppedAt: CMTime?, pause: (@Sendable () async throws -> Void)? = nil) async -> Result<Void, any Error> {
        do {
            let (result, plays) = try await withStallLimit(Self.stallLimit, pause: pause,
                                                           progress: { [url] in FileManager.default.writtenSize(of: url) }) {
                let result = await withCheckedContinuation { continuation in
                    self.queue.async { self.finish(stoppedAt: stoppedAt) { continuation.resume(returning: $0) } }
                }
                guard case .failure(let error) = result, !(error is Failure) else { return (result, true) }
                return (result, await Self.plays(self.url))
            }
            guard case .failure(let error) = result, !(error is Failure) else { return result }
            // Only here, where the answer came in time: after `notClosed` the file belongs to the caller.
            return .failure(keepPlayablePart(after: error, plays: plays))
        } catch {
            return .failure(Failure.notClosed)
        }
    }

    private func finish(stoppedAt: CMTime?, then reply: @escaping @Sendable (Result<Void, any Error>) -> Void) {
        if let result { return reply(result) }
        waitingForResult.append(reply)
        guard waitingForResult.count == 1 else { return }
        // The writer can also fail by itself, after the last sample it took.
        if let failure = failure ?? (writer.status == .failed ? writer.error ?? CocoaError(.fileWriteUnknown) : nil) {
            guard writer.status == .writing else { return complete(.failure(failure)) }
            // A sample was refused before the writer saw it: the file can still be closed.
            return writer.finishWriting { [self] in queue.async { self.complete(.failure(failure)) } }
        }
        guard let sessionStart else {
            // No frame ever came: the writer never started and there is no file.
            return complete(.failure(Failure.nothingRecorded))
        }
        let requestedEnd = stoppedAt.map { timeline.outputEnd(stoppedAt: $0) } ?? lastSampleEnd ?? sessionStart
        // A file needs some length; a stop in the same instant as the first frame shows that frame briefly.
        let end = max(requestedEnd, sessionStart + CMTime(value: 1, timescale: 60))
        holdLastFrame(until: end)
        writer.endSession(atSourceTime: end)
        for input in [video, systemAudio, microphone].compactMap({ $0 }) { input.markAsFinished() }
        writer.finishWriting { [self] in
            queue.async {
                self.complete(self.writer.status == .completed ? .success(()) : .failure(self.writer.error ?? CocoaError(.fileWriteUnknown)))
            }
        }
    }

    /// Keeps the file writing left behind if it plays, and removes it if it doesn't.
    private func keepPlayablePart(after error: any Error, plays: Bool) -> any Error {
        guard plays else {
            try? FileManager.default.removeItem(at: url)
            return error
        }
        // The sentence it goes into adds its own full stop.
        return Failure.cutShort(reason: error.localizedDescription.trimmingCharacters(in: CharacterSet(charactersIn: ". ")))
    }

    private static func plays(_ file: URL) async -> Bool {
        let asset = AVURLAsset(url: file)
        guard let picture = try? await asset.loadTracks(withMediaType: .video).first,
              let length = try? await picture.load(.timeRange).duration, length > .zero else { return false }
        return (try? await asset.load(.isPlayable)) ?? false
    }

    /// Shows the last frame again just before `end`: a track ends with its last sample, so the time the screen stood
    /// still before the stop would be missing from the file.
    private func holdLastFrame(until end: CMTime) {
        repeatLastFrame(at: end - frameLength)
    }

    private func repeatLastFrame(at time: CMTime) {
        guard let frame = lastFrame, time > frame.presentationTimeStamp, video.isReadyForMoreMediaData,
              let held = try? Self.retimed(frame, earlierBy: frame.presentationTimeStamp - time), video.append(held) else { return }
        lastFrame = held
    }

    /// Writes silence into every sound track that is far behind `time`. When the encoder can't take it all now, the next
    /// sample goes on with it.
    private func fillSilentTracks(until time: CMTime) {
        guard let sessionStart else { return }
        for track in [Track.systemAudio, .microphone] {
            let end = soundEnds[track] ?? sessionStart
            if time - end > Self.longestSoundGap { writeSilence(into: track, from: end, until: time - Self.silenceDelay) }
        }
    }

    private func writeSilence(into track: Track, from start: CMTime, until end: CMTime) {
        guard failure == nil, let input = input(for: track) else { return }
        var time = start
        while time < end, input.isReadyForMoreMediaData {
            do {
                let silence = try Self.silence(at: time, atMost: end - time)
                let matching = try matching(silence, on: track)
                if let matching, !input.append(matching) { return fail(writer.error) }
                time = time + (matching ?? silence).duration
                soundEnds[track] = time
            } catch {
                return fail(error)
            }
        }
    }

    /// `sample` in the format its track already has.
    private func matching(_ sample: CMSampleBuffer, on track: Track) throws -> CMSampleBuffer? {
        switch track {
        case .video: sample
        case .systemAudio: try systemAudioFormat.matching(sample)
        case .microphone: try microphoneFormat.matching(sample)
        }
    }

    /// A tenth of a second without sound, or `length` when that is shorter. In the encoder's two channels: it can be a
    /// track's first sample, whose format the sound that follows is converted to.
    private static func silence(at time: CMTime, atMost length: CMTime) throws -> CMSampleBuffer {
        let rate = 48_000, frames = min(rate / 10, max(1, Int(length.seconds * Double(rate)))), channels = 2, bytesPerFrame = channels * MemoryLayout<Float>.size
        let format = try CMAudioFormatDescription(audioStreamBasicDescription: AudioStreamBasicDescription(
            mSampleRate: Float64(rate), mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: UInt32(bytesPerFrame), mFramesPerPacket: 1, mBytesPerFrame: UInt32(bytesPerFrame), mChannelsPerFrame: UInt32(channels),
            mBitsPerChannel: 32, mReserved: 0))
        let data = try CMBlockBuffer(length: frames * bytesPerFrame)
        try data.fillDataBytes(with: 0)
        return try CMSampleBuffer(dataBuffer: data, formatDescription: format, numSamples: frames, presentationTimeStamp: time, packetDescriptions: [])
    }

    private func complete(_ result: Result<Void, any Error>) {
        self.result = result
        let waiting = waitingForResult
        waitingForResult = []
        waiting.forEach { $0(result) }
    }

    private func fail(_ error: (any Error)?) {
        guard failure == nil else { return }
        // AVAssetWriter reports nil only when it was used wrongly; still a failure the person must hear about.
        let error = error ?? CocoaError(.fileWriteUnknown)
        failure = error
        failed(error.localizedDescription)
    }

    /// Appends samples from `next` to `track` whenever its encoder can take more, on `queue`, until `next` returns
    /// nil; then calls `done`. For writing faster than real time, as tests do: each track goes at its own pace, as
    /// AVAssetWriter needs to interleave them.
    func feed(_ track: Track, from next: @escaping @Sendable () -> CMSampleBuffer?, done: @escaping @Sendable () -> Void) {
        guard let input = input(for: track) else { return done() }
        let fed = FeedState()
        input.requestMediaDataWhenReady(on: queue) { [self] in
            guard !fed.ended, let input = self.input(for: track) else { return }
            while input.isReadyForMoreMediaData {
                guard let sample = next() else {
                    fed.ended = true
                    // Without this AVFoundation asks again at once, over and over, and on a busy or small machine
                    // the other tracks never get their turn on `queue`.
                    input.markAsFinished()
                    return done()
                }
                append(sample, to: track)
            }
        }
    }

    /// Touched only on `queue`.
    private final class FeedState: @unchecked Sendable {
        var ended = false
    }

    private func input(for track: Track) -> AVAssetWriterInput? {
        switch track {
        case .video: video
        case .systemAudio: systemAudio
        case .microphone: microphone
        }
    }

    /// The same sample, `offset` earlier: the time it was paused before it was captured.
    static func retimed(_ sample: CMSampleBuffer, earlierBy offset: CMTime) throws -> CMSampleBuffer {
        let shifted = try sample.sampleTimingInfos().map { timing in
            var timing = timing
            timing.presentationTimeStamp = timing.presentationTimeStamp - offset
            if timing.decodeTimeStamp.isNumeric { timing.decodeTimeStamp = timing.decodeTimeStamp - offset }
            return timing
        }
        return try CMSampleBuffer(copying: sample, withNewTiming: shifted)
    }
}
