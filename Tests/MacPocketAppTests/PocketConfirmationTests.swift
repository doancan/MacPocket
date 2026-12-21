@testable import MacPocketClipboard
import MacPocketTestSupport
import XCTest
@testable import MacPocketApp
import MacPocketUI

/// Each test has its own preferences store: `swift test --parallel` runs tests in separate processes that share
/// `UserDefaults.standard`, so one test's reset could undo another's "Don't ask again" mid-test.
final class PocketConfirmationTests: XCTestCase {
    func testSkippingIsRememberedPerConfirmationAndResetShowsThemAgain() {
        let defaults = temporaryDefaults()
        XCTAssertFalse(PocketConfirmation.anySkipped(in: defaults))
        PocketConfirmation.deleteInstallers.skip(in: defaults)
        XCTAssertTrue(PocketConfirmation.deleteInstallers.isSkipped(in: defaults))
        XCTAssertFalse(PocketConfirmation.removeApplications.isSkipped(in: defaults), "skipping one confirmation never skips another")
        XCTAssertTrue(PocketConfirmation.anySkipped(in: defaults))
        PocketConfirmation.resetAll(in: defaults)
        XCTAssertFalse(PocketConfirmation.deleteInstallers.isSkipped(in: defaults))
    }

    func testEveryConfirmationHasItsOwnKey() {
        let keys = PocketConfirmation.allCases.map(\.storageKey)
        XCTAssertEqual(Set(keys).count, keys.count)
    }

    /// Clearing the clipboard loses its content only when the history is off; with the history on the copy
    /// stays there, so no question is asked.
    @MainActor
    func testClearingTheClipboardAsksOnlyWhenTheContentWouldBeLost() {
        let defaults = temporaryDefaults()
        XCTAssertTrue(ClipboardService.clearNeedsConfirmation(historyEnabled: false, defaults: defaults))
        XCTAssertFalse(ClipboardService.clearNeedsConfirmation(historyEnabled: true, defaults: defaults))
        PocketConfirmation.clearClipboard.skip(in: defaults)
        XCTAssertFalse(ClipboardService.clearNeedsConfirmation(historyEnabled: false, defaults: defaults), "“Don't ask again” is honoured")
    }
}
