import Foundation

/// Line edits of `~/.npmrc`. Every line MacPocket does not own is kept byte for byte, comments and tokens
/// included.
public enum NpmrcText {
    /// The value of `key`, from the last line that sets it (npm's rule), or nil.
    public static func value(of key: String, in text: String) -> String? {
        var found: String?
        for line in text.components(separatedBy: "\n") {
            guard let (lineKey, value) = split(line), lineKey == key else { continue }
            found = value
        }
        return found
    }

    /// `text` with `key` set to `value`. The last line that sets the key is replaced and earlier ones are
    /// removed; nil removes them all. A new line is appended at the end.
    public static func setting(_ key: String, to value: String?, in text: String) -> String {
        var lines = text.isEmpty ? [] : text.components(separatedBy: "\n")
        let trailingNewline = lines.last == ""
        if trailingNewline { lines.removeLast() }
        let indices = lines.indices.filter { split(lines[$0])?.key == key }
        if let value {
            let line = "\(key)=\(quoted(value))"
            if let last = indices.last {
                lines[last] = line
                for index in indices.dropLast().reversed() { lines.remove(at: index) }
            } else {
                lines.append(line)
            }
        } else {
            for index in indices.reversed() { lines.remove(at: index) }
        }
        guard !lines.isEmpty else { return "" }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Double-quoted, as npm's ini reader parses a quoted value as JSON: `#`, `;` and `${…}` in a path stay
    /// literal.
    static func quoted(_ value: String) -> String {
        // A plain path stays as people write it, so undo gives back the same line.
        let special = CharacterSet(charactersIn: "#;\"'$\\")
        guard value.rangeOfCharacter(from: special) != nil || value != value.trimmingCharacters(in: .whitespaces) else { return value }
        return "\"" + value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    private static func split(_ line: String) -> (key: String, value: String)? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.hasPrefix("#"), !trimmed.hasPrefix(";"), let equals = trimmed.firstIndex(of: "=") else { return nil }
        let key = trimmed[..<equals].trimmingCharacters(in: .whitespaces)
        var value = trimmed[trimmed.index(after: equals)...].trimmingCharacters(in: .whitespaces)
        if value.count >= 2, value.first == "\"", value.last == "\"",
           let decoded = try? JSONDecoder().decode(String.self, from: Data(value.utf8)) {
            value = decoded
        } else if value.count >= 2, let first = value.first, first == "\"" || first == "'", value.last == first {
            value = String(value.dropFirst().dropLast())
        }
        return (key, value)
    }
}

/// Go's environment file (`go env GOENV`): `KEY=VALUE` lines, written by `go env -w`.
public enum GoEnvironmentText {
    public static func value(of key: String, in text: String) -> String? {
        for line in text.components(separatedBy: "\n").reversed() {
            guard let equals = line.firstIndex(of: "="), line[..<equals] == key else { continue }
            let value = String(line[line.index(after: equals)...])
            return value.isEmpty ? nil : value
        }
        return nil
    }
}

/// The environment variables MacPocket manages, in the two places that deliver them: a block in `~/.zshenv`
/// for shells and a launchd login job for apps. Both export a variable only while its folder exists, so a tool
/// falls back to its default when the drive is away, with or without MacPocket running (ADR 0014).
public enum DeveloperEnvironmentText {
    public static let beginMarker = "# >>> MacPocket developer storage >>>"
    public static let endMarker = "# <<< MacPocket developer storage <<<"
    static let notice = "# Managed by MacPocket (Developer › Storage Location). Edits inside this block are replaced."

    /// Only names of the form `[A-Z_][A-Z0-9_]*` are written.
    public static func isValidName(_ name: String) -> Bool {
        guard let first = name.unicodeScalars.first, first == "_" || ("A"..."Z").contains(first) else { return false }
        return name.unicodeScalars.allSatisfy { $0 == "_" || ("A"..."Z").contains($0) || ("0"..."9").contains($0) }
    }

