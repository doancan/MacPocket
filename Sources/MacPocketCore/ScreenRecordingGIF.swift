import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Which moments of a recorded video become GIF frames, how long each one shows and how big they are.
public struct RecordingGIFPlan: Equatable, Sendable {
    /// Smooth enough for pointer movement and typing, at a fraction of a video's frame count.
    public static let framesPerSecond = 15
    /// Wide enough to read text in a pull request or a chat, small enough to upload.
    public static let maximumWidth = 960

    public let width: Int
    public let height: Int
    /// Seconds into the video, one per frame.
    public let frameTimes: [Double]
    /// How long each frame shows, in seconds. GIF stores whole hundredths, so the delays alternate (7, 6, 7 … at
    /// 15 fps) and add up to the video's length rounded to the hundredth instead of drifting from it.
    public let frameDelays: [Double]

    public init(width: Int, height: Int, frameTimes: [Double], frameDelays: [Double]) {
        self.width = width
        self.height = height
        self.frameTimes = frameTimes
        self.frameDelays = frameDelays
    }

    /// Nil when the video has no length or no picture. A video narrower than `maximumWidth` keeps its size; a wider
    /// one is scaled down, keeping its proportions.
    public static func plan(duration: Double, videoSize: CGSize, framesPerSecond: Int = framesPerSecond,
                            maximumWidth: Int = maximumWidth) -> RecordingGIFPlan? {
        guard duration.isFinite, duration > 0, framesPerSecond > 0, maximumWidth > 0,
              videoSize.width.isFinite, videoSize.height.isFinite, videoSize.width >= 1, videoSize.height >= 1 else { return nil }
        let scale = min(1, CGFloat(maximumWidth) / videoSize.width)
        let width = max(1, Int((videoSize.width * scale).rounded()))
        let height = max(1, Int((videoSize.height * scale).rounded()))

        let rate = Double(framesPerSecond)
        let hundredths = { (seconds: Double) in Int((seconds * 100).rounded()) }
        let total = max(1, hundredths(duration))
        // Frame i starts at i / rate; only frames that start before the end show for at least a hundredth.
        var starts: [Int] = []
        while starts.isEmpty || hundredths(Double(starts.count) / rate) < total {
            starts.append(hundredths(Double(starts.count) / rate))
        }
        let ends = Array(starts.dropFirst()) + [total]
        return RecordingGIFPlan(width: width, height: height,
                                frameTimes: starts.indices.map { Double($0) / rate },
                                frameDelays: zip(starts, ends).map { Double($1 - $0) / 100 })
    }
}

/// Writes frames into a GIF that loops forever, one frame at a time.
///
/// ImageIO's multi-frame GIF destination keeps every added frame decoded in memory until it finishes (about 4–6 MB
/// a frame at 960 × 540, so gigabytes for a minute of recording). Here ImageIO encodes each frame on its own, with
/// its own palette, and the frame's blocks are appended to the file straight away, so memory stays at two frames.
/// Like most of a screen recording, most of a frame is usually what the frame before showed: only the rectangle that
/// changed is written, and a frame that changed nothing lengthens the one before instead.
public final class RecordingGIFWriter {
    public enum Failure: Error, LocalizedError, Equatable {
        case cannotCreate
        /// ImageIO could not encode a frame, or produced data this writer does not understand.
        case cannotEncodeFrame
        case noFrames

        public var errorDescription: String? {
            switch self {
            case .cannotCreate: String(localized: "GIF dosyası klasörde oluşturulamadı")
            case .cannotEncodeFrame: String(localized: "bir kare GIF’e dönüştürülemedi")
            case .noFrames: String(localized: "Kayıtta görüntü yok.")
            }
        }
    }

    private let handle: FileHandle
    private var canvas: FrameCanvas?
    /// The last changed frame, written once the next change (or the end) says how long it shows.
    private var pending: (frame: EncodedFrame, left: Int, top: Int, delay: Double)?
    private var finished = false

