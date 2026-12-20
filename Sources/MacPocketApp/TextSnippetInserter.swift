import AppKit
import Carbon.HIToolbox
import MacPocketCore
import MacPocketUI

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
    /// Single-line text up to this many characters can be typed when pasting is not possible.
    static let maximumTypedLength = 500
    /// `{cursor}` farther from the end than this is ignored rather than sending that many arrow keys.
    static let maximumCaretMoves = 1_000

    /// How the next expansion goes in, decided before anything is sent.
    enum Plan {
        case paste(TextSnippetClipboard.Snapshot)
        case type
    }

    private let clipboard: TextSnippetClipboard
    private var pendingRestore: (snapshot: TextSnippetClipboard.Snapshot, changeCount: Int, task: Task<Void, Never>)?

    init(clipboard: TextSnippetClipboard = TextSnippetClipboard(pasteboard: .general)) {
        self.clipboard = clipboard
    }

    /// Puts back a clipboard still waiting from the last paste and copies the clipboard for this one; nil when the
    /// text can be neither pasted nor typed. Slow for a large clipboard, so the caller checks for typing that arrived
    /// meanwhile after this and before `perform`.
    func prepare(_ rendered: RenderedSnippet) -> Plan? {
        restorePendingClipboard()
        if let snapshot = clipboard.snapshot() { return .paste(snapshot) }
        guard !rendered.text.contains("\n"), rendered.text.count <= Self.maximumTypedLength else { return nil }
        return .type
    }

    /// Sends the keys. Returns false when nothing was sent (the clipboard could not be written; it is put back).
    func perform(_ plan: Plan, _ rendered: RenderedSnippet, replacingCharacters count: Int) -> Bool {
        let source = CGEventSource(stateID: .privateState)
        switch plan {
        case .paste(let snapshot):
            // Written before any key: a write that fails deletes nothing.
            guard let changeCount = clipboard.writeExpansion(rendered.text) else {
                restore(snapshot, ifStill: clipboard.changeCount)
                return false
            }
            pressKey(UInt16(kVK_Delete), times: count, source: source)
            pressKey(SystemKeyboardLayout.shortcutKeyCode(typing: "v", fallback: UInt16(kVK_ANSI_V)), flags: .maskCommand, source: source)
            moveCaret(rendered.caretOffsetFromEnd, source: source)
            let task = Task { [weak self] in
                try? await Task.sleep(for: Self.restoreDelay)
                guard !Task.isCancelled else { return }
                self?.restorePendingClipboard()
            }
            pendingRestore = (snapshot, changeCount, task)
        case .type:
            pressKey(UInt16(kVK_Delete), times: count, source: source)
            type(rendered.text, source: source)
            moveCaret(rendered.caretOffsetFromEnd, source: source)
        }
        return true
    }

    /// Puts the person's clipboard back now if a paste is waiting for it: on the timer, before the next expansion,
    /// and when the module stops or MacPocket quits. Skipped when something else was copied after the paste.
    func restorePendingClipboard() {
        guard let pending = pendingRestore else { return }
        pendingRestore = nil
        pending.task.cancel()
        restore(pending.snapshot, ifStill: pending.changeCount)
    }

    private func restore(_ snapshot: TextSnippetClipboard.Snapshot, ifStill changeCount: Int) {
        guard clipboard.restore(snapshot, ifChangeCountIs: changeCount) == .failed else { return }
        PocketToast.show(String(localized: "Panonun önceki içeriği geri yüklenemedi."), symbol: "exclamationmark.triangle")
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

/// The clipboard side of pasting an expansion: copy the person's clipboard whole, write the expansion marked so
/// clipboard histories skip it, and put the copy back. Separate from the key events so it can be tested on a private
/// pasteboard.
@MainActor
struct TextSnippetClipboard {
    /// Each item's types and data, in order.
    struct Snapshot {
        let items: [[(type: NSPasteboard.PasteboardType, data: Data)]]
    }

    enum RestoreResult: Equatable {
        case restored
        /// Something else was copied after the expansion: that stays.
        case keptNewerContent
        case failed
    }

    /// The clipboard is copied whole before pasting; above this it is left alone and the text is typed instead.
    static let maximumSnapshotBytes = 64 * 1024 * 1024
    static let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
    static let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")

    let pasteboard: NSPasteboard

    var changeCount: Int { pasteboard.changeCount }

    /// The clipboard's items with every type's data, or nil when that cannot be kept whole. A concealed item (a
    /// copied password) is not taken either: writing it back would restart its clock and defeat the clearing its
    /// source app schedules.
    func snapshot() -> Snapshot? {
        var total = 0
        var items: [[(type: NSPasteboard.PasteboardType, data: Data)]] = []
        for item in pasteboard.pasteboardItems ?? [] {
            if item.types.contains(Self.concealedType) { return nil }
            var entries: [(type: NSPasteboard.PasteboardType, data: Data)] = []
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

    /// Writes the expansion marked transient and concealed, so clipboard histories, MacPocket's own included, do not
    /// record it. Returns the change count it left, or nil when the write failed.
    func writeExpansion(_ text: String) -> Int? {
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        item.setData(Data(), forType: Self.transientType)
        item.setData(Data(), forType: Self.concealedType)
        return pasteboard.writeObjects([item]) ? pasteboard.changeCount : nil
    }

    /// Writes `snapshot` back when the clipboard still holds what was written at `changeCount`. The restored items are
    /// marked transient: the content was recorded when the person copied it, and histories skip it the second time.
    func restore(_ snapshot: Snapshot, ifChangeCountIs changeCount: Int) -> RestoreResult {
        guard pasteboard.changeCount == changeCount else { return .keptNewerContent }
        pasteboard.clearContents()
        guard !snapshot.items.isEmpty else { return .restored }
        let items = snapshot.items.map { entries in
            let item = NSPasteboardItem()
            for entry in entries { item.setData(entry.data, forType: entry.type) }
            if !entries.contains(where: { $0.type == Self.transientType }) { item.setData(Data(), forType: Self.transientType) }
            return item
        }
        return pasteboard.writeObjects(items) ? .restored : .failed
    }
}
