import Foundation

/// One `keybind` of a config: `global:cmd+shift+d=new_split:right`, with the `chain=` lines under it.
package struct GhosttyKeybind: Equatable, Sendable, Identifiable {
    package enum Prefix: String, CaseIterable, Sendable { case all, global, unconsumed, performable }

    package var prefixes: Set<Prefix> = []
    /// The key table the binding belongs to, for example `vim` in `vim/j=scroll_page_down`.
    package var table: String?
    /// `cmd+shift+d`, or a sequence `ctrl+a>n`.
    package var trigger: String
    /// `new_split:right`
    package var action: String
    package var chained: [String] = []
    /// The line in the document, then those of its chain. Empty for a new or default binding.
    package var lines: [Int] = []

    package var id: String { "\(lines.first ?? -1)|\(table ?? "")|\(trigger)|\(action)" }

    package init(prefixes: Set<Prefix> = [], table: String? = nil, trigger: String, action: String) {
        self.prefixes = prefixes
        self.table = table
        self.trigger = trigger
        self.action = action
    }

    /// nil for what is not a binding: `clear`, `chain=…`, `table/`.
    package init?(_ text: String) {
        var rest = Substring(text.trimmingCharacters(in: .whitespaces))
        while let colon = rest.firstIndex(of: ":"), let prefix = Prefix(rawValue: String(rest[..<colon])) {
            prefixes.insert(prefix)
            rest = rest[rest.index(after: colon)...]
        }
        guard let equals = Self.separator(in: rest) else { return nil }
        var keys = rest[..<equals]
        action = String(rest[rest.index(after: equals)...])
        if let slash = keys.firstIndex(of: "/"), slash != keys.startIndex, !keys[..<slash].contains(where: { "+>".contains($0) }),
           keys.index(after: slash) != keys.endIndex {
            table = String(keys[..<slash])
            keys = keys[keys.index(after: slash)...]
        }
        trigger = String(keys)
        guard !trigger.isEmpty, !action.isEmpty, trigger != "chain" else { return nil }
    }

    /// The `=` between keys and action. `cmd+==increase_font_size:1` binds the `=` key, so a doubled one is the second.
    private static func separator(in text: Substring) -> Substring.Index? {
        guard let first = text.firstIndex(of: "=") else { return nil }
        let next = text.index(after: first)
        guard next < text.endIndex, text[next] == "=" else { return first }
        let previous = first == text.startIndex ? nil : text[text.index(before: first)]
        return previous.map { "+>/:".contains($0) } ?? true ? next : first
    }

    package var text: String {
        let before = Prefix.allCases.filter(prefixes.contains).map { $0.rawValue + ":" }.joined()
        return before + (table.map { $0 + "/" } ?? "") + trigger + "=" + action
    }

    package var actionName: String { String(action.prefix { $0 != ":" }) }
    package var parameter: String? {
        action.firstIndex(of: ":").map { String(action[action.index(after: $0)...]) }
    }

    private static let modifierNames = ["cmd": "super", "command": "super", "control": "ctrl", "opt": "alt", "option": "alt"]
    private static let modifierOrder = ["ctrl", "alt", "shift", "super"]

    /// The same keys written in any order or with any alias compare equal.
    package var normalizedTrigger: String {
        (table.map { $0 + "/" } ?? "") + Self.steps(of: trigger).map { step in
            let names = step.map { Self.modifierNames[$0.lowercased()] ?? $0.lowercased() }
            let modifiers = Self.modifierOrder.filter(names.contains)
            return (modifiers + names.filter { !Self.modifierOrder.contains($0) }).joined(separator: "+")
        }.joined(separator: ">")
    }

    /// A trigger's steps, each split into its keys. `cmd++` ends in the `+` key itself.
    private static func steps(of trigger: String) -> [[String]] {
        trigger.split(separator: ">", omittingEmptySubsequences: true).map { step in
            var keys = step.split(separator: "+", omittingEmptySubsequences: true).map(String.init)
            if step.hasSuffix("+") { keys.append("+") }
            return keys
        }
    }

    private static let symbols = [
        "ctrl": "⌃", "alt": "⌥", "shift": "⇧", "super": "⌘", "arrow_left": "←", "arrow_right": "→", "arrow_up": "↑", "arrow_down": "↓",
        "left": "←", "right": "→", "up": "↑", "down": "↓", "enter": "↩", "tab": "⇥", "backspace": "⌫", "delete": "⌦", "escape": "⎋",
        "space": "␣", "page_up": "⇞", "page_down": "⇟", "home": "↖", "end": "↘", "backquote": "`", "grave_accent": "`",
    ]

    /// As menus write it: `⇧⌘D`, a sequence as `⌃A  N`.
    package var displayTrigger: String {
        let keys = normalizedTrigger.split(separator: "/", maxSplits: 1).last.map(String.init) ?? normalizedTrigger
        return Self.steps(of: table == nil ? normalizedTrigger : keys).map { step in
            step.map { key in
                if let symbol = Self.symbols[key] { return symbol }
                for prefix in ["key_", "digit_"] where key.hasPrefix(prefix) { return key.dropFirst(prefix.count).uppercased() }
                return key.uppercased()
            }.joined()
        }.joined(separator: "  ")
    }
}

extension GhosttyConfigDocument {
    package var keybinds: [GhosttyKeybind] {
        var result: [GhosttyKeybind] = []
        for (line, entry) in entries where entry.key == "keybind" {
            if entry.value.hasPrefix("chain="), !result.isEmpty {
                result[result.count - 1].chained.append(String(entry.value.dropFirst("chain=".count)))
                result[result.count - 1].lines.append(line)
            } else if entry.value == "clear" {
                result = []
            } else if var bind = GhosttyKeybind(entry.value) {
                bind.lines = [line]
                result.append(bind)
            }
        }
        return result
    }

    /// Writes `new` over `old`'s line, or after the last binding (and its chain) when it is new.
    package mutating func setKeybind(_ new: GhosttyKeybind, replacing old: GhosttyKeybind? = nil) {
        let line = "keybind = " + Self.quoted(new.text)
        if let first = old?.lines.first { replaceLine(first, with: line) }
        else { insert(line, after: entries.last { $0.entry.key == "keybind" }?.line) }
    }

    package mutating func removeKeybind(_ bind: GhosttyKeybind) { removeLines(bind.lines) }
}
