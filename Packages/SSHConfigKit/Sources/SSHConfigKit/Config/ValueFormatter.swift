/// Converts between the raw text of a directive value and the form shown/edited in the UI.
/// Only keys that take exactly one argument are unquoted/quoted; multi-argument
/// values (LocalForward, SendEnv, ProxyCommand …) are shown and written verbatim.
public enum ValueFormatter {
    static let singleValueKeys: Set<String> = [
        "hostname", "user", "port", "identityfile", "certificatefile",
        "identityagent", "controlpath", "hostkeyalias", "proxyjump",
    ]

    public static func display(key: String, rawValue: String) -> String {
        guard singleValueKeys.contains(key.asciiLowercased) else { return rawValue }
        let args = LineTokenizer.arguments(of: rawValue)
        return args.count == 1 ? args[0] : rawValue
    }

    public static func encode(key: String, value: String) -> String {
        guard singleValueKeys.contains(key.asciiLowercased) else { return value }
        // A value the person quoted themselves is kept when ssh reads it as one argument.
        if let first = value.unicodeScalars.first, first == "\"" || first == "'", value.unicodeScalars.count >= 2,
           value.unicodeScalars.last == first, LineTokenizer.arguments(of: value).count == 1 {
            return value
        }
        return LineTokenizer.quotedIfNeeded(value)
    }
}
