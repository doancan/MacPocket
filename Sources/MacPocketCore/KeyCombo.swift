import Foundation

/// A global key combination. Unlike switcher shortcuts, Shift is a regular modifier here.
public struct KeyCombo: Codable, Hashable, Sendable {
    public struct Modifiers: OptionSet, Codable, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let control = Modifiers(rawValue: 1)
        public static let option = Modifiers(rawValue: 2)
        public static let command = Modifiers(rawValue: 4)
        public static let shift = Modifiers(rawValue: 8)
    }

    /// Virtual key code (kVK_*).
    public var keyCode: UInt16
    public var modifiers: Modifiers

    public init(keyCode: UInt16, modifiers: Modifiers) { self.keyCode = keyCode; self.modifiers = modifiers }

    /// Carbon `RegisterEventHotKey` flags (cmdKey 0x100, shiftKey 0x200, optionKey 0x800, controlKey 0x1000).
    public var carbonFlags: UInt32 {
        (modifiers.contains(.command) ? 0x0100 : 0) | (modifiers.contains(.shift) ? 0x0200 : 0)
            | (modifiers.contains(.option) ? 0x0800 : 0) | (modifiers.contains(.control) ? 0x1000 : 0)
    }

    public var displayName: String {
        (modifiers.contains(.control) ? "⌃" : "") + (modifiers.contains(.option) ? "⌥" : "")
            + (modifiers.contains(.shift) ? "⇧" : "") + (modifiers.contains(.command) ? "⌘" : "") + SwitcherKeys.name(for: keyCode)
    }

    /// A global shortcut needs ⌘, ⌃ or ⌥; Shift alone would swallow ordinary typing.
    public var isValidGlobalShortcut: Bool {
        !modifiers.intersection([.command, .control, .option]).isEmpty && SwitcherKeys.isSupported(keyCode)
    }
}
