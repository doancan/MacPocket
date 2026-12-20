import XCTest
@testable import MacPocketClipboard

final class ClipboardPasteAccessTests: XCTestCase {
    /// Only a setting that would block or prompt on every read stops recording; an app macOS never asked about
    /// keeps working as it does today.
    func testOnlyAskAndDenyStopBackgroundReading() {
        XCTAssertEqual(ClipboardPasteAccess(.notAskedYet), .allowed)
        XCTAssertEqual(ClipboardPasteAccess(.alwaysAllow), .allowed)
        XCTAssertEqual(ClipboardPasteAccess(.ask), .asksEveryTime)
        XCTAssertEqual(ClipboardPasteAccess(.alwaysDeny), .denied)
        XCTAssertTrue(ClipboardPasteAccess.allowed.canReadInBackground)
        XCTAssertFalse(ClipboardPasteAccess.asksEveryTime.canReadInBackground)
        XCTAssertFalse(ClipboardPasteAccess.denied.canReadInBackground)
    }
}
