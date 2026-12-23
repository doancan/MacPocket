import CoreGraphics
import XCTest
@testable import MacPocketCore

/// Which copy of a word is kept when neighbouring parts of a large picture both show it.
final class ScreenTextMergeTests: XCTestCase {
    /// Three parts side by side: 0…1200, 680…1880 and 1360…2560, with seams at 940 and 1620.
    private let size = CGSize(width: 2_560, height: 500)

    func testASmallPictureIsReadInOnePart() {
        XCTAssertEqual(ScreenTextMerge.tiles(for: ScreenTextMerge.tileSize).count, 1)
    }

    func testTilesCoverALargePictureOnceAndStayInsideIt() {
        for size in [CGSize(width: 5_120, height: 2_880), CGSize(width: 1_201, height: 300), CGSize(width: 700, height: 24_001)] {
            let bounds = CGRect(origin: .zero, size: size)
            let tiles = ScreenTextMerge.tiles(for: size)
            XCTAssertGreaterThan(tiles.count, 1)
            XCTAssertEqual(tiles.reduce(0) { $0 + $1.cell.width * $1.cell.height }, size.width * size.height)
            for (index, tile) in tiles.enumerated() {
                XCTAssertTrue(bounds.contains(tile.area))
                XCTAssertTrue(tile.area.contains(tile.cell))
                XCTAssertEqual(tile.area, tile.area.integral)
                XCTAssertLessThanOrEqual(tile.area.width, ScreenTextMerge.tileSize.width)
                XCTAssertLessThanOrEqual(tile.area.height, ScreenTextMerge.tileSize.height)
                XCTAssertFalse(tiles[(index + 1)...].contains { !$0.cell.intersection(tile.cell).isEmpty })
            }
        }
    }

    /// A piece's middle lies further left than the whole word's, so the part with the piece must not decide.
    func testTheWholeWordWinsOverThePieceAtAnEdge() {
        for order in [[0, 1], [1, 0]] {
            var merge = ScreenTextMerge(size: size)
            let lines = [[word("Our", 400, 180), word("Performa", 710, 490)], [word("Performance", 710, 600)]]
            for index in order { merge.add(lines[index], from: index) }
            XCTAssertEqual(merge.areasForCutWords(), [])
            merge.finish()
            XCTAssertEqual(texts(merge), ["Our", "Performance"], "order \(order)")
        }
    }

    func testAWordNoPartShowsWholeIsReadAgain() throws {
        var merge = ScreenTextMerge(size: size)
        merge.add([word("Announc", 600, 600)], from: 0)
        merge.add([word("ouncements", 680, 620), word("today", 1_330, 200)], from: 1)
        let areas = merge.areasForCutWords()
        XCTAssertEqual(areas.count, 1)
        let area = try XCTUnwrap(areas.first)
        XCTAssertTrue(area.contains(CGRect(x: 600, y: 100, width: 700, height: 20)))
        merge.add([word("Announcements", 600, 700), word("today", 1_330, 200)], completingIn: area, number: 0)
        merge.finish()
        XCTAssertEqual(texts(merge), ["Announcements", "today"])
    }

    func testAPieceIsKeptWhenNothingCompletesIt() {
        var merge = ScreenTextMerge(size: size)
        merge.add([word("ouncements", 680, 620)], from: 1)
        merge.add([word("Announc", 600, 600)], from: 0)
        _ = merge.areasForCutWords()
        merge.finish()
        XCTAssertEqual(texts(merge), ["ouncements"], "the larger piece, once")
    }

    /// Words narrower than the two parts' difference in placing them, all along what the parts share.
    func testShortWordsAreNeitherRepeatedNorLost() {
        let words = stride(from: 700.0, through: 1_180, by: 12).enumerated().map { word(["a", "I", "7"][$0 % 3], $1, 5) }
        XCTAssertEqual(texts(merged(words, shift: 0)), words.map(\.text))
        for shift in [-9.0, -4, 4, 9] {
            XCTAssertEqual(texts(merged(words, shift: shift)).sorted(), words.map(\.text).sorted(), "shift \(shift)")
        }
    }

    func testEqualWordsSideBySideKeepTheirNumber() {
        let zeros = stride(from: 700.0, through: 1_180, by: 12).map { word("0", $0, 7) }
        for shift in [-4.0, 0, 4] { XCTAssertEqual(texts(merged(zeros, shift: shift)).count, zeros.count, "shift \(shift)") }
    }

    /// The first two parts' readings of the same words, the second placing them `shift` pixels off.
    private func merged(_ words: [ScreenTextMerge.Word], shift: Double) -> ScreenTextMerge {
        var merge = ScreenTextMerge(size: size)
        merge.add(words, from: 0)
        merge.add(words.map { ScreenTextMerge.Word(text: $0.text, box: $0.box.offsetBy(dx: shift, dy: 0)) }, from: 1)
        _ = merge.areasForCutWords()
        merge.finish()
        return merge
    }

    // MARK: Fixtures

    private func word(_ text: String, _ x: Double, _ width: Double) -> ScreenTextMerge.Word {
        ScreenTextMerge.Word(text: text, box: CGRect(x: x, y: 100, width: width, height: 20))
    }

    private func texts(_ merge: ScreenTextMerge) -> [String] {
        merge.runs.flatMap { $0 }.sorted { $0.box.minX < $1.box.minX }.map(\.text)
    }
}
