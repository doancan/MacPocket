import AppKit
import CoreImage
import XCTest
@testable import MacPocketCore

final class ScreenTextArrangeTests: XCTestCase {
    func testReadingOrderTopToBottomAndLeftToRight() {
        let lines = [
            ScreenTextReader.Line(text: "ikinci", box: CGRect(x: 0.1, y: 0.5, width: 0.2, height: 0.05)),
            ScreenTextReader.Line(text: "sağ", box: CGRect(x: 0.6, y: 0.8, width: 0.2, height: 0.05)),
            ScreenTextReader.Line(text: "sol", box: CGRect(x: 0.1, y: 0.81, width: 0.2, height: 0.05)),
            ScreenTextReader.Line(text: "son", box: CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.05)),
        ]
        XCTAssertEqual(ScreenTextReader.arrange(lines), "sol sağ\nikinci\nson")
        XCTAssertEqual(ScreenTextReader.arrange([]), "")
    }
}

final class ScreenTextTileTests: XCTestCase {
    func testASmallPictureIsReadInOnePart() {
        XCTAssertEqual(ScreenTextReader.tiles(for: ScreenTextReader.tileSize).count, 1)
    }

    func testTilesCoverALargePictureOnceAndStayInsideIt() {
        for size in [CGSize(width: 5_120, height: 2_880), CGSize(width: 1_201, height: 300), CGSize(width: 700, height: 24_001)] {
            let bounds = CGRect(origin: .zero, size: size)
            let tiles = ScreenTextReader.tiles(for: size)
            XCTAssertGreaterThan(tiles.count, 1)
            XCTAssertEqual(tiles.reduce(0) { $0 + $1.cell.width * $1.cell.height }, size.width * size.height)
            for (index, tile) in tiles.enumerated() {
                XCTAssertTrue(bounds.contains(tile.area))
                XCTAssertTrue(tile.area.contains(tile.cell))
                XCTAssertEqual(tile.area, tile.area.integral)
                XCTAssertLessThanOrEqual(tile.area.width, ScreenTextReader.tileSize.width)
                XCTAssertLessThanOrEqual(tile.area.height, ScreenTextReader.tileSize.height)
                XCTAssertFalse(tiles[(index + 1)...].contains { !$0.cell.intersection(tile.cell).isEmpty })
            }
        }
    }

    func testAWordOnTheSeamIsKnownToBothTiles() throws {
        let tiles = ScreenTextReader.tiles(for: CGSize(width: 1_600, height: 500))
        let left = try XCTUnwrap(tiles.first), right = try XCTUnwrap(tiles.last)
        let word = CGRect(x: left.cell.maxX - 31, y: 100, width: 60, height: 14)
        XCTAssertTrue(left.owns(word) && right.owns(word))
        XCTAssertTrue(left.isOnSeam(word) && right.isOnSeam(word))
        XCTAssertTrue(ScreenTextReader.Tile.sameWord(word, word.offsetBy(dx: 2, dy: 1)))
        XCTAssertFalse(ScreenTextReader.Tile.sameWord(word, word.offsetBy(dx: 0, dy: 18)))
        let inside = word.offsetBy(dx: 40, dy: 0)
        XCTAssertTrue(!left.owns(inside) && right.isOnSeam(inside), "left may have placed it close enough to own it")
        XCTAssertFalse(right.owns(word.offsetBy(dx: -40, dy: 0)))
    }
}

