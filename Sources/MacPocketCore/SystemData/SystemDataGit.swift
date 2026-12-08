import Darwin
import Foundation

/// Runs read-only git commands in repositories MacPocket did not create, without letting them run programs.
///
/// A repository's own config can make git start programs: clean and smudge filters, an fsmonitor hook, a
/// pager, a credential helper, and so on. A project on an external drive or a clone from an unknown source
/// would then run code just by being looked at. So before git runs, the repository's config files are read
/// here and any key that can start a program refuses the call; the repository must belong to the current user
/// on a volume that enforces ownership; and every call turns those features off on the command line as well.
/// A refused or failed call returns nil, so callers fail closed.
public enum SystemDataGit {
    public typealias Runner = @Sendable (_ executable: String, _ arguments: [String]) async -> String?

    static let executable = "/usr/bin/git"
    private static let environmentLauncher = "/usr/bin/env"

    /// Variables from MacPocket's own environment that would point git somewhere else.
    static let clearedVariables = ["GIT_DIR", "GIT_WORK_TREE", "GIT_COMMON_DIR", "GIT_INDEX_FILE", "GIT_OBJECT_DIRECTORY",
                                   "GIT_CONFIG", "GIT_CONFIG_GLOBAL", "GIT_CONFIG_PARAMETERS", "GIT_CONFIG_COUNT",
                                   "GIT_EXEC_PATH", "GIT_CEILING_DIRECTORIES", "GIT_DISCOVERY_ACROSS_FILESYSTEM"]

    /// Keeps the system config out and stops git from asking anyone for anything.
    static let environment = [
        "GIT_CONFIG_NOSYSTEM=1",
        "GIT_TERMINAL_PROMPT=0",
        "GIT_ASKPASS=/usr/bin/false",
        "GIT_OPTIONAL_LOCKS=0",
    ]

    /// Applied to every call, ahead of the repository's own settings.
    static let overrides = [
        "--no-optional-locks",
        "-c", "core.fsmonitor=false",
        "-c", "core.untrackedCache=false",
        "-c", "core.hooksPath=/dev/null",
        "-c", "core.pager=cat",
        "-c", "color.ui=false",
        "-c", "safe.bareRepository=explicit",
        "-c", "protocol.allow=never",
        "-c", "submodule.recurse=false",
    ]

    /// Sections in which every key is refused.
    private static let refusedSections: Set<String> = ["filter", "include", "includeif", "uploadpack", "credential"]
    /// Keys refused in the `core` section.
    private static let refusedCoreKeys: Set<String> = ["fsmonitor", "hookspath", "sshcommand", "askpass", "editor", "pager", "gitproxy"]
    /// Keys refused in any `diff.<driver>` section.
    private static let refusedDiffKeys: Set<String> = ["textconv", "command"]

    /// Runs `git -C directory arguments` when the repository git finds for `directory` passes the checks.
    public static func run(_ arguments: [String], in directory: String, runner: Runner) async -> String? {
        guard let layout = await layout(of: directory, runner: runner),
              let facts = RepositoryFacts.read(layout), isTrusted(facts, user: getuid()) else { return nil }
        return await runner(environmentLauncher, invocation(arguments, in: directory))
    }

    /// True when git may run for `directory`: the repository git finds passes the checks.
    public static func isRunnable(in directory: String, runner: Runner) async -> Bool {
        guard let layout = await layout(of: directory, runner: runner), let facts = RepositoryFacts.read(layout) else { return false }
        return isTrusted(facts, user: getuid())
    }

    /// The `env` arguments of one call: the cleared variables and the environment, then git with the overrides.
    /// `status` never looks into submodules: each one would start its own git with a config not checked here.
    static func invocation(_ arguments: [String], in directory: String) -> [String] {
        var arguments = arguments
        if arguments.first == "status" { arguments.insert("--ignore-submodules=all", at: 1) }
        return clearedVariables.flatMap { ["-u", $0] } + environment + [executable] + overrides + ["-C", directory] + arguments
    }

    /// The folders of the repository git uses for `directory`.
    struct Layout: Equatable {
        let worktree: String
        let gitDirectory: String
        let commonDirectory: String
    }

    /// Asks git itself which repository it would use, so the check reads the config git reads: git skips a
    /// `.git` that is not a repository and keeps looking upward. `rev-parse` reads config but starts nothing.
    static func layout(of directory: String, runner: Runner) async -> Layout? {
        let question = ["rev-parse", "--path-format=absolute", "--show-toplevel", "--absolute-git-dir", "--git-common-dir"]
        return await runner(environmentLauncher, invocation(question, in: directory)).flatMap(parseLayout)
    }

    static func parseLayout(_ output: String) -> Layout? {
        let lines = output.split(separator: "\n", omittingEmptySubsequences: false).map(String.init).filter { !$0.isEmpty }
        guard lines.count == 3, lines.allSatisfy({ $0.hasPrefix("/") && !$0.contains("\0") }) else { return nil }
        return Layout(worktree: lines[0], gitDirectory: lines[1], commonDirectory: lines[2])
    }

