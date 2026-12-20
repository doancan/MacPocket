import Foundation
import XCTest
@testable import MacPocketClipboard

final class ClipboardPauseTests: XCTestCase {
    func testATimedPauseSkipsCopiesUntilItEnds() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let pause = ClipboardPause.lasting(.seconds(15 * 60), from: start)
        XCTAssertEqual(pause, .until(start.addingTimeInterval(900)))
        let during = pause.handleCopy(at: start.addingTimeInterval(899))
        XCTAssertTrue(during.skip)
        XCTAssertEqual(during.remaining, pause)
        let after = pause.handleCopy(at: start.addingTimeInterval(900))
        XCTAssertFalse(after.skip)
        XCTAssertNil(after.remaining)
        XCTAssertTrue(pause.isOver(at: start.addingTimeInterval(900)))
    }

    func testUntilNextCopySkipsExactlyOneCopy() {
        let first = ClipboardPause.untilNextCopy.handleCopy(at: Date())
        XCTAssertTrue(first.skip)
        XCTAssertNil(first.remaining)
        XCTAssertFalse(ClipboardPause.untilNextCopy.isOver(at: .distantFuture))
    }
}
