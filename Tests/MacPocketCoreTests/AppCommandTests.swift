import XCTest
@testable import MacPocketCore

final class AppCommandTests: XCTestCase {
    private let vsCode = "com.microsoft.VSCode"

    // MARK: - Title matching

    func testGenericTitlesMatchInEnglishAndTurkish() {
        XCTAssertTrue(AppCommandCatalog.matches("Show Sidebar", anyOf: AppCommandCatalog.menuTitles(for: .leftSidebar)))
        XCTAssertTrue(AppCommandCatalog.matches("Hide Sidebar", anyOf: AppCommandCatalog.menuTitles(for: .leftSidebar)))
        XCTAssertTrue(AppCommandCatalog.matches("Kenar Çubuğunu Gizle", anyOf: AppCommandCatalog.menuTitles(for: .leftSidebar)))
        XCTAssertTrue(AppCommandCatalog.matches("Hide Navigator", anyOf: AppCommandCatalog.menuTitles(for: .leftSidebar)))
        XCTAssertTrue(AppCommandCatalog.matches("Show Inspectors", anyOf: AppCommandCatalog.menuTitles(for: .rightSidebar)))
        XCTAssertTrue(AppCommandCatalog.matches("Show Next Tab", anyOf: AppCommandCatalog.menuTitles(for: .nextTab)))
        XCTAssertTrue(AppCommandCatalog.matches("Select Previous Tab", anyOf: AppCommandCatalog.menuTitles(for: .previousTab)))
        XCTAssertTrue(AppCommandCatalog.matches("Önceki Sekmeyi Göster", anyOf: AppCommandCatalog.menuTitles(for: .previousTab)))
    }

    func testMatchingIgnoresCaseDiacriticsSpacingAndTrailingEllipsis() {
        let titles = AppCommandCatalog.menuTitles(for: .previousTab)
        XCTAssertTrue(AppCommandCatalog.matches("ÖNCEKİ SEKMEYİ GÖSTER", anyOf: titles), "dotted capital İ folds to i")
        XCTAssertTrue(AppCommandCatalog.matches("onceki sekmeyi goster", anyOf: titles))
        XCTAssertTrue(AppCommandCatalog.matches("  show   previous\u{00A0}tab ", anyOf: titles))
        XCTAssertTrue(AppCommandCatalog.matches("Show Previous Tab…", anyOf: titles))
        XCTAssertTrue(AppCommandCatalog.matches("Show Previous Tab...", anyOf: titles))
        XCTAssertEqual(AppCommandCatalog.normalizedTitle("KENAR ÇUBUĞUNU GÖSTER"), "kenar cubugunu goster")
    }

    func testMatchingIsExactAndNeverASubstring() {
        let sidebar = AppCommandCatalog.menuTitles(for: .leftSidebar)
        for title in ["Show Sidebar Items", "Sidebar", "Show", "Show Sidebars", "Customize Sidebar…", "", "…", "Show Inspector"] {
            XCTAssertFalse(AppCommandCatalog.matches(title, anyOf: sidebar), title)
        }
        XCTAssertFalse(AppCommandCatalog.matches("Show Next Tab Group", anyOf: AppCommandCatalog.menuTitles(for: .nextTab)))
        XCTAssertFalse(AppCommandCatalog.matches("Show Previous Tab", anyOf: AppCommandCatalog.menuTitles(for: .nextTab)))
        XCTAssertFalse(AppCommandCatalog.matches("Önceki sekmeyi göstermek", anyOf: AppCommandCatalog.menuTitles(for: .previousTab)))
    }

    func testCommandsDoNotShareTitles() {
        let all = AppCommand.allCases.flatMap { AppCommandCatalog.menuTitles(for: $0).map(AppCommandCatalog.normalizedTitle) }
        XCTAssertEqual(all.count, Set(all).count)
    }

    // MARK: - Resolution

