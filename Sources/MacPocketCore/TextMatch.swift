import Foundation

/// One piece of text a query is matched against, normalized once so every keystroke only compares strings.
public struct TextMatchField: Equatable, Sendable {
    let text: String
    /// First letters of the words ("visual studio code" -> "vsc"); empty for a single word, which prefix matching covers.
    let initials: String

    public init(_ text: String) {
        self.text = CommandSearch.normalize(text)
        let words = self.text.split(separator: " ")
        initials = words.count > 1 ? String(words.compactMap(\.first)) : ""
    }

    /// 100 exact, 80 prefix, 60 word start, 50 word initials, 40 contained; nil when the token is not in the text.
    func score(of token: String) -> Int? {
        if text == token { return 100 }
        if text.hasPrefix(token) { return 80 }
        if text.contains(" " + token) { return 60 }
        if token.count >= 2, initials.hasPrefix(token) { return 50 }
        if text.contains(token) { return 40 }
        return nil
    }
}

/// Ranks text against a normalized query for the Command Bar and the Window Switcher.
public enum TextMatch {
    static let otherTextScore = 10
    static let exactQueryBonus = 1000
    static let prefixQueryBonus = 500

    /// The score of `query` (already normalized) split into `tokens`, or nil when a token matches nowhere.
    /// Every token takes its best score among `fields`, or `otherTextScore` when it is only in `otherText`
    /// (normalized text that includes everything searchable). A field that is exactly or starts with the whole
    /// query adds a bonus. An empty query scores 0.
    static func score(query: String, tokens: [String], fields: [TextMatchField], otherText: String) -> Int? {
        guard !query.isEmpty else { return 0 }
        var score = 0
        for token in tokens {
            if let best = fields.lazy.compactMap({ $0.score(of: token) }).max() { score += best }
            else if otherText.contains(token) { score += otherTextScore }
            else { return nil }
        }
        if fields.contains(where: { $0.text == query }) { score += exactQueryBonus }
        else if fields.contains(where: { $0.text.hasPrefix(query) }) { score += prefixQueryBonus }
        return score
    }
}
