import Carbon.HIToolbox
import CoreGraphics
import Foundation
import MacPocketCore

/// A keyboard layout's key data. `@unchecked Sendable`: the `CFData` is immutable once read from the input source,
/// and is only read after it is handed to the tap thread.
struct KeyLayoutData: @unchecked Sendable {
    let data: CFData
}

/// Turns a key-down event into typing-buffer input, on the event tap's thread. The characters are the ones the event
/// produced; after a dead key (´ then e on many layouts) the event carries the base letter while the field shows the
/// composed one, so the reader follows dead-key state itself with the selected layout's key data and uses the
/// composed character instead. Without key data (an input method) a key that produces no text and the key after it
/// are boundaries: nothing expands across them, and nothing is deleted that was not typed.
struct TextSnippetKeyReader {
    /// Key codes that move the caret or leave the field: what was typed before them no longer ends at the caret.
    static let boundaryKeyCodes: Set<Int64> = [
        Int64(kVK_LeftArrow), Int64(kVK_RightArrow), Int64(kVK_UpArrow), Int64(kVK_DownArrow),
        Int64(kVK_Home), Int64(kVK_End), Int64(kVK_PageUp), Int64(kVK_PageDown),
        Int64(kVK_ForwardDelete), Int64(kVK_Escape), Int64(kVK_Tab), Int64(kVK_Return), Int64(kVK_ANSI_KeypadEnter),
    ]

    /// The selected layout's key data, replaced on the main thread when the layout changes.
    var layout: KeyLayoutData?
    var keyboardType = UInt32(LMGetKbdType())
    private var deadKeyState: UInt32 = 0
    /// Set after a dead key when there is no key data to compose with: the next key is a boundary too.
    private var skipNextKey = false

    /// Forgets a pending dead key, as a click or another app does to the field.
    mutating func reset() {
        deadKeyState = 0
        skipNextKey = false
    }

    mutating func read(keyCode: Int64, flags: CGEventFlags, eventText: String) -> TypedInput {
        if !flags.isDisjoint(with: [.maskCommand, .maskControl]) || Self.boundaryKeyCodes.contains(keyCode) {
            reset()
            return .boundary
        }
        if keyCode == Int64(kVK_Delete) {
            // ⌫ after a dead key only cancels the accent; nothing on screen is removed.
            let cancelsDeadKey = deadKeyState != 0
            reset()
            if cancelsDeadKey { return .text("") }
            // ⌥⌫ deletes a word: how many characters is unknown.
            return flags.contains(.maskAlternate) ? .boundary : .backspace
        }
        let composed = translate(keyCode: keyCode, flags: flags)
        switch composed {
        case .deadKey:
            // Nothing appears yet; the composed character comes with the next key.
            return .text("")
        case .composed(let text):
            return TypedInput.classify(text)
        case .plain:
            if skipNextKey {
                skipNextKey = false
                return .boundary
            }
            if eventText.isEmpty {
                if layout == nil { skipNextKey = true }
                return .boundary
            }
            return TypedInput.classify(eventText)
        }
    }

    private enum Translation {
        /// A dead key: nothing appears yet.
        case deadKey
        /// The character a pending dead key composed with this key.
        case composed(String)
        /// No dead key involved: the event's own text is right.
        case plain
    }

    private mutating func translate(keyCode: Int64, flags: CGEventFlags) -> Translation {
        guard let layout, let bytes = CFDataGetBytePtr(layout.data) else { return .plain }
        let keyboardLayout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
        var modifiers: UInt32 = 0
        if flags.contains(.maskShift) { modifiers |= UInt32(shiftKey >> 8) }
        if flags.contains(.maskAlternate) { modifiers |= UInt32(optionKey >> 8) }
        if flags.contains(.maskAlphaShift) { modifiers |= UInt32(alphaLock >> 8) }
        let wasPending = deadKeyState != 0
        var length = 0
        var characters = [UniChar](repeating: 0, count: 8)
        let status = UCKeyTranslate(keyboardLayout, UInt16(truncatingIfNeeded: keyCode), UInt16(kUCKeyActionDown), modifiers,
                                    keyboardType, 0, &deadKeyState, characters.count, &length, &characters)
        guard status == noErr else {
            deadKeyState = 0
            return .plain
        }
        if length == 0 && deadKeyState != 0 { return .deadKey }
        return wasPending ? .composed(String(utf16CodeUnits: characters, count: length)) : .plain
    }
}
