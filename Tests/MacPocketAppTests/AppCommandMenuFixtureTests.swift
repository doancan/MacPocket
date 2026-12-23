import MacPocketCore
import XCTest
@testable import MacPocketApp

/// App commands against menu bars read from real apps (`Fixtures/AppMenus`): the menus that hold sidebar and tab
/// commands, with separators, window lists, open tabs and document names left out. A dump records one moment, so
/// items are disabled when the app had no window; unless a test says otherwise every item is treated as enabled,
/// asking what runs once the item is available.
final class AppCommandMenuFixtureTests: XCTestCase {
    private typealias FakeItem = AppCommandPerformerTests.FakeItem
    private typealias FakeMenus = AppCommandPerformerTests.FakeMenus

    private struct Fixture: Decodable {
        struct Shortcut: Decodable {
            let char: String
            /// `AXMenuItemCmdModifiers`: 1 ⇧, 2 ⌥, 4 ⌃, 8 no ⌘.
            let modifiers: Int
            let virtualKey: UInt16?
        }
        struct Item: Decodable {
            let path: [String]
            let title: String
            let enabled: Bool
            let shortcut: Shortcut?
        }
        let bundleID: String
        let app: String
        let version: String
        let items: [Item]
    }

    private static let fixtures: [String: Fixture] = {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/AppMenus")
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return Dictionary(uniqueKeysWithValues: files.filter { $0.pathExtension == "json" }.map { url in
            // A fixture that does not decode is a broken test, not a skipped one.
            let fixture = try! JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
            return (fixture.bundleID, fixture)
        })
    }()

    private let pid: pid_t = 5151
    private let claude = "com.anthropic.claudefordesktop", safari = "com.apple.Safari", xcode = "com.apple.dt.Xcode"
    private let finder = "com.apple.finder", codeyard = "com.codeyard.app", chrome = "com.google.Chrome"
    private let gemini = "com.google.GeminiMacOS", androidStudio = "com.google.android.studio"
    private let antigravity = "com.google.antigravity", iTerm = "com.googlecode.iterm2"
    private let vsCode = "com.microsoft.VSCode", codex = "com.openai.codex"

    /// Menu bar > Apple, then each menu > untitled menu > items, submenus nested the same way, in dump order.
    private func menuBar(_ fixture: Fixture, dumpedEnabledState: Bool = false) -> FakeItem {
        let bar = FakeItem("", [FakeItem("Apple")])
        var containers: [[String]: FakeItem] = [:]
        func container(for path: [String]) -> FakeItem {
            if let menu = containers[path] { return menu }
            let menu = FakeItem("")
            if path.count == 1 {
                bar.children.append(FakeItem(path[0], [menu]))
            } else {
                // The submenu's own item was added before its children; it becomes the holder.
                let holder = container(for: Array(path.dropLast())).children.last { $0.title == path.last }
                XCTAssertNotNil(holder, "\(fixture.bundleID): \(path) has no item")
                holder?.children = [menu]
            }
            containers[path] = menu
            return menu
        }
        for item in fixture.items {
            container(for: item.path).children.append(FakeItem(item.title, enabled: dumpedEnabledState ? item.enabled : true))
        }
        return bar
    }

    private func preview(_ command: AppCommand, in bundleID: String, dumpedEnabledState: Bool = false) -> AppCommandPreview? {
        guard let fixture = Self.fixtures[bundleID] else { XCTFail("no fixture for \(bundleID)"); return nil }
        let menus = FakeMenus()
        menus.bars[pid] = menuBar(fixture, dumpedEnabledState: dumpedEnabledState)
        return AppMenuCommandResolver(access: menus).preview(command, on: .init(processID: pid, bundleID: bundleID))
    }

    func testFixturesCoverEveryDumpedAppAndCarryTheirVersion() {
        XCTAssertEqual(Set(Self.fixtures.keys), [claude, safari, xcode, finder, codeyard, chrome, gemini, androidStudio,
                                                 antigravity, iTerm, vsCode, codex])
        for fixture in Self.fixtures.values {
            XCTAssertFalse(fixture.version.isEmpty, fixture.bundleID)
            XCTAssertFalse(fixture.items.isEmpty, fixture.bundleID)
        }
    }

