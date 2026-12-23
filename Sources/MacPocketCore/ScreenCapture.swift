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
        var merge = ScreenTextMerge(size: CGSize(width: image.width, height: image.height))
        for (index, tile) in merge.tiles.enumerated() {
            for line in try words(in: tile.area, of: image) { merge.add(line, from: index) }
        }
        for (number, area) in merge.areasForCutWords().enumerated() {
            for line in try words(in: area, of: image) { merge.add(line, completingIn: area, number: number) }
        }
        merge.finish()
        return arrange(merge.runs.map { run in
            let box = run.dropFirst().reduce(run[0].box) { $0.union($1.box) }
            return Line(text: run.map(\.text).joined(separator: " "),
                        box: CGRect(x: box.minX / CGFloat(image.width), y: 1 - box.maxY / CGFloat(image.height),
                                    width: box.width / CGFloat(image.width), height: box.height / CGFloat(image.height)))
        })
    }

    /// The words Vision reads in one area, line by line, with their boxes in pixels of the whole image (origin top-left).
    /// Each area's bitmap and Vision's working memory are freed before the next is read.
    private static func words(in area: CGRect, of image: CGImage) throws -> [[ScreenTextMerge.Word]] {
        try Task.checkCancellation()
        return try autoreleasepool {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.automaticallyDetectsLanguage = true
            let supported = (try? request.supportedRecognitionLanguages()) ?? []
            request.recognitionLanguages = recognitionLanguages(supported: supported, preferred: Locale.preferredLanguages)
            try VNImageRequestHandler(cgImage: try copy(of: area, in: image)).perform([request])
            return (request.results ?? []).compactMap { observation in
                observation.topCandidates(1).first.map { words(of: $0, lineBox: observation.boundingBox, in: area) }
            }
        }
    }

    private enum Failure: Error { case bitmap }

    /// The area as a bitmap of its own. Vision can read past the end of a `cropping(to:)` image that reaches its source's
    /// last pixels, as an area capture may, and crash.
    private static func copy(of area: CGRect, in image: CGImage) throws -> CGImage {
        guard let context = CGContext(data: nil, width: Int(area.width), height: Int(area.height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw Failure.bitmap }
        context.draw(image, in: CGRect(x: -area.minX, y: area.maxY - CGFloat(image.height), width: CGFloat(image.width), height: CGFloat(image.height)))
        guard let part = context.makeImage() else { throw Failure.bitmap }
        return part
    }

    /// A line's words with their boxes in pixels of the whole image, origin top-left.
    private static func words(of line: VNRecognizedText, lineBox: CGRect, in area: CGRect) -> [ScreenTextMerge.Word] {
        line.string.split(separator: " ").map { word in
            let box = (try? line.boundingBox(for: word.startIndex..<word.endIndex))?.boundingBox ?? lineBox
            return ScreenTextMerge.Word(text: String(word), box: CGRect(x: area.minX + box.minX * area.width, y: area.minY + (1 - box.maxY) * area.height,
                                                                       width: box.width * area.width, height: box.height * area.height))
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