    /// Values are written one per line; a line break would split the export.
    public static func isValidValue(_ value: String) -> Bool { !value.contains("\n") && !value.contains("\r") && !value.isEmpty }

    /// A single-quoted shell word; a quote inside is closed, escaped and reopened.
    public static func quoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// The variables in the block of `text`, in file order; empty when there is no block.
    public static func variables(in text: String) -> [(name: String, value: String)] {
        guard let range = blockRange(in: text) else { return [] }
        return text[range].components(separatedBy: "\n").compactMap(parseExport)
    }

    /// `text` with the block holding exactly `variables`; with none, the block is removed. Text outside the
    /// block is kept as it is. A new block goes at the end. Nil when the block is damaged: its extent is unknown,
    /// so any rewrite could take the person's own lines along.
    public static func replacingBlock(in text: String, with variables: [(name: String, value: String)]) -> String? {
        let block = variables.isEmpty ? nil : render(variables)
        let location = locateBlock(in: text)
        if location == .damaged { return nil }
        guard case .found(let range) = location else {
            guard let block else { return text }
            let separator = text.isEmpty || text.hasSuffix("\n\n") ? "" : (text.hasSuffix("\n") ? "\n" : "\n\n")
            return text + separator + block
        }
        var result = text
        var lower = range.lowerBound, upper = range.upperBound
        if block == nil {
            // Take the newline after the block and one blank line before it along.
            if upper < result.endIndex, result[upper] == "\n" { upper = result.index(after: upper) }
            if lower > result.startIndex, result[result.index(before: lower)] == "\n" {
                let before = result.index(before: lower)
                if before > result.startIndex, result[result.index(before: before)] == "\n" { lower = before }
            }
            result.replaceSubrange(lower..<upper, with: "")
        } else if let block {
            let trimmed = block.hasSuffix("\n") ? String(block.dropLast()) : block
            result.replaceSubrange(lower..<upper, with: trimmed)
        }
        return result
    }

    static func render(_ variables: [(name: String, value: String)]) -> String {
        var lines = [beginMarker, notice]
        for variable in variables where isValidName(variable.name) && isValidValue(variable.value) {
            let value = quoted(variable.value)
            lines.append("[ -d \(value) ] && export \(variable.name)=\(value)")
        }
        lines.append(endMarker)
        return lines.joined(separator: "\n") + "\n"
    }

    /// The command the login job runs: `launchctl setenv` for every variable whose folder exists.
    public static func loginScript(_ variables: [(name: String, value: String)]) -> String {
        variables.filter { isValidName($0.name) && isValidValue($0.value) }.map { variable in
            let value = quoted(variable.value)
            return "[ -d \(value) ] && /bin/launchctl setenv \(variable.name) \(value)"
        }.joined(separator: "\n") + "\nexit 0\n"
    }

    /// The login job's property list.
    public static func loginJob(label: String, variables: [(name: String, value: String)]) throws -> Data {
        let plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": ["/bin/sh", "-c", loginScript(variables)],
            "RunAtLoad": true,
            "LimitLoadToSessionType": "Aqua",
        ]
        return try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    }

    /// Where the block is in a file. A marker counts only as a whole line.
    enum BlockLocation: Equatable {
        case absent
        /// From the begin marker line to the end of the end marker line (without its newline).
        case found(Range<String.Index>)
        /// A marker line missing, repeated or out of order, as when the person deleted one of them.
        case damaged
    }

