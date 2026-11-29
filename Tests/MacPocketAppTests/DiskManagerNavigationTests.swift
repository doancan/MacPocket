import XCTest
@testable import MacPocketApp
import MacPocketTestSupport

/// Temizlik, Disk Analizi and the disk tools moved into Disk Yöneticisi; everything that named them must
/// still arrive at the same place.
@MainActor
final class DiskManagerNavigationTests: XCTestCase {
    private var defaults: UserDefaults!

    override func setUp() async throws {
        try await super.setUp()
        defaults = temporaryDefaults()
    }

    func testRememberedMergedPagesOpenTheirTab() {
        defaults.set(LaunchDestination.lastVisitedSetting, forKey: PocketPreferenceKey.launchPage)
        defaults.set("Temizlik", forKey: LaunchDestination.lastPageKey)
        XCTAssertEqual(LaunchDestination.atLaunch(from: defaults), LaunchDestination(page: .diskManager, diskTab: .cleanup))
        defaults.set("Disk Analizi", forKey: LaunchDestination.lastPageKey)
        XCTAssertEqual(LaunchDestination.atLaunch(from: defaults), LaunchDestination(page: .diskManager, diskTab: .overview))
    }

    func testRememberedMovedToolsOpenTheirTab() {
        defaults.set(LaunchDestination.lastVisitedSetting, forKey: PocketPreferenceKey.launchPage)
        defaults.set(PocketPage.tools.rawValue, forKey: LaunchDestination.lastPageKey)
        for (tool, tab) in [("Disk Röntgeni", DiskManagerTab.systemData), ("Disk Sağlığı", .overview), ("USB Çıkarma Yöneticisi", .overview)] {
            defaults.set(tool, forKey: LaunchDestination.lastToolKey)
            XCTAssertEqual(LaunchDestination.atLaunch(from: defaults), LaunchDestination(page: .diskManager, diskTab: tab), tool)
        }
    }

    func testTheDiskTabIsRemembered() {
        defaults.set(LaunchDestination.lastVisitedSetting, forKey: PocketPreferenceKey.launchPage)
        LaunchDestination(page: .diskManager, diskTab: .lens).remember(in: defaults)
        XCTAssertEqual(LaunchDestination.atLaunch(from: defaults).diskTab, .lens)
    }

    func testAFixedLaunchPageThatWasMergedOpensItsTabAndIsRewritten() {
        defaults.set("Temizlik", forKey: PocketPreferenceKey.launchPage)
        XCTAssertEqual(LaunchDestination.atLaunch(from: defaults), LaunchDestination(page: .diskManager, diskTab: .cleanup))
        LaunchDestination.migrateMergedPages(in: defaults)
        XCTAssertEqual(defaults.string(forKey: PocketPreferenceKey.launchPage), PocketPage.diskManager.rawValue,
                       "Settings shows the page selected")
        XCTAssertEqual(LaunchDestination.atLaunch(from: defaults), LaunchDestination(page: .diskManager, diskTab: .cleanup),
                       "later launches still open the tab")
        defaults.set(LaunchDestination.lastVisitedSetting, forKey: PocketPreferenceKey.launchPage)
        LaunchDestination.migrateMergedPages(in: defaults)
        XCTAssertEqual(defaults.string(forKey: PocketPreferenceKey.launchPage), LaunchDestination.lastVisitedSetting, "left alone")
    }

    func testFormerToolIdsAndShortcutsRouteToTheirTab() {
        let model = PocketModel(startMonitoring: false)
        let expected: [(String, DiskManagerTab)] = [("usb-eject", .overview), ("disk-health", .overview), ("system-data", .systemData),
                                                    ("system-junk", .cleanup), ("trash", .cleanup), ("duplicates", .lens),
                                                    ("large-old", .lens), ("downloads", .lens), ("space-lens", .lens),
                                                    ("disk-files", .lens)]
        for (id, tab) in expected {
            model.navigation.select(.overview)
            model.openCatalogTool(id)
            XCTAssertEqual(model.navigation.page, .diskManager, id)
            XCTAssertNil(model.navigation.tool, id)
            XCTAssertEqual(model.navigation.diskTab, tab, id)
        }
    }

