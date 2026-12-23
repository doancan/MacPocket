import AVFoundation
import CoreMedia
import MacPocketCore
import XCTest
@testable import MacPocketApp

/// Drives the writer with synthetic frames and sound stamped like ScreenCaptureKit's (host-clock times far from 0),
/// so the timing a capture would produce is written without capturing anything.
final class ScreenRecordingWriterTests: XCTestCase {
    private var folder: URL!
    private let start = 1_000.0

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("recording-writer-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func testARecordingWithoutPausesKeepsItsLength() async throws {
        let file = try await record(seconds: 3, pauses: [], microphone: false)
        let lengths = try await trackLengths(file)
        XCTAssertEqual(lengths.video, 3, accuracy: 0.05)
        XCTAssertEqual(lengths.sound.count, 1)
        XCTAssertEqual(lengths.sound[0], 3, accuracy: 0.05)
    }

    func testAPausedSecondIsLeftOutOfPictureAndSoundAlike() async throws {
        let file = try await record(seconds: 3, pauses: [(1, 2)], microphone: false)
        let lengths = try await trackLengths(file)
        XCTAssertEqual(lengths.video, 2, accuracy: 0.05)
        XCTAssertEqual(lengths.sound[0], 2, accuracy: 0.05)
        // Picture and sound end together: within one sound buffer (about 21 ms) and the encoder's start-up samples.
        XCTAssertEqual(lengths.sound[0], lengths.video, accuracy: 0.05)
    }

    func testAStopWhilePausedEndsWhereThePauseBegan() async throws {
        let file = try await record(seconds: 3, pauses: [(1, nil)], microphone: false)
        let lengths = try await trackLengths(file)
        XCTAssertEqual(lengths.video, 1, accuracy: 0.05)
        XCTAssertEqual(lengths.sound[0], 1, accuracy: 0.05)
    }

    func testFourTwoZeroFramesAreWrittenAsWellAsBGRA() async throws {
        let file = try await record(seconds: 1, pauses: [], microphone: false, pixelFormat: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
        let lengths = try await trackLengths(file)
        XCTAssertEqual(lengths.video, 1, accuracy: 0.05)
    }

    func testSystemSoundAndMicrophoneEndUpMixedInOneTrack() async throws {
        let file = try await record(seconds: 2, pauses: [(0.5, 1)], microphone: true)
        let separate = try await trackLengths(file)
        XCTAssertEqual(separate.sound.count, 2)

        try await ScreenRecordingAudioMixdown.mixSoundTracks(of: file)

        let mixed = try await trackLengths(file)
        XCTAssertEqual(mixed.sound.count, 1)
        XCTAssertEqual(mixed.video, separate.video, accuracy: 0.02)
        XCTAssertEqual(mixed.sound[0], 1.5, accuracy: 0.05)
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0 != file.lastPathComponent }
        XCTAssertEqual(leftovers, [])
    }

    /// The microphone is unplugged, or gives nothing at all: the other tracks and the mixing must not wait for it.
    func testASoundTrackThatEndsEarlyOrStaysEmptyHoldsNothingUp() async throws {
        for microphoneBuffers in [0, 5] {
            let file = try await record(seconds: 4, pauses: [], microphone: true, microphoneBuffers: microphoneBuffers)
            try await ScreenRecordingAudioMixdown.mixSoundTracks(of: file)
            let lengths = try await trackLengths(file)
            XCTAssertEqual(lengths.video, 4, accuracy: 0.05)
            XCTAssertEqual(lengths.sound.count, 1)
            XCTAssertEqual(lengths.sound[0], 4, accuracy: 0.05)
            try FileManager.default.removeItem(at: file)
        }
    }

    /// ScreenCaptureKit sends no frames while nothing on the screen changes.
    func testAStillScreenBeforeTheStopIsStillInTheFile() async throws {
        let writer = try ScreenRecordingWriter(url: folder.appendingPathComponent("still.mov"), codec: .h264, width: 64, height: 64,
                                               framesPerSecond: 30, systemAudio: false, microphone: false) { _ in }
        let at = { (offset: Double) in CMTime(seconds: self.start + offset, preferredTimescale: 600) }
        let frames = try (0..<3).map { try Self.frame(at: at(Double($0) / 30), pixelFormat: kCVPixelFormatType_32BGRA) }
        writer.queue.sync { for frame in frames { writer.append(frame, to: .video) } }
        writer.pause(at: at(2))
        writer.resume(at: at(3))
        try await writer.finish(stoppedAt: at(4)).get()
        XCTAssertEqual(writer.droppedSamples, 0)
        let lengths = try await trackLengths(writer.url)
        XCTAssertEqual(lengths.video, 3, accuracy: 0.05)
    }

