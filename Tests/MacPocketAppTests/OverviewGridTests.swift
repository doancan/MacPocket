@testable import MacPocketApp
import XCTest

final class OverviewGridTests: XCTestCase {
    private func spans(_ count: Int, _ columns: Int) -> [[Int]] {
        OverviewGrid.rows(count: count, columns: columns).map { $0.map(\.span) }
    }

    func testTwelveTilesFillEveryLayout() {
        XCTAssertEqual(spans(12, 4), Array(repeating: [1, 1, 1, 1], count: 3))
        XCTAssertEqual(spans(12, 3), Array(repeating: [1, 1, 1], count: 4))
        XCTAssertEqual(spans(12, 2), Array(repeating: [1, 1], count: 6))
    }

    /// Without the clipboard tile there are eleven: the last row used to end in an empty cell at 2, 3 and 4 columns.
    func testTheLastTileSpansTheFreeColumns() {
        for columns in 2...4 {
            let rows = OverviewGrid.rows(count: 11, columns: columns)
            XCTAssertTrue(rows.allSatisfy { $0.map(\.span).reduce(0, +) == columns }, "\(columns) columns: \(spans(11, columns))")
            XCTAssertEqual(rows.flatMap { $0.map(\.index) }, Array(0..<11))
        }
        XCTAssertEqual(spans(11, 4).last, [1, 1, 2])
        XCTAssertEqual(spans(11, 3).last, [1, 2])
        XCTAssertEqual(spans(11, 2).last, [2])
    }

    func testASpanningTileIsAsWideAsTheColumnsItCovers() {
        // 4 columns of 100 points with 20 between them: 460 in all.
        XCTAssertEqual(OverviewGrid.width(span: 1, columns: 4, total: 460, spacing: 20), 100)
        XCTAssertEqual(OverviewGrid.width(span: 2, columns: 4, total: 460, spacing: 20), 220)
        XCTAssertEqual(OverviewGrid.width(span: 1, columns: 4, total: 0, spacing: 20), 0)
    }

    func testEveryTileHasAPlace() {
        XCTAssertEqual(OverviewTile.allCases.count, 12)
    }
}