    /// The old file tools open the map on the view that did their job.
    func testFormerFileToolsOpenTheMapOnTheRightViewAndRoot() {
        let model = PocketModel(startMonitoring: false)
        model.openCatalogTool("duplicates")
        XCTAssertEqual(model.areaMap.mode, .duplicates)
        model.openCatalogTool("large-old")
        XCTAssertEqual(model.areaMap.mode, .stale)
        model.openCatalogTool("downloads")
        XCTAssertEqual(model.areaMap.mode, .large)
        XCTAssertEqual(model.areaMap.rootURL?.lastPathComponent, "Downloads")
        XCTAssertNil(model.areaMap.tree, "routing never starts a scan")
    }

    func testTheRetiredFilesTabIdStillOpensTheMapTab() {
        XCTAssertEqual(DiskManagerTab(stored: "disk-files"), .lens)
        XCTAssertEqual(DiskManagerTab(stored: "space-lens"), .lens)
        XCTAssertNil(DiskManagerTab(rawValue: "disk-files"))
        defaults.set(LaunchDestination.lastVisitedSetting, forKey: PocketPreferenceKey.launchPage)
        defaults.set(PocketPage.diskManager.rawValue, forKey: LaunchDestination.lastPageKey)
        defaults.set("disk-files", forKey: LaunchDestination.lastDiskTabKey)
        XCTAssertEqual(LaunchDestination.atLaunch(from: defaults).diskTab, .lens)
    }

    func testSavedShortcutsForTheOldPagesStillWork() {
        let navigation = PocketNavigation(launch: LaunchDestination(page: .overview))
        PocketPageIntentValue.cleanup.open(in: navigation)
        XCTAssertEqual(navigation.page, .diskManager)
        XCTAssertEqual(navigation.diskTab, .cleanup)
        PocketPageIntentValue.storage.open(in: navigation)
        XCTAssertEqual(navigation.diskTab, .overview)
    }

    /// Quick cleanup and the deep scan are two modes of one Disk Temizleyici tab.
    func testBothCleanerModesShareOneTab() {
        XCTAssertEqual(DiskManagerTab.tabs, [.overview, .systemData, .lens])
        XCTAssertEqual(DiskManagerTab.cleanup.tab, .systemData)
        XCTAssertEqual(DiskManagerTab.systemData.tab, .systemData)
        XCTAssertEqual(DiskManagerTab.lens.tab, .lens)
        XCTAssertEqual(DiskManagerTab.cleanup.tabTitle, DiskManagerTab.systemData.tabTitle)
    }

    func testTheCleanerOpensInHızlıUntilDerinTaramaWasUsedLast() {
        XCTAssertEqual(DiskManagerTab.cleanerMode(stored: nil), .cleanup, "first run lands on the curated view")
        XCTAssertEqual(DiskManagerTab.cleanerMode(stored: "system-data"), .systemData)
        XCTAssertEqual(DiskManagerTab.cleanerMode(stored: "system-junk"), .cleanup)
        XCTAssertEqual(DiskManagerTab.cleanerMode(stored: "space-lens"), .cleanup, "only a cleaner mode is a mode")
        XCTAssertEqual(DiskManagerTab.cleanerMode(stored: "garbage"), .cleanup)
    }

    func testMovedToolsAreFoundInSearchButNotListedInTools() {
        for id in ["usb-eject", "disk-health", "system-data"] {
            XCTAssertFalse(HubTool.catalog.contains { $0.id == id }, id)
        }
        let index = SidebarSearchIndex.shared
        for query in ["disk sağlığı", "çıkar", "disk analizi", "disk röntgeni", "temizlik", "space lens", "alan haritası", "yinelenen"] {
            XCTAssertTrue(index.results(for: query).contains {
                if case .tool(let id) = $0.destination { DiskManagerTab(rawValue: id) != nil } else { $0.destination == .page(.diskManager) }
            }, query)
        }
    }
}
