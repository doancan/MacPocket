import CoreGraphics
import ImageIO
import XCTest
@testable import MacPocketCore

final class RecordingGIFPlanTests: XCTestCase {
    func testAWideRecordingIsScaledDownKeepingItsProportions() throws {
        let plan = try XCTUnwrap(RecordingGIFPlan.plan(duration: 1, videoSize: CGSize(width: 2_880, height: 1_800)))
        XCTAssertEqual(plan.width, 960)
        XCTAssertEqual(plan.height, 600)
    }

    func testANarrowRecordingIsNeverEnlarged() throws {
        let plan = try XCTUnwrap(RecordingGIFPlan.plan(duration: 1, videoSize: CGSize(width: 640, height: 362)))
        XCTAssertEqual(plan.width, 640)
        XCTAssertEqual(plan.height, 362)
    }

    func testFramesAreTakenFifteenTimesASecondAndShowForTheWholeLength() throws {
        let plan = try XCTUnwrap(RecordingGIFPlan.plan(duration: 2, videoSize: CGSize(width: 800, height: 600)))
        XCTAssertEqual(plan.frameTimes.count, 30)
        XCTAssertEqual(plan.frameDelays.count, 30)
        XCTAssertEqual(plan.frameTimes[1], 1.0 / 15, accuracy: 1e-9)
        XCTAssertEqual(plan.frameTimes.last ?? 0, 29.0 / 15, accuracy: 1e-9)
        // Whole hundredths that alternate instead of all rounding to 0.07 and running 5 % long.
        XCTAssertEqual(Array(plan.frameDelays.prefix(3)), [0.07, 0.06, 0.07])
        XCTAssertEqual(plan.frameDelays.reduce(0, +), 2, accuracy: 1e-9)
    }

    func testTheLastFrameShowsOnlyUntilTheEnd() throws {
        let plan = try XCTUnwrap(RecordingGIFPlan.plan(duration: 0.5, videoSize: CGSize(width: 100, height: 100)))
        XCTAssertEqual(plan.frameTimes.count, 8)
        XCTAssertEqual(plan.frameDelays.last ?? 0, 0.03, accuracy: 1e-9)
        XCTAssertEqual(plan.frameDelays.reduce(0, +), 0.5, accuracy: 1e-9)
        XCTAssertTrue(plan.frameDelays.allSatisfy { $0 >= 0.01 })
    }

    func testAVeryShortRecordingStillMakesOneFrame() throws {
        let plan = try XCTUnwrap(RecordingGIFPlan.plan(duration: 0.001, videoSize: CGSize(width: 100, height: 100)))
        XCTAssertEqual(plan.frameTimes, [0])
        XCTAssertEqual(plan.frameDelays, [0.01])
    }

    func testNothingToMakeAGIFFrom() {
        XCTAssertNil(RecordingGIFPlan.plan(duration: 0, videoSize: CGSize(width: 100, height: 100)))
        XCTAssertNil(RecordingGIFPlan.plan(duration: .nan, videoSize: CGSize(width: 100, height: 100)))
        XCTAssertNil(RecordingGIFPlan.plan(duration: 1, videoSize: .zero))
    }
}

final class RecordingGIFWriterTests: XCTestCase {
    private var url: URL!

