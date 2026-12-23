import Foundation

/// A command the frontmost app is asked to carry out, wherever it keeps it: a menu item, a preset shortcut or a
/// widely shared key. Mouse buttons and trackpad gestures resolve these per app at the moment they fire.
public enum AppCommand: String, CaseIterable, Sendable {
    case previousTab, nextTab, leftSidebar, rightSidebar
    case back, forward
}

/// How an app is driven for a command when its menus carry no title the catalog knows.
public enum AppCommandPreset: Equatable, Sendable {
    case keys(KeyCombo)
    /// Menu titles that replace the generic ones for this app.
    case menu([String])
}

/// What Back and Forward send to an app without a menu item for them. A mouse button stands in for the mouse's own
/// back and forward buttons; a trackpad gesture has none and sends ⌘[ and ⌘].
public enum NavigationFallback: Equatable, Sendable { case mouseButton, keys }

public enum AppCommandResolution<Item> {
    case keys(KeyCombo)
    case menuItem(Item)
    /// A mouse button press at the pointer (Core Graphics button number).
    case mouseButton(Int)
    case nothing
}

public enum AppCommandCatalog {
    private static let tabKey: UInt16 = 48
    private static let bKey: UInt16 = 11
    private static let leftArrowKey: UInt16 = 123
    private static let rightArrowKey: UInt16 = 124
    private static let leftBracketKey: UInt16 = 33
    private static let rightBracketKey: UInt16 = 30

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
            // NSSplitViewController / SwiftUI sidebar commands, Xcode's View > Navigators, and the one-item toggle of
            // apps whose title does not change (menu dumps Codeyard 0.13.2, Gemini 1.153.4.1690, ChatGPT 26.1201.41126).
            ["Show Sidebar", "Hide Sidebar", "Kenar Çubuğunu Göster", "Kenar Çubuğunu Gizle",
             "Show Navigator", "Hide Navigator", "Toggle Sidebar"]
        case .rightSidebar:
            // NSSplitViewController inspector items (iWork and others) and Xcode's View > Inspectors.
            ["Show Inspector", "Hide Inspector", "Show Inspectors", "Hide Inspectors",
             "Denetçiyi Göster", "Denetçiyi Gizle"]
        case .back:
            // Menu dumps Code 1.147.0 and Codeyard 0.13.2 (Go › Back), ChatGPT 26.1201.41126 (View › Back). The
            // History (Safari, Chrome), Go (Finder) and Navigate (Xcode › Go Back) items are not in the dumps.
            ["Back", "Go Back", "Geri", "Geri Git"]
        case .forward:
            ["Forward", "Go Forward", "İleri", "İleri Git"]
        }
    }

    /// The top-level menus a command's item may sit in; nil for anywhere. "Back" and "Forward" are common titles
    /// for other things (Mail's Message › Forward writes a forwarded email), so they count only in the navigation
    /// menus: History, Go, Navigate and View (the Codex app keeps them there), English and Turkish.
    public static func menuScope(for command: AppCommand) -> [String]? {
        switch command {
        case .back, .forward: ["History", "Go", "Navigate", "View", "Geçmiş", "Git", "Gezin", "Görüntü", "Görüntüle"]
        case .previousTab, .nextTab, .leftSidebar, .rightSidebar: nil
        }
    }

    /// Only for apps whose menus carry no title above. Each entry cites the vendor's published default or the menu
    /// dump (app and version) it was read from; a dump shows one state, so the other title of a Show/Hide pair is
    /// marked as inferred.
    public static let presets: [String: [AppCommand: AppCommandPreset]] = {
        // Visual Studio Code documentation (code.visualstudio.com): docs/getstarted/userinterface lists ⌘B (toggle the
        // Primary Side Bar), ⌥⌘← / ⌥⌘→ (go to the left / right editor); docs/configure/custom-layout lists ⌥⌘B
        // (View: Toggle Secondary Side Bar Visibility).
        // Its View > Appearance items are checkmarks named "Primary Side Bar", not show/hide titles, and ⌃⇥ opens
        // the recently used editor picker instead of moving one tab. Menu dump Code 1.147.0 shows the same keys on
        // View > Appearance > Primary / Secondary Side Bar and Go > Switch Editor > Previous / Next Editor.
        let visualStudioCode: [AppCommand: AppCommandPreset] = [
            .leftSidebar: .keys(.init(keyCode: bKey, modifiers: .command)),
            .rightSidebar: .keys(.init(keyCode: bKey, modifiers: [.command, .option])),
            .previousTab: .keys(.init(keyCode: leftArrowKey, modifiers: [.command, .option])),
            .nextTab: .keys(.init(keyCode: rightArrowKey, modifiers: [.command, .option])),
        ]
        // Finder has no inspector item (Get Info's ⌥ alternate is a window, not a panel); its right-hand panel is
        // View > Show Preview / Hide Preview (Finder Help, "Use the Preview pane in the Finder on Mac"; menu dump
        // Finder 27.2 shows View > Show Preview).
        let finder: [AppCommand: AppCommandPreset] = [
            .rightSidebar: .menu(["Show Preview", "Hide Preview", "Önizlemeyi Göster", "Önizlemeyi Gizle"]),
        ]
        // Menu dump Claude 18.35363.2: View > Show Side Panel is the one panel item beside its sidebar (View > Hide
        // Sidebar, a generic title); "Hide Side Panel" is inferred from that Show/Hide pair.
        let claude: [AppCommand: AppCommandPreset] = [
            .rightSidebar: .menu(["Show Side Panel", "Hide Side Panel"]),
        ]
        // Menu dump ChatGPT 26.1201.41126 (the Codex app): View > Previous Tab / Next Tab.
        let codex: [AppCommand: AppCommandPreset] = [
            .previousTab: .menu(["Previous Tab"]),
            .nextTab: .menu(["Next Tab"]),
        ]
        return ["com.microsoft.VSCode": visualStudioCode, "com.microsoft.VSCodeInsiders": visualStudioCode,
                "com.apple.finder": finder, "com.anthropic.claudefordesktop": claude, "com.openai.codex": codex]
    }()

    /// The key most apps answer when nothing better is known: ⌃⇥ / ⌃⇧⇥ move between tabs. Sidebars have no
    /// shared key.
    public static func fallbackKeys(for command: AppCommand) -> KeyCombo? {
        switch command {
        case .nextTab: KeyCombo(keyCode: tabKey, modifiers: .control)
        case .previousTab: KeyCombo(keyCode: tabKey, modifiers: [.control, .shift])
        case .leftSidebar, .rightSidebar, .back, .forward: nil
        }
    }

    /// ⌘[ and ⌘], the back and forward keys of Safari, Finder and most browsers, whatever the language of their menus.
    private static func navigationKeys(for command: AppCommand) -> KeyCombo? {
        switch command {
        case .back: KeyCombo(keyCode: leftBracketKey, modifiers: .command)
        case .forward: KeyCombo(keyCode: rightBracketKey, modifiers: .command)
        case .previousTab, .nextTab, .leftSidebar, .rightSidebar: nil
        }
    }

    /// The character a posted fallback key carries: on a Turkish layout the bracket keys would type ğ and ü.
    public static func keyCharacter(for command: AppCommand) -> String? {
        switch command {
        case .back: "["
        case .forward: "]"
        case .previousTab, .nextTab, .leftSidebar, .rightSidebar: nil
        }
    }

    /// The mouse button apps without a menu item still understand: the back (button 4, number 3) and forward
    /// (button 5, number 4) buttons, as a mouse that has them would send.
    public static func fallbackMouseButton(for command: AppCommand) -> Int? {
        switch command {
        case .back: 3
        case .forward: 4
        case .previousTab, .nextTab, .leftSidebar, .rightSidebar: nil
        }
    }

    /// Preset, then an enabled menu item with a known title, then the fallback key or mouse button, then nothing.
    /// `navigationFallback` chooses between the two for Back and Forward. `findMenuItem` returns only an enabled item and runs only when no key preset decides first. A disabled item does not stop
    /// resolution: AppKit adds a disabled "Show Next Tab" to windows without native tabs, while the app's own tabs
    /// may still answer ⌃⇥.
    public static func resolve<Item>(_ command: AppCommand, bundleID: String?, navigationFallback: NavigationFallback = .mouseButton,
                                      findMenuItem: ([String]) -> Item?) -> AppCommandResolution<Item> {
        var titles = menuTitles(for: command)
        switch bundleID.flatMap({ presets[$0]?[command] }) {
        case .keys(let combo): return .keys(combo)
        case .menu(let presetTitles): titles = presetTitles
        case nil: break
        }
        if let item = findMenuItem(titles) { return .menuItem(item) }
        if let combo = fallbackKeys(for: command) { return .keys(combo) }
        if navigationFallback == .keys, let combo = navigationKeys(for: command) { return .keys(combo) }
        return fallbackMouseButton(for: command).map { .mouseButton($0) } ?? .nothing
    }

    /// Case, diacritics, surrounding and repeated white space, and a trailing "…" or "..." are ignored. A fixed
    /// locale keeps İ/ı folding the same whatever the system language.
    public static func normalizedTitle(_ title: String) -> String {
        var text = title.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        for suffix in ["…", "..."] where text.hasSuffix(suffix) {
            text = String(text.dropLast(suffix.count)).trimmingCharacters(in: .whitespaces)
        }
        return text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: foldingLocale)
    }

    private static let foldingLocale = Locale(identifier: "en_US_POSIX")

    public static func matches(_ title: String, anyOf titles: [String]) -> Bool {
        matches(title, anyOfNormalized: normalizedTitles(titles))
    }

    /// `titles` folded once, for a walk that compares many menu items against them.
    public static func normalizedTitles(_ titles: [String]) -> Set<String> { Set(titles.map(normalizedTitle)) }

    public static func matches(_ title: String, anyOfNormalized titles: Set<String>) -> Bool {
        let normalized = normalizedTitle(title)
        return !normalized.isEmpty && titles.contains(normalized)
    }
}

