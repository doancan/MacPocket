import Combine
import MacPocketUI
import SwiftUI
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore

/// The settings on the main window's tool pages, found by the same search as those of the Settings window.
@MainActor
final class ToolSettingsSearchTests: XCTestCase {
    private let index = PocketSettingsIndex.shared
    private let allModules = Set(PocketModule.allCases)

    private func topResult(_ query: String) -> String? {
        index.results(for: query, available: allModules).first?.id
    }

    /// Pages without settings of their own, and why. A new page, tool or tab belongs here or lists its settings.
    private static let withoutSettings: [(page: CatalogTarget, reason: String)] = [
        (.page(.overview), "live values; its switches repeat settings that have a page"),
        (.performance(.overview), "live values"),
        (.performance(.cpu), "live values"),
        (.page(.benchmark), "what one test run measures"),
        (.disk(.overview), "drives and live values"),
        (.applications(.installed), "a list of apps"),
        (.applications(.leftovers), "a list of leftovers"),
        (.tool(.practical), "the input of one conversion"),
        (.tool(.quickActions), "actions"),
        (.tool(.peripherals), "connected devices and a list filter"),
        (.tool(.startupItems), "a list of login items"),
        (.tool(.maintenance), "actions"),
        (.tool(.securityCheckup), "read-only checks"),
        (.developer(.simulators), "a list of simulators"),
        (.developer(.containers), "a list of containers"),
        (.developer(.toolchain), "installed tools and actions"),
        (.developer(.ghostty), "the settings of Ghostty's own config, none of MacPocket"),
        (.network(.hosts), "the lines of the hosts file"),
        (.network(.internetControl), "a list of rules"),
        (.page(.ssh), "hosts and keys; its few settings are in a page of the SSH manager itself"),
        (.menuBar(.overview), "only the options every item has"),
        (.menuBar(.cpu), "only the options every item has"),
        (.menuBar(.gpu), "only the options every item has"),
        (.menuBar(.memory), "only the options every item has"),
        (.menuBar(.aiUsage), "its accounts and quota settings are in a window of their own"),
        (.menuBar(.display), "only the options every item has"),
        (.menuBar(.clipboard), "only the options every item has"),
        (.menuBar(.health), "only the options every item has"),
        (.menuBar(.timeline), "only the options every item has"),
        (.menuBar(.launcher), "only the options every item has"),
        (.menuBar(.sound), "only the options every item has"),
    ]

    func testEveryToolPageListsItsSettingsOrSaysWhyItHasNone() {
        for page in CatalogTarget.settingsPages {
            let exemption = Self.withoutSettings.first { $0.page == page }
            if page.searchItems.isEmpty {
                XCTAssertNotNil(exemption, "\(page) lists no settings: list them next to its rows, or give the reason here")
            } else {
                XCTAssertNil(exemption, "\(page) has settings now; take it off this list")
            }
        }
        for exemption in Self.withoutSettings {
            XCTAssertTrue(CatalogTarget.settingsPages.contains(exemption.page), "\(exemption.page) is no page any more")
        }
    }

    func testThePagesCoverEveryDestinationOfTheMainWindow() {
        let pages = CatalogTarget.settingsPages
        for tool in PocketTool.allCases where tool != .mouse { XCTAssertTrue(pages.contains(.tool(tool)), tool.rawValue) }
        for tab in MouseTab.allCases { XCTAssertTrue(pages.contains(.mouse(tab)), tab.rawValue) }
        // Pages with tabs are listed tab by tab; Araçlar is the list of the tools.
        let tabbed: Set<PocketPage> = [.performance, .diskManager, .applications, .tools, .developer, .network]
        for page in PocketPage.allCases where !tabbed.contains(page) { XCTAssertTrue(pages.contains(.page(page)), page.rawValue) }
        for (offset, page) in pages.enumerated() { XCTAssertEqual(pages.firstIndex(of: page), offset, "\(page) is listed twice") }
    }