    func testResolutionOrderIsPresetMenuFallbackNothing() {
        var asked: [[String]] = []
        func resolve(_ command: AppCommand, _ bundleID: String?, found: String?) -> AppCommandResolution<String> {
            AppCommandCatalog.resolve(command, bundleID: bundleID) { titles in asked.append(titles); return found }
        }
        guard case .keys(let preset) = resolve(.leftSidebar, vsCode, found: "menu item") else { return XCTFail("preset first") }
        XCTAssertEqual(preset, KeyCombo(keyCode: 11, modifiers: .command))
        XCTAssertTrue(asked.isEmpty, "a key preset decides without reading the menus")

        guard case .menuItem(let item) = resolve(.nextTab, "com.apple.Safari", found: "menu item") else { return XCTFail("menu second") }
        XCTAssertEqual(item, "menu item")
        XCTAssertEqual(asked.last, AppCommandCatalog.menuTitles(for: .nextTab))

        guard case .keys(let fallback) = resolve(.nextTab, "com.apple.Safari", found: nil) else { return XCTFail("fallback third") }
        XCTAssertEqual(fallback, KeyCombo(keyCode: 48, modifiers: .control))
        guard case .keys(let back) = resolve(.previousTab, nil, found: nil) else { return XCTFail("fallback without bundle") }
        XCTAssertEqual(back, KeyCombo(keyCode: 48, modifiers: [.control, .shift]))

        guard case .nothing = resolve(.rightSidebar, "com.apple.Safari", found: nil) else { return XCTFail("sidebars have no fallback") }
    }

    func testFinderRightSidebarUsesItsPreviewPaneTitles() {
        var asked: [[String]] = []
        let resolution: AppCommandResolution<String> = AppCommandCatalog.resolve(.rightSidebar, bundleID: "com.apple.finder") { titles in
            asked.append(titles); return "preview"
        }
        guard case .menuItem("preview") = resolution else { return XCTFail("menu preset still presses the item") }
        XCTAssertEqual(asked, [["Show Preview", "Hide Preview", "Önizlemeyi Göster", "Önizlemeyi Gizle"]])
        XCTAssertFalse(AppCommandCatalog.matches("Show Inspector", anyOf: asked[0]), "Finder's inspector window is not its sidebar")
        XCTAssertTrue(AppCommandCatalog.matches("ÖNIZLEMEYI GIZLE", anyOf: asked[0]))
        guard case .nothing = AppCommandCatalog.resolve(.rightSidebar, bundleID: "com.apple.finder", findMenuItem: { _ in nil as String? }) else {
            return XCTFail("no preview item and no sidebar key")
        }
        var genericAsked: [[String]] = []
        _ = AppCommandCatalog.resolve(.leftSidebar, bundleID: "com.apple.finder") { titles -> String? in genericAsked.append(titles); return nil }
        XCTAssertEqual(genericAsked, [AppCommandCatalog.menuTitles(for: .leftSidebar)], "other Finder commands keep the generic titles")
    }

    func testVisualStudioCodePresetsUseItsDocumentedDefaults() {
        let expected: [AppCommand: KeyCombo] = [
            .leftSidebar: .init(keyCode: 11, modifiers: .command),
            .rightSidebar: .init(keyCode: 11, modifiers: [.command, .option]),
            .previousTab: .init(keyCode: 123, modifiers: [.command, .option]),
            .nextTab: .init(keyCode: 124, modifiers: [.command, .option]),
        ]
        for bundleID in [vsCode, "com.microsoft.VSCodeInsiders"] {
            for (command, combo) in expected {
                XCTAssertEqual(AppCommandCatalog.presets[bundleID]?[command], .keys(combo), "\(bundleID) \(command)")
            }
        }
    }

