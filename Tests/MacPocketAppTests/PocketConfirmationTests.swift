import XCTest
@testable import MacPocketApp

final class PocketConfirmationTests: XCTestCase {
    override func tearDown() {
        PocketConfirmation.resetAll()
        super.tearDown()
    }

    func testSkippingIsRememberedPerConfirmationAndResetShowsThemAgain() {
        PocketConfirmation.resetAll()
        XCTAssertFalse(PocketConfirmation.anySkipped)
        UserDefaults.standard.set(true, forKey: PocketConfirmation.deleteInstallers.storageKey)
        XCTAssertTrue(PocketConfirmation.deleteInstallers.isSkipped)
        XCTAssertFalse(PocketConfirmation.removeApplications.isSkipped, "skipping one confirmation never skips another")
        XCTAssertTrue(PocketConfirmation.anySkipped)
        PocketConfirmation.resetAll()
        XCTAssertFalse(PocketConfirmation.deleteInstallers.isSkipped)
    }

    func testEveryConfirmationHasItsOwnKey() {
        let keys = PocketConfirmation.allCases.map(\.storageKey)
        XCTAssertEqual(Set(keys).count, keys.count)
    }

    /// Clearing the clipboard loses its content only when the history is off; with the history on the copy
    /// stays there, so no question is asked.
    @MainActor
    func testClearingTheClipboardAsksOnlyWhenTheContentWouldBeLost() {
        PocketConfirmation.resetAll()
        XCTAssertTrue(ClipboardService.clearNeedsConfirmation(historyEnabled: false))
        XCTAssertFalse(ClipboardService.clearNeedsConfirmation(historyEnabled: true))
        UserDefaults.standard.set(true, forKey: PocketConfirmation.clearClipboard.storageKey)
        XCTAssertFalse(ClipboardService.clearNeedsConfirmation(historyEnabled: false), "“Don't ask again” is honoured")
    }
}
