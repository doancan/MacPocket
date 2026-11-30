import XCTest
@testable import MacPocketApp

/// A tile's help names the page it opens. That name must be the page that really opens: it is the same value, but a
/// test keeps it that way when a page is renamed or a tile is pointed somewhere else.
@MainActor final class OverviewDestinationTests: XCTestCase {
    private func navigation() -> PocketNavigation { PocketNavigation(launch: LaunchDestination(page: .overview)) }

    func testEveryTileHelpNamesThePageItOpens() {
        for destination in OverviewDestination.allCases {
            let navigation = navigation()
            destination.open(in: navigation)
            XCTAssertEqual(navigation.title, destination.pageName, "\(destination)")
            XCTAssertNotEqual(navigation.title, PocketPage.overview.localizedTitle, "\(destination) leaves the Overview")
        }
    }

    func testTheTilesWhoseTitleDoesNotMatchTheirPageSayWhereTheyGo() {
        XCTAssertEqual(OverviewDestination.cpu.pageName, PocketPage.performance.localizedTitle, "İşlemci opens Sistem İzleme")
        XCTAssertNotEqual(OverviewDestination.cpu.pageName, "İşlemci")
        XCTAssertEqual(OverviewDestination.cleanup.pageName, PocketPage.diskManager.localizedTitle)
        XCTAssertEqual(OverviewDestination.quickSettings.pageName, PocketTool.quickActions.localizedTitle)
    }

    func testTabsAreSelectedNotJustPages() {
        let cleanup = navigation()
        OverviewDestination.cleanup.open(in: cleanup)
        XCTAssertEqual(cleanup.diskTab, .systemData)
        let speed = navigation()
        OverviewDestination.speedTest.open(in: speed)
        XCTAssertEqual(speed.networkTab, .speedTest)
        let disk = navigation()
        OverviewDestination.disk.open(in: disk)
        XCTAssertEqual(disk.diskTab, .overview)
    }
}