    static func locateBlock(in text: String) -> BlockLocation {
        var begins: [Range<String.Index>] = [], ends: [Range<String.Index>] = []
        var lineStart = text.startIndex
        while lineStart < text.endIndex {
            let lineEnd = text[lineStart...].firstIndex(of: "\n") ?? text.endIndex
            let line = text[lineStart..<lineEnd]
            if line == beginMarker { begins.append(lineStart..<lineEnd) } else if line == endMarker { ends.append(lineStart..<lineEnd) }
            lineStart = lineEnd < text.endIndex ? text.index(after: lineEnd) : text.endIndex
        }
        if begins.isEmpty, ends.isEmpty { return .absent }
        guard begins.count == 1, ends.count == 1, begins[0].upperBound <= ends[0].lowerBound else { return .damaged }
        return .found(begins[0].lowerBound..<ends[0].upperBound)
    }

    /// The block's range when it is intact.
    static func blockRange(in text: String) -> Range<String.Index>? {
        guard case .found(let range) = locateBlock(in: text) else { return nil }
        return range
    }

    /// Reads back a line written by `render`; anything else in the block is ignored.
    static func parseExport(_ line: String) -> (name: String, value: String)? {
        guard let exportRange = line.range(of: " ] && export ") else { return nil }
        let assignment = line[exportRange.upperBound...]
        guard let equals = assignment.firstIndex(of: "=") else { return nil }
        let name = String(assignment[..<equals])
        guard isValidName(name), let value = unquoted(String(assignment[assignment.index(after: equals)...])) else { return nil }
        return (name, value)
    }

    static func unquoted(_ word: String) -> String? {
        guard word.hasPrefix("'"), word.hasSuffix("'"), word.count >= 2 else { return nil }
        return String(word.dropFirst().dropLast()).replacingOccurrences(of: "'\\''", with: "'")
    }
}

/// The person's own shell start-up files. A variable set there wins over MacPocket's `~/.zshenv` block in
/// interactive shells, so such a tool is not offered for moving. Only read, never written.
public enum DeveloperShellFiles {
    public static let names = [".zshenv", ".zprofile", ".zshrc", ".zlogin", ".bash_profile", ".bashrc", ".profile", ".config/fish/config.fish"]

    /// What the start-up files set.
    public struct Scan: Equatable, Sendable {
        /// Each variable with the first file, in start-up order, that sets it.
        public var files: [String: String] = [:]
        /// A variable's value where every assignment is a plain one with the same, certain value.
        public var values: [String: String] = [:]
        /// Files that exist but could not be read; they may set anything.
        public var unreadable: [String] = []

        public init() {}
    }

    public typealias Reader = @Sendable (URL) throws -> String?

    /// Nil for a missing file; throws for one that exists but cannot be read as UTF-8 text.
    public static let liveReader: Reader = { try ConfigFile.read($0) }

    /// Variables assigned in `text` (outside MacPocket's own block), ignoring comment lines.
    public static func assignedVariables(in text: String) -> Set<String> {
        Set(personalLines(of: text).flatMap(variableNames(inLine:)))
    }

    /// Every assignment in `text` (outside MacPocket's own block) with its value when certain: a line of the form
    /// `export NAME=value` or `NAME=value` whose value needs nothing from the shell beyond `$HOME`, `${HOME}` or
    /// a leading `~`. Anything else (`$(…)`, other variables, a condition before it) gives a nil value.
    public static func assignments(in text: String, home: String) -> [(name: String, value: String?)] {
        personalLines(of: text).flatMap { line -> [(name: String, value: String?)] in
            let plain = plainAssignment(line, home: home)
            return variableNames(inLine: line).sorted().map { name in (name, plain?.name == name ? plain?.value : nil) }
        }
    }

    /// Reads the start-up files in `home`. A file that exists but cannot be read is reported, not skipped.
    public static func scan(home: String, read: Reader = liveReader) -> Scan {
        var scan = Scan()
        var values: [String: Set<String?>] = [:]
        for name in names {
            let file = "~/" + name
            let text: String?
            do { text = try read(URL(fileURLWithPath: home + "/" + name)) } catch {
                scan.unreadable.append(file)
                continue
            }
            guard let text else { continue }
            for (variable, value) in assignments(in: text, home: home) {
                if scan.files[variable] == nil { scan.files[variable] = file }
                values[variable, default: []].insert(value)
            }
        }
        for (variable, candidates) in values where candidates.count == 1 {
            if let value = candidates.first ?? nil { scan.values[variable] = value }
        }
        return scan
    }

