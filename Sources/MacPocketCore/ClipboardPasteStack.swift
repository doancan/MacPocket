import Foundation

/// Copies collected in the order they were made, to be pasted back one after another (a form, an address split
/// over several fields). Holds history item IDs only: what the history leaves out (concealed copies, excluded apps,
/// a pause) never enters the stack, and an item removed from the history meanwhile is passed over.
public struct ClipboardPasteStack: Equatable, Sendable {
    public private(set) var items: [UUID] = []
    private var taken = 0

    public init() {}

    public mutating func add(_ id: UUID) { items.append(id) }

    public var total: Int { items.count }

    /// The 1-based place of the item the next paste takes ("2 of 5"); nil when nothing is left.
    public var nextPosition: Int? { taken < items.count ? taken + 1 : nil }

    /// Every collected item has been taken.
    public var isFinished: Bool { !items.isEmpty && taken >= items.count }

    /// The next item still in the history, in copy order.
    public mutating func takeNext(isAvailable: (UUID) -> Bool) -> UUID? {
        while taken < items.count {
            let id = items[taken]
            taken += 1
            if isAvailable(id) { return id }
        }
        return nil
    }

    /// Puts the last taken item back in line, when its paste did not happen.
    public mutating func returnLast() {
        taken = max(0, taken - 1)
    }

    public enum ShortcutStep: Equatable, Sendable { case start, pasteNext, end }

    /// One shortcut drives the stack: it starts one, pastes the next item while any is left, and otherwise ends it.
    public static func shortcutStep(_ stack: ClipboardPasteStack?) -> ShortcutStep {
        guard let stack else { return .start }
        return stack.nextPosition == nil ? .end : .pasteNext
    }
}
