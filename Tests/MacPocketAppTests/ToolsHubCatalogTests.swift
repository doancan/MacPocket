import XCTest
@testable import MacPocketApp

@MainActor
final class ToolsHubCatalogTests: XCTestCase {
    /// Tools that are deliberately not on the Tools page. Each entry needs a reason; today there are none.
    private let intentionallyHidden: Set<PocketTool> = []

    /// A tool page that no catalog tile opens can only be found by accident (Hızlı İşlemler was reachable only from
    /// the Overview and the Command Bar), so every tool must be reachable from the catalog.
    func testEveryToolIsReachableFromTheCatalog() {
        let model = PocketModel(startMonitoring: false)
        var reached: Set<PocketTool> = []
        for tool in HubTool.catalog {
            model.navigation.select(.overview)
            model.openCatalogTool(tool.id)
            if let opened = model.navigation.tool { reached.insert(opened) }
        }
        let expected = Set(PocketTool.allCases).subtracting(intentionallyHidden)
        XCTAssertEqual(expected.subtracting(reached), [], "tools no catalog tile opens")
    }

    func testCatalogIDsAreUnique() {
        let ids = HubTool.catalog.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
    }

    func testQuickActionsSitsWithTheSystemTools() throws {
        let tool = try XCTUnwrap(HubTool.catalog.first { $0.id == "quick-actions" })
        XCTAssertEqual(tool.category, .system)
    }
}
