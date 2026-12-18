/// Lossless pieces of a keyed config line: `indent + key + separator + value + trailing == raw`.
struct LineParts: Equatable, Sendable {
    var indent: String
    var key: String
    var separator: String
    var value: String
    /// Whitespace, trailing comment and a trailing "\r", if any.
    var trailing: String

    var raw: String { indent + key + separator + value + trailing }
}

enum LineTokenizer {
    enum Classification: Equatable, Sendable {
        case blank
        case comment
        case keyed(LineParts)
        case unknown

        var parts: LineParts? {
            if case .keyed(let parts) = self { return parts }
            return nil
        }
    }

    /// Works on Unicode scalars, never Characters: "\r\n" and combining marks
    /// form single Characters and would hide boundaries.
    static func classify(_ raw: String) -> Classification {
        let s = Array(raw.unicodeScalars)
        var end = s.count
        if end > 0 && s[end - 1] == "\r" { end -= 1 }

        var i = 0
        while i < end && isSpace(s[i]) { i += 1 }
        if i == end { return .blank }
        if s[i] == "#" { return .comment }

        let indentEnd = i
        while i < end && !isSpace(s[i]) && s[i] != "=" { i += 1 }
        let keyEnd = i
        guard keyEnd > indentEnd, s[indentEnd..<keyEnd].allSatisfy(isKeyScalar) else { return .unknown }

        while i < end && isSpace(s[i]) { i += 1 }
        if i < end && s[i] == "=" {
            i += 1
            while i < end && isSpace(s[i]) { i += 1 }
        }
        let valueStart = i

        var valueEnd = i
        var j = i
        while j < end {
            if isSpace(s[j]) { j += 1; continue }
            if s[j] == "#" { break }
            j = word(s, from: j, end: end).next
            valueEnd = j
        }

        return .keyed(LineParts(
            indent: string(s[0..<indentEnd]),
            key: string(s[indentEnd..<keyEnd]),
            separator: string(s[keyEnd..<valueStart]),
            value: string(s[valueStart..<valueEnd]),
            trailing: string(s[valueEnd..<s.count])
        ))
    }

    /// Splits a value into arguments the way OpenSSH's `argv_split` does: single or double quotes group and are
    /// removed, and a backslash escapes a quote, a backslash or (outside quotes) a space.
    static func arguments(of value: String) -> [String] {
        let s = Array(value.unicodeScalars)
        var args: [String] = []
        var i = 0
        while i < s.count {
            if isSpace(s[i]) { i += 1; continue }
            let next = word(s, from: i, end: s.count)
            args.append(String(next.text))
            i = next.next
        }
        return args
    }

    /// One argument starting at `start`: its text without quotes and escapes, and the index after it. An
    /// unterminated quote runs to the end, as ssh reads it (ssh then rejects the line).
    private static func word(_ s: [Unicode.Scalar], from start: Int, end: Int) -> (text: String.UnicodeScalarView, next: Int) {
        var text = String.UnicodeScalarView()
        var quote: Unicode.Scalar?
        var i = start
        while i < end {
            let c = s[i]
            if c == "\\", i + 1 < end, isEscapable(s[i + 1], inQuote: quote != nil) {
                text.append(s[i + 1])
                i += 2
                continue
            }
            if quote == nil && isSpace(c) { break }
            if quote == nil && (c == "\"" || c == "'") {
                quote = c
            } else if c == quote {
                quote = nil
            } else {
                text.append(c)
            }
            i += 1
        }
        return (text, i)
    }

    private static func isEscapable(_ c: Unicode.Scalar, inQuote: Bool) -> Bool {
        c == "'" || c == "\"" || c == "\\" || (!inQuote && c == " ")
    }

    /// Rebuilds a line with a new value while keeping indent, separator, comment and line ending.
    /// A value that starts a comment itself replaces the old comment (only the line ending is kept),
    /// so repeated edits never stack comments.
    static func replacingValue(in parts: LineParts, with newValue: String) -> String {
        let separator = parts.separator.isEmpty ? " " : parts.separator
        var trailing = parts.trailing
        if startsComment(newValue) {
            trailing = trailing.unicodeScalars.last == "\r" ? "\r" : ""
        } else if trailing.unicodeScalars.first == "#" {
            trailing = " " + trailing
        }
        return parts.indent + parts.key + separator + newValue + trailing
    }

    /// True when `value`, written after a key, would be cut short by a comment: a `#` that starts a word
    /// outside quotes (ssh and `classify` drop everything from there on).
    static func startsComment(_ value: String) -> Bool {
        let s = Array(value.unicodeScalars)
        var i = 0
        while i < s.count {
            if isSpace(s[i]) { i += 1; continue }
            if s[i] == "#" { return true }
            i = word(s, from: i, end: s.count).next
        }
        return false
    }

    /// Wraps an argument in double quotes when ssh would otherwise split or reinterpret it (whitespace, a quote,
    /// a backslash, or a leading `#`), escaping inner double quotes and backslashes, so `arguments(of:)` and ssh
    /// read it back as one.
    static func quotedIfNeeded(_ argument: String) -> String {
        let needsQuotes = argument.hasPrefix("#") || argument.unicodeScalars.contains {
            isSpace($0) || $0 == "\"" || $0 == "'" || $0 == "\\"
        }
        guard needsQuotes else { return argument }
        var quoted = String.UnicodeScalarView(["\""])
        for c in argument.unicodeScalars {
            if c == "\"" || c == "\\" { quoted.append("\\") }
            quoted.append(c)
        }
        quoted.append("\"")
        return String(quoted)
    }

    static func isSpace(_ c: Unicode.Scalar) -> Bool { c == " " || c == "\t" }

    private static func isKeyScalar(_ c: Unicode.Scalar) -> Bool {
        (65...90).contains(c.value) || (97...122).contains(c.value) || (48...57).contains(c.value)
    }

    private static func string(_ slice: ArraySlice<Unicode.Scalar>) -> String {
        var view = String.UnicodeScalarView()
        view.append(contentsOf: slice)
        return String(view)
    }
}
