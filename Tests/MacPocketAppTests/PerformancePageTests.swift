import XCTest
@testable import MacPocketCore
import MacPocketTestSupport
@testable import MacPocketApp

@MainActor
final class PerformancePageTests: XCTestCase {
    private var defaults: UserDefaults!

    override func setUp() async throws {
        try await super.setUp()
        defaults = temporaryDefaults()
    }

    // MARK: - Navigation

    func testTheRetiredTaskManagerToolOpensTheProcessesTab() {
        defaults.set(LaunchDestination.lastVisitedSetting, forKey: PocketPreferenceKey.launchPage)
        defaults.set(PocketPage.tools.rawValue, forKey: LaunchDestination.lastPageKey)
        defaults.set("Görev Yöneticisi", forKey: LaunchDestination.lastToolKey)
        let destination = LaunchDestination.atLaunch(from: defaults)
        XCTAssertEqual(destination.page, .performance)
        XCTAssertEqual(destination.performanceTab, .processes)
        XCTAssertNil(destination.tool)
    }

    /// Sistem Raporları showed raw dumps of what Sistem İzleme shows structured; its old names open the overview.
    func testTheRemovedSystemReportsToolOpensTheOverviewTab() {
        defaults.set(LaunchDestination.lastVisitedSetting, forKey: PocketPreferenceKey.launchPage)
        defaults.set(PocketPage.tools.rawValue, forKey: LaunchDestination.lastPageKey)
        defaults.set("Sistem Raporları", forKey: LaunchDestination.lastToolKey)
        defaults.set(PerformanceTab.cpu.rawValue, forKey: LaunchDestination.lastPerformanceTabKey)
        let destination = LaunchDestination.atLaunch(from: defaults)
        XCTAssertEqual(destination.page, .performance)
        XCTAssertEqual(destination.performanceTab, .overview)
        XCTAssertNil(destination.tool)
        XCTAssertNil(PocketTool.stored("Sistem Raporları"), "no tool page is left behind")
    }

    func testTheSystemReportsIDOpensTheOverviewTab() {
        let model = PocketModel(startMonitoring: false)
        model.navigation.open(PerformanceTab.cpu)
        model.navigation.select(.tools)
        model.openCatalogTool("system-reports")
        XCTAssertEqual(model.navigation.page, .performance)
        XCTAssertEqual(model.navigation.performanceTab, .overview)
        XCTAssertNil(model.navigation.tool)
        XCTAssertFalse(HubTool.catalog.contains { $0.id == "system-reports" })
    }

    /// Sistem İzleme is a page, not a tile, so a starred Sistem Raporları has no tile to become: the hub drops it,
    /// as it drops the former Görev Yöneticisi.
    func testAStarredSystemReportsToolLeavesNoFavoriteBehind() {
        let canonical = HubTool.canonicalID("system-reports")
        XCTAssertFalse(HubTool.catalog.contains { $0.id == canonical })
        XCTAssertFalse(SidebarSearchIndex.shared.items.contains { $0.destination == .tool("system-reports") })
    }

    func testTheLastPerformanceTabIsRestored() {
        defaults.set(LaunchDestination.lastVisitedSetting, forKey: PocketPreferenceKey.launchPage)
        LaunchDestination(page: .performance, performanceTab: .cpu).remember(in: defaults)
        XCTAssertEqual(LaunchDestination.atLaunch(from: defaults).performanceTab, .cpu)
    }

    func testAFixedLaunchPageOpensItsFirstTabWhateverWasRemembered() {
        defaults.set(PocketPage.performance.rawValue, forKey: PocketPreferenceKey.launchPage)
        LaunchDestination(page: .performance, performanceTab: .processes).remember(in: defaults)
        let destination = LaunchDestination.atLaunch(from: defaults)
        XCTAssertEqual(destination.page, .performance)
        XCTAssertNil(destination.performanceTab, "so the navigation starts on the overview")
    }

    func testAChosenTabOpensThatTab() {
        defaults.set(PerformanceTab.cpu.rawValue, forKey: PocketPreferenceKey.launchPage)
        let destination = LaunchDestination.atLaunch(from: defaults)
        XCTAssertEqual(destination.page, .performance)
        XCTAssertEqual(destination.performanceTab, .cpu)
        XCTAssertEqual(PocketNavigation(launch: destination).performanceTab, .cpu)
    }

