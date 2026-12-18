import XCTest
@testable import MacPocketCore

final class ScreenRulerTests: XCTestCase {
    private let white: UInt32 = 0xFFFF_FFFF, black: UInt32 = 0x0000_00FF, nearWhite: UInt32 = 0xFAFA_FAFF

    func testTheRunStopsAtTheFirstDifferentPixelOnEachSide() {
        // An 8-pixel white bar between black pixels; the pointer is on the third white pixel.
        let line = [black, black] + Array(repeating: white, count: 8) + [black]
        let run = ScreenRuler.run(in: line, at: 4)
        XCTAssertEqual(run.before, 2)
        XCTAssertEqual(run.after, 5)
        XCTAssertEqual(run.length, 8)
    }

    func testNearlyEqualPixelsBelongToTheSameSurface() {
        let line = [black, white, nearWhite, white, black]
        XCTAssertEqual(ScreenRuler.run(in: line, at: 2).length, 3)
    }

    func testAUniformLineRunsToTheScreenEdges() {
        let line = Array(repeating: white, count: 10)
        let run = ScreenRuler.run(in: line, at: 0)
        XCTAssertEqual(run.before, 0)
        XCTAssertEqual(run.after, 9)
        XCTAssertEqual(run.length, 10)
    }

    func testAPointOutsideTheLineMeasuresNothing() {
        XCTAssertEqual(ScreenRuler.run(in: [white, white], at: 5).length, 0)
        XCTAssertEqual(ScreenRuler.run(in: [], at: 0).length, 0)
    }

    func testLabelsArePointsWithPixelsOnRetina() {
        XCTAssertEqual(ScreenRuler.label(widthPixels: 240, heightPixels: 96, scale: 2), "120 × 48 pt  ·  240 × 96 px")
        XCTAssertEqual(ScreenRuler.label(widthPixels: 120, heightPixels: 48, scale: 1), "120 × 48 pt")
        XCTAssertEqual(ScreenRuler.label(widthPixels: 3, heightPixels: 2, scale: 2), "1.5 × 1 pt  ·  3 × 2 px")
    }

    func testTheCopiedSizeIsPoints() {
        XCTAssertEqual(ScreenRuler.copyText(widthPixels: 240, heightPixels: 96, scale: 2), "120 × 48")
    }
}
