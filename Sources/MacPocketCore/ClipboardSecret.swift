import Foundation

/// A credential recognized in copied text. The history keeps it only in memory, for a short time, and shows it
/// masked.
public struct ClipboardSecret: Hashable, Sendable {
    public enum Kind: String, CaseIterable, Sendable {
        case githubToken, openAIKey, anthropicKey, awsAccessKey, slackToken, webToken, privateKey, environmentSecret

        public var title: String {
            switch self {
            case .githubToken: String(localized: "GitHub belirteci")
            case .openAIKey: String(localized: "OpenAI anahtarı")
            case .anthropicKey: String(localized: "Anthropic anahtarı")
            case .awsAccessKey: String(localized: "AWS erişim anahtarı")
            case .slackToken: String(localized: "Slack belirteci")
            case .webToken: String(localized: "JSON Web Token")
            case .privateKey: String(localized: "Özel anahtar")
            case .environmentSecret: String(localized: "Ortam değişkeni sırrı")
            }
        }
    }

    public let kind: Kind
    /// The first and last few characters of the secret only, e.g. `ghp_…a91f`.
    public let masked: String

    public init(kind: Kind, masked: String) {
        self.kind = kind
        self.masked = masked
    }

    /// How long a secret stays in the history. The settings and rows say "2 minutes".
    public static let lifetime: TimeInterval = 120
}

/// Recognizes credentials by their documented prefixes and shapes. Every rule needs a fixed prefix or marker plus
/// a minimum length and character set; there is deliberately no "long random string" rule, which would catch
/// hashes, IDs and ordinary data.
public enum ClipboardSecretClassifier {
    /// Longer copies (logs, whole files) are not scanned; a credential file is a few KB.
    public static let maximumScannedLength = 65_536

    private struct Rule {
        let kind: ClipboardSecret.Kind
        let regex: NSRegularExpression
        /// The capture group holding the secret value (0: the whole match).
        let group: Int
        /// Characters kept visible at the start of the masked form; nil keeps the vendor's public prefix
        /// (`github_pat_`, `sk-proj-`).
        let visiblePrefix: Int?
    }

    // The order matters: Anthropic keys also start with `sk-`.
    private static let rules: [Rule] = [
        rule(.privateKey, #"-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY-----"#, visiblePrefix: 11),
        rule(.githubToken, #"\b(?:gh[pousr]_[A-Za-z0-9]{36,255}|github_pat_[A-Za-z0-9_]{60,255})\b"#),
        rule(.anthropicKey, #"\bsk-ant-(?:api[0-9]{2}-)?[A-Za-z0-9_-]{20,}"#),
        rule(.openAIKey, #"\bsk-(?:proj-|svcacct-|admin-)?[A-Za-z0-9_-]{20,}"#),
        rule(.awsAccessKey, #"\b(?:AKIA|ASIA)[0-9A-Z]{16}\b"#, visiblePrefix: 4),
        rule(.slackToken, #"\bxox[abposr]-[0-9A-Za-z-]{10,}"#),
        rule(.webToken, #"\beyJ[A-Za-z0-9_-]{8,}\.eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}"#, visiblePrefix: 3),
        // `.env` style: a name that says it holds a secret, then a literal value of at least 8 characters that ends
        // the line. A reference to another variable (`$TOKEN`, `${DB_PASSWORD}`) or code (`os.getenv("…")`) is not
        // a secret, so values with `$`, brackets, dots, commas or semicolons are left alone.
        rule(.environmentSecret,
             #"(?m)^\s*(?:export\s+)?[A-Za-z0-9_]*(?:SECRET|TOKEN|PASSWORD|PASSWD|API_?KEY|PRIVATE_KEY|ACCESS_KEY)[A-Za-z0-9_]*\s*=\s*["']?([^\s"'$(){}\[\]<>.,;]{8,})["']?[ \t]*(?:#.*)?$"#,
             group: 1, visiblePrefix: 0),
    ]

    private static func rule(_ kind: ClipboardSecret.Kind, _ pattern: String, group: Int = 0, visiblePrefix: Int? = nil) -> Rule {
        // The patterns are constants covered by tests; a typo must fail loudly in development.
        guard let regex = try? NSRegularExpression(pattern: pattern) else { preconditionFailure("Invalid secret pattern: \(pattern)") }
        return Rule(kind: kind, regex: regex, group: group, visiblePrefix: visiblePrefix)
    }

    /// The first credential in `text`, or nil.
    public static func classify(_ text: String) -> ClipboardSecret? {
        guard text.utf16.count <= maximumScannedLength else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        for rule in rules {
            guard let match = rule.regex.firstMatch(in: text, range: range),
                  let valueRange = Range(match.range(at: rule.group), in: text) else { continue }
            return ClipboardSecret(kind: rule.kind, masked: mask(String(text[valueRange]), kind: rule.kind, visiblePrefix: rule.visiblePrefix))
        }
        return nil
    }

    private static func mask(_ value: String, kind: ClipboardSecret.Kind, visiblePrefix: Int?) -> String {
        // A private key block shows only its header; its body is never shown.
        if kind == .privateKey { return "-----BEGIN…" }
        let prefix: Substring
        if let visiblePrefix {
            prefix = value.prefix(visiblePrefix)
        } else {
            let known = value.firstMatch(of: /^(?:gh[pousr]_|github_pat_|sk-ant-(?:api[0-9]{2}-)?|sk-(?:proj-|svcacct-|admin-)?|xox[abposr]-)/)
            prefix = known.map { value[$0.range] } ?? value.prefix(4)
        }
        return "\(prefix)…\(value.suffix(4))"
    }
}
