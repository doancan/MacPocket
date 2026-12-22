import Foundation

/// macOS's own keyboard shortcuts (System Settings › Keyboard › Keyboard Shortcuts), as stored in the
/// `AppleSymbolicHotKeys` dictionary of `com.apple.symbolichotkeys`. `RegisterEventHotKey` does not refuse a
/// combination macOS already uses, so clashes are looked up here.
public enum SystemShortcuts {
    public struct Shortcut: Hashable, Sendable {
        /// The symbolic hot key id (64 is Spotlight, 28–31 and 184 are the screenshot shortcuts).
        public let id: Int
        public let combo: KeyCombo
        public init(id: Int, combo: KeyCombo) { self.id = id; self.combo = combo }
    }

    /// Keys that are on by default when the dictionary has no entry for them: the screenshot shortcuts, and
    /// Spotlight (⌘Space) and Finder search (⌥⌘Space).
    public static let defaults: [Int: KeyCombo] = ScreenshotShortcutConflicts.systemShortcuts.merging([
        64: KeyCombo(keyCode: 49, modifiers: .command),
        65: KeyCombo(keyCode: 49, modifiers: [.command, .option]),
    ]) { current, _ in current }

    /// System Settings › Keyboard › Keyboard Shortcuts, where macOS's own shortcuts are switched off or changed.
    public static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension?Shortcuts")!

    /// The `AppleSymbolicHotKeys` dictionary as macOS stores it now; nil when it cannot be read.
    public static func readStored() -> [String: Any]? {
        UserDefaults(suiteName: "com.apple.symbolichotkeys")?.dictionary(forKey: "AppleSymbolicHotKeys")
    }

    /// The enabled shortcuts, sorted by id. An entry that is switched off, or that has no key, is left out; an id
    /// without an entry counts with its default keys.
    public static func enabled(in symbolicHotKeys: [String: Any]?) -> [Shortcut] {
        var result: [Int: KeyCombo] = defaults
        for (key, value) in symbolicHotKeys ?? [:] {
            guard let id = Int(key), let entry = value as? [String: Any] else { continue }
            let enabled = (entry["enabled"] as? NSNumber)?.boolValue ?? (entry["enabled"] as? Bool) ?? true
            let parameters = ((entry["value"] as? [String: Any])?["parameters"] as? [Any]) ?? []
            if enabled, let combo = combo(parameters: parameters) {
                result[id] = combo
            } else if !enabled || !parameters.isEmpty {
                // Off, or remapped to no key: its default no longer applies either.
                result[id] = nil
            }
        }
        return result.map { Shortcut(id: $0.key, combo: $0.value) }.sorted { $0.id < $1.id }
    }

    /// `[character, virtual key code, modifier mask]`; the mask uses the device-independent flags of `NSEvent`
    /// (⇧ 1<<17, ⌃ 1<<18, ⌥ 1<<19, ⌘ 1<<20). Key code 65535 means no key.
    static func combo(parameters: [Any]) -> KeyCombo? {
        guard parameters.count >= 3, let keyCode = (parameters[1] as? NSNumber)?.intValue,
              let mask = (parameters[2] as? NSNumber)?.intValue, (0..<0xFFFF).contains(keyCode) else { return nil }
        var modifiers: KeyCombo.Modifiers = []
        if mask & (1 << 17) != 0 { modifiers.insert(.shift) }
        if mask & (1 << 18) != 0 { modifiers.insert(.control) }
        if mask & (1 << 19) != 0 { modifiers.insert(.option) }
        if mask & (1 << 20) != 0 { modifiers.insert(.command) }
        return KeyCombo(keyCode: UInt16(keyCode), modifiers: modifiers)
    }
}

/// Why a shortcut MacPocket owns may not work.
public enum ShortcutClash: Hashable, Sendable {
    /// Another MacPocket shortcut uses the same keys (ids of the others).
    case sharedWith([String])
    /// A macOS shortcut uses the same keys (its symbolic hot key id).
    case system(Int)
}

public enum ShortcutClashes {
    /// The clash of each shortcut, by id, for shortcuts that have one. Sharing keys inside MacPocket is reported
    /// before a macOS clash: it is the one the person can fix in MacPocket alone.
    public static func find(_ shortcuts: [(id: String, combo: KeyCombo)], system: [SystemShortcuts.Shortcut]) -> [String: ShortcutClash] {
        let owners = Dictionary(grouping: shortcuts, by: { $0.combo })
        var result: [String: ShortcutClash] = [:]
        for shortcut in shortcuts {
            let others = (owners[shortcut.combo] ?? []).map { $0.id }.filter { $0 != shortcut.id }
            if !others.isEmpty {
                result[shortcut.id] = .sharedWith(others)
            } else if let match = system.first(where: { $0.combo == shortcut.combo }) {
                result[shortcut.id] = .system(match.id)
            }
        }
        return result
    }
}
