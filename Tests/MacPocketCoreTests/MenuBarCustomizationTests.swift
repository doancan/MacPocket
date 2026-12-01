import XCTest
@testable import MacPocketCore

/// Icons-only mode, the grouped item's own symbol and the Keep Awake symbol.
final class MenuBarCustomizationTests: XCTestCase {
    /// An installed copy's defaults: past the one-time move from the old "MacPocket.bar.*" keys.
    private func defaults() -> UserDefaults {
        let defaults = UserDefaults(suiteName: "MenuBarCustomizationTests." + UUID().uuidString)!
        defaults.set(MenuBarPreferences.schemaVersion, forKey: MenuBarPreferences.schemaKey)
        return defaults
    }

    func testIconsOnlyDrawsSymbolsButKeepsEachModulesStyle() {
        var preferences = MenuBarPreferences()
        var cpu = preferences.settings(for: .cpu)
        cpu.style = .graph
        preferences.modules[.cpu] = cpu
        preferences.groupedStyle = .dial

        preferences.iconsOnly = true
        XCTAssertEqual(preferences.displayedSettings(for: .cpu).style, .icon)
        XCTAssertEqual(preferences.displayedSettings(for: .awake).style, .icon)
        XCTAssertEqual(preferences.displayedGroupedStyle, .symbol)
        XCTAssertEqual(preferences.settings(for: .cpu).style, .graph, "the module's own style is kept")

        preferences.iconsOnly = false
        XCTAssertEqual(preferences.displayedSettings(for: .cpu).style, .graph)
        XCTAssertEqual(preferences.displayedGroupedStyle, .dial)
    }

    func testNewOptionsSurviveARelaunch() {
        let store = defaults()
        var preferences = MenuBarPreferences()
        preferences.iconsOnly = true
        preferences.groupedSymbol = "bolt.fill"
        preferences.awakeSymbol = .moon
        preferences.awakeRightClickToggles = true
        preferences.save(to: store)

        let loaded = MenuBarPreferences.load(from: store)
        XCTAssertTrue(loaded.iconsOnly)
        XCTAssertEqual(loaded.groupedSymbol, "bolt.fill")
        XCTAssertEqual(loaded.awakeSymbol, .moon)
        XCTAssertTrue(loaded.awakeRightClickToggles)
    }

    func testDefaultsForAnExistingInstall() {
        let loaded = MenuBarPreferences.load(from: defaults())
        XCTAssertFalse(loaded.iconsOnly)
        XCTAssertEqual(loaded.groupedSymbol, MenuBarPreferences.defaultGroupedSymbol)
        XCTAssertEqual(loaded.awakeSymbol, .cup)
        XCTAssertFalse(loaded.awakeRightClickToggles)
    }

    func testMalformedSymbolNamesFallBackToTheDefault() {
        let store = defaults()
        store.set("Not A Symbol!", forKey: MenuBarPreferences.groupedSymbolKey)
        XCTAssertEqual(MenuBarPreferences.load(from: store).groupedSymbol, MenuBarPreferences.defaultGroupedSymbol)
        XCTAssertEqual(MenuBarPreferences(groupedSymbol: "").groupedSymbol, MenuBarPreferences.defaultGroupedSymbol)
        XCTAssertEqual(MenuBarPreferences(groupedSymbol: String(repeating: "a", count: 65)).groupedSymbol, MenuBarPreferences.defaultGroupedSymbol)
        XCTAssertEqual(MenuBarPreferences(groupedSymbol: " cpu ").groupedSymbol, "cpu")
    }

    func testKeepAwakeItemUsesTheChosenSymbolPair() {
        XCTAssertEqual(MenuBarFormatter.awakeReading(nil, symbol: .eye).symbol, "eye")
        let running = AwakeSession(startedAt: Date(), endsAt: nil, keepDisplayAwake: false)
        XCTAssertEqual(MenuBarFormatter.awakeReading(running, symbol: .eye).symbol, "eye.fill")
        XCTAssertEqual(MenuBarFormatter.awakeReading(running).symbol, "cup.and.saucer.fill", "the cup stays the default")
        let timed = AwakeSession(startedAt: Date(), endsAt: Date().addingTimeInterval(600), keepDisplayAwake: false)
        XCTAssertEqual(MenuBarFormatter.awakeReading(timed, symbol: .bolt).symbol, "bolt.fill")
    }

    // MARK: Grouped panel

