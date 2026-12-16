import AppKit
import Carbon.HIToolbox
import MacPocketCore

/// Replaces a typed trigger with its expansion in the frontmost app: backspaces for the trigger, then the text by
/// pasting, then left arrows for `{cursor}` ([ADR 0025](../../docs/decisions/0025-text-snippet-insertion.md)).
///
/// Pasting is the main path: it inserts any length at once, and a line break arrives as text, where a typed one
/// would be a Return key press that sends a message or submits a form. The person's clipboard is copied first,
/// every item and type, and put back once the app has read the paste, unless something else was copied
/// meanwhile. When the clipboard cannot be copied (too large, data that is only promised, or a concealed password),
/// single-line text is
/// typed as Unicode key events instead and multi-line text is not inserted at all: the clipboard is never lost.
///
/// Every event carries `PocketSyntheticKey.marker`, so MacPocket's own taps let it through and the snippet tap does
/// not read it as typing; it comes from a private event source with explicit flags, so a modifier the person still
/// holds (⌥ for a character on a Turkish layout) cannot turn ⌫ into delete-word or ⌘V into another shortcut.
@MainActor
final class TextSnippetInserter {
    /// Long enough for an app to read the pasteboard after ⌘V, short enough that the person's own clipboard is back
    /// before they reach for it.
    static let restoreDelay: Duration = .milliseconds(600)
    /// The clipboard is copied whole before pasting; above this it is left alone and the text is typed instead.
    static let maximumSnapshotBytes = 64 * 1024 * 1024
    /// Single-line text up to this many characters can be typed when pasting is not possible.
    static let maximumTypedLength = 500
    /// `{cursor}` farther from the end than this is ignored rather than sending that many arrow keys.
    static let maximumCaretMoves = 1_000
    static let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
    static let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")

    enum Outcome: Equatable {
        case inserted
        /// Nothing was sent: the trigger stays as typed.
        case clipboardUnavailable
    }

    private struct Snapshot {
        /// Each item's types and data, in order.
        let items: [[(NSPasteboard.PasteboardType, Data)]]
    }

    private let pasteboard: NSPasteboard
    private var pendingRestore: (snapshot: Snapshot, changeCount: Int, task: Task<Void, Never>)?

    init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
    }

    func insert(_ rendered: RenderedSnippet, replacingCharacters count: Int) -> Outcome {
        // A paste still waiting to be undone is put back first, so this snapshot is of the person's clipboard.
        restorePendingClipboard()
        let source = CGEventSource(stateID: .privateState)
        if let snapshot = snapshot() {
            pressKey(UInt16(kVK_Delete), times: count, source: source)
            write(rendered.text)
            let changeCount = pasteboard.changeCount
            pressKey(SystemKeyboardLayout.shortcutKeyCode(typing: "v", fallback: UInt16(kVK_ANSI_V)), flags: .maskCommand, source: source)
            moveCaret(rendered.caretOffsetFromEnd, source: source)
            let task = Task { [weak self] in
                try? await Task.sleep(for: Self.restoreDelay)
                guard !Task.isCancelled else { return }
                self?.restorePendingClipboard()
            }
            pendingRestore = (snapshot, changeCount, task)
            return .inserted
        }
        guard !rendered.text.contains("\n"), rendered.text.count <= Self.maximumTypedLength else { return .clipboardUnavailable }
        pressKey(UInt16(kVK_Delete), times: count, source: source)
        type(rendered.text, source: source)
        moveCaret(rendered.caretOffsetFromEnd, source: source)
        return .inserted
    }

    /// Puts the person's clipboard back now if a paste is waiting for it: on the timer, before the next expansion,
    /// and when the module stops or MacPocket quits. Skipped when something else was copied after the paste.
    func restorePendingClipboard() {
        guard let pending = pendingRestore else { return }
        pendingRestore = nil
        pending.task.cancel()
        guard pasteboard.changeCount == pending.changeCount else { return }
        pasteboard.clearContents()
        guard !pending.snapshot.items.isEmpty else { return }
        let items = pending.snapshot.items.map { entries in
            let item = NSPasteboardItem()
            for (type, data) in entries { item.setData(data, forType: type) }
            // The content is the person's own and was recorded when they copied it; clipboard histories (MacPocket's
            // too) skip the restore instead of recording it again.
            if !entries.contains(where: { $0.0 == Self.transientType }) { item.setData(Data(), forType: Self.transientType) }
            return item
        }
        pasteboard.writeObjects(items)
    }

    // MARK: - Clipboard

    /// The clipboard's items with every type's data, or nil when that cannot be kept whole. A concealed item (a
    /// copied password) is not taken either: writing it back would restart its clock and defeat the clearing its
    /// source app schedules.
    private func snapshot() -> Snapshot? {
        var total = 0
        var items: [[(NSPasteboard.PasteboardType, Data)]] = []
        for item in pasteboard.pasteboardItems ?? [] {
            if item.types.contains(Self.concealedType) { return nil }
            var entries: [(NSPasteboard.PasteboardType, Data)] = []
            for type in item.types {
                // A type whose data cannot be produced now (a promise the source app no longer serves) would be lost.
                guard let data = item.data(forType: type) else { return nil }
                total += data.count
                guard total <= Self.maximumSnapshotBytes else { return nil }
                entries.append((type, data))
            }
            items.append(entries)
        }
        return Snapshot(items: items)
    }

    private func write(_ text: String) {
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        // Marked so clipboard histories, MacPocket's own included, do not record the expansion.
        item.setData(Data(), forType: Self.transientType)
        item.setData(Data(), forType: Self.concealedType)
        pasteboard.writeObjects([item])
    }

    // MARK: - Events

    private func pressKey(_ keyCode: UInt16, times: Int = 1, flags: CGEventFlags = [], source: CGEventSource?) {
        guard times > 0 else { return }
        for _ in 0..<times {
            for down in [true, false] {
                guard let event = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: down) else { continue }
                post(event, flags: flags)
            }
        }
    }

    private func moveCaret(_ offset: Int, source: CGEventSource?) {
        guard offset > 0, offset <= Self.maximumCaretMoves else { return }
        pressKey(UInt16(kVK_LeftArrow), times: offset, source: source)
    }

    /// Unicode key events carry at most 20 UTF-16 units each.
    private func type(_ text: String, source: CGEventSource?) {
        let units = Array(text.utf16)
        var start = 0
        while start < units.count {
            var end = min(start + 20, units.count)
            // Never split a surrogate pair between two events.
            if end < units.count, UTF16.isLeadSurrogate(units[end - 1]) { end -= 1 }
            let chunk = Array(units[start..<end])
            for down in [true, false] {
                guard let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) else { continue }
                chunk.withUnsafeBufferPointer { buffer in
                    if let base = buffer.baseAddress { event.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: base) }
                }
                post(event, flags: [])
            }
            start = end
        }
    }

    private func post(_ event: CGEvent, flags: CGEventFlags) {
        event.flags = flags
        event.setIntegerValueField(.eventSourceUserData, value: PocketSyntheticKey.marker)
        event.post(tap: .cghidEventTap)
    }
}
