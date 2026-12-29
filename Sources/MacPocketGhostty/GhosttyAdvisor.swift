import Foundation

/// Something in the config that does not do what it seems to, or an improvement worth offering.
package struct GhosttyFinding: Equatable, Sendable, Identifiable {
    package enum Kind: Equatable, Sendable {
        case invalid(message: String)
        case smallScrollback(bytes: Int)
        case contradictoryFeatures(key: String, feature: String, wins: String)
        case repeated(key: String)
        case oldName(key: String, new: String)
        case missingTheme(String)
        case missingFont(String)
        case repeatedShortcut(String)
        case quickTerminal
        case commandNotifications
        case remoteTerminfo
    }

    package let kind: Kind
    /// 1-based line in the file, when one line is to blame.
    package var line: Int?
    package var id: String { "\(kind)|\(line ?? 0)" }

    /// An idea rather than a problem.
    package var isSuggestion: Bool {
        switch kind {
        case .quickTerminal, .commandNotifications, .remoteTerminfo: true
        default: false
        }
    }

    package var isFixable: Bool {
        switch kind {
        case .invalid, .missingTheme, .missingFont: false
        default: true
        }
    }
}

package enum GhosttyAdvisor {
    /// Less than this holds a few thousand lines at most; the setting counts bytes, though many read it as lines.
    static let smallScrollback = 2_000_000
    static let featureKeys = ["shell-integration-features", "bell-features", "notify-on-command-finish-action"]
    package static let quickTerminalKeys = "global:super+backquote"

    package struct Context: Sendable {
        /// Setting names the installed Ghostty has; empty when unknown.
        package var options: Set<String> = []
        package var themes: Set<String> = []
        /// Lowercased family names.
        package var fonts: Set<String> = []
        package var diagnostics: [GhosttyDiagnostic] = []

        package init(options: Set<String> = [], themes: Set<String> = [], fonts: Set<String> = [], diagnostics: [GhosttyDiagnostic] = []) {
            self.options = options
            self.themes = themes
            self.fonts = fonts
            self.diagnostics = diagnostics
        }
    }

    static let repeatable: Set<String> = [
        "font-family", "font-family-bold", "font-family-italic", "font-family-bold-italic", "font-feature", "font-variation", "font-variation-bold",
        "font-variation-italic", "font-variation-bold-italic", "font-codepoint-map", "clipboard-codepoint-map", "palette", "keybind", "key-remap",
        "env", "input", "config-file", "custom-shader", "command-palette-entry", "gtk-custom-css",
    ]

    package static func findings(in document: GhosttyConfigDocument, context: Context) -> [GhosttyFinding] {
        var findings = context.diagnostics.map { GhosttyFinding(kind: .invalid(message: $0.message), line: $0.line) }
        let entries = document.entries
        func line(of key: String) -> Int? { entries.last { GhosttyKeyNames.current($0.entry.key) == key }.map { $0.line + 1 } }

        if let value = document.value("scrollback-limit-bytes"), let bytes = Int(value.replacingOccurrences(of: "_", with: "")), bytes < smallScrollback, bytes > 0 {
            findings.append(GhosttyFinding(kind: .smallScrollback(bytes: bytes), line: line(of: "scrollback-limit-bytes")))
        }
        for key in featureKeys {
            guard let value = document.value(key) else { continue }
            for clash in clashes(in: value) {
                findings.append(GhosttyFinding(kind: .contradictoryFeatures(key: key, feature: clash.feature, wins: clash.wins), line: line(of: key)))
            }
        }
        var counts: [String: Int] = [:]
        for (_, entry) in entries where !entry.value.isEmpty { counts[GhosttyKeyNames.current(entry.key), default: 0] += 1 }
        for (key, count) in counts.sorted(by: { $0.key < $1.key }) where count > 1 && !repeatable.contains(key) {
            findings.append(GhosttyFinding(kind: .repeated(key: key), line: line(of: key)))
        }
        for (index, entry) in entries {
            if let new = GhosttyKeyNames.renamed[entry.key], context.options.contains(new) {
                findings.append(GhosttyFinding(kind: .oldName(key: entry.key, new: new), line: index + 1))
            }
        }
        if !context.themes.isEmpty, let value = document.value("theme") {
            let choice = GhosttyThemeChoice(value)
            for name in Set([choice.light, choice.dark]).sorted() where !name.isEmpty && !name.hasPrefix("/") && !context.themes.contains(name) {
                findings.append(GhosttyFinding(kind: .missingTheme(name), line: line(of: "theme")))
            }
        }
        if !context.fonts.isEmpty {
            for name in document.values("font-family") where !context.fonts.contains(name.lowercased()) {
                findings.append(GhosttyFinding(kind: .missingFont(name), line: line(of: "font-family")))
            }
        }
        let binds = document.keybinds
        var last: [String: Int] = [:]
        for (index, bind) in binds.enumerated() { last[bind.normalizedTrigger] = index }
        for (index, bind) in binds.enumerated() where last[bind.normalizedTrigger] != index {
            findings.append(GhosttyFinding(kind: .repeatedShortcut(bind.displayTrigger), line: bind.lines.first.map { $0 + 1 }))
        }
        if !binds.contains(where: { $0.actionName == "toggle_quick_terminal" }) { findings.append(GhosttyFinding(kind: .quickTerminal)) }
        if context.options.contains("notify-on-command-finish"), !document.contains("notify-on-command-finish") {
            findings.append(GhosttyFinding(kind: .commandNotifications))
        }
        if context.options.contains("shell-integration-features"), document.value("shell-integration") != "none",
           !(document.value("shell-integration-features") ?? "").contains("ssh-") {
            findings.append(GhosttyFinding(kind: .remoteTerminfo))
        }
        return findings
    }

    /// Features listed both on and off; Ghostty keeps the last word.
    static func clashes(in value: String) -> [(feature: String, wins: String)] {
        let words = GhosttyFeatureList.words(value)
        return words.filter { !$0.hasPrefix("no-") && words.contains("no-" + $0) }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            .map { feature in (feature, words.last { $0 == feature || $0 == "no-" + feature } ?? feature) }
    }

    package static func fix(_ finding: GhosttyFinding, in document: inout GhosttyConfigDocument, options: Set<String>) {
        switch finding.kind {
        case .smallScrollback: document.remove("scrollback-limit-bytes")
        case .contradictoryFeatures(let key, let feature, let wins):
            let words = GhosttyFeatureList.words(document.value(key) ?? "").filter { $0 != feature && $0 != "no-" + feature }
            document.set(key, to: (words + [wins]).joined(separator: ","))
        case .repeated(let key): document.removeOverridden(key)
        case .oldName(let key, let new): document.rename(key, to: new)
        case .repeatedShortcut(let shown):
            let binds = document.keybinds.filter { $0.displayTrigger == shown }
            document.removeLines(binds.dropLast().flatMap(\.lines))
        case .quickTerminal:
            if let bind = GhosttyKeybind(quickTerminalKeys + "=toggle_quick_terminal") { document.setKeybind(bind) }
        case .commandNotifications:
            document.set("notify-on-command-finish", to: "unfocused")
            document.set("notify-on-command-finish-action", to: "no-bell,notify", near: ["notify-on-command-finish"])
            document.set("notify-on-command-finish-after", to: "15s", near: ["notify-on-command-finish-action"])
        case .remoteTerminfo:
            let words = GhosttyFeatureList.words(document.value("shell-integration-features") ?? "")
            document.set("shell-integration-features", to: (words + ["ssh-env", "ssh-terminfo"]).joined(separator: ","))
        case .invalid, .missingTheme, .missingFont: break
        }
    }
}

/// `cursor,no-sudo,title`: features named here differ from their defaults; the last mention of one counts.
package enum GhosttyFeatureList {
    static func words(_ value: String) -> [String] {
        value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    package static func isOn(_ feature: String, in value: String?, default standard: Bool) -> Bool {
        for word in words(value ?? "").reversed() {
            if word == feature || word == "true" { return true }
            if word == "no-" + feature || word == "false" { return false }
        }
        return standard
    }

    package static func setting(_ feature: String, to on: Bool, in value: String?) -> String {
        let kept = words(value ?? "").filter { $0 != feature && $0 != "no-" + feature }
        return (kept + [on ? feature : "no-" + feature]).joined(separator: ",")
    }
}