    override func setUpWithError() throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("gif-writer-\(UUID().uuidString).gif")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: url)
    }

    func testFramesLoopForeverWithTheirOwnDelaysAndColours() throws {
        let colours: [(CGFloat, CGFloat, CGFloat)] = [(1, 0, 0), (0, 1, 0), (0, 0, 1)]
        let writer = try RecordingGIFWriter(url: url)
        for (index, colour) in colours.enumerated() {
            try writer.add(Self.image(width: 40, height: 30, colour: colour), delay: index == 1 ? 0.06 : 0.07)
        }
        try writer.finish()

        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetCount(source), 3)
        let file = try XCTUnwrap(CGImageSourceCopyProperties(source, nil) as? [CFString: Any])
        let gif = try XCTUnwrap(file[kCGImagePropertyGIFDictionary] as? [CFString: Any])
        XCTAssertEqual(gif[kCGImagePropertyGIFLoopCount] as? Int, 0)
        var delays: [Double] = []
        for index in 0..<3 {
            let frame = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any])
            let frameGIF = try XCTUnwrap(frame[kCGImagePropertyGIFDictionary] as? [CFString: Any])
            delays.append(try XCTUnwrap(frameGIF[kCGImagePropertyGIFUnclampedDelayTime] as? Double))
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, index, nil))
            XCTAssertEqual(image.width, 40)
            XCTAssertEqual(image.height, 30)
            let pixel = try Self.pixel(image, x: 20, y: 15)
            XCTAssertEqual(pixel.red > 200, colours[index].0 == 1, "frame \(index)")
            XCTAssertEqual(pixel.green > 200, colours[index].1 == 1, "frame \(index)")
            XCTAssertEqual(pixel.blue > 200, colours[index].2 == 1, "frame \(index)")
        }
        XCTAssertEqual(delays, [0.07, 0.06, 0.07])
    }

    func testAFrameThatChangesNothingLengthensTheOneBefore() throws {
        let writer = try RecordingGIFWriter(url: url)
        try writer.add(Self.image(width: 40, height: 30, colour: (1, 0, 0)), delay: 0.07)
        try writer.add(Self.image(width: 40, height: 30, colour: (1, 0, 0)), delay: 0.06)
        try writer.add(Self.image(width: 40, height: 30, colour: (0, 1, 0)), delay: 0.07)
        try writer.finish()

        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetCount(source), 2)
        XCTAssertEqual(try Self.delays(source), [0.13, 0.07])
    }

    /// One GIF frame shows for at most 655.35 seconds.
    func testAStillPictureLongerThanAFrameCanShowKeepsItsLength() throws {
        let writer = try RecordingGIFWriter(url: url)
        let still = try Self.image(width: 40, height: 30, colour: (1, 0, 0))
        for _ in 0..<2 { try writer.add(still, delay: 700) }
        try writer.add(Self.image(width: 40, height: 30, colour: (0, 1, 0)), delay: 0.07)
        try writer.finish()

        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        XCTAssertEqual(try Self.delays(source).reduce(0, +), 1_400.07, accuracy: 0.001)
        XCTAssertEqual(try Self.pixel(XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 2, nil)), x: 5, y: 5).red, 255)
    }

    func testOnlyTheChangedPartIsWrittenAndTheRestStaysOnScreen() throws {
        let writer = try RecordingGIFWriter(url: url)
        try writer.add(Self.image(width: 40, height: 30, colour: (0.5, 0.5, 0.5)), delay: 0.07)
        try writer.add(Self.image(width: 40, height: 30, colour: (0.5, 0.5, 0.5), square: CGRect(x: 10, y: 4, width: 6, height: 5)), delay: 0.07)
        try writer.finish()

        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetCount(source), 2)
        let data = try Data(contentsOf: url)
        // The second frame is 6 × 5 pixels at 10, 4 (origin top-left): its image descriptor says so.
        let descriptor = Data([0x2C, 10, 0, 4, 0, 6, 0, 5, 0])
        XCTAssertNotNil(data.range(of: descriptor))
        let second = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 1, nil))
        XCTAssertEqual(second.width, 40)
        let inside = try Self.pixel(second, x: 12, y: 6), outside = try Self.pixel(second, x: 30, y: 20)
        XCTAssertGreaterThan(inside.red, 240)
        XCTAssertLessThan(abs(Int(outside.red) - 128), 12)
    }

    func testTheChangedRectangleIsTheSmallestOneAroundTheDifferences() {
        let width = 5, height = 4
        let old = [UInt8](repeating: 100, count: width * height * 4)
        XCTAssertNil(RecordingGIFWriter.FrameCanvas.changedRect(old, old, width: width, height: height, tolerance: 10))
        var new = old
        new[(1 * width + 3) * 4 + 2] = 140 // row 1, column 3, blue
        new[(2 * width + 1) * 4] = 60      // row 2, column 1, red
        XCTAssertEqual(RecordingGIFWriter.FrameCanvas.changedRect(old, new, width: width, height: height, tolerance: 10),
                       .init(x: 1, y: 1, width: 3, height: 2))
    }

    func testAFaintHighlightIsStillWritten() throws {
        let writer = try RecordingGIFWriter(url: url)
        try writer.add(Self.image(width: 40, height: 30, colour: (0.9, 0.9, 0.9)), delay: 0.07)
        // About 8 levels lighter, like a hover highlight on a light list.
        try writer.add(Self.image(width: 40, height: 30, colour: (0.93, 0.93, 0.93)), delay: 0.07)
        try writer.finish()
        XCTAssertEqual(CGImageSourceGetCount(try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))), 2)
    }

    func testCodecNoiseIsNotAChange() {
        let width = 5, height = 4
        let old = [UInt8](repeating: 100, count: width * height * 4)
        var new = old
        for index in stride(from: 0, to: new.count, by: 3) { new[index] = 108 }
        XCTAssertNil(RecordingGIFWriter.FrameCanvas.changedRect(old, new, width: width, height: height, tolerance: 10))
        new[(3 * width + 4) * 4 + 1] = 111
        XCTAssertEqual(RecordingGIFWriter.FrameCanvas.changedRect(old, new, width: width, height: height, tolerance: 10),
                       .init(x: 4, y: 3, width: 1, height: 1))
    }

    func testAGIFWithoutFramesIsRefused() throws {
        let writer = try RecordingGIFWriter(url: url)
        XCTAssertThrowsError(try writer.finish()) { XCTAssertEqual($0 as? RecordingGIFWriter.Failure, .noFrames) }
    }

    func testDataThatIsNotAOneFrameGIFIsRefused() {
        XCTAssertThrowsError(try RecordingGIFWriter.EncodedFrame(singleFrameGIF: Data("GIF89a".utf8)))
        XCTAssertThrowsError(try RecordingGIFWriter.EncodedFrame(singleFrameGIF: Data(repeating: 0, count: 64)))
    }

    private static func delays(_ source: CGImageSource) throws -> [Double] {
        try (0..<CGImageSourceGetCount(source)).map { index in
            let frame = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any])
            return try XCTUnwrap((frame[kCGImagePropertyGIFDictionary] as? [CFString: Any])?[kCGImagePropertyGIFUnclampedDelayTime] as? Double)
        }
    }

    /// A plain image, with a white square at `square` (origin top-left) when given.
    private static func image(width: Int, height: Int, colour: (CGFloat, CGFloat, CGFloat), square: CGRect? = nil) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(srgbRed: colour.0, green: colour.1, blue: colour.2, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        if let square {
            context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            context.fill(CGRect(x: square.minX, y: CGFloat(height) - square.maxY, width: square.width, height: square.height))
        }
        return try XCTUnwrap(context.makeImage())
    }

    /// The pixel at `x`, `y`, origin top-left.
    private static func pixel(_ image: CGImage, x: Int, y: Int) throws -> (red: UInt8, green: UInt8, blue: UInt8) {
        var pixel = [UInt8](repeating: 0, count: 4)
        try pixel.withUnsafeMutableBytes { buffer in
            let context = try XCTUnwrap(CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
        }
        return (pixel[0], pixel[1], pixel[2])
    }
}