    func testFindsToolSettingsByTheirNames() {
        XCTAssertEqual(topResult("Hızlı kopyala"), "screenshot.quickCopy")
        XCTAssertEqual(topResult("hizli kopyala"), "screenshot.quickCopy")
        XCTAssertEqual(topResult("Çekim gecikmesi"), "screenshot.delay")
        XCTAssertEqual(topResult("Tıklamaları göster"), "recorder.clicks")
        XCTAssertEqual(index.results(for: "Hareket tuşu", available: allModules).first?.item.title, "Hareket tuşu")
        XCTAssertEqual(index.entry(id: "recorder.clicks")?.search.subtitle, "Ekran Kaydı › Ayarlar")
        XCTAssertEqual(index.entry(id: "mouse.scroll.vertical")?.search.subtitle, "Fare › Kaydırma › Hız")
        XCTAssertEqual(index.entry(id: "mouse.scroll.vertical")?.spokenPath, "Fare, Kaydırma, Hız, Dikey hız")
        XCTAssertEqual(index.entry(id: "screenshot.delay")?.spokenPath, "Ekran Görüntüsü, Çekim gecikmesi")
    }

    func testAnExactTitleRanksFirst() {
        for entry in index.entries {
            let results = index.results(for: entry.item.title, available: allModules)
            XCTAssertEqual(results.first.map { CommandSearch.normalize($0.item.title) }, CommandSearch.normalize(entry.item.title), entry.id)
        }
    }

    func testTheOtherLanguageFindsToolSettings() {
        let english = ["Hızlı kopyala": "Quick copy", "Sol yarı": "Left half", "Hareket tuşu": "Gesture button"]
        let translated = PocketSettingsIndex(pages: [], toolPages: [.tool(.screenshot), .tool(.windowLayout), .mouse(.buttons)]) { english[$0] }
        for query in ["quick copy", "hızlı kopyala"] {
            XCTAssertEqual(translated.results(for: query, available: allModules).first?.id, "screenshot.quickCopy")
        }
        XCTAssertEqual(translated.results(for: "left half", available: allModules).first?.id, "windowLayout.shortcut.leftHalf")
        XCTAssertEqual(translated.results(for: "gesture button", available: allModules).first?.item.title, "Hareket tuşu")
    }

    func testToolSettingsStayOfferedWhileTheirModuleIsOff() {
        let results = index.results(for: "Hızlı kopyala", available: [])
        XCTAssertEqual(results.first?.id, "screenshot.quickCopy")
    }

    func testEveryToolSettingOpensItsPage() {
        let highlight = PocketSettingsNavigation.shared
        let previous = highlight.section
        defer { highlight.highlight = nil }
        var opened = 0
        let model = PocketModel(startMonitoring: false)
        model.openMainWindow = { opened += 1 }
        let pages = CatalogTarget.settingsPages.compactMap { page in page.searchItems.first.map { (page, $0) } }
        for (page, item) in pages {
            model.navigation.select(.overview)
            model.show(setting: item.id)
            XCTAssertTrue(model.isShowing(page), "\(item.id) opened \(model.navigation.page), \(String(describing: model.navigation.tool))")
            XCTAssertEqual(highlight.highlight?.id, item.id)
        }
        XCTAssertEqual(opened, pages.count)
        XCTAssertEqual(highlight.section, previous, "the Settings window stays on its page")
        model.show(setting: "no.such.setting")
        XCTAssertEqual(opened, pages.count, "an unknown id opens nothing")
    }

    func testASettingOpensThePageOfAModuleThatIsOff() {
        var shown: [PocketModule] = []
        let access = PocketModuleAccess(available: { [] }, show: { shown.append($0) }, changes: Empty().eraseToAnyPublisher())
        let navigation = PocketNavigation(launch: LaunchDestination(page: .overview), modules: access)
        navigation.open(PocketTool.recorder)
        XCTAssertNil(navigation.tool)
        XCTAssertEqual(shown, [.recorder], "every other link still leads to the module's switch")
        navigation.showingOffModules { navigation.open(PocketTool.recorder) }
        XCTAssertEqual(navigation.tool, .recorder)
        XCTAssertEqual(shown, [.recorder])
        navigation.open(NetworkTab.wifi)
        XCTAssertEqual(shown, [.recorder, .networkTools], "only that one opening passes")
    }

