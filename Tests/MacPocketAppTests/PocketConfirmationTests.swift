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
}