final class ScreenTextVisionTests: XCTestCase {
    private func image(_ text: String) throws -> CGImage {
        let size = NSSize(width: 900, height: 220)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.white.setFill()
            rect.fill()
            (text as NSString).draw(at: NSPoint(x: 30, y: 80), withAttributes: [.font: NSFont.systemFont(ofSize: 56), .foregroundColor: NSColor.black])
            return true
        }
        return try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
    }

    func testRecognizesTurkishTextOnDevice() throws {
        try XCTSkipIf(TestEnvironment.isVirtualMachine, "Vision text recognition is unavailable in virtual machines")
        let text = try ScreenTextReader.text(in: image("Merhaba Dünya 2026"))
        XCTAssertEqual(text.trimmingCharacters(in: .whitespacesAndNewlines), "Merhaba Dünya 2026")
    }

    /// "Copy Text" reads an edited screenshot as shown, so pixelated text must be out of the reader's reach.
    func testPixelatedTextIsNotRead() throws {
        try XCTSkipIf(TestEnvironment.isVirtualMachine, "Vision text recognition is unavailable in virtual machines")
        let original = try image("MacPocket 2026")
        XCTAssertEqual(try ScreenTextReader.text(in: original).trimmingCharacters(in: .whitespacesAndNewlines), "MacPocket 2026")
        let hidden = try XCTUnwrap(AnnotationRenderer.render(original, annotations: [
            .pixelate(CGRect(x: 0, y: 0, width: original.width, height: original.height), block: 60),
        ]))
        XCTAssertFalse(try ScreenTextReader.text(in: hidden).contains("MacPocket"))
    }

    /// Given either picture whole, Vision loses or garbles words: the letters are too small for its size.
    func testReadsSmallTextInLargeCapturesWithoutLosingOrRepeatingWords() throws {
        try XCTSkipIf(TestEnvironment.isVirtualMachine, "Vision text recognition is unavailable in virtual machines")
        // A long scrolling capture, and a desktop whose lines run across every seam between two parts.
        for (size, fontSize, sentence) in [(CGSize(width: 1_600, height: 8_000), 22.0, "is on the scrolling page"),
                                           (CGSize(width: 2_560, height: 1_440), 15, String(repeating: "keeps words whole between two parts and ", count: 8) + "ends")] {
            let count = Int(size.height) / 80
            let expected = (0..<count).map { "Row \(1_000 + $0) \(sentence)" }
            let read = try ScreenTextReader.text(in: page(expected, size: size, fontSize: fontSize)).split(separator: "\n").map(String.init)
            XCTAssertEqual(read, expected)
        }
    }

    private func page(_ lines: [String], size: CGSize, fontSize: CGFloat) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        let previous = NSGraphicsContext.current
        defer { NSGraphicsContext.current = previous }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        for (index, line) in lines.enumerated() {
            (line as NSString).draw(at: NSPoint(x: 40, y: size.height - 50 - CGFloat(index) * 80),
                                    withAttributes: [.font: NSFont.systemFont(ofSize: fontSize), .foregroundColor: NSColor.black])
        }
        return try XCTUnwrap(context.makeImage())
    }

    /// Text in other Latin-script languages keeps its letters instead of being "corrected" into Turkish or English.
    func testRecognizesGermanTextOnDevice() throws {
        try XCTSkipIf(TestEnvironment.isVirtualMachine, "Vision text recognition is unavailable in virtual machines")
        let text = try ScreenTextReader.text(in: image("Größe Straße Brötchen"))
        XCTAssertEqual(text.trimmingCharacters(in: .whitespacesAndNewlines), "Größe Straße Brötchen")
    }

    func testRecognitionLanguagesPutTurkishAndEnglishFirstThenThePersonsOthers() {
        let supported = ["en-US", "fr-FR", "de-DE", "tr-TR", "ja-JP"]
        XCTAssertEqual(ScreenTextReader.recognitionLanguages(supported: supported, preferred: ["de-AT", "en-GB", "ja-JP", "xx-YY"]),
                       ["tr-TR", "en-US", "de-DE", "ja-JP"])
        XCTAssertEqual(ScreenTextReader.recognitionLanguages(supported: supported, preferred: []), ["tr-TR", "en-US"])
        XCTAssertEqual(ScreenTextReader.recognitionLanguages(supported: ["en-US"], preferred: ["tr-TR"]), ["en-US"])
    }

    func testReadsAQRCode() throws {
        let filter = try XCTUnwrap(CIFilter(name: "CIQRCodeGenerator"))
        filter.setValue(Data("https://example.com/macpocket".utf8), forKey: "inputMessage")
        let output = try XCTUnwrap(filter.outputImage).transformed(by: CGAffineTransform(scaleX: 12, y: 12))
        let cgImage = try XCTUnwrap(CIContext().createCGImage(output, from: output.extent))
        XCTAssertEqual(try ScreenTextReader.codes(in: cgImage), ["https://example.com/macpocket"])
    }
}

final class PickedColorTests: XCTestCase {
    func testFormats() {
        let cobalt = PickedColor(red: 10 / 255, green: 92 / 255, blue: 1)
        XCTAssertEqual(cobalt.formatted(.hex), "#0A5CFF")
        XCTAssertEqual(cobalt.formatted(.rgb), "rgb(10, 92, 255)")
        XCTAssertEqual(cobalt.formatted(.hsl), "hsl(220, 100%, 52%)")
        XCTAssertEqual(PickedColor(red: 1, green: 0.5, blue: 0).formatted(.swiftUI), "Color(red: 1, green: 0.5, blue: 0)")
    }

    func testGreyHasNoHueAndValuesClamp() {
        XCTAssertEqual(PickedColor(red: 0.5, green: 0.5, blue: 0.5).formatted(.hsl), "hsl(0, 0%, 50%)")
        XCTAssertEqual(PickedColor(red: 2, green: -1, blue: 0).formatted(.hex), "#FF0000")
    }
}
