import Synchronization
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

    /// Each write reaches every settings listener in the app, so remembering the same place again writes nothing.
    func testRememberingWritesOnlyChangedValues() {
        let posted = Mutex(0)
        var writes: Int {
            get { posted.withLock { $0 } }
            set { posted.withLock { $0 = newValue } }
        }
        let observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: defaults, queue: nil) { _ in
            posted.withLock { $0 += 1 }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        let place = LaunchDestination(page: .performance, networkTab: .wifi, diskTab: .lens, performanceTab: .cpu, developerTab: .projects)
        place.remember(in: defaults)
        XCTAssertGreaterThan(writes, 0)
        writes = 0
        place.remember(in: defaults)
        XCTAssertEqual(writes, 0)
        LaunchDestination(page: .performance, networkTab: .wifi, diskTab: .lens, performanceTab: .processes, developerTab: .projects)
            .remember(in: defaults)
        XCTAssertEqual(writes, 1, "only the tab that changed")
        LaunchDestination(page: .tools, tool: .clipboard).remember(in: defaults)
        LaunchDestination(page: .overview).remember(in: defaults)
        XCTAssertNil(defaults.string(forKey: LaunchDestination.lastToolKey), "leaving a tool forgets it")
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
