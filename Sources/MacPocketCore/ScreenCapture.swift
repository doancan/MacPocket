import CoreGraphics
import Foundation
import Vision

/// Text and codes read from an image, on the device (Vision), never sent anywhere.
public enum ScreenTextReader {
    public struct Line: Equatable, Sendable {
        public let text: String
        /// Normalized, origin bottom-left (Vision's convention).
        public let box: CGRect

        public init(text: String, box: CGRect) { self.text = text; self.box = box }
    }

    /// Reading order: top to bottom; fragments on the same visual row are joined left to right with a space.
    public static func arrange(_ lines: [Line]) -> String {
        let sorted = lines.sorted { $0.box.midY > $1.box.midY }
        var rows: [[Line]] = []
        for line in sorted {
            // Same row when the vertical centers are within half a line height.
            if let last = rows.last?.first, abs(last.box.midY - line.box.midY) < max(last.box.height, line.box.height) * 0.5 {
                rows[rows.count - 1].append(line)
            } else {
                rows.append([line])
            }
        }
        return rows.map { $0.sorted { $0.box.minX < $1.box.minX }.map(\.text).joined(separator: " ") }.joined(separator: "\n")
    }

    /// Recognizes text in Turkish and English first, then the person's other languages Vision supports; Vision also
    /// detects the language itself, so text in a language not on the list keeps its letters.
    ///
    /// Vision misses most of a picture that is large compared with its letters, such as a 5K screen or a long scrolling
    /// capture, so such a picture is read in parts. Stops early when the current task is cancelled.
    public static func text(in image: CGImage) throws -> String {
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let tiles = tiles(for: bounds.size)
        guard tiles.count > 1 else {
            return arrange(try observations(in: image).map { Line(text: $0.text.string, box: $0.box) })
        }
        var lines: [Line] = []
        var seamWords: [CGRect] = []
        for tile in tiles {
            try Task.checkCancellation()
            let part = try copy(of: tile.area, in: image)
            for (text, box) in try observations(in: part) {
                let words = words(of: text, lineBox: box, in: tile.area).filter { word in
                    guard tile.owns(word.box) else { return false }
                    guard tile.isOnSeam(word.box) else { return true }
                    // The neighbouring tile may have placed the same word on its own side.
                    guard !seamWords.contains(where: { Tile.sameWord($0, word.box) }) else { return false }
                    seamWords.append(word.box)
                    return true
                }
                guard let first = words.first else { continue }
                let area = words.dropFirst().reduce(first.box) { $0.union($1.box) }
                lines.append(Line(text: words.map(\.text).joined(separator: " "),
                                  box: CGRect(x: area.minX / bounds.width, y: 1 - area.maxY / bounds.height,
                                              width: area.width / bounds.width, height: area.height / bounds.height)))
            }
        }
        return arrange(lines)
    }

    private enum Failure: Error { case bitmap }

    /// The area as a bitmap of its own. Vision reads past the end of a `cropping(to:)` image that reaches its source's
    /// last pixels and crashes.
    private static func copy(of area: CGRect, in image: CGImage) throws -> CGImage {
        guard let context = CGContext(data: nil, width: Int(area.width), height: Int(area.height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw Failure.bitmap }
        context.draw(image, in: CGRect(x: -area.minX, y: area.maxY - CGFloat(image.height), width: CGFloat(image.width), height: CGFloat(image.height)))
        guard let part = context.makeImage() else { throw Failure.bitmap }
        return part
    }

    private static func observations(in image: CGImage) throws -> [(text: VNRecognizedText, box: CGRect)] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        let supported = (try? request.supportedRecognitionLanguages()) ?? []
        request.recognitionLanguages = recognitionLanguages(supported: supported, preferred: Locale.preferredLanguages)
        try VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { observation in
            observation.topCandidates(1).first.map { ($0, observation.boundingBox) }
        }
    }

    /// A line's words with their boxes in pixels of the whole image, origin top-left.
    private static func words(of line: VNRecognizedText, lineBox: CGRect, in area: CGRect) -> [(text: String, box: CGRect)] {
        line.string.split(separator: " ").map { word in
            let box = (try? line.boundingBox(for: word.startIndex..<word.endIndex))?.boundingBox ?? lineBox
            return (String(word), CGRect(x: area.minX + box.minX * area.width, y: area.minY + (1 - box.maxY) * area.height,
                                         width: box.width * area.width, height: box.height * area.height))
        }
    }

    /// One part of a large image, in pixels with the origin top-left.
    struct Tile: Equatable {
        /// The part whose words this tile reports: cells cover the image without overlapping.
        let cell: CGRect
        /// What Vision is given: the cell with some of its surroundings, so a word on the cell's edge is read whole.
        let area: CGRect

        /// More than two tiles' boxes for one word differ: Vision places a word in its line only roughly.
        private static let seam: CGFloat = 20

        func owns(_ word: CGRect) -> Bool {
            cell.insetBy(dx: -Self.seam, dy: -Self.seam).contains(CGPoint(x: word.midX, y: word.midY))
        }

        /// Whether another tile may own the word too: twice the tolerance, as that tile may have placed it further out.
        func isOnSeam(_ word: CGRect) -> Bool {
            !cell.insetBy(dx: 2 * Self.seam, dy: 2 * Self.seam).contains(CGPoint(x: word.midX, y: word.midY))
        }

