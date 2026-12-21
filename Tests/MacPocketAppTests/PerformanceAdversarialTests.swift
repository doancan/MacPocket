import XCTest
@testable import MacPocketCore
import MacPocketTestSupport
@testable import MacPocketApp
@testable import MacPocketProcesses

@MainActor
final class PerformanceAdversarialTests: XCTestCase {
    private var defaults: UserDefaults!

    override func setUp() async throws {
        try await super.setUp()
        defaults = temporaryDefaults()
    }

    // MARK: - Stored values

    func testGarbageStoredTabFallsBackToTheOverviewTab() {
        for garbage in ["", "performance-", "PERFORMANCE-CPU", "Görev Yöneticisi", "performance-cpu\u{0}", "🙂"] {
            defaults.set(LaunchDestination.lastVisitedSetting, forKey: PocketPreferenceKey.launchPage)
            defaults.set(PocketPage.performance.rawValue, forKey: LaunchDestination.lastPageKey)
            defaults.set(garbage, forKey: LaunchDestination.lastPerformanceTabKey)
            let destination = LaunchDestination.atLaunch(from: defaults)
            XCTAssertEqual(destination.page, .performance, "garbage: \(garbage)")
            XCTAssertNil(destination.performanceTab, "garbage: \(garbage)")
            XCTAssertEqual(PocketNavigation(launch: destination).performanceTab, .overview, "garbage: \(garbage)")
        }
    }

    func testNonStringStoredValuesDoNotCrashOrChangeThePage() {
        defaults.set(LaunchDestination.lastVisitedSetting, forKey: PocketPreferenceKey.launchPage)
        defaults.set(PocketPage.performance.rawValue, forKey: LaunchDestination.lastPageKey)
        defaults.set(42, forKey: LaunchDestination.lastPerformanceTabKey)
        defaults.set(["a"], forKey: LaunchDestination.lastToolKey)
        let destination = LaunchDestination.atLaunch(from: defaults)
        XCTAssertEqual(destination.page, .performance)
        XCTAssertNil(destination.performanceTab)
        XCTAssertNil(destination.tool)
    }

    func testRetiredTaskManagerToolWinsOverAStaleRememberedTab() {
        defaults.set(LaunchDestination.lastVisitedSetting, forKey: PocketPreferenceKey.launchPage)
        defaults.set(PocketPage.tools.rawValue, forKey: LaunchDestination.lastPageKey)
        defaults.set("Görev Yöneticisi", forKey: LaunchDestination.lastToolKey)
        defaults.set(PerformanceTab.cpu.rawValue, forKey: LaunchDestination.lastPerformanceTabKey)
        let destination = LaunchDestination.atLaunch(from: defaults)
        XCTAssertEqual(destination.page, .performance)
        XCTAssertEqual(destination.performanceTab, .processes)
    }

    func testRetiredToolNameOnAnotherPageNeverRedirectsToPerformance() {
        defaults.set(LaunchDestination.lastVisitedSetting, forKey: PocketPreferenceKey.launchPage)
        defaults.set(PocketPage.power.rawValue, forKey: LaunchDestination.lastPageKey)
        defaults.set("Görev Yöneticisi", forKey: LaunchDestination.lastToolKey)
        let destination = LaunchDestination.atLaunch(from: defaults)
        XCTAssertEqual(destination.page, .power)
        XCTAssertNil(destination.tool)
        XCTAssertNil(destination.performanceTab)
    }

    func testRemovedLaunchPageNamesFallBackToTheOverviewPageAndItsFirstTab() {
        LaunchDestination(page: .performance, performanceTab: .cpu).remember(in: defaults)
        for removed in ["Görev Yöneticisi", "Pratik Araçlar ", "sistem izleme", ""] {
            defaults.set(removed, forKey: PocketPreferenceKey.launchPage)
            let destination = LaunchDestination.atLaunch(from: defaults)
            XCTAssertEqual(destination.page, .overview, "setting: \(removed)")
            XCTAssertEqual(PocketNavigation(launch: destination).performanceTab, .overview, "a fixed launch never restores a tab: \(removed)")
        }
    }

    func testOnlyLastVisitedRestoresTheTabAcrossPages() {
        LaunchDestination(page: .power, performanceTab: .processes).remember(in: defaults)
        defaults.set(PocketPage.network.rawValue, forKey: PocketPreferenceKey.launchPage)
        XCTAssertNil(LaunchDestination.atLaunch(from: defaults).performanceTab, "a fixed page starts the same way every time")
        defaults.set(LaunchDestination.lastVisitedSetting, forKey: PocketPreferenceKey.launchPage)
        let destination = LaunchDestination.atLaunch(from: defaults)
        XCTAssertEqual(destination.page, .power)
        XCTAssertEqual(destination.performanceTab, .processes)
    }

