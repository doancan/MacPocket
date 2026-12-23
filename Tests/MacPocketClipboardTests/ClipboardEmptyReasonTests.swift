import XCTest
@testable import MacPocketClipboard

final class ClipboardEmptyReasonTests: XCTestCase {
    func testAnEmptyHistorySaysWhetherCopiesAreKept() {
        XCTAssertEqual(ClipboardEmptyReason(historyIsEmpty: true, enabled: true), .nothingCopied)
        XCTAssertEqual(ClipboardEmptyReason(historyIsEmpty: true, enabled: false), .off)
    }

    func testAHistoryWithItemsBlamesTheSearchOrTheKind() {
        XCTAssertEqual(ClipboardEmptyReason(historyIsEmpty: false, enabled: true), .noMatch)
        XCTAssertEqual(ClipboardEmptyReason(historyIsEmpty: false, enabled: false), .noMatch)
    }
}