    /// A combo the key poster cannot build would silently do nothing.
    func testEveryPresetAndFallbackKeyCanBePosted() {
        let presetCombos = AppCommandCatalog.presets.values.flatMap(\.values).compactMap { preset -> KeyCombo? in
            if case .keys(let combo) = preset { return combo }
            return nil
        }
        for combo in presetCombos + AppCommand.allCases.compactMap(AppCommandCatalog.fallbackKeys(for:)) {
            XCTAssertTrue(SwitcherKeys.isSupported(combo.keyCode), combo.displayName)
            XCTAssertEqual(combo.modifiers.rawValue & ~15, 0, combo.displayName)
            XCTAssertTrue(MouseButtonBinding(.shortcut, shortcut: combo).isExecutable, combo.displayName)
        }
    }

    // MARK: - Typing guard

    func testTypingGuardBlocksOnlyBareKeysInTextInputs() {
        let bare = KeyCombo(keyCode: 36, modifiers: [])
        let shifted = KeyCombo(keyCode: 0, modifiers: .shift)
        func element(_ role: String?, _ subrole: String? = nil, editable: Bool = false) -> TypingGuard.FocusedElement {
            .init(role: role, subrole: subrole, isEditable: editable)
        }
        let rows: [(KeyCombo, TypingGuard.FocusedElement?, Bool, String)] = [
            (bare, element("AXTextField"), false, "text field"),
            (bare, element("AXTextArea"), false, "text area"),
            (bare, element("AXComboBox"), false, "combo box"),
            (bare, element("AXTextField", "AXSearchField"), false, "search field subrole"),
            (bare, element("AXSearchField"), false, "search field role"),
            (bare, element("AXGroup", editable: true), false, "editable web content"),
            (shifted, element("AXTextArea"), false, "shift alone is still typing"),
            (bare, element("AXButton"), true, "button"),
            (bare, element("AXWebArea"), true, "read-only web page"),
            (bare, element(nil), true, "unknown role"),
            (bare, nil, true, "no focus or the read failed"),
            (.init(keyCode: 48, modifiers: .control), element("AXTextArea"), true, "⌃ is a command"),
            (.init(keyCode: 11, modifiers: .command), element("AXTextField"), true, "⌘ is a command"),
            (.init(keyCode: 123, modifiers: .option), element("AXTextArea", editable: true), true, "⌥ is a command"),
        ]
        for (combo, focused, allowed, label) in rows {
            XCTAssertEqual(TypingGuard.allowsKeys(combo, focused: focused), allowed, label)
        }
        XCTAssertTrue(TypingGuard.needsFocusCheck(bare))
        XCTAssertFalse(TypingGuard.needsFocusCheck(.init(keyCode: 48, modifiers: .control)))
    }

    // MARK: - Waiting requests

    func testRepeatsOfTheLastWaitingRequestAreCountedNotDropped() {
        var queue = CoalescingRequestQueue<String>(limit: 2)
        XCTAssertEqual(queue.submit("next"), .added)
        for _ in 0..<9 { XCTAssertEqual(queue.submit("next"), .coalesced) }
        XCTAssertEqual(queue.waiting, [.init(request: "next", count: 10)])
        XCTAssertEqual(queue.submit("sidebar"), .added)
        XCTAssertEqual(queue.submit("previous"), .dropped, "distinct requests stay capped")
        XCTAssertEqual(queue.submit("sidebar"), .coalesced)
        XCTAssertEqual(queue.next()?.count, 10)
        XCTAssertEqual(queue.submit("next"), .added, "a taken entry absorbs nothing more")
        XCTAssertEqual(queue.waiting.map(\.request), ["sidebar", "next"])
        XCTAssertEqual(queue.waiting.map(\.count), [2, 1])
        _ = queue.next(); _ = queue.next()
        XCTAssertNil(queue.next())
        XCTAssertEqual(CoalescingRequestQueue<String>(limit: 0).limit, 1)
    }

    func testOnlyConsecutiveRepeatsAreCounted() {
        var queue = CoalescingRequestQueue<String>(limit: 8)
        for request in ["next", "previous", "next"] { XCTAssertEqual(queue.submit(request), .added) }
        XCTAssertEqual(queue.waiting.map(\.count), [1, 1, 1], "order between different steps is kept")
    }
}
