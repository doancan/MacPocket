import XCTest
@testable import MacPocketApp
@testable import MacPocketCore

@MainActor
final class SettingsSearchIndexTests: XCTestCase {
    private typealias Page = PocketSettingsNavigation.Section
    private let index = PocketSettingsIndex.shared
    private let allModules = Set(PocketModule.allCases)

    private func topResult(_ query: String) -> PocketSettingsIndex.Entry? {
        index.results(for: query, available: allModules).first
    }

    func testEveryPageListsItsSettingsAndNoIDRepeats() {
        for page in Page.allCases {
            XCTAssertFalse(page.searchItems.isEmpty, "\(page) has no searchable settings")
        }
        let ids = index.entries.map(\.id)
        XCTAssertEqual(ids.count, Set(ids).count, "duplicate ids: \(Dictionary(grouping: ids, by: { $0 }).filter { $1.count > 1 }.keys)")
        XCTAssertTrue(index.entries.allSatisfy { !$0.item.title.isEmpty })
        XCTAssertEqual(index.entries.filter(\.isPage).compactMap(\.settingsPage), Page.allCases, "each page is found by its name, too")
    }

    func testFindsSingleSettingsByTurkishAsciiAndSynonyms() {
        XCTAssertEqual(topResult("kisayol")?.id, "page.shortcuts", "the page ranks above Text Shortcuts")
        XCTAssertEqual(topResult("KISAYOL")?.id, "page.shortcuts")
        XCTAssertEqual(topResult("shortcuts")?.id, "page.shortcuts")
        XCTAssertEqual(topResult("dock")?.id, "general.dock")
        XCTAssertEqual(topResult("dock’ta göster")?.id, "general.dock")
        XCTAssertEqual(topResult("yenileme araligi")?.id, "monitoring.refresh")
        XCTAssertEqual(topResult("hareketleri")?.id, "appearance.reduceMotion")
        XCTAssertEqual(topResult("language")?.id, "general.language", "a synonym finds a setting whose title does not say it")
        XCTAssertEqual(topResult("export")?.id, "advanced.settingsFile")
        XCTAssertEqual(topResult("dark mode")?.id, "appearance.mode")
        XCTAssertTrue(index.results(for: "uyarı", available: allModules).contains { $0.id == "monitoring.alert.lowDisk" },
                      "a section name finds the settings in it")
    }

    func testModulesAreFoundAsTheirSettingsRows() {
        let clipboard = index.results(for: "pano", available: allModules)
        XCTAssertTrue(clipboard.contains { $0.id == "module.clipboard" && $0.settingsPage == .modules })
    }

    func testModulesAreFoundInTheOtherLanguage() {
        let translated = PocketSettingsIndex(pages: [.modules]) { ["Pano Geçmişi": "Clipboard History"][$0] }
        XCTAssertEqual(translated.results(for: "clipboard history", available: allModules).first?.id, "module.clipboard")
        XCTAssertEqual(translated.results(for: "pano gecmisi", available: allModules).first?.id, "module.clipboard")
    }

    func testTheCommandBarListsOnlyRememberedSettingsUntilSomethingIsTyped() {
        let entries = CommandBarService.shared.builtInEntries()
        let dock = SettingsSearchItem.entryPrefix + "general.dock"
        func settings(_ query: String, kind: CommandSearchEntry.Kind? = nil, remembered: Set<String> = []) -> [String] {
            CommandBarService.offered(entries, query: query, kind: kind, remembered: remembered)
                .filter { $0.search.kind == .setting }.map(\.id)
        }
        XCTAssertEqual(settings("  "), [])
        XCTAssertEqual(settings("", remembered: [dock]), [dock], "a pinned setting stays listed")
        XCTAssertTrue(settings("dock").contains(dock))
        XCTAssertTrue(settings("", kind: .setting).contains(dock), "choosing the Settings filter lists them all")
        XCTAssertFalse(CommandBarService.offered(entries, query: "", kind: nil, remembered: []).isEmpty)
    }

