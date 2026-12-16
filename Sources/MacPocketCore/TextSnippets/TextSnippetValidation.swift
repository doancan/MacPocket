import Foundation

/// Something wrong with a snippet. Errors keep it from expanding; warnings only inform.
public enum TextSnippetIssue: Equatable, Hashable, Sendable {
    case triggerTooShort
    case triggerTooLong
    /// Triggers end where the last character is typed, so a space or line break inside one could never match the
    /// way it reads.
    case triggerHasWhitespace
    case triggerHasControlCharacters
    case emptyExpansion
    case expansionTooLong
    /// Another snippet has the same trigger (an enabled snippet counts only enabled ones).
    case duplicate(of: UUID)
    /// One trigger appears inside the other before its last character, so typing the longer one expands the
    /// shorter first and the longer can never be reached. Both enabled snippets carry the issue.
    case overlaps(with: UUID)
    /// Only letters: it may expand while the person types an ordinary word.
    case looksLikeWord

    public var isError: Bool { self != .looksLikeWord }
}

/// Rules a trigger and an expansion must meet. Pure, so the editor and the engine agree.
public enum TextSnippetValidation {
    public static let minimumTriggerLength = 2
    public static let maximumTriggerLength = 32
    /// Generous for templates and signatures, small enough that a paste stays instant.
    public static let maximumExpansionLength = 20_000
    public static let maximumSnippetCount = 2_000

    /// Every snippet's issues, keyed by id; snippets without issues are absent. One pass over the library plus, per
    /// enabled trigger, a look-up of each of its inner substrings (at most `maximumTriggerLength`² / 2), so a large
    /// library stays cheap to check on every edit.
    public static func issues(in library: [TextSnippet]) -> [UUID: [TextSnippetIssue]] {
        var result: [UUID: [TextSnippetIssue]] = [:]
        var byTrigger: [String: [UUID]] = [:]
        for snippet in library { byTrigger[snippet.trigger, default: []].append(snippet.id) }
        var enabledByTrigger: [String: [UUID]] = [:]
        for snippet in library where snippet.isEnabled { enabledByTrigger[snippet.trigger, default: []].append(snippet.id) }
        for snippet in library {
            var issues = triggerIssues(snippet.trigger)
            if snippet.expansion.isEmpty { issues.append(.emptyExpansion) }
            if snippet.expansion.count > maximumExpansionLength { issues.append(.expansionTooLong) }
            // An enabled snippet is blocked only by enabled twins; a disabled one is told about every twin, since
            // turning it on would conflict.
            let twins = (snippet.isEnabled ? enabledByTrigger : byTrigger)[snippet.trigger, default: []]
            for other in twins where other != snippet.id { issues.append(.duplicate(of: other)) }
            if !issues.isEmpty { result[snippet.id, default: []] += issues }
            guard snippet.isEnabled else { continue }
            for inner in innerTriggers(of: snippet.trigger) {
                for other in enabledByTrigger[inner, default: []] where other != snippet.id {
                    result[snippet.id, default: []].append(.overlaps(with: other))
                    result[other, default: []].append(.overlaps(with: snippet.id))
                }
            }
        }
        return result
    }

    /// The issues of one snippet within `library` (which may contain it).
    public static func issues(of snippet: TextSnippet, in library: [TextSnippet]) -> [TextSnippetIssue] {
        let others = library.filter { $0.id != snippet.id }
        return issues(in: others + [snippet])[snippet.id] ?? []
    }

    /// Issues of the trigger alone.
    public static func triggerIssues(_ trigger: String) -> [TextSnippetIssue] {
        var issues: [TextSnippetIssue] = []
        if trigger.count < minimumTriggerLength { issues.append(.triggerTooShort) }
        if trigger.count > maximumTriggerLength { issues.append(.triggerTooLong) }
        if trigger.unicodeScalars.contains(where: { $0.properties.isWhitespace }) { issues.append(.triggerHasWhitespace) }
        if trigger.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) {
            issues.append(.triggerHasControlCharacters)
        }
        if trigger.count >= minimumTriggerLength, trigger.allSatisfy(\.isLetter) { issues.append(.looksLikeWord) }
        return issues
    }

    /// The snippets the engine may expand: enabled and free of errors.
    public static func expandable(_ library: [TextSnippet]) -> [TextSnippet] {
        let issues = issues(in: library)
        return library.filter { snippet in snippet.isEnabled && !(issues[snippet.id] ?? []).contains(where: \.isError) }
    }

    /// Every run of characters inside `trigger` that ends before its last character, distinct, at least the
    /// minimum length: a trigger equal to one of them would expand first while `trigger` is typed. A trigger that
    /// ends `trigger` (a suffix) is not among them: the longest match wins there.
    static func innerTriggers(of trigger: String) -> Set<String> {
        let characters = Array(trigger)
        guard characters.count > minimumTriggerLength, characters.count <= maximumTriggerLength else { return [] }
        let headEnd = characters.count - 1
        var result: Set<String> = []
        for start in 0...(headEnd - minimumTriggerLength) {
            for end in (start + minimumTriggerLength)...headEnd {
                result.insert(String(characters[start..<end]))
            }
        }
        return result
    }
}
