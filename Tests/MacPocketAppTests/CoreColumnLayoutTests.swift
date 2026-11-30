import XCTest
@testable import MacPocketApp

final class CoreColumnLayoutTests: XCTestCase {
    private func layout(_ count: Int, width: CGFloat) -> CoreColumnLayout {
        CoreColumnLayout(count: count, size: CGSize(width: width, height: 100))
    }

    func testColumnsSitInTheMiddleOfEqualSlotsAcrossTheWholeWidth() {
        let value = layout(10, width: 1_000)
        XCTAssertEqual(value.columns.count, 10)
        XCTAssertEqual(value.slotWidth, 100)
        XCTAssertEqual(value.columns.map(\.midX), stride(from: 50, through: 950, by: 100).map { CGFloat($0) })
        XCTAssertEqual(Set(value.columns.map(\.width)), [CoreColumnLayout.columnWidthRange.upperBound])
        XCTAssertEqual(Set(value.columns.map(\.height)), [100])
    }

    func testEveryCoreCountKeepsWholePointColumnsThatNeverTouch() {
        for count in [1, 4, 8, 10, 12, 14, 16, 24, 28, 32, 64] {
            for width: CGFloat in [300, 651, 968.5, 1_352, 3_100] {
                let value = layout(count, width: width)
                XCTAssertEqual(value.columns.count, count)
                for column in value.columns {
                    XCTAssertEqual(column.minX, column.minX.rounded(), "\(count) cores at \(width)")
                    XCTAssertEqual(column.width, column.width.rounded(), "\(count) cores at \(width)")
                    XCTAssertGreaterThanOrEqual(column.minX, 0)
                    XCTAssertLessThanOrEqual(column.maxX, width.rounded(.up))
                    XCTAssertLessThanOrEqual(column.width, CoreColumnLayout.columnWidthRange.upperBound)
                }
                for (left, right) in zip(value.columns, value.columns.dropFirst()) {
                    XCTAssertGreaterThanOrEqual(right.minX - left.maxX, 1, "\(count) cores at \(width)")
                }
            }
        }
    }

    func testColumnsNarrowWithTheSlotAndStayReadable() {
        XCTAssertEqual(layout(24, width: 650).columns.first?.width, 11)
        XCTAssertEqual(layout(32, width: 650).columns.first?.width, 9)
        XCTAssertEqual(layout(4, width: 3_000).columns.first?.width, 28)
    }

    func testLabelsShrinkBeforeTheyCollide() {
        XCTAssertEqual(layout(10, width: 650).valueLabel, .percent)
        XCTAssertEqual(layout(24, width: 650).valueLabel, .number)
        XCTAssertEqual(layout(64, width: 650).valueLabel, .hidden)
        XCTAssertTrue(layout(32, width: 650).numbersEveryCore)
        XCTAssertFalse(layout(64, width: 650).numbersEveryCore)
    }

    func testNothingToDrawWithoutCoresOrRoom() {
        XCTAssertTrue(layout(0, width: 1_000).columns.isEmpty)
        XCTAssertTrue(layout(-3, width: 1_000).columns.isEmpty)
        XCTAssertTrue(layout(10, width: 0).columns.isEmpty)
        XCTAssertTrue(CoreColumnLayout(count: 10, size: CGSize(width: 500, height: 0)).columns.isEmpty)
        XCTAssertEqual(layout(0, width: 1_000).valueLabel, .hidden)
        XCTAssertEqual(layout(0, width: 1_000).fill(at: 0, level: 0.5), .zero)
    }

    func testFillGrowsFromTheBottomAndClampsTheLoad() {
        let value = layout(4, width: 400)
        let column = value.columns[1]
        XCTAssertEqual(value.fill(at: 1, level: 0.5), CGRect(x: column.minX, y: 50, width: column.width, height: 50))
        XCTAssertEqual(value.fill(at: 1, level: 1.7), column)
        XCTAssertEqual(value.fill(at: 1, level: 0).height, CoreColumnLayout.minimumFillHeight)
        XCTAssertEqual(value.fill(at: 1, level: -2).height, CoreColumnLayout.minimumFillHeight)
        XCTAssertEqual(value.fill(at: 1, level: .nan).height, CoreColumnLayout.minimumFillHeight)
        XCTAssertEqual(value.fill(at: 1, level: 0).maxY, 100)
        XCTAssertEqual(value.fill(at: 9, level: 0.5), .zero)
    }
}