    func testABlankQueryFindsNothingAndAResultShowsItsPath() {
        XCTAssertTrue(index.results(for: "", available: allModules).isEmpty)
        XCTAssertTrue(index.results(for: "   ", available: allModules).isEmpty)
        let dock = index.entry(id: "general.dock")
        XCTAssertEqual(dock?.search.subtitle, "Genel › Dock ve Menü Çubuğu")
        XCTAssertEqual(dock?.spokenPath, "Genel, Dock ve Menü Çubuğu, Dock’ta göster")
        XCTAssertEqual(index.entry(id: "page.shortcuts")?.spokenPath, "Kısayollar")
    }

    func testSettingsOfAModuleThatIsOffAreNotOffered() {
        let on = index.results(for: "unutulan", available: allModules).map(\.id)
        XCTAssertTrue(on.contains("forgotten.watch"))
        let off = index.results(for: "unutulan", available: allModules.subtracting([.forgottenProcesses])).map(\.id)
        XCTAssertFalse(off.contains("forgotten.watch"))
    }

    func testTheOtherLanguageFindsLocalizableSettings() {
        let english = ["Dock’ta göster": "Show in Dock", "Dock ve Menü Çubuğu": "Dock and Menu Bar"]
        let translated = PocketSettingsIndex(pages: [.general]) { english[$0] }
        XCTAssertEqual(translated.results(for: "show in dock", available: allModules).first?.id, "general.dock")
    }

    func testShowingASettingOpensItsPageAndMarksIt() {
        let navigation = PocketSettingsNavigation.shared
        let previous = navigation.section
        defer { navigation.section = previous; navigation.highlight = nil }
        navigation.show(setting: "appearance.liquidGlass")
        XCTAssertEqual(navigation.section, .appearance)
        XCTAssertEqual(navigation.highlight?.id, "appearance.liquidGlass")
        navigation.highlight = nil
        navigation.show(setting: "no.such.setting")
        XCTAssertEqual(navigation.section, .appearance, "an unknown id changes nothing")
        XCTAssertNil(navigation.highlight)
        navigation.show(.clipboard)
        XCTAssertEqual(navigation.section, .modules)
        XCTAssertEqual(navigation.highlight?.id, "module.clipboard", "a link to a module that is off marks its row the same way")
        XCTAssertNotEqual(PocketSettingsNavigation.Highlight(id: "a", announcement: ""), PocketSettingsNavigation.Highlight(id: "a", announcement: ""),
                          "showing the same row twice is two requests")
    }

    func testArrowsMoveTheSelectionWithinTheResults() {
        let ids = ["a", "b", "c"]
        XCTAssertEqual(PocketSettingsSearchSelection.current(nil, in: ids), "a")
        XCTAssertEqual(PocketSettingsSearchSelection.current("gone", in: ids), "a", "a result that left the list falls back to the first")
        XCTAssertEqual(PocketSettingsSearchSelection.moved(nil, by: 1, in: ids), "b")
        XCTAssertEqual(PocketSettingsSearchSelection.moved("c", by: 1, in: ids), "c")
        XCTAssertEqual(PocketSettingsSearchSelection.moved("a", by: -1, in: ids), "a")
        XCTAssertEqual(PocketSettingsSearchSelection.moved("c", by: -1, in: ids), "b")
        XCTAssertNil(PocketSettingsSearchSelection.moved("a", by: 1, in: []))
    }

    func testTheCommandBarOffersTheSameSettings() {
        let entries = CommandBarService.shared.builtInEntries()
        let settings = entries.filter { $0.search.kind == .setting }
        XCTAssertEqual(Set(settings.map(\.id)), Set(index.available(PocketModuleRuntime.shared.available).map(\.search.id)))
        XCTAssertTrue(settings.contains { $0.id == SettingsSearchItem.entryPrefix + "general.dock" })
        let found = CommandSearch.results(entries.map(\.search), query: "kisayol", kind: .setting)
        XCTAssertEqual(found.first.flatMap { index.entry(id: String($0.id.dropFirst(SettingsSearchItem.entryPrefix.count))) }?.settingsPage, .shortcuts)
    }
}
