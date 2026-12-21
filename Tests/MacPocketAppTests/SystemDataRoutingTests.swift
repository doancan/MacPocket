import Foundation
@testable import MacPocketCore
import XCTest
@testable import MacPocketApp
import MacPocketTestSupport

/// Another page links to Sistem Verisi rows through `SystemDataRouting.show`: the page must open on the rows the
/// search finds, in the asked tab and group, through the navigation it was given.
@MainActor
final class SystemDataRoutingTests: XCTestCase {
    func testShowFiltersThePageAndOpensSystemDataThroughTheGivenNavigation() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "routing-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let page = SystemDataViewModel(defaults: temporaryDefaults(),
                                       store: SystemDataHistoryStore(url: root.appending(path: "history.json")),
                                       summaryFile: nil)
        var opened: [CatalogTarget] = []

        SystemDataRouting.show(search: "/Users/me/Projects/app", tab: .projects, expanding: .packages, on: page,
                               opening: OpenCatalogTargetAction { opened.append($0) })

        XCTAssertEqual(opened, [.disk(.systemData)])
        XCTAssertEqual(page.filter, "/Users/me/Projects/app")
        XCTAssertEqual(page.tab, .projects)
        XCTAssertTrue(page.expandedGroups.contains(.packages))
    }
}
