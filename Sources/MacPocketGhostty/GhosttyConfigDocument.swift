import Foundation

/// A Ghostty config file as its lines. Everything the editor does not change (comments, blank lines, spacing, unknown
/// keys) comes back byte for byte; only the lines of an edited setting are touched.
package struct GhosttyConfigDocument: Equatable, Sendable {
    package struct Entry: Equatable, Sendable {
        /// As written, which may be an older name (`GhosttyKeyNames`).
        package let key: String
        /// Without surrounding spaces and quotes. Empty resets the setting.
        package let value: String
    }

    private(set) var lines: [String]

    package init(text: String = "") { lines = text.components(separatedBy: "\n") }

    package var text: String { lines.joined(separator: "\n") }

    /// Comments are only valid on their own line, so a `#` in a value (a colour) is part of it.
    package static func entry(in line: String) -> Entry? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { return nil }
        guard let equals = trimmed.firstIndex(of: "=") else { return Entry(key: trimmed, value: "") }
        let key = trimmed[..<equals].trimmingCharacters(in: .whitespaces)
        var value = trimmed[trimmed.index(after: equals)...].trimmingCharacters(in: .whitespaces)
        if value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") { value = String(value.dropFirst().dropLast()) }
        return Entry(key: key, value: value)
    }

    package var entries: [(line: Int, entry: Entry)] {
        lines.enumerated().compactMap { index, line in Self.entry(in: line).map { (index, $0) } }
    }

    private func lineNumbers(of key: String) -> [Int] {
        let name = GhosttyKeyNames.current(key)
        return entries.filter { GhosttyKeyNames.current($0.entry.key) == name }.map(\.line)
    }

    package func contains(_ key: String) -> Bool { !lineNumbers(of: key).isEmpty }

    /// The values in force for a repeatable setting: an empty value clears the ones before it.
    package func values(_ key: String) -> [String] {
        lineNumbers(of: key).reduce(into: []) { values, line in
            guard let value = Self.entry(in: lines[line])?.value else { return }
            if value.isEmpty { values = [] } else { values.append(value) }
        }
    }

    /// The value in force for a single setting: the last one written. nil when unset or reset.
    package func value(_ key: String) -> String? {
        guard let line = lineNumbers(of: key).last, let value = Self.entry(in: lines[line])?.value, !value.isEmpty else { return nil }
        return value
    }

    /// Sets a single setting on its last line, or adds a line next to the settings in `siblings`. nil removes it.
    package mutating func set(_ key: String, to value: String?, near siblings: [String] = []) {
        guard let value, !value.isEmpty else { remove(key); return }
        if let line = lineNumbers(of: key).last {
            replaceValue(at: line, with: value)
        } else {
            insert("\(key) = \(Self.quoted(value))", after: siblings.compactMap { lineNumbers(of: $0).last }.max())
        }
    }

    /// Replaces every line of a repeatable setting, keeping the place of the first.
    package mutating func setValues(_ key: String, to values: [String]) {
        let old = lineNumbers(of: key)
        guard self.values(key) != values else { return }
        let new = values.map { "\(key) = \(Self.quoted($0))" }
        guard let first = old.first else {
            for line in new { insert(line, after: nil) }
            return
        }
        for line in old.reversed() { lines.remove(at: line) }
        lines.insert(contentsOf: new, at: first)
    }

    package mutating func remove(_ key: String) {
        for line in lineNumbers(of: key).reversed() { lines.remove(at: line) }
    }

    /// Drops the lines a later line of the same single setting already overrides.
    package mutating func removeOverridden(_ key: String) {
        for line in lineNumbers(of: key).dropLast().reversed() { lines.remove(at: line) }
    }

    /// Gives a setting written under an old name its current one.
    package mutating func rename(_ old: String, to new: String) {
        for (line, entry) in entries where entry.key == old {
            guard let range = lines[line].range(of: old) else { continue }
            lines[line].replaceSubrange(range, with: new)
        }
    }

    // MARK: Lines

    package mutating func replaceLine(_ line: Int, with new: String) {
        guard lines.indices.contains(line) else { return }
        lines[line] = new
    }

    package mutating func removeLines(_ numbers: some Sequence<Int>) {
        for line in Set(numbers).sorted(by: >) where lines.indices.contains(line) { lines.remove(at: line) }
    }

    /// `after` nil appends at the end, before the file's closing newline.
    package mutating func insert(_ line: String, after: Int?) {
        if let after { lines.insert(line, at: min(after + 1, lines.count)); return }
        if lines.last == "" { lines.insert(line, at: lines.count - 1) } else { lines += [line, ""] }
        if lines.first == "", lines.count == 2 { lines.removeFirst() }
    }

    /// Keeps what stands before the value: the key as written, its indentation and the spacing around `=`.
    private mutating func replaceValue(at line: Int, with value: String) {
        guard Self.entry(in: lines[line])?.value != value else { return }
        let raw = lines[line]
        guard let equals = raw.firstIndex(of: "=") else { return }
        let start = raw[raw.index(after: equals)...].firstIndex { $0 != " " && $0 != "\t" } ?? raw.endIndex
        let ending = raw.hasSuffix("\r") ? "\r" : ""
        lines[line] = raw[..<start].replacingOccurrences(of: "\r", with: "") + Self.quoted(value) + ending
    }

    /// Ghostty trims spaces and strips one pair of quotes, so a value that starts or ends with either needs its own pair.
    package static func quoted(_ value: String) -> String {
        let clean = value.components(separatedBy: .newlines).joined(separator: " ")
        let needsQuotes = clean != clean.trimmingCharacters(in: .whitespaces) || (clean.count >= 2 && clean.hasPrefix("\"") && clean.hasSuffix("\""))
        return needsQuotes ? "\"\(clean)\"" : clean
    }
}

/// Settings Ghostty renamed and still reads under their old name.
package enum GhosttyKeyNames {
    package static let renamed = ["background-blur-radius": "background-blur", "scrollback-limit": "scrollback-limit-bytes"]

    package static func current(_ key: String) -> String { renamed[key] ?? key }

    /// The name the installed Ghostty knows: an older version only has the old one.
    package static func supported(_ key: String, by known: Set<String>) -> String {
        guard !known.isEmpty, !known.contains(key) else { return key }
        return renamed.first { $0.value == key && known.contains($0.key) }?.key ?? key
    }
}
