import Carbon.HIToolbox
import MacPocketCore

/// The layout the person types on right now, read with `UCKeyTranslate` while ⌘ is held (the state a shortcut
/// is matched in, so a Dvorak-QWERTY ⌘ layout keeps ⌘Q on the Q key).
struct SystemKeyboardLayout: KeyboardLayout {
    private let layoutData: CFData
    private static let keyCodeCount: UInt16 = 128

    /// The key layout of an input source, or nil for one without key data (Japanese kana, an emoji picker).
    private init?(source: TISInputSource?) {
        guard let source, let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        layoutData = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue()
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

    /// The keys of the selected layout; a character it cannot type (a non-Latin layout) comes from the last
    /// ASCII-capable layout, as macOS does when it matches a shortcut, and only then from the ANSI keys.
    static func guardedShortcutKeys() -> GuardedShortcutKeys {
        let current = SystemKeyboardLayout(source: TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue())
        let asciiCapable = SystemKeyboardLayout(source: TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue())
        switch (current, asciiCapable) {
        case let (current?, asciiCapable?): return GuardedShortcutKeys(layout: LayeredKeyboardLayout(primary: current, fallback: asciiCapable))
        case let (layout?, nil), let (nil, layout?): return GuardedShortcutKeys(layout: layout)
        case (nil, nil): return .ansi
        }
    }
}

extension SystemKeyboardLayout {
    /// The key that types `character` while ⌘ is held on the selected layout (falling back to the last ASCII-capable
    /// one, as macOS does for shortcuts), or `fallback`. Text Snippets uses it for ⌘V.
    static func shortcutKeyCode(typing character: Character, fallback: UInt16) -> UInt16 {
        let current = SystemKeyboardLayout(source: TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue())
        let asciiCapable = SystemKeyboardLayout(source: TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue())
        return current?.keyCode(typing: character) ?? asciiCapable?.keyCode(typing: character) ?? fallback
    }

    /// The selected layout's key data, for translating key presses on an event tap's thread (the Text Input Sources
    /// calls themselves belong on the main thread). Nil for an input method without key data.
    static func currentKeyLayoutData() -> CFData? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        return Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue()
    }
}