    /// Every app and command, through the real walk: preset, then the menus breadth first to two nested submenus,
    /// then the shared tab key. Anything not listed as a menu item would be a false positive.
    func testEachDumpedAppResolvesEveryCommandToTheExpectedItem() {
        let next = AppCommandPreview.keys(.init(keyCode: 48, modifiers: .control))
        let previous = AppCommandPreview.keys(.init(keyCode: 48, modifiers: [.control, .shift]))
        let tabKeys: [AppCommand: AppCommandPreview] = [.previousTab: previous, .nextTab: next]
        let noSidebars: [AppCommand: AppCommandPreview] = [.leftSidebar: .notFound, .rightSidebar: .notFound]
        func item(_ path: String...) -> AppCommandPreview { .menuItem(path) }
        var expected: [String: [AppCommand: AppCommandPreview]] = [
            claude: tabKeys.merging([.leftSidebar: item("View", "Hide Sidebar"), .rightSidebar: item("View", "Show Side Panel")]) { $1 },
            safari: [.leftSidebar: item("View", "Show Sidebar"), .rightSidebar: .notFound,
                     .previousTab: item("Window", "Show Previous Tab"), .nextTab: item("Window", "Show Next Tab")],
            xcode: [.leftSidebar: item("View", "Navigators", "Show Navigator"), .rightSidebar: item("View", "Inspectors", "Show Inspector"),
                    .previousTab: item("Navigate", "Show Previous Tab"), .nextTab: item("Navigate", "Show Next Tab")],
            finder: [.leftSidebar: item("View", "Show Sidebar"), .rightSidebar: item("View", "Show Preview"),
                     .previousTab: item("Window", "Show Previous Tab"), .nextTab: item("Window", "Show Next Tab")],
            codeyard: tabKeys.merging([.leftSidebar: item("View", "Toggle Sidebar"), .rightSidebar: .notFound]) { $1 },
            chrome: noSidebars.merging([.previousTab: item("Tab", "Select Previous Tab"), .nextTab: item("Tab", "Select Next Tab")]) { $1 },
            gemini: tabKeys.merging([.leftSidebar: item("View", "Toggle Sidebar"), .rightSidebar: .notFound]) { $1 },
            androidStudio: tabKeys.merging(noSidebars) { $1 },
            antigravity: tabKeys.merging(noSidebars) { $1 },
            // Three menus deep (Window > Tab > Select Tab): the deepest level the walk reaches.
            iTerm: noSidebars.merging([.previousTab: item("Window", "Tab", "Select Tab", "Select Previous Tab"),
                                       .nextTab: item("Window", "Tab", "Select Tab", "Select Next Tab")]) { $1 },
            vsCode: [.leftSidebar: .keys(.init(keyCode: 11, modifiers: .command)),
                     .rightSidebar: .keys(.init(keyCode: 11, modifiers: [.command, .option])),
                     .previousTab: .keys(.init(keyCode: 123, modifiers: [.command, .option])),
                     .nextTab: .keys(.init(keyCode: 124, modifiers: [.command, .option]))],
            codex: [.leftSidebar: item("View", "Toggle Sidebar"), .rightSidebar: .notFound,
                    .previousTab: item("View", "Previous Tab"), .nextTab: item("View", "Next Tab")],
        ]
        // Back and forward: the app's own item where its menus have one, else the mouse's back and forward buttons.
        let navigation: [String: [AppCommand: AppCommandPreview]] = [
            codeyard: [.back: item("Go", "Back"), .forward: item("Go", "Forward")],
            vsCode: [.back: item("Go", "Back"), .forward: item("Go", "Forward")],
            codex: [.back: item("View", "Back"), .forward: item("View", "Forward")],
        ]
        for bundleID in expected.keys {
            expected[bundleID]?.merge(navigation[bundleID] ?? [.back: .mouseButton(3), .forward: .mouseButton(4)]) { $1 }
        }
        XCTAssertEqual(Set(expected.keys), Set(Self.fixtures.keys))
        for (bundleID, commands) in expected {
            XCTAssertEqual(Set(commands.keys), Set(AppCommand.allCases), bundleID)
            for (command, result) in commands {
                XCTAssertEqual(preview(command, in: bundleID), result, "\(bundleID) \(command)")
            }
        }
    }

    /// Every title in every fixture that a generic catalog title matches, so a new catalog title that also hits an
    /// unrelated item fails here. Finder's File > Show Inspector is a window; its preset keeps it out of resolution.
    func testGenericTitlesMatchOnlyTheseDumpedItems() {
        var matched: Set<String> = []
        for fixture in Self.fixtures.values {
            for item in fixture.items {
                for command in AppCommand.allCases where AppCommandCatalog.matches(item.title, anyOf: AppCommandCatalog.menuTitles(for: command)) {
                    matched.insert("\(fixture.app): \((item.path + [item.title]).joined(separator: " > ")) = \(command)")
                }
            }
        }
        XCTAssertEqual(matched, [
            "Claude: View > Hide Sidebar = leftSidebar",
            "Safari: View > Show Sidebar = leftSidebar",
            "Safari: Window > Show Previous Tab = previousTab",
            "Safari: Window > Show Next Tab = nextTab",
            "Xcode: View > Navigators > Show Navigator = leftSidebar",
            "Xcode: View > Inspectors > Show Inspector = rightSidebar",
            "Xcode: Navigate > Show Previous Tab = previousTab",
            "Xcode: Navigate > Show Next Tab = nextTab",
            "Finder: File > Show Inspector = rightSidebar",
            "Finder: View > Show Sidebar = leftSidebar",
            "Finder: Window > Show Previous Tab = previousTab",
            "Finder: Window > Show Next Tab = nextTab",
            "Codeyard: View > Toggle Sidebar = leftSidebar",
            "Google Chrome: Tab > Select Next Tab = nextTab",
            "Google Chrome: Tab > Select Previous Tab = previousTab",
            "Gemini: View > Toggle Sidebar = leftSidebar",
            "iTerm2: Window > Tab > Select Tab > Select Next Tab = nextTab",
            "iTerm2: Window > Tab > Select Tab > Select Previous Tab = previousTab",
            "ChatGPT: View > Toggle Sidebar = leftSidebar",
            "Codeyard: Go > Back = back",
            "Codeyard: Go > Forward = forward",
            "Code: Go > Back = back",
            "Code: Go > Forward = forward",
            "ChatGPT: View > Back = back",
            "ChatGPT: View > Forward = forward",
        ])
    }