    private static func personalLines(of text: String) -> [String] {
        var outside = text
        if let range = DeveloperEnvironmentText.blockRange(in: text) { outside.removeSubrange(range) }
        return outside.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.hasPrefix("#") }
    }

    private static func variableNames(inLine line: String) -> Set<String> {
        var names = Set<String>()
        for word in line.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == ";" }) {
            // `NAME=value`, `export NAME=value`, `launchctl setenv NAME …` and fish's `set -x NAME …`.
            if let equals = word.firstIndex(of: "="), DeveloperEnvironmentText.isValidName(String(word[..<equals]).uppercased()) {
                names.insert(String(word[..<equals]))
            }
        }
        let words = line.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == ";" }).map(String.init)
        for (index, word) in words.enumerated() where word == "setenv" && index + 1 < words.count {
            names.insert(words[index + 1])
        }
        // fish: `set` with an export flag in any spelling (`-x`, `-gx`, `-xg`, `-Ux`, `--export`, `-x -g`).
        for (index, word) in words.enumerated() where word == "set" {
            let flags = words[(index + 1)...].prefix { $0.hasPrefix("-") }
            let exports = flags.contains { $0 == "--export" || (!$0.hasPrefix("--") && $0.contains("x")) }
            if exports, let name = words[(index + 1)...].first(where: { !$0.hasPrefix("-") }) { names.insert(name) }
        }
        return names
    }

    /// `export NAME=value` or `NAME=value` at the start of the line, with the value resolved.
    private static func plainAssignment(_ line: String, home: String) -> (name: String, value: String?)? {
        var rest = Substring(line)
        if rest.hasPrefix("export ") { rest = rest.dropFirst("export ".count).drop { $0 == " " } }
        guard let equals = rest.firstIndex(of: "=") else { return nil }
        let name = String(rest[..<equals])
        guard DeveloperEnvironmentText.isValidName(name.uppercased()) else { return nil }
        return (name, shellWord(rest[rest.index(after: equals)...], home: home))
    }

    /// The first shell word of `text`, or nil when the shell would compute it. The result must be an absolute path.
    static func shellWord(_ text: Substring, home: String) -> String? {
        var rest = text
        var word = ""
        while let first = rest.first, first != " ", first != "\t", first != ";" {
            if first == "'" || first == "\"" {
                let body = rest.dropFirst()
                guard let close = body.firstIndex(of: first) else { return nil }
                let part = String(body[..<close])
                guard let resolved = first == "'" ? part : expandingHome(part, home: home) else { return nil }
                word += resolved
                rest = body[body.index(after: close)...]
                continue
            }
            let end = rest.firstIndex { " \t;'\"".contains($0) } ?? rest.endIndex
            var part = String(rest[..<end])
            if word.isEmpty, part.hasPrefix("~") {
                guard part == "~" || part.hasPrefix("~/") else { return nil }
                part = home + part.dropFirst()
            }
            guard let resolved = expandingHome(part, home: home) else { return nil }
            word += resolved
            rest = rest[end...]
        }
        return word.hasPrefix("/") ? word : nil
    }

    /// Replaces `$HOME` and `${HOME}`; any other expansion, escape or command makes the value uncertain.
    private static func expandingHome(_ text: String, home: String) -> String? {
        let placeholder = "\u{0}"
        let replaced = text.replacing(/\$\{HOME\}|\$HOME(?![A-Za-z0-9_])/, with: placeholder)
        guard !replaced.contains(where: { $0 == "$" || $0 == "`" || $0 == "\\" }) else { return nil }
        return replaced.replacingOccurrences(of: placeholder, with: home)
    }
}