        static func sameWord(_ first: CGRect, _ second: CGRect) -> Bool {
            let shared = first.intersection(second)
            return shared.width * shared.height > 0.5 * min(first.width * first.height, second.width * second.height)
        }
    }

    /// The largest picture Vision reads 12-pixel letters in reliably (measured on macOS 27).
    static let tileSize = CGSize(width: 1_200, height: 1_000)
    /// The least two neighbouring tiles share: wide enough for a long word, high enough for a headline.
    private static let tileOverlap = CGSize(width: 400, height: 200)

    static func tiles(for size: CGSize) -> [Tile] {
        /// Tiles of one length spread evenly, with the cells meeting in the middle of what two tiles share.
        func spans(_ length: CGFloat, tile: CGFloat, overlap: CGFloat) -> [(cell: ClosedRange<CGFloat>, area: ClosedRange<CGFloat>)] {
            guard length > tile else { return [(0...length, 0...length)] }
            let count = Int(((length - overlap) / (tile - overlap)).rounded(.up))
            let starts = (0..<count).map { ((length - tile) * CGFloat($0) / CGFloat(count - 1)).rounded() }
            let seams = zip(starts, starts.dropFirst()).map { (($0 + tile + $1) / 2).rounded() }
            return starts.indices.map { index in
                ((index == 0 ? 0 : seams[index - 1])...(index == count - 1 ? length : seams[index]), starts[index]...(starts[index] + tile))
            }
        }
        func rect(_ x: ClosedRange<CGFloat>, _ y: ClosedRange<CGFloat>) -> CGRect {
            CGRect(x: x.lowerBound, y: y.lowerBound, width: x.upperBound - x.lowerBound, height: y.upperBound - y.lowerBound)
        }
        let columns = spans(size.width, tile: tileSize.width, overlap: tileOverlap.width)
        return spans(size.height, tile: tileSize.height, overlap: tileOverlap.height).flatMap { row in
            columns.map { Tile(cell: rect($0.cell, row.cell), area: rect($0.area, row.area)) }
        }
    }

    /// Turkish and English, then each preferred language Vision supports (matched by language code), without repeats.
    static func recognitionLanguages(supported: [String], preferred: [String]) -> [String] {
        func code(_ identifier: String) -> String { Locale(identifier: identifier).language.languageCode?.identifier ?? identifier }
        var languages = ["tr-TR", "en-US"].filter(supported.contains)
        for language in preferred {
            let wanted = code(language)
            guard !languages.contains(where: { code($0) == wanted }),
                  let match = supported.first(where: { $0 == language }) ?? supported.first(where: { code($0) == wanted }) else { continue }
            languages.append(match)
        }
        return languages
    }

    /// QR codes and other barcodes' contents.
    public static func codes(in image: CGImage) throws -> [String] {
        let request = VNDetectBarcodesRequest()
        try VNImageRequestHandler(cgImage: image).perform([request])
        var seen = Set<String>()
        return (request.results ?? []).compactMap(\.payloadStringValue).filter { seen.insert($0).inserted }
    }
}

/// A picked color in the formats people paste into code and design tools.
public struct PickedColor: Hashable, Sendable {
    /// sRGB components, 0…1.
    public let red: Double, green: Double, blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = min(max(red, 0), 1)
        self.green = min(max(green, 0), 1)
        self.blue = min(max(blue, 0), 1)
    }

    public enum Format: String, CaseIterable, Codable, Sendable { case hex, rgb, hsl, swiftUI }

    private func byte(_ value: Double) -> Int { Int((value * 255).rounded()) }

    public func formatted(_ format: Format) -> String {
        switch format {
        case .hex: String(format: "#%02X%02X%02X", byte(red), byte(green), byte(blue))
        case .rgb: "rgb(\(byte(red)), \(byte(green)), \(byte(blue)))"
        case .hsl: hslText
        case .swiftUI:
            "Color(red: \(Self.short(red)), green: \(Self.short(green)), blue: \(Self.short(blue)))"
        }
    }

    private var hslText: String {
        let (hue, saturation, lightness) = hsl
        return "hsl(\(Int(hue.rounded())), \(Int((saturation * 100).rounded()))%, \(Int((lightness * 100).rounded()))%)"
    }

    private static func short(_ value: Double) -> String {
        String(format: "%.3f", value).replacingOccurrences(of: #"\.?0+$"#, with: "", options: .regularExpression)
    }

    /// Hue in degrees, saturation and lightness 0…1.
    public var hsl: (Double, Double, Double) {
        let maximum = max(red, green, blue), minimum = min(red, green, blue)
        let lightness = (maximum + minimum) / 2
        let delta = maximum - minimum
        guard delta > 0 else { return (0, 0, lightness) }
        let saturation = delta / (1 - abs(2 * lightness - 1))
        var hue: Double
        switch maximum {
        case red: hue = ((green - blue) / delta).truncatingRemainder(dividingBy: 6)
        case green: hue = (blue - red) / delta + 2
        default: hue = (red - green) / delta + 4
        }
        hue *= 60
        if hue < 0 { hue += 360 }
        return (hue, saturation, lightness)
    }
}
