import Foundation

/// A command the frontmost app is asked to carry out, wherever it keeps it: a menu item, a preset shortcut or a
/// widely shared key. Mouse buttons and trackpad gestures resolve these per app at the moment they fire.
public enum AppCommand: String, CaseIterable, Sendable {
    case previousTab, nextTab, leftSidebar, rightSidebar
}

/// How an app is driven for a command when its menus carry no title the catalog knows.
public enum AppCommandPreset: Equatable, Sendable {
    case keys(KeyCombo)
    /// Menu titles that replace the generic ones for this app.
    case menu([String])
}

public enum AppCommandResolution<Item> {
    case keys(KeyCombo)
    case menuItem(Item)
    case nothing
}

public enum AppCommandCatalog {
    private static let tabKey: UInt16 = 48
    private static let bKey: UInt16 = 11
    private static let leftArrowKey: UInt16 = 123
    private static let rightArrowKey: UInt16 = 124

    /// Standard AppKit and app menu titles, English and Turkish. Matching is exact after `normalizedTitle`, so a
    /// longer title that merely contains one of these never counts.
    public static func menuTitles(for command: AppCommand) -> [String] {
        switch command {
        case .previousTab:
            // AppKit window tabs (Safari, Finder, Terminal) and Chromium's Tab menu.
            ["Show Previous Tab", "Select Previous Tab", "Önceki Sekmeyi Göster", "Önceki Sekmeyi Seç"]
        case .nextTab:
            ["Show Next Tab", "Select Next Tab", "Sonraki Sekmeyi Göster", "Sonraki Sekmeyi Seç"]
        case .leftSidebar:
            // NSSplitViewController / SwiftUI sidebar commands, and Xcode's View > Navigators.
            ["Show Sidebar", "Hide Sidebar", "Kenar Çubuğunu Göster", "Kenar Çubuğunu Gizle",
             "Show Navigator", "Hide Navigator"]
        case .rightSidebar:
            // NSSplitViewController inspector items (iWork and others) and Xcode's View > Inspectors.
            ["Show Inspector", "Hide Inspector", "Show Inspectors", "Hide Inspectors",
             "Denetçiyi Göster", "Denetçiyi Gizle"]
        }
    }

    /// Only for apps whose menus carry no title above. Each entry cites the vendor's published default.
    public static let presets: [String: [AppCommand: AppCommandPreset]] = {
        // Visual Studio Code, "Keyboard shortcuts for macOS" (code.visualstudio.com/shortcuts/keyboard-shortcuts-macos.pdf)
        // and the default keybindings reference: workbench.action.toggleSidebarVisibility ⌘B,
        // workbench.action.toggleAuxiliaryBar ⌥⌘B, workbench.action.previousEditor ⌥⌘←, workbench.action.nextEditor ⌥⌘→.
        // Its View > Appearance items are checkmarks named "Primary Side Bar", not show/hide titles, and ⌃⇥ opens
        // the recently used editor picker instead of moving one tab.
        let visualStudioCode: [AppCommand: AppCommandPreset] = [
            .leftSidebar: .keys(.init(keyCode: bKey, modifiers: .command)),
            .rightSidebar: .keys(.init(keyCode: bKey, modifiers: [.command, .option])),
            .previousTab: .keys(.init(keyCode: leftArrowKey, modifiers: [.command, .option])),
            .nextTab: .keys(.init(keyCode: rightArrowKey, modifiers: [.command, .option])),
        ]
        return ["com.microsoft.VSCode": visualStudioCode, "com.microsoft.VSCodeInsiders": visualStudioCode]
    }()

    /// The key most apps answer when nothing better is known: ⌃⇥ / ⌃⇧⇥ move between tabs. Sidebars have no
    /// shared key.
    public static func fallbackKeys(for command: AppCommand) -> KeyCombo? {
        switch command {
        case .nextTab: KeyCombo(keyCode: tabKey, modifiers: .control)
        case .previousTab: KeyCombo(keyCode: tabKey, modifiers: [.control, .shift])
        case .leftSidebar, .rightSidebar: nil
        }
    }

    /// Preset, then an enabled menu item with a known title, then the fallback key, then nothing. `findMenuItem`
    /// returns only an enabled item and runs only when no key preset decides first. A disabled item does not stop
    /// resolution: AppKit adds a disabled "Show Next Tab" to windows without native tabs, while the app's own tabs
    /// may still answer ⌃⇥.
    public static func resolve<Item>(_ command: AppCommand, bundleID: String?,
                                      findMenuItem: ([String]) -> Item?) -> AppCommandResolution<Item> {
        var titles = menuTitles(for: command)
        switch bundleID.flatMap({ presets[$0]?[command] }) {
        case .keys(let combo): return .keys(combo)
        case .menu(let presetTitles): titles = presetTitles
        case nil: break
        }
        if let item = findMenuItem(titles) { return .menuItem(item) }
        return fallbackKeys(for: command).map { .keys($0) } ?? .nothing
    }

    /// Case, diacritics, surrounding and repeated white space, and a trailing "…" or "..." are ignored. A fixed
    /// locale keeps İ/ı folding the same whatever the system language.
    public static func normalizedTitle(_ title: String) -> String {
        var text = title.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        for suffix in ["…", "..."] where text.hasSuffix(suffix) {
            text = String(text.dropLast(suffix.count)).trimmingCharacters(in: .whitespaces)
        }
        return text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    public static func matches(_ title: String, anyOf titles: [String]) -> Bool {
        let normalized = normalizedTitle(title)
        return !normalized.isEmpty && titles.contains { normalizedTitle($0) == normalized }
    }
}

/// Whether a synthetic key may be posted while the given element has keyboard focus. A key with ⌘, ⌃ or ⌥ is a
/// command everywhere; a bare key (with or without ⇧) would be typed into a text field instead.
public enum TypingGuard {
    public struct FocusedElement: Equatable, Sendable {
        public let role: String?
        public let subrole: String?
        /// The element or an ancestor is editable web content (WebKit and Chromium `AXEditableAncestor`).
        public let isEditable: Bool
        public init(role: String?, subrole: String?, isEditable: Bool) {
            self.role = role; self.subrole = subrole; self.isEditable = isEditable
        }
    }

    public static let textRoles: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"]

    public static func needsFocusCheck(_ combo: KeyCombo) -> Bool {
        combo.modifiers.intersection([.command, .control, .option]).isEmpty
    }

    /// Unknown focus (nothing focused, or the read failed) allows the key: the guard only prevents typing.
    public static func allowsKeys(_ combo: KeyCombo, focused: FocusedElement?) -> Bool {
        guard needsFocusCheck(combo), let focused else { return true }
        if focused.isEditable { return false }
        return ![focused.role, focused.subrole].contains { $0.map(textRoles.contains) == true }
    }
}

/// Caps work waiting on a serial queue: rapid repeats (a rotation gesture's steps) are dropped beyond the limit
/// instead of piling up behind a slow app.
public struct PendingWorkLimit: Sendable {
    public let limit: Int
    public private(set) var pending = 0
    public init(limit: Int) { self.limit = max(1, limit) }
    public mutating func admit() -> Bool {
        guard pending < limit else { return false }
        pending += 1
        return true
    }
    public mutating func finish() { pending = max(0, pending - 1) }
}
