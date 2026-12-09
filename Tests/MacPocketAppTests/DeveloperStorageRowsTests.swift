import XCTest
import MacPocketCore
@testable import MacPocketApp

@MainActor
final class DeveloperStorageRowsTests: XCTestCase {
    private func row(_ tool: DeveloperStorageTool) -> DeveloperStorageLocationModel.ToolRow {
        .init(tool: tool, location: "/x/\(tool.rawValue)", size: .unknown, measuring: true, isPresent: true, entry: nil)
    }

    func testAToolWhoseFolderIsMissingLeavesTheList() {
        let rows = [row(.xcodeArchives), row(.goBuildCache)]
        let result = DeveloperStorageLocationModel.applying(measured: nil, to: .xcodeArchives, in: rows)
        XCTAssertEqual(result.map(\.tool), [.goBuildCache])
    }

    func testAMeasuredFolderKeepsItsSize() {
        let result = DeveloperStorageLocationModel.applying(measured: .known(0), to: .goBuildCache, in: [row(.goBuildCache)])
        XCTAssertEqual(result.first?.size, .known(0))
        XCTAssertEqual(result.first?.measuring, false)
    }

    func testAPartialMeasurementStaysPartial() {
        let result = DeveloperStorageLocationModel.applying(measured: .partial(10), to: .goBuildCache, in: [row(.goBuildCache)])
        XCTAssertEqual(result.first?.size, .partial(10))
    }

    func testARowMeasuredAgainDoesNotPlanWithItsOldSize() {
        var remeasured = row(.xcodeArchives)
        remeasured.size = .known(100)
        var measured = row(.goBuildCache)
        measured.size = .known(5)
        measured.measuring = false
        let sizes = DeveloperStorageLocationModel.plannedSizes([remeasured, measured])
        XCTAssertEqual(sizes[.xcodeArchives], .unknown)
        XCTAssertEqual(sizes[.goBuildCache], .known(5))
    }
}
