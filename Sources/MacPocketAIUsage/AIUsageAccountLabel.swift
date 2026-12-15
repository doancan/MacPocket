import Foundation

/// The short names that tell accounts of the same provider apart in the menu bar, where the provider's mark
/// already names the provider: "Claude (work)" shows as "work", the default "Claude" as the default label.
public enum AIUsageAccountLabel {
    /// Characters a label may take in the menu bar, the ellipsis included.
    public static let maximumLength = 8

    /// A label for every account whose provider appears more than once in `accounts`; accounts that are the only
    /// one of their provider need none. Labels are unique (ignoring case and diacritics) within a provider.
    public static func labels(for accounts: [AIUsageAccount], defaultLabel: String,
                              maximumLength: Int = maximumLength) -> [UUID: String] {
        let length = max(2, maximumLength)
        var result: [UUID: String] = [:]
        for provider in AIUsageProvider.allCases {
            let group = accounts.filter { $0.provider == provider }
            guard group.count > 1 else { continue }
            var taken = Set<String>()
            for account in group {
                let base = distinguishingPart(of: account.name, provider: provider) ?? defaultLabel
                let label = unique(base, length: length, taken: taken)
                taken.insert(comparisonKey(label))
                result[account.id] = label
            }
        }
        return result
    }

    /// What `name` says beyond the provider's own name, or nil when it says nothing more (the default account,
    /// an empty name). A renamed account keeps its whole name.
    static func distinguishingPart(of name: String, provider: AIUsageProvider) -> String? {
        var text = name.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
        for stem in stems(provider) {
            guard let range = text.range(of: stem, options: [.anchored, .caseInsensitive, .diacriticInsensitive]) else { continue }
            // "Claudette" is a name of its own, not "Claude" + "tte".
            if range.upperBound < text.endIndex, text[range.upperBound].isLetter || text[range.upperBound].isNumber { continue }
            text = String(text[range.upperBound...])
            break
        }
        text = text.trimmingCharacters(in: separators)
        if text.hasPrefix("("), text.hasSuffix(")") { text = String(text.dropFirst().dropLast()).trimmingCharacters(in: separators) }
        return text.isEmpty ? nil : text
    }

    /// `text` cut to `length` characters (whole graphemes, so an emoji or a dotted İ stays intact) with an ellipsis.
    static func truncated(_ text: String, to length: Int) -> String {
        guard text.count > length else { return text }
        guard length > 1 else { return "…" }
        return String(text.prefix(length - 1)).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// `text` cut in the middle, keeping its end: "production-east" and "production-west" stay apart.
    static func middleTruncated(_ text: String, to length: Int) -> String {
        guard text.count > length else { return text }
        let kept = max(0, length - 1)
        let head = (kept + 1) / 2
        return String(text.prefix(head)).trimmingCharacters(in: .whitespaces) + "…"
            + String(text.suffix(kept - head)).trimmingCharacters(in: .whitespaces)
    }

    private static func unique(_ base: String, length: Int, taken: Set<String>) -> String {
        for candidate in [truncated(base, to: length), middleTruncated(base, to: length)] where !taken.contains(comparisonKey(candidate)) {
            return candidate
        }
        var number = 2
        while true {
            let suffix = " \(number)"
            let candidate = truncated(base, to: max(1, length - suffix.count)) + suffix
            if !taken.contains(comparisonKey(candidate)) { return candidate }
            number += 1
        }
    }

    private static func comparisonKey(_ label: String) -> String {
        label.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    private static let separators = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters).union(CharacterSet(charactersIn: "|"))
        .subtracting(CharacterSet(charactersIn: "()"))

    /// The names an account of `provider` is called by: the ones `AIUsageDiscovery` gives, and the brand
    /// names people type.
    private static func stems(_ provider: AIUsageProvider) -> [String] {
        switch provider {
        case .claude: ["Claude"]
        case .codex: ["Codex", "ChatGPT", "OpenAI"]
        case .grok: ["Grok"]
        case .antigravity: ["Antigravity"]
        case .glm: ["GLM", "Z.ai", "Zai"]
        }
    }
}
