import AVFoundation
import ImageIO
import MacPocketCore
import XCTest
@testable import MacPocketApp

final class ScreenRecordingGIFExportTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("gif-export-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func testARecordingBecomesALoopingGIFWithTheVideosLength() async throws {
        let video = folder.appendingPathComponent("recording.mov")
        try await TestMovie.write(to: video, width: 1_280, height: 720, seconds: 2, framesPerSecond: 30)
        let gif = folder.appendingPathComponent("recording.gif")

        try await ScreenRecordingGIFExport.export(video: video, to: gif) { _ in }

        let source = try XCTUnwrap(CGImageSourceCreateWithURL(gif as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetCount(source), 30)
        let file = try XCTUnwrap(CGImageSourceCopyProperties(source, nil) as? [CFString: Any])
        XCTAssertEqual((file[kCGImagePropertyGIFDictionary] as? [CFString: Any])?[kCGImagePropertyGIFLoopCount] as? Int, 0)
        var total = 0.0
        for index in 0..<CGImageSourceGetCount(source) {
            let frame = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any])
            total += try XCTUnwrap((frame[kCGImagePropertyGIFDictionary] as? [CFString: Any])?[kCGImagePropertyGIFUnclampedDelayTime] as? Double)
        }
        XCTAssertEqual(total, 2, accuracy: 0.011)
        let first = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(first.width, 960)
        XCTAssertEqual(first.height, 540)
    }

    func testAStoppedExportLeavesNoGIF() async throws {
        let video = folder.appendingPathComponent("recording.mov")
        try await TestMovie.write(to: video, width: 320, height: 240, seconds: 1, framesPerSecond: 30)
        let gif = folder.appendingPathComponent("recording.gif")

        do {
            // Stopped from inside, after the first frame, so the moment it stops never depends on timing.
            try await ScreenRecordingGIFExport.export(video: video, to: gif) { _ in withUnsafeCurrentTask { $0?.cancel() } }
            XCTFail("The export should have stopped")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: gif.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: video.path))
    }

    func testAFileWithoutPictureIsRefused() async throws {
        let notAVideo = folder.appendingPathComponent("empty.mov")
        try Data().write(to: notAVideo)
        let gif = folder.appendingPathComponent("empty.gif")
        do {
            try await ScreenRecordingGIFExport.export(video: notAVideo, to: gif) { _ in }
            XCTFail("An empty file has nothing to export")
        } catch {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: gif.path))
    }
}

/// A short H.264 movie of a square moving across a grey background, written frame by frame.
enum TestMovie {
    static func write(to url: URL, width: Int, height: Int, seconds: Int, framesPerSecond: Int32) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        let frames = seconds * Int(framesPerSecond)
        let feeder = Feeder(writer: writer, input: input, adaptor: adaptor)
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
            input.requestMediaDataWhenReady(on: DispatchQueue(label: "test-movie")) {
                let (writer, input, adaptor) = (feeder.writer, feeder.input, feeder.adaptor)
                while input.isReadyForMoreMediaData {
                    guard feeder.next < frames else {
                        input.markAsFinished()
                        done.resume()
                        return
                    }
                    var buffer: CVPixelBuffer?
                    if let pool = adaptor.pixelBufferPool { CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) }
                    guard let buffer else {
                        input.markAsFinished()
                        done.resume(throwing: CocoaError(.fileWriteUnknown))
                        return
                    }
                    paint(buffer, frame: feeder.next, of: frames)
                    guard adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(feeder.next), timescale: framesPerSecond)) else {
                        input.markAsFinished()
                        done.resume(throwing: writer.error ?? CocoaError(.fileWriteUnknown))
                        return
                    }
                    feeder.next += 1
                }
            }
        }
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(frames), timescale: framesPerSecond))
        await writer.finishWriting()
        if writer.status != .completed { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    }

    /// The writer and the frame it asks for next; only touched on the writer's callback queue once writing starts.
    private final class Feeder: @unchecked Sendable {
        let writer: AVAssetWriter
        let input: AVAssetWriterInput
        let adaptor: AVAssetWriterInputPixelBufferAdaptor
        var next = 0

        init(writer: AVAssetWriter, input: AVAssetWriterInput, adaptor: AVAssetWriterInputPixelBufferAdaptor) {
            self.writer = writer
            self.input = input
            self.adaptor = adaptor
        }
    }

    private static func paint(_ buffer: CVPixelBuffer, frame: Int, of frames: Int) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        let side = height / 4
        let squareX = (width - side) * frame / max(1, frames - 1)
        for y in 0..<height {
            let row = base + y * rowBytes
            for x in 0..<width {
                let inSquare = x >= squareX && x < squareX + side && y >= height / 2 - side / 2 && y < height / 2 + side / 2
                let pixel = row + x * 4
                pixel[0] = inSquare ? 40 : 128 // blue
                pixel[1] = inSquare ? 40 : 128
                pixel[2] = inSquare ? 220 : 128 // red
                pixel[3] = 255
            }
        }
    }
}