    /// Creates (or empties) the file at `url`.
    public init(url: URL) throws {
        guard FileManager.default.createFile(atPath: url.path, contents: nil),
              let handle = try? FileHandle(forWritingTo: url) else { throw Failure.cannotCreate }
        self.handle = handle
    }

    deinit { try? handle.close() }

    /// The first frame sets the GIF's size; a later frame of another size is scaled to it.
    public func add(_ image: CGImage, delay: Double) throws {
        if canvas == nil {
            canvas = try FrameCanvas(width: image.width, height: image.height)
            try handle.write(contentsOf: Self.header(width: image.width, height: image.height))
        }
        guard var canvas else { return }
        let changed = canvas.draw(image)
        self.canvas = canvas
        guard let changed else {
            pending?.delay += delay
            return
        }
        try writePending()
        pending = (try Self.encodedFrame(canvas.image(of: changed)), changed.x, changed.y, delay)
    }

    public func finish() throws {
        guard !finished else { return }
        guard canvas != nil else { throw Failure.noFrames }
        try writePending()
        try handle.write(contentsOf: Data([0x3B]))
        try handle.close()
        finished = true
    }

    private func writePending() throws {
        guard let pending else { return }
        // A frame shows for at most 65,535 hundredths of a second; a longer still picture is written again.
        var left = pending.delay.isFinite ? max(0, Int((pending.delay * 100).rounded())) : 0
        repeat {
            let delay = UInt16(clamping: left)
            try handle.write(contentsOf: pending.frame.blocks(left: pending.left, top: pending.top, delayHundredths: delay))
            left -= Int(delay)
        } while left > 0
        self.pending = nil
    }

    /// GIF89a, no global palette (every frame brings its own), and the NETSCAPE2.0 extension with a loop count of 0:
    /// play again and again.
    static func header(width: Int, height: Int) -> Data {
        var data = Data("GIF89a".utf8)
        data.append(littleEndian: UInt16(clamping: width))
        data.append(littleEndian: UInt16(clamping: height))
        data.append(contentsOf: [0x70, 0x00, 0x00])
        data.append(contentsOf: [0x21, 0xFF, 0x0B])
        data.append(contentsOf: Data("NETSCAPE2.0".utf8))
        data.append(contentsOf: [0x03, 0x01, 0x00, 0x00, 0x00])
        return data
    }

