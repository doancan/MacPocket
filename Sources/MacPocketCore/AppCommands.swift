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
        // Visual Studio Code documentation (code.visualstudio.com): docs/getstarted/userinterface lists ⌘B (toggle the
        // Primary Side Bar), ⌥⌘← / ⌥⌘→ (go to the left / right editor); docs/configure/custom-layout lists ⌥⌘B
        // (View: Toggle Secondary Side Bar Visibility).
        // Its View > Appearance items are checkmarks named "Primary Side Bar", not show/hide titles, and ⌃⇥ opens
        // the recently used editor picker instead of moving one tab.
        let visualStudioCode: [AppCommand: AppCommandPreset] = [
            .leftSidebar: .keys(.init(keyCode: bKey, modifiers: .command)),
            .rightSidebar: .keys(.init(keyCode: bKey, modifiers: [.command, .option])),
            .previousTab: .keys(.init(keyCode: leftArrowKey, modifiers: [.command, .option])),
            .nextTab: .keys(.init(keyCode: rightArrowKey, modifiers: [.command, .option])),
        ]
        // Finder has no inspector item (Get Info's ⌥ alternate is a window, not a panel); its right-hand panel is
        // View > Show Preview / Hide Preview (Finder Help, "Use the Preview pane in the Finder on Mac").
        let finder: [AppCommand: AppCommandPreset] = [
            .rightSidebar: .menu(["Show Preview", "Hide Preview", "Önizlemeyi Göster", "Önizlemeyi Gizle"]),
        ]
        return ["com.microsoft.VSCode": visualStudioCode, "com.microsoft.VSCodeInsiders": visualStudioCode,
                "com.apple.finder": finder]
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

/// Requests waiting for a serial queue. An identical request right behind the last waiting one is folded into it
/// as a count, so a rotation gesture's steps all run without queueing one block each; distinct requests beyond
/// `limit` are dropped instead of piling up behind a slow app.
public struct CoalescingRequestQueue<Request: Equatable & Sendable>: Sendable {
    public struct Entry: Equatable, Sendable {
        public let request: Request
        public internal(set) var count: Int
    }
    public enum Admission: Equatable, Sendable {
        /// A new entry: the owner schedules one drain for it.
        case added
        case coalesced
        case dropped
    }

    public let limit: Int
    public private(set) var waiting: [Entry] = []
    public init(limit: Int) { self.limit = max(1, limit) }

    public mutating func submit(_ request: Request) -> Admission {
        if let last = waiting.indices.last, waiting[last].request == request {
            waiting[last].count += 1
            return .coalesced
        }
        guard waiting.count < limit else { return .dropped }
        waiting.append(Entry(request: request, count: 1))
        return .added
    }

    /// Takes the oldest entry; once taken it no longer absorbs new requests.
    public mutating func next() -> Entry? { waiting.isEmpty ? nil : waiting.removeFirst() }
}
