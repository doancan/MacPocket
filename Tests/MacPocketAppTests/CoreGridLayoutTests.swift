import XCTest
@testable import MacPocketApp

final class CoreGridLayoutTests: XCTestCase {
    func testEmptyOrDegenerateCanvasHasNoGrid() {
        for size in [CGSize(width: 0, height: 100), CGSize(width: 100, height: 0), CGSize(width: -5, height: 100),
                     CGSize(width: 100, height: -5), .zero, CGSize(width: CGFloat.nan, height: 100), CGSize(width: 100, height: CGFloat.infinity)] {
            XCTAssertNil(CoreGridLayout(count: 8, size: size, gap: 6), "\(size)")
        }
    }

    func testCanvasSmallerThanTheGapsHasNoGrid() {
        XCTAssertNil(CoreGridLayout(count: 16, size: CGSize(width: 10, height: 10), gap: 6))
    }

    func testNoCoresHasNoGrid() {
        XCTAssertNil(CoreGridLayout(count: 0, size: CGSize(width: 200, height: 100), gap: 6))
    }

    func testCellsFitAndAreCentredInTheCanvas() throws {
        let size = CGSize(width: 240, height: 120)
        let grid = try XCTUnwrap(CoreGridLayout(count: 10, size: size, gap: 6))
        XCTAssertGreaterThanOrEqual(grid.columns * grid.rows, 10)
        let width = grid.cell * CGFloat(grid.columns) + grid.gap * CGFloat(grid.columns - 1)
        let height = grid.cell * CGFloat(grid.rows) + grid.gap * CGFloat(grid.rows - 1)
        XCTAssertLessThanOrEqual(width, size.width + 0.001)
        XCTAssertLessThanOrEqual(height, size.height + 0.001)
        XCTAssertEqual(grid.origin.x, (size.width - width) / 2, accuracy: 0.001)
        XCTAssertEqual(grid.origin.y, (size.height - height) / 2, accuracy: 0.001)
    }

    func testSingleCoreIsOneCell() throws {
        let grid = try XCTUnwrap(CoreGridLayout(count: 1, size: CGSize(width: 100, height: 100), gap: 6))
        XCTAssertEqual(grid.columns, 1)
        XCTAssertEqual(grid.rows, 1)
        XCTAssertEqual(grid.cell, 100, accuracy: 0.001)
    }
}
