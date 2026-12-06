import XCTest
@testable import MacPocketApp
import MacPocketTestSupport

@MainActor
final class LaunchDestinationTests: XCTestCase {
    private var defaults: UserDefaults!

    override func setUp() async throws {
        try await super.setUp()
        defaults = temporaryDefaults()
    }


    func testFixedPageIgnoresTheRememberedOne() {
        defaults.set(PocketPage.power.rawValue, forKey: PocketPreferenceKey.launchPage)
        LaunchDestination(page: .tools, tool: .clipboard, networkTab: .wifi).remember(in: defaults)
        XCTAssertEqual(LaunchDestination.atLaunch(from: defaults), LaunchDestination(page: .power, tool: nil, networkTab: nil))
    }

    func testLastVisitedRestoresPageToolAndNetworkTab() {
        defaults.set(LaunchDestination.lastVisitedSetting, forKey: PocketPreferenceKey.launchPage)
        LaunchDestination(page: .tools, tool: .clipboard, networkTab: .wifi).remember(in: defaults)
        XCTAssertEqual(LaunchDestination.atLaunch(from: defaults), LaunchDestination(page: .tools, tool: .clipboard, networkTab: .wifi))
    }

    func testMissingRemovedOrUnknownValuesFallBackToOverview() {
        XCTAssertEqual(LaunchDestination.atLaunch(from: defaults).page, .overview)
        defaults.set(LaunchDestination.lastVisitedSetting, forKey: PocketPreferenceKey.launchPage)
        XCTAssertEqual(LaunchDestination.atLaunch(from: defaults).page, .overview, "nothing remembered yet")
        defaults.set("Pratik Araçlar", forKey: LaunchDestination.lastPageKey)   // a page that no longer exists
        defaults.set("Makrolar", forKey: LaunchDestination.lastToolKey)
        XCTAssertEqual(LaunchDestination.atLaunch(from: defaults), LaunchDestination(page: .overview, tool: nil, networkTab: nil))
        defaults.set("Pratik Araçlar", forKey: PocketPreferenceKey.launchPage)
        XCTAssertEqual(LaunchDestination.atLaunch(from: defaults).page, .overview)
    }

    func testToolIsOnlyRestoredOnTheToolsPage() {
        defaults.set(LaunchDestination.lastVisitedSetting, forKey: PocketPreferenceKey.launchPage)
        defaults.set(PocketPage.power.rawValue, forKey: LaunchDestination.lastPageKey)
        defaults.set(PocketTool.clipboard.rawValue, forKey: LaunchDestination.lastToolKey)
        XCTAssertNil(LaunchDestination.atLaunch(from: defaults).tool)
    }

    /// Kablo Etki Haritası became the inspector of USB ve Thunderbolt: its stored name, catalog id, favorites
    /// and recents open that page.
    func testFormerCableImpactToolOpensUSBAndThunderbolt() {
        XCTAssertEqual(PocketTool.stored("Kablo Etki Haritası"), .peripherals)
        XCTAssertFalse(PocketTool.allCases.contains { $0.rawValue == "Kablo Etki Haritası" })
        defaults.set(LaunchDestination.lastVisitedSetting, forKey: PocketPreferenceKey.launchPage)
        defaults.set(PocketPage.tools.rawValue, forKey: LaunchDestination.lastPageKey)
        defaults.set("Kablo Etki Haritası", forKey: LaunchDestination.lastToolKey)
        XCTAssertEqual(LaunchDestination.atLaunch(from: defaults), LaunchDestination(page: .tools, tool: .peripherals))

        XCTAssertEqual(HubTool.canonicalID("cable-impact"), "peripherals")
        XCTAssertFalse(HubTool.catalog.contains { $0.id == "cable-impact" })
        let model = PocketModel(startMonitoring: false)
        model.navigation.select(.overview)
        model.openCatalogTool("cable-impact")
        XCTAssertEqual(model.navigation.page, .tools)
        XCTAssertEqual(model.navigation.tool, .peripherals)
    }
}
