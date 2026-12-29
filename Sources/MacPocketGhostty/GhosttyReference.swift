import Foundation

/// A setting as the installed Ghostty describes it (`+show-config --default --docs`), in English.
package struct GhosttyOption: Equatable, Sendable, Identifiable {
    package let name: String
    package let defaults: [String]
    package let documentation: String
    package var id: String { name }

    /// Settings that only do something on Linux.
    package var isLinuxOnly: Bool {
        ["gtk-", "linux-", "x11-", "adw-"].contains { name.hasPrefix($0) } || ["class", "freetype-load-flags", "async-backend"].contains(name)
            || documentation.contains("GTK only.")
    }

    /// Settings without their own comment belong to the one above ("font-family-bold" under "font-family").
    package static func parse(_ output: String) -> [GhosttyOption] {
        var options: [GhosttyOption] = [], comment: [String] = [], last = ""
        for line in output.components(separatedBy: "\n") {
            if line.hasPrefix("#") { comment.append(String(line.dropFirst(line.hasPrefix("# ") ? 2 : 1))); continue }
            guard let entry = GhosttyConfigDocument.entry(in: line) else { continue }
            if !comment.isEmpty { last = comment.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines); comment = [] }
            let value = entry.value.isEmpty ? [] : [entry.value]
            if let index = options.lastIndex(where: { $0.name == entry.key }) {
                options[index] = GhosttyOption(name: entry.key, defaults: options[index].defaults + value, documentation: options[index].documentation)
            } else {
                options.append(GhosttyOption(name: entry.key, defaults: value, documentation: last))
            }
        }
        return options
    }
}

/// A keybind action with Ghostty's own explanation (`+list-actions --docs`), in English.
package struct GhosttyAction: Equatable, Sendable, Identifiable {
    package let name: String
    package let documentation: String
    package var id: String { name }

    package static func parse(_ output: String) -> [GhosttyAction] {
        var actions: [GhosttyAction] = [], name: String?, body: [String] = []
        func finish() {
            guard let name else { return }
            actions.append(GhosttyAction(name: name, documentation: body.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        for line in output.components(separatedBy: "\n") {
            if let first = line.first, !first.isWhitespace, line.hasSuffix(":") {
                finish()
                name = String(line.dropLast())
                body = []
            } else {
                body.append(line.hasPrefix("  ") ? String(line.dropFirst(2)) : line)
            }
        }
        finish()
        return actions
    }
}

package struct GhosttyVersion: Comparable, Sendable, CustomStringConvertible {
    package let parts: [Int]
    package let description: String

    package init(_ text: String) {
        description = text
        parts = text.prefix { $0.isNumber || $0 == "." }.split(separator: ".").compactMap { Int($0) }
    }

    package static func == (a: Self, b: Self) -> Bool { !(a < b) && !(b < a) }
    package static func < (a: Self, b: Self) -> Bool {
        for index in 0..<max(a.parts.count, b.parts.count) {
            let left = index < a.parts.count ? a.parts[index] : 0, right = index < b.parts.count ? b.parts[index] : 0
            if left != right { return left < right }
        }
        return false
    }
}

/// `path:12:font-size: invalid value "abc"`, or a message about the whole file.
package struct GhosttyDiagnostic: Equatable, Sendable, Identifiable {
    /// 1-based, as editors count.
    package let line: Int?
    package let message: String
    package var id: String { "\(line ?? 0):\(message)" }

    package static func parse(_ output: String, path: String) -> [GhosttyDiagnostic] {
        // Ghostty prints the real path, which may spell the same file differently (/tmp, /private/tmp).
        let name = "/" + (path as NSString).lastPathComponent + ":"
        return output.components(separatedBy: "\n").compactMap { raw in
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            guard let range = text.range(of: name) else { return GhosttyDiagnostic(line: nil, message: text) }
            let rest = text[range.upperBound...]
            guard let colon = rest.firstIndex(of: ":"), let line = Int(rest[..<colon]) else { return GhosttyDiagnostic(line: nil, message: text) }
            return GhosttyDiagnostic(line: line, message: String(rest[rest.index(after: colon)...]))
        }
    }
}
