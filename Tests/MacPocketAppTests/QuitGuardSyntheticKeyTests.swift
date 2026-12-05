import XCTest
@testable import MacPocketApp

@MainActor
final class QuitGuardSyntheticKeyTests: XCTestCase {
    func testKeystrokesMacPocketPostsPassTheGuard() {
        XCTAssertTrue(QuitGuardService.passesUntouched(source: PocketSyntheticKey.marker), "Command Bar keys")
        XCTAssertTrue(QuitGuardService.passesUntouched(source: SystemInputActions.marker), "mouse button and trackpad actions, e.g. ⌘W")
    }

    func testKeystrokesFromThePersonAreGuarded() {
        XCTAssertFalse(QuitGuardService.passesUntouched(source: 0))
    }
}