    func testPanelLeavesOutHiddenTabsButNeverOpensEmpty() {
        var preferences = MenuBarPreferences(enabled: [.cpu, .memory, .disk])
        XCTAssertEqual(preferences.panelTabs(), [.cpu, .memory, .disk])
        preferences.panelHiddenTabs = [.memory]
        XCTAssertEqual(preferences.panelTabs(), [.cpu, .disk])
        XCTAssertTrue(preferences.enabled.contains(.memory), "hiding a tab keeps the module's item")
        preferences.panelHiddenTabs = [.cpu, .memory, .disk]
        XCTAssertEqual(preferences.panelTabs(), [.cpu, .memory, .disk])
        XCTAssertEqual(preferences.panelTabs(available: { $0 != .disk }), [.cpu, .memory])
    }

    func testPanelOptionsSurviveARelaunchAndDefaultLikeBefore() {
        let fresh = MenuBarPreferences.load(from: defaults())
        XCTAssertEqual(fresh.panelTabStyle, .iconAndTitle)
        XCTAssertEqual(fresh.panelHeight, .standard)
        XCTAssertEqual(fresh.panelHeight.points, 520, "the height the panel had before it became a choice")
        XCTAssertTrue(fresh.panelOpensOnLastTab)
        XCTAssertTrue(fresh.panelHiddenTabs.isEmpty)

        let store = defaults()
        var preferences = MenuBarPreferences()
        preferences.panelTabStyle = .iconOnly
        preferences.panelHeight = .tall
        preferences.panelOpensOnLastTab = false
        preferences.panelHiddenTabs = [.gpu, .weather]
        preferences.save(to: store)
        let loaded = MenuBarPreferences.load(from: store)
        XCTAssertEqual(loaded.panelTabStyle, .iconOnly)
        XCTAssertEqual(loaded.panelHeight, .tall)
        XCTAssertFalse(loaded.panelOpensOnLastTab)
        XCTAssertEqual(loaded.panelHiddenTabs, [.gpu, .weather])
    }

    func testIconOnlyTabsDropTheTitle() {
        XCTAssertTrue(MenuBarPanelTabStyle.iconOnly.showsIcon)
        XCTAssertFalse(MenuBarPanelTabStyle.iconOnly.showsTitle)
        XCTAssertFalse(MenuBarPanelTabStyle.titleOnly.showsIcon)
        XCTAssertTrue(MenuBarPanelTabStyle.iconAndTitle.showsIcon && MenuBarPanelTabStyle.iconAndTitle.showsTitle)
    }

    func testIconsOnlyAlsoMakesThePanelTabsIcons() {
        var preferences = MenuBarPreferences(panelTabStyle: .titleOnly)
        XCTAssertEqual(preferences.displayedPanelTabStyle, .titleOnly)
        preferences.iconsOnly = true
        XCTAssertEqual(preferences.displayedPanelTabStyle, .iconOnly)
        XCTAssertEqual(preferences.panelTabStyle, .titleOnly, "the panel's own choice is kept")
    }

    // MARK: Every item at once

    func testOneValueForEveryItemAndMixedWhenTheyDiffer() {
        var preferences = MenuBarPreferences()
        preferences.setForAllModules(\.textSize, .large)
        XCTAssertEqual(preferences.sharedValue(\.textSize), .large)
        XCTAssertTrue(MenuBarModule.allCases.allSatisfy { preferences.settings(for: $0).textSize == .large })

        var cpu = preferences.settings(for: .cpu)
        cpu.textSize = .small
        preferences.modules[.cpu] = cpu
        XCTAssertNil(preferences.sharedValue(\.textSize), "mixed once one item differs")

        preferences.setForAllModules(\.colorMode, .monochrome)
        XCTAssertEqual(preferences.sharedValue(\.colorMode), .monochrome)
        XCTAssertEqual(preferences.settings(for: .cpu).textSize, .small, "other options are left alone")
    }

    func testBulkChangesSurviveARelaunch() {
        let store = defaults()
        var preferences = MenuBarPreferences()
        preferences.setForAllModules(\.showLabel, true)
        preferences.save(to: store)
        let loaded = MenuBarPreferences.load(from: store)
        for module in MenuBarModule.allCases where loaded.settings(for: module).showLabel != preferences.settings(for: module).showLabel {
            XCTFail("\(module): saved \(preferences.settings(for: module).showLabel), loaded \(loaded.settings(for: module).showLabel)")
        }
        XCTAssertEqual(loaded.sharedValue(\.showLabel), true)
    }
}
