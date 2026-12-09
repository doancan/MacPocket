import XCTest
import MacPocketCore
@testable import MacPocketApp

@MainActor
final class DeveloperStorageRowsTests: XCTestCase {
    private func row(_ tool: DeveloperStorageTool) -> DeveloperStorageLocationModel.ToolRow {
        .init(tool: tool, location: "/x/\(tool.rawValue)", bytes: nil, measuring: true, isPresent: true, entry: nil)
    }

    func testAToolWhoseFolderIsMissingLeavesTheList() {
        let rows = [row(.xcodeArchives), row(.goBuildCache)]
        let result = DeveloperStorageLocationModel.applying(measured: nil, to: .xcodeArchives, in: rows)
        XCTAssertEqual(result.map(\.tool), [.goBuildCache])
    }

    func testAMeasuredFolderKeepsItsSize() {
        let result = DeveloperStorageLocationModel.applying(measured: 0, to: .goBuildCache, in: [row(.goBuildCache)])
        XCTAssertEqual(result.first?.bytes, 0)
        XCTAssertEqual(result.first?.measuring, false)
    }
}