    // MARK: - Process search

    private func entry(name: String, pid: Int32 = 10, user: String = "dogan") throws -> ProcessEntry {
        let encodedName = String(data: try JSONEncoder().encode(name), encoding: .utf8)!
        let json = #"{"canTerminate":true,"command":"/bin/x","cpuPercent":1,"cpuSampleAvailable":true,"identity":{"effectiveUserID":1,"executablePath":"/bin/x","pid":\#(pid),"realUserID":1,"startMicroseconds":1,"startSeconds":1},"memorySampleAvailable":true,"name":\#(encodedName),"parentPID":1,"pid":\#(pid),"residentBytes":1,"state":"running","threadCount":1,"user":"u"}"#
        return try JSONDecoder().decode(ProcessEntry.self, from: Data(json.utf8))
    }

    func testSearchTreatsTurkishDottedAndDotlessIConsistently() throws {
        let image = try entry(name: "Image Capture")
        XCTAssertTrue(ProcessSearch.matches(image, query: "ımage"), "a Turkish keyboard types ı for i")
        XCTAssertTrue(ProcessSearch.matches(image, query: "İMAGE"))
        XCTAssertTrue(ProcessSearch.matches(try entry(name: "ışık"), query: "ISIK"))
    }

    func testWhitespaceOnlyOrPaddedQueriesBehaveLikeTheirTrimmedForm() throws {
        let finder = try entry(name: "Finder")
        XCTAssertTrue(ProcessSearch.matches(finder, query: "   "), "whitespace-only is an empty search")
        XCTAssertTrue(ProcessSearch.matches(finder, query: "finder "), "a trailing space from typing or pasting")
        XCTAssertTrue(ProcessSearch.matches(finder, query: " finder"))
    }

    func testVeryLongAndEmojiQueriesAreSafe() throws {
        let finder = try entry(name: "Finder 🙂", pid: 4242)
        XCTAssertFalse(ProcessSearch.matches(finder, query: String(repeating: "a", count: 100_000)))
        XCTAssertTrue(ProcessSearch.matches(finder, query: "🙂"))
        XCTAssertFalse(ProcessSearch.matches(finder, query: "🙃"))
        XCTAssertFalse(ProcessSearch.matches(finder, query: "👨‍👩‍👧‍👦"))
        XCTAssertTrue(ProcessSearch.matches(finder, query: "4242"))
        XCTAssertTrue(ProcessSearch.matches(finder, query: "24"))
        XCTAssertFalse(ProcessSearch.matches(finder, query: "42420"))
    }

    // MARK: - Sampling demand

    private func model() -> PocketModel {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("MacPocket.AdversarialTests." + UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return PocketModel(startMonitoring: false, historyStore: PowerHistoryStore(url: directory.appendingPathComponent("history.json")))
    }

    func testHiddenWindowOnTheProcessesTabWantsNothingUnlessTheMenuBarDoes() {
        let model = model()
        model.navigation.open(PerformanceTab.processes)
        XCTAssertFalse(model.processSamplingWanted, "window never made visible")
        model.menuBarProcessesWanted = true
        XCTAssertTrue(model.processSamplingWanted, "menu bar popover shows processes with the window hidden")
        model.setMainWindowVisible(true)
        model.setMainWindowVisible(false)
        XCTAssertTrue(model.processSamplingWanted)
        model.menuBarProcessesWanted = false
        XCTAssertFalse(model.processSamplingWanted)
    }

    func testClosingTheMenuBarKeepsTheListWhileTheProcessesTabIsVisibleAndDropsItAfterLeavingTheTab() async throws {
        let model = model()
        model.navigation.open(PerformanceTab.processes)
        model.setMainWindowVisible(true)
        defer { model.setMainWindowVisible(false) }
        model.menuBarProcessesWanted = true
        model.processes = [try entry(name: "x")]
        model.menuBarProcessesWanted = false
        XCTAssertTrue(model.processSamplingWanted)
        XCTAssertEqual(model.processes.count, 1)
        model.navigation.open(PerformanceTab.cpu)
        await model.refresh()
        XCTAssertTrue(model.processes.isEmpty, "no surface shows processes any more")
    }
}
