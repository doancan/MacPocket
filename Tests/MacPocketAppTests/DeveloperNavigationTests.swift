import XCTest
@testable import MacPocketApp
import MacPocketCore
import MacPocketTestSupport

/// Geliştirici is reached from the sidebar, search, the Command Bar and Shortcuts, and keeps its tab.
@MainActor
final class DeveloperNavigationTests: XCTestCase {
    private var defaults: UserDefaults!

    override func setUp() async throws {
        try await super.setUp()
        defaults = temporaryDefaults()
    }

    func testEveryTabIdOpensItsTab() {
        let model = PocketModel(startMonitoring: false)
        for tab in DeveloperTab.allCases {
            model.navigation.select(.overview)
            model.openCatalogTool(tab.id)
            XCTAssertEqual(model.navigation.page, .developer, tab.id)
            XCTAssertNil(model.navigation.tool, tab.id)
            XCTAssertEqual(model.navigation.developerTab, tab, tab.id)
        }
    }

    func testTheToolchainTabIsRememberedAndOpenedByItsId() {
        defaults.set(LaunchDestination.lastVisitedSetting, forKey: PocketPreferenceKey.launchPage)
        LaunchDestination(page: .developer, developerTab: .toolchain).remember(in: defaults)
        XCTAssertEqual(LaunchDestination.atLaunch(from: defaults).developerTab, .toolchain)
        XCTAssertEqual(DeveloperTab(rawValue: "developer-toolchain"), .toolchain)
    }

    func testTheDeveloperTabIsRemembered() {
        defaults.set(LaunchDestination.lastVisitedSetting, forKey: PocketPreferenceKey.launchPage)
        LaunchDestination(page: .developer, developerTab: .projects).remember(in: defaults)
        let launch = LaunchDestination.atLaunch(from: defaults)
        XCTAssertEqual(launch.page, .developer)
        XCTAssertEqual(launch.developerTab, .projects)
    }

    func testAnUnknownStoredTabFallsBackToTheDefault() {
        defaults.set(LaunchDestination.lastVisitedSetting, forKey: PocketPreferenceKey.launchPage)
        defaults.set(PocketPage.developer.rawValue, forKey: LaunchDestination.lastPageKey)
        defaults.set("developer-retired", forKey: LaunchDestination.lastDeveloperTabKey)
        XCTAssertEqual(PocketNavigation(launch: .atLaunch(from: defaults)).developerTab, .simulators)
    }

    func testThePageIsInTheSidebarAndTakesNoPageShortcut() {
        XCTAssertTrue(PocketSidebarSection.all.contains { $0.pages.contains(.developer) })
        XCTAssertFalse(PocketPage.allCases.prefix(9).contains(.developer), "⌘1…⌘9 keep their pages")
    }

    func testTheGoMenuShortcutsStopAtNineAndEveryPageStillHasAnEntry() {
        XCTAssertEqual(PocketPage.allCases.compactMap(\.menuShortcutKey).map(String.init), (1...9).map(String.init))
        XCTAssertNil(PocketPage.benchmark.menuShortcutKey)
        XCTAssertNil(PocketPage.developer.menuShortcutKey)
        XCTAssertEqual(PocketPage.overview.menuShortcutKey, "1")
    }

    func testSearchFindsEveryTab() {
        for tab in DeveloperTab.allCases {
            let ids = SidebarSearchIndex.shared.results(for: tab.localizedTitle).map(\.id)
            XCTAssertTrue(ids.contains("tool:" + tab.id), tab.id)
        }
        XCTAssertTrue(SidebarSearchIndex.shared.results(for: "simctl").map(\.id).contains("tool:" + DeveloperTab.simulators.id))
        XCTAssertTrue(SidebarSearchIndex.shared.results(for: "xcode-select").map(\.id).contains("tool:" + DeveloperTab.toolchain.id))
        XCTAssertTrue(SidebarSearchIndex.shared.results(for: "Toolchain").map(\.id).contains("tool:" + DeveloperTab.toolchain.id))
        XCTAssertTrue(SidebarSearchIndex.shared.results(for: "brew").map(\.id).contains("tool:" + DeveloperTab.homebrew.id))
        XCTAssertEqual(DeveloperTab(rawValue: "developer-homebrew"), .homebrew)
        XCTAssertTrue(SidebarSearchIndex.shared.results(for: "docker").map(\.id).contains("tool:" + DeveloperTab.containers.id))
        XCTAssertTrue(SidebarSearchIndex.shared.results(for: "compose").map(\.id).contains("tool:" + DeveloperTab.containers.id))
        XCTAssertEqual(DeveloperTab(rawValue: "developer-containers"), .containers)
    }

    func testTheShortcutsPageOpensIt() {
        let navigation = PocketNavigation(launch: LaunchDestination(page: .overview))
        PocketPageIntentValue.developer.open(in: navigation)
        XCTAssertEqual(navigation.page, .developer)
    }
}