    func testAHiddenRowIsReplacedByTheNearestShownOne() {
        // Quick copy hides the preview card's options; the closest row above them is what is marked.
        let shown: Set<String> = ["screenshot.quickCopy", "screenshot.copy", "screenshot.sound", "screenshot.format", SettingsSearchItem.pageAnchorID]
        XCTAssertEqual(index.nearestRow(to: "screenshot.autoClose", shown: shown), "screenshot.copy")
        XCTAssertEqual(index.nearestRow(to: "screenshot.quality", shown: shown), "screenshot.format")
        XCTAssertEqual(index.nearestRow(to: "screenshot.autoClose", shown: ["screenshot.sound"]), "screenshot.sound", "one below, when none is above")
        XCTAssertEqual(index.nearestRow(to: "screenshot.autoClose", shown: ["screenshot.format"]), "screenshot.format", "another section's, when its own shows none")
        XCTAssertEqual(index.nearestRow(to: "systemData.dailyScan", shown: [SettingsSearchItem.pageAnchorID]), SettingsSearchItem.pageAnchorID)
        XCTAssertNil(index.nearestRow(to: "screenshot.autoClose", shown: ["recorder.clicks"]), "a row of another page is no neighbour")
        XCTAssertNil(index.nearestRow(to: "no.such.setting", shown: shown))
    }

    func testTheCommandBarOpensASettingsPageWithoutTheAppsModel() {
        let navigation = PocketSettingsNavigation.shared
        let previous = navigation.section
        defer { navigation.section = previous; navigation.highlight = nil }
        var windows = 0
        CommandBarService.show(setting: "appearance.liquidGlass", in: nil) { windows += 1 }
        XCTAssertEqual(navigation.section, .appearance)
        XCTAssertEqual(navigation.highlight?.id, "appearance.liquidGlass")
        XCTAssertEqual(windows, 1)
        navigation.highlight = nil
        CommandBarService.show(setting: "recorder.clicks", in: nil) { windows += 1 }
        XCTAssertNil(navigation.highlight, "no main window to open: nothing waits for the next one")
        let model = PocketModel(startMonitoring: false)
        CommandBarService.show(setting: "recorder.clicks", in: model) { windows += 1 }
        XCTAssertEqual(model.navigation.tool, .recorder)
        XCTAssertEqual(windows, 1, "a tool setting does not open the Settings window")
    }

    func testARequestWhoseWindowDidNotOpenExpires() {
        let start = ContinuousClock.now
        let request = PocketSettingsNavigation.Highlight(id: "recorder.clicks", announcement: "", requested: start)
        XCTAssertFalse(request.isExpired(at: start + .seconds(5)))
        XCTAssertTrue(request.isExpired(at: start + .seconds(11)))
    }

    func testATitleIsNotTranslatedASecondTime() throws {
        let item = SettingsSearchItem(id: "a", section: "", title: "Biçim")
        XCTAssertNotEqual(item.titleKey, LocalizedStringKey(item.title), "the title would be looked up as a key")
        let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources")
        for language in ["en", "tr"] {
            for file in ["Localizable.strings", "Localizable.stringsdict"] {
                let table = try XCTUnwrap(NSDictionary(contentsOf: resources.appendingPathComponent("\(language).lproj/\(file)")))
                XCTAssertNil(table["%@"], "\(language) \(file) would change every title")
            }
        }
    }

    func testTheIndexHoldsTheSettingsOfTheToolPagesToo() {
        XCTAssertGreaterThan(index.entries.filter { $0.toolPage != nil }.count, 200)
        XCTAssertTrue(index.entries.contains { $0.settingsPage != nil })
    }
}

private extension PocketModel {
    /// Whether the main window is on `target`.
    func isShowing(_ target: CatalogTarget) -> Bool {
        switch target {
        case .page(let page): navigation.page == page && navigation.tool == nil
        case .tool(let tool): navigation.page == .tools && navigation.tool == tool
        case .mouse(let tab): navigation.tool == .mouse && navigation.mouseTab == tab
        case .network(let tab): navigation.page == .network && navigation.networkTab == tab
        case .disk(let tab): navigation.page == .diskManager && navigation.diskTab == tab
        case .performance(let tab): navigation.page == .performance && navigation.performanceTab == tab
        case .developer(let tab): navigation.page == .developer && navigation.developerTab == tab
        case .applications(let section): navigation.page == .applications && applications.section == section
        case .menuBar(let module): navigation.page == .menuBar && navigation.menuBarModule == module
        case .downloadsMap, .duplicatesMap, .staleFilesMap: false
        }
    }
}