    func testOverviewTilesOpenTheirOwnTab() {
        let navigation = PocketNavigation(launch: LaunchDestination(page: .overview))
        navigation.open(PerformanceTab.processes)
        navigation.select(.overview)
        OverviewDestination.memory.open(in: navigation)
        XCTAssertEqual(navigation.performanceTab, .overview, "memory lives on the overview, not on the remembered Görev Yöneticisi")
        OverviewDestination.cpu.open(in: navigation)
        XCTAssertEqual(navigation.performanceTab, .cpu)
        OverviewDestination.system.open(in: navigation)
        XCTAssertEqual(navigation.performanceTab, .overview)
    }

    func testWithNothingChosenTheAppOpensTheOverview() {
        let destination = LaunchDestination.atLaunch(from: defaults)
        XCTAssertEqual(destination.page, .overview)
        XCTAssertNil(destination.performanceTab)
        XCTAssertEqual(PocketNavigation(launch: destination).performanceTab, .overview)
    }

    func testTheRetiredMemoryTabFallsBackToTheOverview() {
        XCTAssertNil(PerformanceTab(rawValue: "performance-memory"))
        defaults.set(LaunchDestination.lastVisitedSetting, forKey: PocketPreferenceKey.launchPage)
        defaults.set(PocketPage.performance.rawValue, forKey: LaunchDestination.lastPageKey)
        defaults.set("performance-memory", forKey: LaunchDestination.lastPerformanceTabKey)
        XCTAssertEqual(PocketNavigation(launch: LaunchDestination.atLaunch(from: defaults)).performanceTab, .overview)
        defaults.set("performance-memory", forKey: PocketPreferenceKey.launchPage)
        XCTAssertEqual(LaunchDestination.atLaunch(from: defaults).page, .overview, "a retired tab as the launch page is the overview")
    }

    func testOpeningATabSelectsThePageAndClearsTheTool() {
        let navigation = PocketNavigation(launch: LaunchDestination(page: .tools, tool: .clipboard))
        navigation.open(PerformanceTab.cpu)
        XCTAssertEqual(navigation.page, .performance)
        XCTAssertEqual(navigation.performanceTab, .cpu)
        XCTAssertNil(navigation.tool)
    }

    // MARK: - Process search

    private func entry(name: String, pid: Int32 = 10, user: String = "dogan") throws -> ProcessEntry {
        let json = #"{"canTerminate":true,"command":"/bin/x","cpuPercent":1,"cpuSampleAvailable":true,"identity":{"effectiveUserID":1,"executablePath":"/bin/x","pid":\#(pid),"realUserID":1,"startMicroseconds":1,"startSeconds":1},"memorySampleAvailable":true,"name":"\#(name)","parentPID":1,"pid":\#(pid),"residentBytes":1,"state":"running","threadCount":1,"user":"\#(user)"}"#
        return try JSONDecoder().decode(ProcessEntry.self, from: Data(json.utf8))
    }

    func testSearchIgnoresCaseWhateverTheSystemLanguageIs() throws {
        let finder = try entry(name: "Finder")
        XCTAssertTrue(ProcessSearch.matches(finder, query: "FINDER"))
        XCTAssertTrue(ProcessSearch.matches(finder, query: "find"))
        // Under a Turkish locale a plain case-insensitive search pairs "I" with "ı", so "Image" would not match "image".
        XCTAssertTrue(ProcessSearch.matches(try entry(name: "Image Capture"), query: "image"))
        XCTAssertTrue(ProcessSearch.matches(try entry(name: "Terminal"), query: "TERMİNAL"))
    }

    func testSearchMatchesPIDUserAndNothingElse() throws {
        let process = try entry(name: "Finder", pid: 4242, user: "dogan")
        XCTAssertTrue(ProcessSearch.matches(process, query: "424"))
        XCTAssertTrue(ProcessSearch.matches(process, query: "DOGAN"))
        XCTAssertTrue(ProcessSearch.matches(process, query: ""))
        XCTAssertFalse(ProcessSearch.matches(process, query: "safari"))
    }

    func testNameOrderIgnoresCase() {
        let names = ["zsh", "Activity", "adb", "Zoom"]
        XCTAssertEqual(names.sorted(using: String.StandardComparator.localizedStandard), ["Activity", "adb", "Zoom", "zsh"])
    }

    // MARK: - Memory breakdown





}