    static func encodedFrame(_ image: CGImage) throws -> EncodedFrame {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data as CFMutableData, UTType.gif.identifier as CFString, 1, nil) else {
            throw Failure.cannotEncodeFrame
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw Failure.cannotEncodeFrame }
        return try EncodedFrame(singleFrameGIF: data as Data)
    }

    /// The parts of a one-frame GIF that another GIF needs to show the same frame.
    struct EncodedFrame: Equatable {
        let width: Int
        let height: Int
        /// The frame's palette: its own, or the file's global one.
        let colorTable: Data
        let interlaced: Bool
        let transparentIndex: UInt8?
        /// From the LZW minimum code size through the block terminator, copied as is.
        let imageData: Data

        init(singleFrameGIF gif: Data) throws {
            var reader = GIFReader(bytes: [UInt8](gif))
            let signature = try reader.take(6)
            guard signature == Array("GIF87a".utf8) || signature == Array("GIF89a".utf8) else { throw Failure.cannotEncodeFrame }
            _ = try reader.take(4) // the logical screen size; the image descriptor below has the frame's own
            let screenFlags = try reader.byte()
            _ = try reader.take(2)
            let globalTable: [UInt8]? = try (screenFlags & 0x80 != 0 ? reader.take(Self.tableLength(screenFlags)) : nil)
            var transparentIndex: UInt8?
            while true {
                switch try reader.byte() {
                case 0x21:
                    let label = try reader.byte()
                    if label == 0xF9 {
                        let length = Int(try reader.byte())
                        let control = try reader.take(length)
                        if control.count == 4, control[0] & 0x01 != 0 { transparentIndex = control[3] }
                    }
                    try reader.skipSubBlocks()
                case 0x2C:
                    _ = try reader.take(4) // left and top
                    let size = try reader.take(4)
                    let flags = try reader.byte()
                    let localTable: [UInt8]? = try (flags & 0x80 != 0 ? reader.take(Self.tableLength(flags)) : nil)
                    guard let table = localTable ?? globalTable else { throw Failure.cannotEncodeFrame }
                    let dataStart = reader.offset
                    _ = try reader.byte() // LZW minimum code size
                    try reader.skipSubBlocks()
                    width = Int(size[0]) | Int(size[1]) << 8
                    height = Int(size[2]) | Int(size[3]) << 8
                    colorTable = Data(table)
                    interlaced = flags & 0x40 != 0
                    self.transparentIndex = transparentIndex
                    imageData = Data(reader.bytes[dataStart..<reader.offset])
                    return
                default:
                    throw Failure.cannotEncodeFrame
                }
            }
        }

        /// A graphic control extension with the delay, then the image at `left`, `top` with its palette as a local one.
        func blocks(left: Int, top: Int, delayHundredths: UInt16) -> Data {
            var data = Data([0x21, 0xF9, 0x04])
            // Disposal 1: leave the frame in place, so the next frame only has to cover what changed.
            data.append((1 << 2) | (transparentIndex == nil ? 0 : 1))
            data.append(littleEndian: delayHundredths)
            data.append(contentsOf: [transparentIndex ?? 0, 0x00])
            data.append(0x2C)
            data.append(littleEndian: UInt16(clamping: left))
            data.append(littleEndian: UInt16(clamping: top))
            data.append(littleEndian: UInt16(clamping: width))
            data.append(littleEndian: UInt16(clamping: height))
            data.append(0x80 | (interlaced ? 0x40 : 0) | Self.tableSizeBits(colorTable.count))
            data.append(colorTable)
            data.append(imageData)
            return data
        }

        /// A palette of 2^(n+1) colours is stored as n in the low three bits.
        private static func tableLength(_ flags: UInt8) -> Int { 3 << (Int(flags & 0x07) + 1) }

        private static func tableSizeBits(_ length: Int) -> UInt8 {
            UInt8((0...7).first { 3 << ($0 + 1) == length } ?? 7)
        }
    }

    /// The picture as the GIF shows it after the last frame, as 8-bit sRGB pixels.
    struct FrameCanvas {
        struct Rect: Equatable {
            let x, y, width, height: Int
        }

        /// A channel that moved by this much or less is the video codec's noise, not a change on screen: without it,
        /// every decoded frame differs everywhere (21 MB instead of 0.35 MB for 30 s of a Retina screen with one
        /// moving window). 6 keeps nearly all of that saving (10 saves 2 % more, 4 is half again as big) while a
        /// faint hover or selection highlight still counts as a change.
        static let noiseTolerance = 6

        let width: Int
        let height: Int
        /// What the GIF shows now. Pixels change only inside written rectangles, so slow drift is caught too.
        private var shown: [UInt8]
        private var incoming: [UInt8]
        private var drawnBefore = false
        private static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        private static let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue

        init(width: Int, height: Int) throws {
            guard width > 0, height > 0 else { throw Failure.cannotEncodeFrame }
            self.width = width
            self.height = height
            shown = [UInt8](repeating: 0, count: width * height * 4)
            incoming = shown
        }

        /// Draws `image` over the whole canvas and returns the rectangle that changed: all of it the first time, nil
        /// when nothing did.
        mutating func draw(_ image: CGImage) -> Rect? {
            let (width, height) = (self.width, self.height)
            incoming.withUnsafeMutableBytes { buffer in
                guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                              bytesPerRow: width * 4, space: Self.colorSpace, bitmapInfo: Self.bitmapInfo) else { return }
                context.clear(CGRect(x: 0, y: 0, width: width, height: height))
                context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            }
            guard drawnBefore else {
                drawnBefore = true
                swap(&shown, &incoming)
                return Rect(x: 0, y: 0, width: width, height: height)
            }
            guard let changed = Self.changedRect(shown, incoming, width: width, height: height, tolerance: Self.noiseTolerance) else { return nil }
            for row in changed.y..<(changed.y + changed.height) {
                let start = (row * width + changed.x) * 4
                shown.replaceSubrange(start..<start + changed.width * 4, with: incoming[start..<start + changed.width * 4])
            }
            return changed
        }

        /// The smallest rectangle, origin top-left, outside which no channel of `new` differs from `old` by more than
        /// `tolerance`.
        static func changedRect(_ old: [UInt8], _ new: [UInt8], width: Int, height: Int, tolerance: Int) -> Rect? {
            old.withUnsafeBufferPointer { oldBuffer in
                new.withUnsafeBufferPointer { newBuffer in
                    guard let oldBytes = oldBuffer.baseAddress, let newBytes = newBuffer.baseAddress else { return nil }
                    // Plain loops over pointers: this runs over every pixel of every frame.
                    func differs(_ pixel: Int) -> Bool {
                        var channel = pixel * 4
                        let end = channel + 4
                        while channel < end {
                            if abs(Int(oldBytes[channel]) - Int(newBytes[channel])) > tolerance { return true }
                            channel += 1
                        }
                        return false
                    }
                    var top = height, bottom = -1, left = width, right = -1
                    var row = 0
                    while row < height {
                        let rowStart = row * width
                        var first = 0
                        while first < width, !differs(rowStart + first) { first += 1 }
                        if first < width {
                            var last = width - 1
                            // Only columns right of what is already known to change can widen the rectangle.
                            while last > max(first, right), !differs(rowStart + last) { last -= 1 }
                            top = min(top, row)
                            bottom = row
                            left = min(left, first)
                            right = max(right, last)
                        }
                        row += 1
                    }
                    guard bottom >= 0 else { return nil }
                    return Rect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
                }
            }
        }

        /// The pixels inside `rect` as an image of their own.
        func image(of rect: Rect) throws -> CGImage {
            var region = Data(capacity: rect.width * rect.height * 4)
            shown.withUnsafeBufferPointer { bytes in
                for row in rect.y..<(rect.y + rect.height) {
                    let start = (row * width + rect.x) * 4
                    region.append(bytes.baseAddress! + start, count: rect.width * 4)
                }
            }
            guard let provider = CGDataProvider(data: region as CFData),
                  let image = CGImage(width: rect.width, height: rect.height, bitsPerComponent: 8, bitsPerPixel: 32,
                                      bytesPerRow: rect.width * 4, space: Self.colorSpace, bitmapInfo: CGBitmapInfo(rawValue: Self.bitmapInfo),
                                      provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else {
                throw Failure.cannotEncodeFrame
            }
            return image
        }
    }

    private struct GIFReader {
        let bytes: [UInt8]
        var offset = 0

        mutating func byte() throws -> UInt8 {
            guard offset < bytes.count else { throw Failure.cannotEncodeFrame }
            defer { offset += 1 }
            return bytes[offset]
        }

        mutating func take(_ count: Int) throws -> [UInt8] {
            guard count >= 0, offset + count <= bytes.count else { throw Failure.cannotEncodeFrame }
            defer { offset += count }
            return Array(bytes[offset..<offset + count])
        }

        /// Data sub-blocks: a length byte and that many bytes, until a zero length.
        mutating func skipSubBlocks() throws {
            while true {
                let length = Int(try byte())
                guard length > 0 else { return }
                _ = try take(length)
            }
        }
    }
}

private extension Data {
    mutating func append(littleEndian value: UInt16) {
        append(contentsOf: [UInt8(value & 0xFF), UInt8(value >> 8)])
    }
}
