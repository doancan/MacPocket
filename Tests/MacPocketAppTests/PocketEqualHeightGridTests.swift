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
}