    func testMixingThatStopsMovingIsGivenUpAndBothTracksStay() async throws {
        let file = try await record(seconds: 1, pauses: [], microphone: true)
        let (never, hold) = AsyncStream<Void>.makeStream()
        defer { hold.finish() }
        do {
            // The copy never starts, as when an encoder doesn't answer; each wait for progress is over at once.
            try await ScreenRecordingAudioMixdown.mixSoundTracks(of: file, pause: { await Task.yield() }, started: { for await _ in never {} })
            XCTFail("Mixing should have been given up")
        } catch {
            XCTAssertTrue(error is StalledError, "\(error)")
        }
        let lengths = try await trackLengths(file)
        XCTAssertEqual(lengths.sound.count, 2)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [file.lastPathComponent])
    }

    /// Encoding or the disk hangs: the stop is still answered, and the file is left where it is.
    func testAFileThatNeverClosesEndsTheRecordingAnyway() async throws {
        let writer = try ScreenRecordingWriter(url: folder.appendingPathComponent("stuck.mov"), codec: .h264, width: 64, height: 64,
                                               framesPerSecond: 30, systemAudio: false, microphone: false) { _ in }
        writer.queue.suspend()
        let result = await writer.finish(stoppedAt: CMTime(seconds: start, preferredTimescale: 600), pause: { await Task.yield() })
        writer.queue.resume()
        XCTAssertThrowsError(try result.get()) { XCTAssertEqual($0 as? ScreenRecordingWriter.Failure, .notClosed) }
    }

    /// The stream can take long to end and still send samples after the stop.
    func testASampleAfterTheStopIsIgnored() async throws {
        let writer = try ScreenRecordingWriter(url: folder.appendingPathComponent("late.mov"), codec: .h264, width: 64, height: 64,
                                               framesPerSecond: 30, systemAudio: false, microphone: false) { _ in }
        let at = { (offset: Double) in CMTime(seconds: self.start + offset, preferredTimescale: 600) }
        let first = try Self.frame(at: at(0), pixelFormat: kCVPixelFormatType_32BGRA)
        let late = try Self.frame(at: at(2), pixelFormat: kCVPixelFormatType_32BGRA)
        writer.queue.sync { writer.append(first, to: .video) }
        let finished = await writer.finish(stoppedAt: at(1))
        writer.queue.sync { writer.append(late, to: .video) }
        try finished.get()
        let lengths = try await trackLengths(writer.url)
        XCTAssertEqual(lengths.video, 1, accuracy: 0.05)
    }

    func testNoFrameMeansNoRecording() async throws {
        let writer = try ScreenRecordingWriter(url: folder.appendingPathComponent("empty.mov"), codec: .h264, width: 64, height: 64,
                                               framesPerSecond: 30, systemAudio: true, microphone: false) { _ in }
        let result = await writer.finish(stoppedAt: CMTime(seconds: start + 1, preferredTimescale: 600))
        XCTAssertThrowsError(try result.get()) { XCTAssertTrue($0 is ScreenRecordingWriter.Failure) }
    }

    // MARK: - Recording synthetic samples

    /// `pauses` are seconds after the start; a nil end leaves the recording paused at the stop. `microphoneBuffers`
    /// cuts the microphone short.
    private func record(seconds: Double, pauses: [(Double, Double?)], microphone: Bool,
                        microphoneBuffers: Int = .max,
                        pixelFormat: OSType = kCVPixelFormatType_32BGRA) async throws -> URL {
        let url = folder.appendingPathComponent("recording.mov")
        let writer = try ScreenRecordingWriter(url: url, codec: .h264, width: 64, height: 64, framesPerSecond: 30,
                                               systemAudio: true, microphone: microphone, realTime: false) { _ in }
        let at = { (offset: Double) in CMTime(seconds: self.start + offset, preferredTimescale: 1_000_000_000) }
        for (pause, resume) in pauses {
            writer.pause(at: at(pause))
            if let resume { writer.resume(at: at(resume)) }
        }
        let frames = try (0..<Int(seconds * 30)).map { try Self.frame(at: at(Double($0) / 30), pixelFormat: pixelFormat) }
        let soundBuffers = try (0..<Int(seconds * 48_000 / 1_024)).map {
            try Self.sound(at: CMTime(value: CMTimeValue(self.start * 48_000) + CMTimeValue($0 * 1_024), timescale: 48_000))
        }
        // The first frame starts the file, as in a capture; then every track goes at its encoder's pace.
        writer.queue.sync { writer.append(frames[0], to: .video) }
        var tracks: [(ScreenRecordingWriter.Track, [CMSampleBuffer])] = [(.video, Array(frames.dropFirst())), (.systemAudio, soundBuffers)]
        if microphone { tracks.append((.microphone, Array(soundBuffers.prefix(microphoneBuffers)))) }
        let handedOver = ProgressCount(), feeds = tracks.map { (track: $0.0, samples: SampleQueue($0.1)) }
        try await withStallLimit(.seconds(20), progress: { handedOver.count }) {
            await withTaskGroup(of: Void.self) { group in
                for (track, samples) in feeds {
                    group.addTask {
                        await withCheckedContinuation { (fed: CheckedContinuation<Void, Never>) in
                            writer.feed(track, from: { handedOver.add(); return samples.next() }, done: { fed.resume() })
                        }
                    }
                }
            }
        }
        let result = await writer.finish(stoppedAt: at(seconds))
        try result.get()
        XCTAssertEqual(writer.droppedSamples, 0)
        return url
    }

    /// Samples handed out one at a time, on the writer's queue.
    private final class SampleQueue: @unchecked Sendable {
        private var samples: ArraySlice<CMSampleBuffer>

        init(_ samples: [CMSampleBuffer]) {
            self.samples = samples[...]
        }

        func next() -> CMSampleBuffer? { samples.popFirst() }
    }

    private func trackLengths(_ url: URL) async throws -> (video: Double, sound: [Double]) {
        let asset = AVURLAsset(url: url)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let video = try await XCTUnwrap(videoTracks.first).load(.timeRange)
        var sound: [Double] = []
        for track in try await asset.loadTracks(withMediaType: .audio) { sound.append(try await track.load(.timeRange).duration.seconds) }
        return (video.duration.seconds, sound)
    }

    private static func frame(at time: CMTime, pixelFormat: OSType) throws -> CMSampleBuffer {
        var pixels: CVPixelBuffer?
        CVPixelBufferCreate(nil, 64, 64, pixelFormat, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pixels)
        let buffer = try XCTUnwrap(pixels)
        let format = try CMVideoFormatDescription(imageBuffer: buffer)
        // ScreenCaptureKit's frames carry no duration: a frame lasts until the next one.
        return try CMSampleBuffer(imageBuffer: buffer, formatDescription: format,
                                  sampleTiming: CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: time, decodeTimeStamp: .invalid))
    }

    /// 1,024 frames of silence, 48 kHz mono float, like a capture's sound buffers.
    private static func sound(at time: CMTime) throws -> CMSampleBuffer {
        let description = AudioStreamBasicDescription(mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM,
                                                      mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
                                                      mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 1,
                                                      mBitsPerChannel: 32, mReserved: 0)
        let format = try CMAudioFormatDescription(audioStreamBasicDescription: description)
        let length = 1_024 * 4
        var block: CMBlockBuffer?
        XCTAssertEqual(CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: length, blockAllocator: nil,
                                                          customBlockSource: nil, offsetToData: 0, dataLength: length, flags: 0,
                                                          blockBufferOut: &block), noErr)
        let data = try XCTUnwrap(block)
        XCTAssertEqual(CMBlockBufferFillDataBytes(with: 0, blockBuffer: data, offsetIntoDestination: 0, dataLength: length), noErr)
        var sample: CMSampleBuffer?
        XCTAssertEqual(CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: data, formatDescription: format,
                                                                            sampleCount: 1_024, presentationTimeStamp: time,
                                                                            packetDescriptions: nil, sampleBufferOut: &sample), noErr)
        return try XCTUnwrap(sample)
    }
}
