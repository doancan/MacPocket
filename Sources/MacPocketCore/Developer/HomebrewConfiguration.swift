import Foundation

/// `brew config`: what Homebrew reports about itself and the Mac, as `Key: value` lines in brew's order.
public struct HomebrewConfig: Equatable, Sendable {
    public struct Entry: Equatable, Sendable, Identifiable {
        public let key: String
        public let value: String
        public var id: String { key }
    }

    public let entries: [Entry]

    public init(entries: [Entry]) { self.entries = entries }

    public subscript(key: String) -> String? { entries.first { $0.key == key }?.value }

    /// The facts about the installation and the Mac. `HOMEBREW_*` variables are left out except the version and the
    /// prefix: brew reports the ones MacPocket itself sets for its runs (`HOMEBREW_NO_AUTO_UPDATE` and others), which
    /// say nothing about the person's settings. Those are read from the `brew.env` files instead.
    public var facts: [Entry] {
        entries.filter { !$0.key.hasPrefix("HOMEBREW_") || $0.key == "HOMEBREW_VERSION" || $0.key == "HOMEBREW_PREFIX" }
    }

    /// `Rosetta 2: false`, `CLT: N/A`.
    public var commandLineTools: String? { self["CLT"].flatMap { $0 == "N/A" ? nil : $0 } }

    public static func parse(_ text: String) -> HomebrewConfig {
        HomebrewConfig(entries: text.components(separatedBy: .newlines).compactMap { line in
            guard let colon = line.range(of: ": ") else { return nil }
            let key = line[..<colon.lowerBound].trimmingCharacters(in: .whitespaces)
            let value = line[colon.upperBound...].trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty, key.count <= 40, !value.isEmpty else { return nil }
            return Entry(key: key, value: value)
        })
    }
}

/// Where Homebrew reads `HOMEBREW_*` settings from, besides the environment: three `brew.env` files. brew loads
/// them in this order, each one overriding the one before (the system file goes last when it sets
/// `HOMEBREW_SYSTEM_ENV_TAKES_PRIORITY`). They take `KEY=value` lines read literally: no `export`, no quotes, no
/// `~` or `$HOME`. MacPocket edits only the person's own file.
public enum HomebrewEnvironmentScope: String, CaseIterable, Sendable {
    case system, prefix, user

    /// The file for this scope. `user` is `~/.homebrew/brew.env`: brew run by MacPocket gets no `XDG_CONFIG_HOME`.
    public func path(home: String, prefix: String) -> String {
        switch self {
        case .system: "/etc/homebrew/brew.env"
        case .prefix: prefix + "/etc/homebrew/brew.env"
        case .user: home + "/.homebrew/brew.env"
        }
    }
}

public enum HomebrewEnvironment {
    /// The variables a `brew.env` text sets, the way brew's loader reads it: lines starting with `HOMEBREW_` after
    /// surrounding blanks are trimmed, split at the first `=`; a later line wins.
    public static func values(_ text: String) -> [String: String] {
        var values: [String: String] = [:]
        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("HOMEBREW_"), let equals = trimmed.firstIndex(of: "=") else { continue }
            values[String(trimmed[..<equals])] = String(trimmed[trimmed.index(after: equals)...])
        }
        return values
    }

    public struct Value: Equatable, Sendable {
        public let value: String
        public let scope: HomebrewEnvironmentScope
    }

    /// What brew ends up with for each variable, and which file set it. Empty values count as not set, as in brew.
    public static func effective(_ texts: [HomebrewEnvironmentScope: String]) -> [String: Value] {
        let system = values(texts[.system] ?? "")
        var order: [HomebrewEnvironmentScope] = [.system, .prefix, .user]
        if !(system["HOMEBREW_SYSTEM_ENV_TAKES_PRIORITY"] ?? "").isEmpty { order = [.prefix, .user, .system] }
        var result: [String: Value] = [:]
        for scope in order {
            for (key, value) in values(texts[scope] ?? "") {
                if value.isEmpty { result[key] = nil } else { result[key] = Value(value: value, scope: scope) }
            }
        }
        return result
    }

    /// `text` with `key` set to `value` (nil removes it). The first line that sets the key is replaced and any other
    /// is removed; every other line, comments included, stays as it was. A new key goes at the end.
    public static func setting(_ key: String, to value: String?, in text: String) -> String {
        var lines = text.isEmpty ? [] : text.components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }
        var replaced = false
        lines = lines.compactMap { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix(key + "=") else { return line }
            guard !replaced, let value else { return nil }
            replaced = true
            return key + "=" + value
        }
        if !replaced, let value { lines.append(key + "=" + value) }
        return lines.isEmpty ? "" : lines.joined(separator: "\n") + "\n"
    }
}

