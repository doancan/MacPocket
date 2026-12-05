import XCTest
@testable import MacPocketApp
import MacPocketCore

@MainActor
final class QuitGuardSyntheticKeyTests: XCTestCase {
    func testKeystrokesMacPocketPostsPassTheGuard() {
        XCTAssertTrue(QuitGuardService.passesUntouched(source: PocketSyntheticKey.marker), "Command Bar keys")
        XCTAssertTrue(QuitGuardService.passesUntouched(source: SystemInputActions.marker), "mouse button and trackpad actions, e.g. ⌘W")
    }

    func testKeystrokesFromThePersonAreGuarded() {
        XCTAssertFalse(QuitGuardService.passesUntouched(source: 0))
    }

    func testArrowShortcutsCarryTheFlagsOfARealArrowKey() throws {
        let left = SystemInputActions.keyEvents(for: KeyCombo(keyCode: 123, modifiers: .control))
        XCTAssertEqual(left.count, 2)
        for event in left {
            XCTAssertTrue(event.flags.contains(.maskControl))
            XCTAssertTrue(event.flags.contains(.maskSecondaryFn), "Move left a space is stored with Fn")
            XCTAssertTrue(event.flags.contains(.maskNumericPad))
        }
        let close = SystemInputActions.keyEvents(for: KeyCombo(keyCode: 13, modifiers: .command))
        XCTAssertEqual(close.first?.flags, .maskCommand, "other keys keep exactly their modifiers")
    }
}
