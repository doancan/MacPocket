import Foundation

/// The text to insert for a snippet, and where the caret goes afterwards.
public struct RenderedSnippet: Equatable, Sendable {
    public let text: String
    /// Characters between `{cursor}` and the end of `text`: the caret moves left this many times after inserting.
    /// Zero leaves it at the end.
    public let caretOffsetFromEnd: Int
}

/// The placeholders an expansion may contain. Anything else in braces is inserted as written.
public enum TextSnippetPlaceholder: String, CaseIterable, Sendable {
    case date = "{date}", time = "{time}", clipboard = "{clipboard}", cursor = "{cursor}"
}

/// Fills in an expansion's placeholders. Pure: the date, locale and clipboard text are passed in.
public enum TextSnippetTemplate {
    public struct Context: Sendable {
        public var date: Date
        public var locale: Locale
        public var timeZone: TimeZone
        /// The clipboard's text when the snippet expands; nil or empty inserts nothing.
        public var clipboard: String?

        public init(date: Date, locale: Locale, timeZone: TimeZone = .current, clipboard: String? = nil) {
            self.date = date
            self.locale = locale
            self.timeZone = timeZone
            self.clipboard = clipboard
        }
    }

    /// Whether rendering needs the clipboard, so it is read only for snippets that use it.
    public static func usesClipboard(_ expansion: String) -> Bool {
        expansion.contains(TextSnippetPlaceholder.clipboard.rawValue)
    }

    /// Replaces `{date}` (the locale's short numeric date), `{time}` (24-hour `HH:mm`) and `{clipboard}`; the first
    /// `{cursor}` marks where the caret ends and later ones are dropped. Line breaks become `\n`, so the caret
    /// offset counts each break as one character, as text fields do.
    public static func render(_ expansion: String, context: Context) -> RenderedSnippet {
        let text = normalizedLineBreaks(expansion)
        var result = ""
        var caretPosition: Int?
        var rest = Substring(text)
        // One pass: a placeholder's value never introduces another placeholder, so a clipboard holding "{date}" or
        // "{cursor}" is inserted as written.
        while let open = rest.firstIndex(of: "{") {
            result += rest[..<open]
            let tail = rest[open...]
            guard let placeholder = TextSnippetPlaceholder.allCases.first(where: { tail.hasPrefix($0.rawValue) }) else {
                result.append("{")
                rest = tail.dropFirst()
                continue
            }
            rest = tail.dropFirst(placeholder.rawValue.count)
            if placeholder == .cursor {
                if caretPosition == nil { caretPosition = result.count }
            } else {
                result += value(of: placeholder, context: context)
            }
        }
        result += rest
        return RenderedSnippet(text: result, caretOffsetFromEnd: caretPosition.map { max(0, result.count - $0) } ?? 0)
    }

    private static func normalizedLineBreaks(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    private static func value(of placeholder: TextSnippetPlaceholder, context: Context) -> String {
        switch placeholder {
        case .date:
            var style = Date.FormatStyle(date: .numeric, time: .omitted, locale: context.locale, timeZone: context.timeZone)
            style.calendar = Calendar(identifier: .gregorian)
            return context.date.formatted(style)
        case .time:
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = context.timeZone
            let parts = calendar.dateComponents([.hour, .minute], from: context.date)
            return String(format: "%02ld:%02ld", parts.hour ?? 0, parts.minute ?? 0)
        case .clipboard:
            return normalizedLineBreaks(context.clipboard ?? "")
        case .cursor:
            // `render` places the caret instead of inserting anything.
            return ""
        }
    }
}