/// The Homebrew settings the Configuration section offers. Each is one `HOMEBREW_*` variable.
public enum HomebrewSetting: String, CaseIterable, Sendable, Identifiable {
    case noAutoUpdate = "HOMEBREW_NO_AUTO_UPDATE"
    case autoUpdateSeconds = "HOMEBREW_AUTO_UPDATE_SECS"
    case noInstallCleanup = "HOMEBREW_NO_INSTALL_CLEANUP"
    case cleanupMaxAgeDays = "HOMEBREW_CLEANUP_MAX_AGE_DAYS"
    case noEnvHints = "HOMEBREW_NO_ENV_HINTS"
    case caskOptions = "HOMEBREW_CASK_OPTS"
    /// Shown, and respected by the analytics switch, but switched with `brew analytics`.
    case noAnalytics = "HOMEBREW_NO_ANALYTICS"

    public var id: String { rawValue }
    public var key: String { rawValue }

    /// The choices for the auto-update interval, in seconds; brew's default is a day.
    public static let autoUpdateChoices = [300, 3_600, 86_400, 604_800]
    public static let defaultAutoUpdateSeconds = 86_400
    public static let cleanupAgeChoices = [30, 60, 120, 365]
    public static let defaultCleanupAgeDays = 120

    /// The value to write, or nil when `value` is not one this setting takes.
    public func validated(_ value: String) -> String? {
        guard !value.contains(where: \.isNewline) else { return nil }
        switch self {
        case .noAutoUpdate, .noInstallCleanup, .noEnvHints, .noAnalytics: return value == "1" ? value : nil
        case .autoUpdateSeconds, .cleanupMaxAgeDays:
            guard value.range(of: #"^[1-9][0-9]{0,7}$"#, options: .regularExpression) != nil else { return nil }
            return value
        case .caskOptions:
            // Options separated by single spaces, each `--name` or `--name=value` without quotes or shell characters.
            let options = value.split(separator: " ", omittingEmptySubsequences: false)
            guard !options.isEmpty, options.allSatisfy({ $0.range(of: #"^--[a-z][a-z-]*(=[A-Za-z0-9._/@+,:-]+)?$"#, options: .regularExpression) != nil })
            else { return nil }
            return value
        }
    }
}

/// `HOMEBREW_CASK_OPTS`, of which the Configuration section edits only `--appdir`.
public enum HomebrewCaskOptions {
    /// A folder brew can take literally: absolute, no spaces or shell characters.
    public static func isUsableFolder(_ path: String) -> Bool {
        path.range(of: #"^/[A-Za-z0-9._/@+-]*$"#, options: .regularExpression) != nil && !path.contains("..")
    }

    public static func appFolder(in options: String?) -> String? {
        options?.split(separator: " ").first { $0.hasPrefix("--appdir=") }.map { String($0.dropFirst("--appdir=".count)) }
    }

    /// The options with `--appdir` set to `folder` (nil drops it); the other options stay. Nil when none are left.
    public static func setting(appFolder folder: String?, in options: String?) -> String? {
        var parts = (options ?? "").split(separator: " ").map(String.init).filter { !$0.hasPrefix("--appdir=") }
        if let folder { parts.append("--appdir=" + folder) }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}

/// A suggested repair for one `brew doctor` warning.
public enum HomebrewDoctorFix: Equatable, Sendable, Identifiable {
    /// Unlinked kegs: `brew link --formula …`, run in MacPocket like any other change.
    case link([String])
    /// A `brew install` or `brew reinstall` doctor suggested, run in MacPocket like any other change.
    case run(HomebrewOperation)
    /// `xcode-select --install`: opens macOS's own installer for the command line tools.
    case installCommandLineTools
    /// Any other command brew printed: shown to copy, never run by MacPocket (redirection, deletion, settings).
    case command(String)

    public var id: String {
        switch self {
        case .link(let names): "link:" + names.joined(separator: ",")
        case .run(let operation): "run:" + operation.commandLine(brew: "brew")
        case .installCommandLineTools: "clt"
        case .command(let text): "command:" + text
        }
    }

    static let commandWords: Set<String> = ["brew", "sudo", "xcode-select", "softwareupdate", "printf", "echo", "git", "rm",
                                            "chown", "chmod", "export", "eval", "mkdir", "launchctl"]
    /// The kind flags a suggested install may carry; any other option leaves the line to copy.
    static let kindFlags: [String: HomebrewPackageKind] = ["--formula": .formula, "--cask": .cask]

    static func fix(forLine line: String) -> HomebrewDoctorFix? {
        let words = line.split(separator: " ").map(String.init)
        guard let first = words.first, commandWords.contains(first) else { return nil }
        let program = first == "sudo" ? Array(words.dropFirst()) : words
        if program == ["xcode-select", "--install"] { return .installCommandLineTools }
        // brew is never run under sudo; such a line is only shown.
        if first == "brew", let fix = brewRepair(Array(words.dropFirst())) { return fix }
        return .command(line)
    }

    /// `link`, `install` or `reinstall` of checked names with at most a kind flag; anything else is copied.
    private static func brewRepair(_ arguments: [String]) -> HomebrewDoctorFix? {
        guard let subcommand = arguments.first else { return nil }
        let rest = arguments.dropFirst()
        let flags = rest.filter { $0.hasPrefix("-") }, names = rest.filter { !$0.hasPrefix("-") }
        guard flags.count <= 1, flags.allSatisfy({ kindFlags[$0] != nil }), !names.isEmpty, names.allSatisfy(HomebrewNames.isValid) else { return nil }
        let kind = flags.first.flatMap { kindFlags[$0] } ?? .formula
        switch subcommand {
        case "link" where kind == .formula: return .link(Array(names))
        case "install" where names.count == 1: return .run(.install(.init(kind: kind, name: names[0])))
        case "reinstall" where names.count == 1: return .run(.reinstall(.init(kind: kind, name: names[0])))
        default: return nil
        }
    }

    /// `command` to paste in a terminal: a leading `brew` becomes the brew MacPocket found, which a shell's PATH may miss.
    public static func terminalCommand(_ command: String, brew: String) -> String {
        guard command.hasPrefix("brew ") else { return command }
        return HomebrewShellWord.quoted(brew) + command.dropFirst("brew".count)
    }
}

extension HomebrewDoctorReport.Warning {
    /// What can be done about this warning: kegs to link, then the commands brew suggested, each once.
    public var fixes: [HomebrewDoctorFix] {
        let lines = detail.components(separatedBy: .newlines)
        var fixes: [HomebrewDoctorFix] = []
        if title.lowercased().contains("unlinked kegs") {
            let names = lines.filter { $0.hasPrefix("  ") }.map { $0.trimmingCharacters(in: .whitespaces) }.filter(HomebrewNames.isValid)
            if !names.isEmpty { fixes.append(.link(names)) }
        }
        for line in lines where line.hasPrefix("  ") {
            if let fix = HomebrewDoctorFix.fix(forLine: line.trimmingCharacters(in: .whitespaces)), !fixes.contains(fix) { fixes.append(fix) }
        }
        return fixes
    }
}

extension HomebrewParsers {
    /// `brew analytics state`: "… analytics are enabled." or "… are disabled."; nil when brew said neither.
    public static func analyticsEnabled(_ text: String) -> Bool? {
        let lowered = text.lowercased()
        if lowered.contains("analytics are disabled") { return false }
        if lowered.contains("analytics are enabled") { return true }
        return nil
    }

    /// `brew tap`: one `owner/repo` per line.
    public static func taps(_ text: String) -> [String] {
        text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter(HomebrewNames.isTap)
    }
}

extension HomebrewNames {
    /// `owner/repo`, the short form `brew tap` takes for a GitHub repository. Never a URL: MacPocket adds taps only
    /// by that name.
    public static func isTap(_ name: String) -> Bool {
        name.count <= 100 && !name.contains("..")
            && name.range(of: #"^[A-Za-z0-9][A-Za-z0-9_.-]*/[A-Za-z0-9][A-Za-z0-9_.-]*$"#, options: .regularExpression) != nil
    }
}

/// Whether the login shell finds Homebrew's commands before the system's: brew run by MacPocket always does (its
/// `PATH` starts with brew's folder), so `brew doctor` here never warns about it; the shell is checked instead.
public enum HomebrewShellCheck {
    public enum Finding: Equatable, Sendable {
        case fine
        /// Not on the PATH at all.
        case missing
        /// After `/usr/bin`, so a system copy wins where both exist.
        case afterSystem
    }

    public static func finding(brewFolder: String, path: [String]) -> Finding {
        guard let brew = path.firstIndex(of: brewFolder) else { return .missing }
        guard let system = path.firstIndex(of: "/usr/bin") else { return .fine }
        return brew < system ? .fine : .afterSystem
    }

    /// The line Homebrew's installer suggests for the shell's login file, to copy; MacPocket never edits it.
    public static func shellenvLine(brew: String, fish: Bool = false) -> String {
        fish ? HomebrewShellWord.quoted(brew) + " shellenv | source"
            : "eval \"$(" + HomebrewShellWord.quoted(brew) + " shellenv)\""
    }

    /// True when a start-up file sets `XDG_CONFIG_HOME`: brew in that shell then reads its own settings from
    /// `$XDG_CONFIG_HOME/homebrew/brew.env`, not the file MacPocket edits.
    public static func setsXDGConfigHome(_ startupTexts: [String]) -> Bool {
        startupTexts.contains { text in
            text.components(separatedBy: .newlines).contains { line in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                return !trimmed.hasPrefix("#") && trimmed.contains("XDG_CONFIG_HOME=")
            }
        }
    }
}