    /// What the checks need to know about a repository's files.
    struct RepositoryFacts: Equatable {
        var configs: [String]
        var owners: [uid_t]
        var ownershipIgnored: Bool
    }

    static func isTrusted(_ facts: RepositoryFacts, user: uid_t) -> Bool {
        guard !facts.ownershipIgnored, !facts.owners.isEmpty, facts.owners.allSatisfy({ $0 == user }) else { return false }
        return facts.configs.allSatisfy { unsafeConfigKeys($0)?.isEmpty == true }
    }

    /// The keys of a git config file that can start a program, as `section.key`. Nil when a line cannot be read,
    /// since a line git reads differently could hide such a key.
    static func unsafeConfigKeys(_ text: String) -> [String]? {
        var section: String?
        var refused: [String] = []
        // Git ends a line at "\n" only; other line separators are part of the line.
        for rawLine in text.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false) {
            var scalars = Substring(String(String.UnicodeScalarView(rawLine)))
            if scalars.unicodeScalars.last == "\r" { scalars = scalars.dropLast() }
            var line = scalars.drop { $0 == "\u{FEFF}" }.drop { $0 == " " || $0 == "\t" }
            if line.hasPrefix("[") {
                guard let close = headerEnd(line), let name = sectionName(line[line.index(after: line.startIndex)..<close]) else { return nil }
                section = name
                line = line[line.index(after: close)...].drop { $0 == " " || $0 == "\t" }
            }
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix(";") { continue }
            guard let section, let key = keyName(line) else { return nil }
            if isRefused(section: section, key: key) { refused.append("\(section).\(key)") }
        }
        return refused
    }

    /// The `]` that closes a section header, skipping any inside a quoted subsection the way git does.
    private static func headerEnd(_ line: Substring) -> Substring.Index? {
        var quoted = false, escaped = false
        var index = line.index(after: line.startIndex)
        while index < line.endIndex {
            let character = line[index]
            if escaped { escaped = false } else if quoted && character == "\\" { escaped = true }
            else if character == "\"" { quoted.toggle() } else if character == "]" && !quoted { return index }
            index = line.index(after: index)
        }
        return nil
    }

    private static func isRefused(section: String, key: String) -> Bool {
        if refusedSections.contains(section) { return true }
        if section == "core" { return refusedCoreKeys.contains(key) }
        if section == "diff" { return refusedDiffKeys.contains(key) }
        if section == "merge" { return key == "driver" }
        return false
    }

    /// The lowercased section of a header body: `core`, `diff "x"` or the older `diff.x`.
    private static func sectionName(_ header: Substring) -> String? {
        let name = header.drop { $0 == " " || $0 == "\t" }.prefix { $0.isLetter || $0.isNumber || $0 == "-" }
        guard !name.isEmpty, name.allSatisfy(\.isASCII) else { return nil }
        let rest = header.drop { $0 == " " || $0 == "\t" }.dropFirst(name.count)
        guard rest.isEmpty || rest.first == "." || rest.first == " " || rest.first == "\t" else { return nil }
        return name.lowercased()
    }

    /// The lowercased name of `key = value` or a bare `key`.
    private static func keyName(_ line: Substring) -> String? {
        let name = line.prefix { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        guard let first = name.first, first.isLetter else { return nil }
        let rest = line.dropFirst(name.count).drop { $0 == " " || $0 == "\t" }
        guard rest.isEmpty || rest.first == "=" || rest.first == "#" || rest.first == ";" else { return nil }
        return name.lowercased()
    }
}

// MARK: - Reading the repository

extension SystemDataGit.RepositoryFacts {
    /// Reads the config files and owners of the repository in `layout`. Nil when any of them cannot be read.
    static func read(_ layout: SystemDataGit.Layout) -> Self? {
        let manager = FileManager.default
        let configPaths = Array(Set([layout.commonDirectory + "/config", layout.gitDirectory + "/config.worktree",
                                     layout.commonDirectory + "/config.worktree"])).sorted()
            .filter { manager.fileExists(atPath: $0) }
        var configs: [String] = []
        for path in configPaths {
            guard let data = manager.contents(atPath: path), let text = String(data: data, encoding: .utf8) else { return nil }
            configs.append(text)
        }
        var owners: [uid_t] = []
        for path in [layout.worktree, layout.gitDirectory, layout.commonDirectory] + configPaths {
            var info = stat()
            guard stat(path, &info) == 0 else { return nil }
            owners.append(info.st_uid)
        }
        let ignored = [layout.worktree, layout.commonDirectory].contains { path in
            var info = statfs()
            return statfs(path, &info) != 0 || info.f_flags & UInt32(MNT_IGNORE_OWNERSHIP) != 0
        }
        return Self(configs: configs, owners: owners, ownershipIgnored: ignored)
    }
}
