import AVFoundation
import CoreMedia
import ImageIO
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

    /// AVFoundation answers after the stop was given up: the person was already told where the file is.
    func testAFileGivenUpOnIsNotRemovedLater() async throws {
        let writer = try await failedWriter(afterSeconds: 1)
        try Data(contentsOf: writer.url).prefix(40).write(to: writer.url)
        writer.queue.suspend()
        let result = await writer.finish(stoppedAt: nil, pause: { await Task.yield() })
        writer.queue.resume()
        XCTAssertThrowsError(try result.get()) { XCTAssertEqual($0 as? ScreenRecordingWriter.Failure, .notClosed) }
        for _ in 0..<50 where FileManager.default.fileExists(atPath: writer.url.path) { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: writer.url.path), "the late answer removed the file")
    }

    /// The microphone never sends a sample, or stops when it is unplugged: a crash still costs only the last piece.
    func testASilentMicrophoneDoesNotHoldBackThePieces() async throws {
        for microphoneSeconds in [0, 15] {
            for systemAudio in [true, false] {
                let writer = try ScreenRecordingWriter(url: folder.appendingPathComponent("open.mov"), codec: .h264, width: 64, height: 64,
                                                       framesPerSecond: 30, systemAudio: systemAudio, microphone: true) { XCTFail($0) }
                try await capture(seconds: 35, into: writer, systemAudio: systemAudio) { $0 < Double(microphoneSeconds) }
                let kept = try await keptLength(of: writer.url)
                XCTAssertGreaterThanOrEqual(kept, 20, "microphone for \(microphoneSeconds) s, system sound \(systemAudio)")
                try await writer.finish(stoppedAt: CMTime(seconds: start + 35, preferredTimescale: 600)).get()
                let lengths = try await trackLengths(writer.url)
                XCTAssertEqual(lengths.video, 35, accuracy: 0.05)
                for sound in lengths.sound { XCTAssertLessThanOrEqual(sound, 35.05) }
                try assertOrdinaryMovie(writer.url)
                try FileManager.default.removeItem(at: writer.url)
            }
        }
    }

    /// A microphone that is plugged in again, or starts late, may bring another format; its sound goes where it was spoken.
    func testAMicrophoneThatComesBackIsRecordedAtItsOwnTime() async throws {
        for (rate, channels, firstWords) in [(48_000, 1, 2), (44_100, 2, 2), (44_100, 2, 0), (16_000, 1, 0)] {
            let writer = try ScreenRecordingWriter(url: folder.appendingPathComponent("back.mov"), codec: .h264, width: 64, height: 64,
                                                   framesPerSecond: 30, systemAudio: true, microphone: true) { XCTFail($0) }
            try await capture(seconds: 35, into: writer, systemAudio: true, voice: [Float](repeating: 0.5, count: channels), voiceRate: rate) { $0 < Double(firstWords) || $0 >= 20 }
            try await writer.finish(stoppedAt: CMTime(seconds: start + 35, preferredTimescale: 600)).get()
            let lengths = try await trackLengths(writer.url)
            for sound in lengths.sound { XCTAssertEqual(sound, 35, accuracy: 0.05) }
            let spoken = try await loudSeconds(of: writer.url)
            let expected = Array(0..<firstWords) + Array(20..<35)
            XCTAssertEqual(spoken, [expected, expected], "\(rate) Hz, \(channels) channels")
            try assertOrdinaryMovie(writer.url)
            try FileManager.default.removeItem(at: writer.url)
        }
    }

    /// Sound that starts after silence was already written keeps its two channels, however the capture lays them out.
    func testSoundThatStartsLateStaysStereo() async throws {
        for planar in [false, true] {
            let writer = try ScreenRecordingWriter(url: folder.appendingPathComponent("stereo.mov"), codec: .h264, width: 64, height: 64,
                                                   framesPerSecond: 30, systemAudio: true, microphone: true) { XCTFail($0) }
            try await capture(seconds: 12, into: writer, systemAudio: true, system: [0.5, 0], voice: [0, 0.5], planar: planar,
                              systemPlays: { $0 >= 8 }) { $0 >= 9 }
            try await writer.finish(stoppedAt: CMTime(seconds: start + 12, preferredTimescale: 600)).get()
            let system = try await loudSeconds(of: writer.url, track: 0), voice = try await loudSeconds(of: writer.url)
            XCTAssertEqual(system, [Array(8..<12), []], "system sound, planar \(planar)")
            XCTAssertEqual(voice, [[], Array(9..<12)], "microphone, planar \(planar)")
            try FileManager.default.removeItem(at: writer.url)
        }
    }

    /// An audio interface with four inputs, the voice on any one of them: a gap and a late start leave it audible.
    func testAMicrophoneWithManyChannelsIsHeardAfterAGapAndALateStart() async throws {
        let layouts: [AudioChannelLayoutTag?] = [nil, kAudioChannelLayoutTag_DiscreteInOrder | 4]
        for (index, layout) in layouts.enumerated() {
            for (channel, late, planar) in [(0, false, false), (2, false, true), (3, true, false), (1, true, true)] {
                let writer = try ScreenRecordingWriter(url: folder.appendingPathComponent("interface.mov"), codec: .h264, width: 64, height: 64,
                                                       framesPerSecond: 30, systemAudio: false, microphone: true) { XCTFail($0) }
                var voice: [Float] = [0, 0, 0, 0]
                voice[channel] = 0.5
                try await capture(seconds: late ? 10 : 6, into: writer, systemAudio: false, voice: voice, planar: planar, layout: layout) {
                    late ? $0 >= 7 : !(2.9..<3.1).contains($0)
                }
                try await writer.finish(stoppedAt: CMTime(seconds: start + (late ? 10 : 6), preferredTimescale: 600)).get()
                let heard = try await loudSeconds(of: writer.url, track: 0), expected = Array(late ? 7..<10 : 0..<6)
                XCTAssertEqual(heard, [expected, expected], "layout \(index), channel \(channel), late \(late), planar \(planar)")
                try FileManager.default.removeItem(at: writer.url)
            }
        }
    }

    /// Small gaps, or a sound clock that is not quite the picture's, must not add up: the voice stays where it was spoken.
    func testSmallTimeErrorsOfTheSoundDoNotAddUp() async throws {
        let dropped = { (buffer: Int) in buffer % 47 < 2 }, none = { (_: Int) in false }
        for (name, skips, clock) in [("a 40 ms gap each second", dropped, 1.0), ("slow clock", none, 1.005), ("fast clock", none, 0.995)] {
            let writer = try ScreenRecordingWriter(url: folder.appendingPathComponent("drift.mov"), codec: .h264, width: 64, height: 64,
                                                   framesPerSecond: 30, systemAudio: false, microphone: true) { XCTFail($0) }
            var buffer = 0, seconds = 0.0
            let frames = Self.framesPerSecondFed
            for index in 0..<61 * frames {
                let frame = try Self.frame(at: CMTime(value: CMTimeValue(1_000 * frames + index), timescale: CMTimeScale(frames)), pixelFormat: kCVPixelFormatType_32BGRA)
                try await handOver(frame, to: .video, of: writer)
                while seconds < Double(index + 1) / Double(frames) {
                    // Loud only from the sixtieth second on.
                    let sample = try Self.sound(at: CMTime(seconds: start + seconds, preferredTimescale: 48_000), levels: [seconds >= 60 ? 0.5 : 0])
                    if !skips(buffer) { try await handOver(sample, to: .microphone, of: writer) }
                    buffer += 1
                    seconds += 1_024 / 48_000 * clock
                }
            }
            try await writer.finish(stoppedAt: CMTime(seconds: start + 61, preferredTimescale: 600)).get()
            let heard = try await firstSound(in: writer.url)
            XCTAssertEqual(try XCTUnwrap(heard), 60, accuracy: 0.1, name)
            try FileManager.default.removeItem(at: writer.url)
        }
    }

    /// When the only sound track gets loud, in seconds.
    private func firstSound(in file: URL) async throws -> Double? {
        let asset = AVURLAsset(url: file)
        let track = try await asset.loadTracks(withMediaType: .audio).first
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: try XCTUnwrap(track), outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false,
        ])
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        while let sample = output.copyNextSampleBuffer() {
            guard let values = try sample.dataBuffer?.dataBytes().withUnsafeBytes({ Array($0.bindMemory(to: Float.self)) }) else { continue }
            if let index = stride(from: 0, to: values.count, by: 8).first(where: { abs(values[$0]) > 0.1 }) { return sample.presentationTimeStamp.seconds + Double(index) / 48_000 }
        }
        return nil
    }

    /// A stereo microphone after a mono one: the track stays mono, with the sound of both channels in it.
    func testBothChannelsStayAudibleInAMonoTrack() throws {
        let format = ScreenRecordingSoundFormat()
        _ = try format.matching(Self.sound(at: .zero))
        for levels in [[0.5, 0], [0, 0.5]] as [[Float]] {
            let time = CMTime(value: 1, timescale: 1)
            let mono = try XCTUnwrap(format.matching(Self.sound(at: time, levels: levels)))
            let values = try XCTUnwrap(mono.dataBuffer).dataBytes().withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
            XCTAssertGreaterThan(values.map(abs).max() ?? 0, 0.1, "\(levels)")
        }
    }

    /// The seconds whose middle is loud in the left and the right channel of a sound track; the microphone's is the second.
    private func loudSeconds(of file: URL, track index: Int = 1) async throws -> [[Int]] {
        let asset = AVURLAsset(url: file)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        let track = try XCTUnwrap(tracks.indices.contains(index) ? tracks[index] : nil)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false,
        ])
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var loud: [Set<Int>] = [[], []]
        while let sample = output.copyNextSampleBuffer() {
            guard let block = sample.dataBuffer else { continue }
            let values = try block.dataBytes().withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
            // A loud moment lasts far longer than eight frames.
            for frame in stride(from: 0, to: values.count / 2, by: 8) {
                let time = sample.presentationTimeStamp.seconds + Double(frame) / 48_000
                guard (0.1...0.9).contains(time.truncatingRemainder(dividingBy: 1)) else { continue }
                for channel in 0..<2 where abs(values[frame * 2 + channel]) > 0.1 { loud[channel].insert(Int(time)) }
            }
        }
        return loud.map { $0.sorted() }
    }

    /// What a crash would leave of the picture now, before the file is closed. The pieces reach the disk a moment later.
    private func keptLength(of file: URL) async throws -> Double {
        let left = folder.appendingPathComponent("left.mov"), deadline = ContinuousClock.now + .seconds(5)
        var kept = 0.0
        while kept < 20, ContinuousClock.now < deadline {
            try? FileManager.default.removeItem(at: left)
            try FileManager.default.copyItem(at: file, to: left)
            kept = (try? await trackLengths(left).video) ?? 0
            try await Task.sleep(for: .milliseconds(100))
        }
        return kept
    }

    /// Few pictures for tests about sound: encoding them is slow on a Mac without a hardware encoder, such as CI's.
    private static let framesPerSecondFed = 6

    /// Hands samples over in capture order without closing any track, as ScreenCaptureKit leaves one that falls silent.
    /// `microphoneSpeaks` says whether the microphone delivers at a moment, in seconds after the start; `system` and
    /// `voice` are the levels of the channels.
    private func capture(seconds: Int, into writer: ScreenRecordingWriter, systemAudio: Bool, system: [Float] = [0], voice: [Float] = [0],
                         voiceRate: Int = 48_000, planar: Bool = false, layout: AudioChannelLayoutTag? = nil, systemPlays: (Double) -> Bool = { _ in true },
                         microphoneSpeaks: (Double) -> Bool) async throws {
        var soundBuffers = 0, voiceBuffers = 0
        let frames = Self.framesPerSecondFed
        for index in 0..<seconds * frames {
            let frame = try Self.frame(at: CMTime(value: CMTimeValue(1_000 * frames + index), timescale: CMTimeScale(frames)), pixelFormat: kCVPixelFormatType_32BGRA)
            try await handOver(frame, to: .video, of: writer)
            while soundBuffers * 1_024 < (index + 1) * 48_000 / frames {
                let time = CMTime(value: CMTimeValue(48_000_000 + soundBuffers * 1_024), timescale: 48_000)
                let plays = systemAudio && systemPlays(Double(soundBuffers * 1_024) / 48_000)
                soundBuffers += 1
                guard plays else { continue }
                let systemSound = try Self.sound(at: time, levels: system, planar: planar)
                try await handOver(systemSound, to: .systemAudio, of: writer)
            }
            while voiceBuffers * 1_024 * frames < (index + 1) * voiceRate {
                let offset = voiceBuffers * 1_024
                voiceBuffers += 1
                guard microphoneSpeaks(Double(offset) / Double(voiceRate)) else { continue }
                let spoken = try Self.sound(at: CMTime(value: CMTimeValue(1_000 * voiceRate + offset), timescale: CMTimeScale(voiceRate)),
                                            levels: voice, rate: voiceRate, planar: planar, layout: layout)
                try await handOver(spoken, to: .microphone, of: writer)
            }
        }
    }

    /// Appends a sample, and again a moment later while the encoder is behind: these tests feed far faster than a capture does.
    private func handOver(_ sample: CMSampleBuffer, to track: ScreenRecordingWriter.Track, of writer: ScreenRecordingWriter) async throws {
        for _ in 0..<1_000 {
            let taken = writer.queue.sync {
                let dropped = writer.droppedSamples
                writer.append(sample, to: track)
                return writer.droppedSamples == dropped
            }
            if taken { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("the encoder never caught up")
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

    // MARK: - Files that survive a failure

    /// The file is written in pieces that already play, so a crash or a full disk leaves them; a recording that ends
    /// normally is still one ordinary movie, which the sound mixing and the GIF read like any other.
    func testALongRecordingIsWrittenInPiecesAndEndsAsAnOrdinaryMovie() async throws {
        for codec in ScreenRecordingSettings.Codec.allCases {
            let file = try await record(seconds: 35, pauses: [(12, 14)], microphone: true, codec: codec) { file in
                XCTAssertTrue(try Self.atoms(in: file).contains("moof"), "\(codec) was not written in pieces")
            }
            let lengths = try await trackLengths(file)
            XCTAssertEqual(lengths.video, 33, accuracy: 0.05)
            XCTAssertEqual(lengths.sound.count, 2)
            for sound in lengths.sound { XCTAssertEqual(sound, 33, accuracy: 0.05) }
            try assertOrdinaryMovie(file)

            try await ScreenRecordingAudioMixdown.mixSoundTracks(of: file)
            let mixed = try await trackLengths(file)
            XCTAssertEqual(mixed.video, 33, accuracy: 0.05)
            XCTAssertEqual(mixed.sound.count, 1)
            XCTAssertEqual(mixed.sound[0], 33, accuracy: 0.05)
            try assertOrdinaryMovie(file)

            let gif = folder.appendingPathComponent("recording.gif")
            try await ScreenRecordingGIFExport.export(video: file, to: gif) { _ in }
            let source = try XCTUnwrap(CGImageSourceCreateWithURL(gif as CFURL, nil))
            let delays = try (0..<CGImageSourceGetCount(source)).map { index in
                let frame = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any])
                return try XCTUnwrap((frame[kCGImagePropertyGIFDictionary] as? [CFString: Any])?[kCGImagePropertyGIFUnclampedDelayTime] as? Double)
            }
            XCTAssertEqual(delays.reduce(0, +), 33, accuracy: 0.05)
            // Frames that look alike are joined, so a few fewer than one for every moment.
            XCTAssertGreaterThan(delays.count, 32 * RecordingGIFPlan.framesPerSecond)
            try FileManager.default.removeItem(at: file)
        }
    }

    /// The microphone is unplugged after the first piece: the recording still closes with its whole length.
    func testASoundTrackThatStopsAfterAPieceLeavesAnOrdinaryMovie() async throws {
        let writer = try ScreenRecordingWriter(url: folder.appendingPathComponent("unplugged.mov"), codec: .hevc, width: 64, height: 64,
                                               framesPerSecond: 30, systemAudio: true, microphone: true) { _ in }
        var soundBuffers = 0
        // In capture order and without closing any track, as ScreenCaptureKit leaves one that falls silent.
        for index in 0..<35 * 30 {
            let frame = try Self.frame(at: CMTime(value: CMTimeValue(30_000 + index), timescale: 30), pixelFormat: kCVPixelFormatType_32BGRA)
            writer.queue.sync { writer.append(frame, to: .video) }
            while soundBuffers * 1_024 < (index + 1) * 1_600 {
                let time = CMTime(value: CMTimeValue(48_000_000 + soundBuffers * 1_024), timescale: 48_000)
                let systemSound = try Self.sound(at: time), voice = try Self.sound(at: time)
                writer.queue.sync {
                    writer.append(systemSound, to: .systemAudio)
                    if index < 15 * 30 { writer.append(voice, to: .microphone) }
                }
                soundBuffers += 1
            }
            // Leaves the encoder time to keep up; a capture is far slower than this.
            try await Task.sleep(for: .milliseconds(2))
        }
        try await writer.finish(stoppedAt: CMTime(seconds: start + 35, preferredTimescale: 600)).get()
        let lengths = try await trackLengths(writer.url)
        XCTAssertEqual(lengths.video, 35, accuracy: 0.05)
        XCTAssertEqual(lengths.sound.count, 2)
        XCTAssertEqual(try XCTUnwrap(lengths.sound.max()), 35, accuracy: 0.05)
        // Silence takes the place of the missing microphone, up to a few seconds before the end.
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(lengths.sound.min()), 29)
        try assertOrdinaryMovie(writer.url)
    }

    func testAFailureAfterSomeTimeKeepsWhatAlreadyPlays() async throws {
        let writer = try await failedWriter(afterSeconds: 35)
        let result = await writer.finish(stoppedAt: nil)
        XCTAssertThrowsError(try result.get()) { error in
            guard case ScreenRecordingWriter.Failure.cutShort = error else { return XCTFail("\(error)") }
        }
        let lengths = try await trackLengths(writer.url)
        XCTAssertGreaterThanOrEqual(lengths.video, 20)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(lengths.sound.first), 20)
        let isPlayable = try await AVURLAsset(url: writer.url).load(.isPlayable)
        XCTAssertTrue(isPlayable)
    }

    /// A capture sends no frame while the picture stands still, but the sound goes on: a slide with someone talking.
    func testAStillPictureWithSoundIsWrittenInPiecesToo() async throws {
        let url = folder.appendingPathComponent("still.mov")
        let writer = try ScreenRecordingWriter(url: url, codec: .h264, width: 64, height: 64, framesPerSecond: 30,
                                               systemAudio: true, microphone: false) { XCTFail($0) }
        let at = { (offset: Double) in CMTime(seconds: self.start + offset, preferredTimescale: 1_000_000_000) }
        let sound = SampleQueue(try (0..<40 * 48_000 / 1_024).map {
            try Self.sound(at: CMTime(value: CMTimeValue(self.start * 48_000) + CMTimeValue($0 * 1_024), timescale: 48_000))
        })
        let first = try Self.frame(at: at(0), pixelFormat: kCVPixelFormatType_32BGRA)
        writer.queue.sync { writer.append(first, to: .video) }
        while !sound.isEmpty {
            writer.queue.sync { for _ in 0..<20 { if let sample = sound.next() { writer.append(sample, to: .systemAudio) } } }
            try await Task.sleep(for: .milliseconds(10))
        }
        // What a crash would leave now, before the file is closed. The pieces reach the disk a moment later.
        let left = folder.appendingPathComponent("left.mov"), deadline = ContinuousClock.now + .seconds(10)
        var kept = 0.0
        while kept < 20, ContinuousClock.now < deadline {
            try? FileManager.default.removeItem(at: left)
            try FileManager.default.copyItem(at: url, to: left)
            kept = (try? await trackLengths(left).sound.first) ?? 0
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertGreaterThanOrEqual(kept, 20)

        // The picture changes again, and the closed file has the whole length.
        let change = try Self.frame(at: at(40), pixelFormat: kCVPixelFormatType_32BGRA, shade: 200)
        writer.queue.sync { writer.append(change, to: .video) }
        try await writer.finish(stoppedAt: at(41)).get()
        let lengths = try await trackLengths(url)
        XCTAssertEqual(lengths.video, 41, accuracy: 0.1)
    }

    /// A frame can arrive a moment after the sound that made its predecessor be shown again.
    func testAFrameJustBeforeARepeatedOneDoesNotEndTheRecording() async throws {
        let writer = try ScreenRecordingWriter(url: folder.appendingPathComponent("late.mov"), codec: .h264, width: 64, height: 64,
                                               framesPerSecond: 30, systemAudio: true, microphone: false) { XCTFail($0) }
        let at = { (offset: Double) in CMTime(seconds: self.start + offset, preferredTimescale: 1_000_000_000) }
        let first = try Self.frame(at: at(0), pixelFormat: kCVPixelFormatType_32BGRA), sound = try Self.sound(at: at(7))
        let late = try Self.frame(at: at(3), pixelFormat: kCVPixelFormatType_32BGRA), next = try Self.frame(at: at(8), pixelFormat: kCVPixelFormatType_32BGRA)
        writer.queue.sync {
            writer.append(first, to: .video)
            writer.append(sound, to: .systemAudio)
            writer.append(late, to: .video)
            writer.append(next, to: .video)
        }
        try await writer.finish(stoppedAt: at(9)).get()
        let failed = await writer.hasFailed()
        XCTAssertFalse(failed)
    }

    func testWhatAFailureLeavesThatDoesNotPlayIsRemoved() async throws {
        let writer = try await failedWriter(afterSeconds: 1)
        // Only the start of the file reached the disk: its pictures without the index that finds them.
        let written = try Data(contentsOf: writer.url)
        try written.prefix(40).write(to: writer.url)
        let result = await writer.finish(stoppedAt: nil)
        XCTAssertThrowsError(try result.get()) { error in
            if case ScreenRecordingWriter.Failure.cutShort = error { XCTFail("Nothing was kept") }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: writer.url.path))
    }

    /// A writer that AVFoundation gave up on: a frame out of order fails it for good, as a full disk does. Samples
    /// keep coming, as in a capture, until the writer has said so.
    private func failedWriter(afterSeconds seconds: Int) async throws -> ScreenRecordingWriter {
        let (failures, failed) = AsyncStream<String>.makeStream()
        let writer = try ScreenRecordingWriter(url: folder.appendingPathComponent("failed.mov"), codec: .hevc, width: 64, height: 64,
                                               framesPerSecond: 30, systemAudio: true, microphone: false, realTime: false) { failed.yield($0) }
        let at = { (offset: Double) in CMTime(seconds: self.start + offset, preferredTimescale: 1_000_000_000) }
        var frames = try (0..<seconds * 30).map { try Self.frame(at: at(Double($0) / 30), pixelFormat: kCVPixelFormatType_32BGRA) }
        frames.append(try Self.frame(at: at(0.5), pixelFormat: kCVPixelFormatType_32BGRA))
        let sound = try (0..<seconds * 48_000 / 1_024).map {
            try Self.sound(at: CMTime(value: CMTimeValue(self.start * 48_000) + CMTimeValue($0 * 1_024), timescale: 48_000))
        }
        writer.queue.sync { writer.append(frames[0], to: .video) }
        let picture = SampleQueue(Array(frames.dropFirst())), systemSound = SampleQueue(sound)
        writer.feed(.video, from: { picture.next() }, done: {})
        writer.feed(.systemAudio, from: { systemSound.next() }, done: {})
        let late = SampleQueue(try (0..<2_000).map { try Self.frame(at: at(Double(seconds) + Double($0) / 30), pixelFormat: kCVPixelFormatType_32BGRA) })
        let capture = Task {
            while !Task.isCancelled {
                writer.queue.sync {
                    guard picture.isEmpty, let sample = late.next() else { return }
                    writer.append(sample, to: .video)
                }
                try await Task.sleep(for: .milliseconds(20))
            }
        }
        defer { capture.cancel() }
        _ = try await withStallLimit(.seconds(20), progress: { FileManager.default.writtenSize(of: writer.url) }) {
            await failures.first { _ in true }
        }
        return writer
    }

    private func assertOrdinaryMovie(_ file: URL, line: UInt = #line) throws {
        let atoms = try Self.atoms(in: file)
        XCTAssertFalse(atoms.contains("moof"), "\(atoms)", line: line)
        XCTAssertEqual(atoms.filter { $0 == "moov" }.count, 1, line: line)
        XCTAssertFalse(try Self.atoms(in: file, inside: "moov").contains("mvex"), line: line)
    }

    /// The names of a movie file's top-level atoms, or of those directly inside `parent`.
    private static func atoms(in file: URL, inside parent: String? = nil) throws -> [String] {
        let data = try Data(contentsOf: file)
        func atoms(in range: Range<Int>) -> [(name: String, body: Range<Int>)] {
            var found: [(String, Range<Int>)] = [], offset = range.lowerBound
            while offset + 8 <= range.upperBound {
                func number(_ bytes: Range<Int>) -> Int { data[bytes].reduce(0) { $0 << 8 | Int($1) } }
                var length = number(offset..<offset + 4), header = 8
                if length == 1, offset + 16 <= range.upperBound { (length, header) = (number(offset + 8..<offset + 16), 16) }
                // The last atom of a file still being written can have no length yet.
                guard length >= header, offset + length <= range.upperBound else { break }
                found.append((String(decoding: data[offset + 4..<offset + 8], as: UTF8.self), offset + header..<offset + length))
                offset += length
            }
            return found
        }
        let top = atoms(in: 0..<data.count)
        guard let parent else { return top.map(\.name) }
        return top.filter { $0.name == parent }.flatMap { atoms(in: $0.body) }.map(\.name)
    }

    // MARK: - Recording synthetic samples

    /// `pauses` are seconds after the start; a nil end leaves the recording paused at the stop. `microphoneBuffers`
    /// cuts the microphone short. `beforeFinish` gets the file while it is still being written.
    private func record(seconds: Double, pauses: [(Double, Double?)], microphone: Bool,
                        microphoneBuffers: Int = .max,
                        pixelFormat: OSType = kCVPixelFormatType_32BGRA, codec: ScreenRecordingSettings.Codec = .h264,
                        beforeFinish: (URL) throws -> Void = { _ in }) async throws -> URL {
        let url = folder.appendingPathComponent("recording.mov")
        let writer = try ScreenRecordingWriter(url: url, codec: codec, width: 64, height: 64, framesPerSecond: 30,
                                               systemAudio: true, microphone: microphone, realTime: false) { _ in }
        let at = { (offset: Double) in CMTime(seconds: self.start + offset, preferredTimescale: 1_000_000_000) }
        for (pause, resume) in pauses {
            writer.pause(at: at(pause))
            if let resume { writer.resume(at: at(resume)) }
        }
        let frames = try (0..<Int(seconds * 30)).map { try Self.frame(at: at(Double($0) / 30), pixelFormat: pixelFormat, shade: $0 * 8 % 256) }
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
        try beforeFinish(url)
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

        var isEmpty: Bool { samples.isEmpty }
    }

    private func trackLengths(_ url: URL) async throws -> (video: Double, sound: [Double]) {
        let asset = AVURLAsset(url: url)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let video = try await XCTUnwrap(videoTracks.first).load(.timeRange)
        var sound: [Double] = []
        for track in try await asset.loadTracks(withMediaType: .audio) { sound.append(try await track.load(.timeRange).duration.seconds) }
        return (video.duration.seconds, sound)
    }

    private static func frame(at time: CMTime, pixelFormat: OSType, shade: Int = 0) throws -> CMSampleBuffer {
        var pixels: CVPixelBuffer?
        CVPixelBufferCreate(nil, 64, 64, pixelFormat, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pixels)
        let buffer = try XCTUnwrap(pixels)
        CVPixelBufferLockBaseAddress(buffer, [])
        if !CVPixelBufferIsPlanar(buffer) {
            memset(CVPixelBufferGetBaseAddress(buffer), Int32(shade), CVPixelBufferGetBytesPerRow(buffer) * CVPixelBufferGetHeight(buffer))
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        let format = try CMVideoFormatDescription(imageBuffer: buffer)
        // ScreenCaptureKit's frames carry no duration: a frame lasts until the next one.
        return try CMSampleBuffer(imageBuffer: buffer, formatDescription: format,
                                  sampleTiming: CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: time, decodeTimeStamp: .invalid))
    }

    /// 1,024 frames of float sound like a capture's buffers: a tone of each channel's level, 0 for silence. Without a
    /// `layout` nothing says what the channels are for, as an audio interface may leave it.
    private struct SoundShape: Hashable {
        let levels: [Float], rate: Int, planar: Bool, layout: AudioChannelLayoutTag?
    }
    /// The same few sounds are fed thousands of times; making each again took much of these tests' time.
    /// Not guarded: the tests of a class run one after another.
    nonisolated(unsafe) private static var madeSounds: [SoundShape: (data: CMBlockBuffer, format: CMFormatDescription)] = [:]

    private static func sound(at time: CMTime, levels: [Float] = [0], rate: Int = 48_000, planar: Bool = false,
                              layout: AudioChannelLayoutTag? = nil) throws -> CMSampleBuffer {
        let shape = SoundShape(levels: levels, rate: rate, planar: planar, layout: layout)
        let made = try madeSounds[shape] ?? makeSound(shape)
        madeSounds[shape] = made
        return try CMSampleBuffer(dataBuffer: made.data, formatDescription: made.format, numSamples: 1_024, presentationTimeStamp: time, packetDescriptions: [])
    }

    private static func makeSound(_ shape: SoundShape) throws -> (data: CMBlockBuffer, format: CMFormatDescription) {
        let (levels, rate, planar, layout) = (shape.levels, shape.rate, shape.planar, shape.layout)
        let bytes = MemoryLayout<Float>.size, channels = levels.count, bytesPerFrame = UInt32(planar ? bytes : bytes * channels)
        let description = AudioStreamBasicDescription(
            mSampleRate: Float64(rate), mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | (planar ? kAudioFormatFlagIsNonInterleaved : 0),
            mBytesPerPacket: bytesPerFrame, mFramesPerPacket: 1, mBytesPerFrame: bytesPerFrame, mChannelsPerFrame: UInt32(channels),
            mBitsPerChannel: 32, mReserved: 0)
        let format = try CMAudioFormatDescription(audioStreamBasicDescription: description,
                                                  layout: layout.map { ManagedAudioChannelLayout(tag: $0) })
        func tone(_ level: Float, _ frame: Int) -> Float { frame % 64 < 32 ? level : -level }
        let values = planar ? levels.flatMap { level in (0..<1_024).map { tone(level, $0) } }
            : (0..<1_024).flatMap { frame in levels.map { tone($0, frame) } }
        let data = try CMBlockBuffer(length: values.count * bytes)
        try values.withUnsafeBytes { try data.replaceDataBytes(with: $0) }
        return (data, format)
    }
}
