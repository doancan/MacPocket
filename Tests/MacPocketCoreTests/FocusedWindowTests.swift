import ApplicationServices
import XCTest
@testable import MacPocketCore

final class FocusedWindowTests: XCTestCase {
    private let frame = CGRect(x: 400, y: 300, width: 150, height: 120)

    /// AppKit answers `failure` to every size a window of fixed size is given, and still moves it.
    func testAWindowOfFixedSizeThatMovedHasTakenTheChange() {
        XCTAssertTrue(FocusedWindow.apply(frame) { attribute, _ in attribute == kAXSizeAttribute ? .failure : .success })
    }

    func testAWindowThatDidNotMoveRefusedTheChange() {
        XCTAssertFalse(FocusedWindow.apply(frame) { attribute, _ in attribute == kAXPositionAttribute ? .cannotComplete : .success })
        XCTAssertFalse(FocusedWindow.apply(frame) { _, _ in .cannotComplete })
    }

    /// Apps that clamp a size to the current screen accept the full one only after the move.
    func testTheSizeIsSetBeforeAndAfterTheMove() {
        var attributes: [String] = []
        XCTAssertTrue(FocusedWindow.apply(frame) { attribute, _ in attributes.append(attribute); return .success })
        XCTAssertEqual(attributes, [kAXSizeAttribute, kAXPositionAttribute, kAXSizeAttribute])
    }
}