/// Whether a synthetic key may be posted while the given element has keyboard focus. Only a key that types a
/// character (a letter, digit, punctuation or Space, with or without ⇧) is at risk; with ⌘, ⌃ or ⌥ it is a command
/// everywhere, and ↩, ⌫, ⇥, the arrows, the F-keys and Esc never insert text.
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

    /// ANSI virtual key codes (kVK_ANSI_*) of the letters, digits and punctuation, plus Space (49).
    private static let characterKeyCodes: Set<UInt16> = [
        0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 11, 12, 13, 14, 15, 16, 17, 31, 32, 34, 35, 37, 38, 40, 45, 46,
        18, 19, 20, 21, 22, 23, 25, 26, 28, 29,
        24, 27, 30, 33, 39, 41, 42, 43, 44, 47, 50,
        49,
    ]

    public static func producesCharacter(_ keyCode: UInt16) -> Bool { characterKeyCodes.contains(keyCode) }

    public static func needsFocusCheck(_ combo: KeyCombo) -> Bool {
        combo.modifiers.intersection([.command, .control, .option]).isEmpty && producesCharacter(combo.keyCode)
    }

    /// Secure input (a password field anywhere) blocks a character key outright: the focused element cannot be
    /// trusted to say what would receive it. Otherwise unknown focus (nothing focused, or the read failed) allows the
    /// key: the guard only prevents typing.
    public static func allowsKeys(_ combo: KeyCombo, focused: FocusedElement?, secureInput: Bool) -> Bool {
        guard needsFocusCheck(combo) else { return true }
        if secureInput { return false }
        guard let focused else { return true }
        if focused.isEditable { return false }
        return ![focused.role, focused.subrole].contains { $0.map(textRoles.contains) == true }
    }
}

/// Requests waiting for a serial queue. An identical request right behind the last waiting one is folded into it
/// as a count, so a rotation gesture's steps all run without queueing one block each. Distinct requests beyond
/// `limit` and repeats beyond `repeatLimit` are dropped instead of piling up behind a slow app.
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
    /// Most runs one entry may carry; further repeats are dropped, so a slow app is never owed an unbounded backlog.
    public let repeatLimit: Int
    public private(set) var waiting: [Entry] = []
    public init(limit: Int, repeatLimit: Int) { self.limit = max(1, limit); self.repeatLimit = max(1, repeatLimit) }

    public mutating func submit(_ request: Request) -> Admission {
        if let last = waiting.indices.last, waiting[last].request == request {
            guard waiting[last].count < repeatLimit else { return .dropped }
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
