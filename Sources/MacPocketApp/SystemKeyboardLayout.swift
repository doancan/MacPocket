import Carbon.HIToolbox
import MacPocketCore

/// The layout the person types on right now, read with `UCKeyTranslate` while ⌘ is held (the state a shortcut
/// is matched in, so a Dvorak-QWERTY ⌘ layout keeps ⌘Q on the Q key).
struct SystemKeyboardLayout: KeyboardLayout {
    private let layoutData: CFData
    private static let keyCodeCount: UInt16 = 128

    /// The active layout, or the last ASCII-capable one while an input method without key data (Japanese kana,
    /// an emoji picker) is selected. Nil when neither has key data.
    init?() {
        let sources = [TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
                       TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue()]
        let data = sources.lazy.compactMap { $0 }.compactMap { source -> CFData? in
            guard let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
            return Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue()
        }.first
        guard let data else { return nil }
        layoutData = data
    }

    func keyCode(typing character: Character) -> UInt16? {
        let target = String(character)
        guard let bytes = CFDataGetBytePtr(layoutData) else { return nil }
        let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
        let commandModifier = UInt32(cmdKey >> 8) & 0xFF
        for keyCode in 0..<Self.keyCodeCount {
            var deadKeys: UInt32 = 0
            var length = 0
            var characters = [UniChar](repeating: 0, count: 4)
            let status = UCKeyTranslate(layout, keyCode, UInt16(kUCKeyActionDown), commandModifier,
                                        UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit),
                                        &deadKeys, characters.count, &length, &characters)
            if status == noErr, length == 1, String(utf16CodeUnits: characters, count: length) == target { return keyCode }
        }
        return nil
    }

    static func guardedShortcutKeys() -> GuardedShortcutKeys {
        SystemKeyboardLayout().map { GuardedShortcutKeys(layout: $0) } ?? .ansi
    }
}
