import Foundation

/// What one key press means to the typing buffer.
public enum TypedInput: Equatable, Sendable {
    /// Characters the key produced (after dead-key composition).
    case text(String)
    /// ⌫ without modifiers: removes the last character.
    case backspace
    /// The caret may have moved or the text changed in ways the buffer cannot follow (a click, an arrow key, a
    /// shortcut, another app or field): forget what was typed.
    case boundary

    /// Text that the buffer cannot treat as typed characters becomes a boundary: control characters (Escape,
    /// ⌦) and the private-use characters function and arrow keys report.
    public static func classify(_ text: String) -> TypedInput {
        let unusable = text.unicodeScalars.contains { scalar in
            let isLineOrTab = scalar == "\n" || scalar == "\r" || scalar == "\t"
            return (scalar.properties.generalCategory == .control && !isLineOrTab) || (0xF700...0xF8FF).contains(scalar.value)
        }
        return unusable ? .boundary : .text(text)
    }
}

/// A snippet whose trigger the person just finished typing.
public struct TextSnippetMatch: Equatable, Sendable {
    public let snippetID: UUID
    /// Characters to delete before inserting the expansion: the trigger as typed.
    public let triggerLength: Int
}

/// Finds the trigger that ends the typed text. Indexed by the trigger's last character, longest first, so a key press
/// checks only the triggers it can complete; the longest one that ends the buffer wins.
public struct TextSnippetMatcher: Sendable {
    private struct Entry: Sendable {
        let characters: [Character]
        let id: UUID
    }

    private let byLastCharacter: [Character: [Entry]]
    /// The buffer never needs more characters than this.
    public let longestTrigger: Int

    public init(snippets: [TextSnippet]) {
        var index: [Character: [Entry]] = [:]
        for snippet in snippets {
            let characters = Array(snippet.trigger)
            guard let last = characters.last else { continue }
            index[last, default: []].append(Entry(characters: characters, id: snippet.id))
        }
        byLastCharacter = index.mapValues { $0.sorted { $0.characters.count > $1.characters.count } }
        longestTrigger = snippets.map(\.trigger.count).max() ?? 0
    }

    public var isEmpty: Bool { byLastCharacter.isEmpty }

    /// The longest trigger that ends `buffer` and that `isAllowed` accepts (per-app exclusions).
    public func match(_ buffer: [Character], isAllowed: (UUID) -> Bool = { _ in true }) -> TextSnippetMatch? {
        guard let last = buffer.last, let candidates = byLastCharacter[last] else { return nil }
        for entry in candidates where entry.characters.count <= buffer.count && isAllowed(entry.id) {
            if buffer.suffix(entry.characters.count).elementsEqual(entry.characters) {
                return TextSnippetMatch(snippetID: entry.id, triggerLength: entry.characters.count)
            }
        }
        return nil
    }
}

/// The last characters typed in the current field, as many as the longest trigger. Kept only in memory and only
/// while expansion is on; never logged or stored.
public struct TypingBuffer: Sendable {
    public private(set) var characters: [Character] = []
    public var capacity: Int

    public init(capacity: Int) { self.capacity = max(0, capacity) }

    /// Applies one key press and returns the match it completes, if any. A match empties the buffer: the
    /// expansion that replaces the trigger is not typing to match against.
    public mutating func handle(_ input: TypedInput, matcher: TextSnippetMatcher,
                                isAllowed: (UUID) -> Bool = { _ in true }) -> TextSnippetMatch? {
        switch input {
        case .boundary:
            characters.removeAll(keepingCapacity: true)
            return nil
        case .backspace:
            if !characters.isEmpty { characters.removeLast() }
            return nil
        case .text(let text):
            guard !text.isEmpty else { return nil }
            append(text)
            guard let match = matcher.match(characters, isAllowed: isAllowed) else { return nil }
            characters.removeAll(keepingCapacity: true)
            return match
        }
    }

    public mutating func reset() { characters.removeAll(keepingCapacity: true) }

    private mutating func append(_ text: String) {
        // A combining mark typed on its own joins the character before it, as it does in the text field.
        if let first = text.unicodeScalars.first, first.properties.generalCategory == .nonspacingMark, let previous = characters.popLast() {
            characters.append(contentsOf: Array(String(previous) + text))
        } else {
            characters.append(contentsOf: Array(text))
        }
        if characters.count > capacity { characters.removeFirst(characters.count - capacity) }
    }
}

/// The page's try-it field: expands a trigger typed at the end of the text in place, without the keyboard tap, the
/// clipboard or any synthetic key, so a snippet can be tried before expansion is turned on and without permission.
public enum TextSnippetTester {
    public struct Expansion: Equatable, Sendable {
        public let text: String
        /// Where the caret goes, in characters from the start of `text`.
        public let caret: Int
    }

    /// The expanded text when `new` is `old` plus characters typed at its end and those complete a trigger.
    public static func expand(old: String, new: String, snippets: [TextSnippet], matcher: TextSnippetMatcher,
                              context: TextSnippetTemplate.Context) -> Expansion? {
        guard new.count > old.count, new.hasPrefix(old) else { return nil }
        let tail = Array(new.suffix(max(matcher.longestTrigger, 1)))
        guard let match = matcher.match(tail), let snippet = snippets.first(where: { $0.id == match.snippetID }) else { return nil }
        let rendered = TextSnippetTemplate.render(snippet.expansion, context: context)
        let kept = String(new.dropLast(match.triggerLength))
        let text = kept + rendered.text
        return Expansion(text: text, caret: text.count - rendered.caretOffsetFromEnd)
    }
}