    /// A menu preset names an item its app's dump holds; a key preset is the shortcut the dump shows on the item it
    /// stands for, so neither rests on memory.
    func testEveryPresetWithADumpMatchesThatDump() {
        // `cmdChar` is the character on the person's layout, so only letters that sit where ANSI puts them are
        // mapped; B is one on the Turkish Q layout the dumps were taken with.
        let letterKeyCodes: [String: UInt16] = ["B": 11]
        func combo(_ shortcut: Fixture.Shortcut) -> KeyCombo? {
            guard let keyCode = shortcut.virtualKey ?? letterKeyCodes[shortcut.char] else { return nil }
            var modifiers: KeyCombo.Modifiers = shortcut.modifiers & 8 == 0 ? .command : []
            if shortcut.modifiers & 1 != 0 { modifiers.insert(.shift) }
            if shortcut.modifiers & 2 != 0 { modifiers.insert(.option) }
            if shortcut.modifiers & 4 != 0 { modifiers.insert(.control) }
            return KeyCombo(keyCode: keyCode, modifiers: modifiers)
        }
        let keyItems: [AppCommand: String] = [.leftSidebar: "Primary Side Bar", .rightSidebar: "Secondary Side Bar",
                                              .previousTab: "Previous Editor", .nextTab: "Next Editor"]
        var checked: Set<String> = []
        for (bundleID, presets) in AppCommandCatalog.presets {
            guard let fixture = Self.fixtures[bundleID] else { continue }
            checked.insert(bundleID)
            for (command, preset) in presets {
                switch preset {
                case .menu(let titles):
                    XCTAssertTrue(fixture.items.contains { AppCommandCatalog.matches($0.title, anyOf: titles) }, "\(bundleID) \(command)")
                    guard case .menuItem(let path) = preview(command, in: bundleID) else {
                        XCTFail("\(bundleID) \(command) finds no item"); continue
                    }
                    XCTAssertTrue(AppCommandCatalog.matches(path.last ?? "", anyOf: titles), "\(bundleID) \(command)")
                case .keys(let expected):
                    let item = fixture.items.first { $0.title == keyItems[command] }
                    XCTAssertEqual(item?.shortcut.flatMap(combo), expected, "\(bundleID) \(command)")
                }
            }
        }
        XCTAssertEqual(checked, [vsCode, finder, claude, codex])
    }

    /// As dumped, Safari had no window: its sidebar and tab items were disabled, so the sidebar finds nothing and
    /// the tabs fall back to ⌃⇥. Claude's items were enabled and resolve as they are.
    func testItemsDisabledInTheDumpAreNotPressed() {
        XCTAssertEqual(preview(.leftSidebar, in: safari, dumpedEnabledState: true), .notFound)
        XCTAssertEqual(preview(.nextTab, in: safari, dumpedEnabledState: true), .keys(.init(keyCode: 48, modifiers: .control)))
        XCTAssertEqual(preview(.leftSidebar, in: claude, dumpedEnabledState: true), .menuItem(["View", "Hide Sidebar"]))
        XCTAssertEqual(preview(.rightSidebar, in: claude, dumpedEnabledState: true), .menuItem(["View", "Show Side Panel"]))
        XCTAssertEqual(preview(.leftSidebar, in: gemini, dumpedEnabledState: true), .menuItem(["View", "Toggle Sidebar"]))
    }
}

final class AXAppMenuAccessAlternateTests: XCTestCase {
    /// macOS 27 points every ordinary menu item's primary attribute at the item itself.
    func testAnItemPointingAtItselfIsNotAnAlternate() {
        let item = AXUIElementCreateApplication(getpid())
        XCTAssertFalse(AXAppMenuAccess.isAlternate(primary: AXUIElementCreateApplication(getpid()), of: item))
    }

    func testAnItemPointingAtAnotherItemIsAnAlternate() {
        let item = AXUIElementCreateApplication(getpid()), other = AXUIElementCreateApplication(getpid() + 1)
        XCTAssertTrue(AXAppMenuAccess.isAlternate(primary: other, of: item))
    }

    func testAMissingAttributeIsNotAnAlternate() {
        XCTAssertFalse(AXAppMenuAccess.isAlternate(primary: NSNull(), of: AXUIElementCreateApplication(getpid())))
    }
}
