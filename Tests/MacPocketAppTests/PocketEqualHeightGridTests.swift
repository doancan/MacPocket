import MacPocketUI
import XCTest
@testable import MacPocketApp
@MainActor
final class PocketEqualHeightGridTests: XCTestCase {
    /// An unbounded width proposal used to trap converting infinity to Int (the app crashed at launch).
    func testUnboundedWidthUsesOneColumn() {
        let grid = PocketEqualHeightGrid(minimumWidth: 360, spacing: 16)
        XCTAssertEqual(grid.columnCount(for: .infinity), 1)
        XCTAssertEqual(grid.columnCount(for: .nan), 1)
        XCTAssertEqual(grid.columnCount(for: 1_000), 2)
        XCTAssertEqual(grid.columnCount(for: 100), 1)
    }

    /// Disk Yöneticisi's drive cards: two fit side by side in the smallest window (960 pt wide, 200 pt sidebar at
    /// its minimum, page padding on both sides).
    func testDriveCardsFitTwoAcrossAtTheMinimumWindowWidth() {
        let content = 960 - 200 - 2 * PocketSpacing.page
        XCTAssertEqual(PocketEqualHeightGrid(minimumWidth: 320, spacing: PocketSpacing.m).columnCount(for: content), 2)
        XCTAssertEqual(PocketEqualHeightGrid(minimumWidth: 380, spacing: PocketSpacing.m).columnCount(for: content), 1,
                       "the previous 380 pt minimum fit only one")
    }
}
