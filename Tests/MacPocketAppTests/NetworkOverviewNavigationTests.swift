import XCTest
@testable import MacPocketApp
import MacPocketTestSupport

/// Genel Durum replaced the Bağlantı Tanılama tab and kept its id: every stored or linked form of the old tab opens
/// it, and it is where Ağ Yönetimi starts.
@MainActor
final class NetworkOverviewNavigationTests: XCTestCase {
    func testOverviewIsTheFirstAndDefaultTab() {
        XCTAssertEqual(NetworkTab.allCases.first, .overview)
        XCTAssertEqual(PocketNavigation(launch: LaunchDestination(page: .network)).networkTab, .overview)
    }

    func testFormerDiagnosisIdStillOpensTheOverview() {
        XCTAssertEqual(NetworkTab(rawValue: "connection-diagnosis"), .overview)
        XCTAssertEqual(NetworkTab.overview.id, "connection-diagnosis")
    }

    func testRememberedDiagnosisTabRestoresTheOverview() {
        let defaults = temporaryDefaults()
        defaults.set(LaunchDestination.lastVisitedSetting, forKey: PocketPreferenceKey.launchPage)
        defaults.set(PocketPage.network.rawValue, forKey: LaunchDestination.lastPageKey)
        defaults.set("connection-diagnosis", forKey: LaunchDestination.lastNetworkTabKey)
        let launch = LaunchDestination.atLaunch(from: defaults)
        XCTAssertEqual(launch.page, .network)
        XCTAssertEqual(PocketNavigation(launch: launch).networkTab, .overview)
    }

    func testUnknownRememberedTabFallsBackToTheOverview() {
        let defaults = temporaryDefaults()
        defaults.set(LaunchDestination.lastVisitedSetting, forKey: PocketPreferenceKey.launchPage)
        defaults.set(PocketPage.network.rawValue, forKey: LaunchDestination.lastPageKey)
        defaults.set("network-diagnosis-v0", forKey: LaunchDestination.lastNetworkTabKey)
        let launch = LaunchDestination.atLaunch(from: defaults)
        XCTAssertNil(launch.networkTab)
        XCTAssertEqual(PocketNavigation(launch: launch).networkTab, .overview)
    }

    func testDeepLinksIntentsAndOverviewTileOpenTheOverview() {
        let navigation = PocketNavigation(launch: LaunchDestination(page: .overview))
        navigation.open(.wifi)
        PocketPageIntentValue.connectionDiagnosis.open(in: navigation)
        XCTAssertEqual(navigation.page, .network)
        XCTAssertEqual(navigation.networkTab, .overview)
        navigation.open(.wifi)
        OverviewDestination.connection.open(in: navigation)
        XCTAssertEqual(navigation.networkTab, .overview)
    }

    func testSearchFindsTheOverviewByItsFormerName() {
        let index = SidebarSearchIndex.shared
        for query in ["tanılama", "genel durum", "dns"] {
            XCTAssertTrue(index.results(for: query).contains { $0.destination == .tool(NetworkTab.overview.id) }, query)
        }
    }
}
