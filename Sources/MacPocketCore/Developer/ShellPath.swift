import Foundation

/// The PATH a new login shell would build, worked out from files without running anything: macOS's `path_helper`
/// lists (`/etc/paths`, `/etc/paths.d`) and the person's start-up files, read as text. MacPocket never runs those
/// files; a line whose effect cannot be read from its text is listed instead of guessed.
public enum ShellPath {
    /// Where an entry came from.
    public enum Source: Equatable, Sendable {
        /// macOS's own list, read by `path_helper` (`/etc/paths` or a file in `/etc/paths.d`).
        case system(file: String)
        /// A start-up file of the person's shell (`~/.zshrc`), with its line number.
        case shellFile(file: String, line: Int)
    }

    public struct Entry: Equatable, Sendable, Identifiable {
        /// Position in the PATH, from 0.
        public let index: Int
        public let path: String
        public let source: Source
        /// The folder exists.
        public let exists: Bool
        /// The position of the same folder earlier in the PATH; a repeat changes nothing and only slows lookups.
        public let duplicateOf: Int?
        public var id: Int { index }
    }

    /// A start-up line that changes PATH, or may, in a way only running it would tell.
    public struct UnreadLine: Equatable, Sendable, Identifiable {
        public let file: String
        public let line: Int
        public let text: String
        public var id: String { "\(file):\(line)" }
    }

    public struct Analysis: Equatable, Sendable {
        public let shell: Shell
        public let entries: [Entry]
        public let unread: [UnreadLine]
        /// Start-up files that exist but could not be read.
        public let unreadableFiles: [String]

        public var duplicates: [Entry] { entries.filter { $0.duplicateOf != nil } }
        public var missing: [Entry] { entries.filter { !$0.exists } }
    }

    /// The shells whose start-up order is known; any other shell is read like zsh, the macOS default.
    public enum Shell: String, Equatable, Sendable {
        case zsh, bash, fish

        public init(loginShell: String?) {
            let name = loginShell.map { ($0 as NSString).lastPathComponent } ?? "zsh"
            self = Shell(rawValue: name) ?? .zsh
        }

        /// Files read before `path_helper` runs (zsh reads `~/.zshenv` first, `/etc/zprofile` then runs it), and after.
        var filesBeforeSystem: [String] { self == .zsh ? [".zshenv"] : [] }
        /// Each group is read in turn, and only its first file that exists: a bash login shell (Terminal opens one)
        /// reads the first of `.bash_profile`, `.bash_login` and `.profile`, and `.bashrc` only when that file sources it.
        var filesAfterSystem: [[String]] {
            switch self {
            case .zsh: [[".zprofile"], [".zshrc"], [".zlogin"]]
            case .bash: [[".bash_profile", ".bash_login", ".profile"]]
            case .fish: [[".config/fish/config.fish"]]
            }
        }
    }

    /// What the analysis reads from the machine; the live one is `ShellPathFiles.live`.
    public struct Files: Sendable {
        /// Text of a file, nil when it does not exist; throws when it exists but cannot be read.
        public var read: @Sendable (String) throws -> String?
        public var directoryContents: @Sendable (String) -> [String]
        public var isDirectory: @Sendable (String) -> Bool

        public init(read: @escaping @Sendable (String) throws -> String?, directoryContents: @escaping @Sendable (String) -> [String],
                    isDirectory: @escaping @Sendable (String) -> Bool) {
            self.read = read
            self.directoryContents = directoryContents
            self.isDirectory = isDirectory
        }

        public static let live = Files(
            read: { path in try ConfigFile.read(URL(fileURLWithPath: path)) },
            directoryContents: { (try? FileManager.default.contentsOfDirectory(atPath: $0)) ?? [] },
            isDirectory: { path in
                var isDirectory: ObjCBool = false
                return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
            })
    }

    /// Builds the PATH in start-up order: the files zsh reads before `path_helper`, then `path_helper` (system folders
    /// first, earlier entries after them), then the remaining start-up files.
    public static func analyze(home: String, shell: Shell, files: Files = .live) -> Analysis {
        var builder = Builder(home: home)
        var unreadable: [String] = []
        /// True when the file exists, read or not.
        @discardableResult
        func apply(_ name: String) -> Bool {
            let label = "~/" + name
            do {
                guard let text = try files.read(home + "/" + name) else { return false }
                builder.apply(text, file: label)
            } catch {
                unreadable.append(label)
            }
            return true
        }
        shell.filesBeforeSystem.forEach { apply($0) }
        let system = systemFolders(files: files)
        unreadable += system.unreadable
        builder.applyPathHelper(system.folders)
        for group in shell.filesAfterSystem {
            _ = group.first { apply($0) }
        }
        let entries = builder.items.enumerated().map { index, item in
            Entry(index: index, path: item.path, source: item.source, exists: files.isDirectory(item.path),
                  duplicateOf: builder.items.prefix(index).firstIndex { normalized($0.path) == normalized(item.path) })
        }
        return Analysis(shell: shell, entries: entries, unread: builder.unread, unreadableFiles: unreadable)
    }

    /// `path_helper`'s list: `/etc/paths`, then every file in `/etc/paths.d` in name order, one folder per line.
    /// Files that exist but cannot be read are returned apart, so the page can name them.
    static func systemFolders(files: Files) -> (folders: [(path: String, file: String)], unreadable: [String]) {
        let sources = ["/etc/paths"] + files.directoryContents("/etc/paths.d").sorted().map { "/etc/paths.d/" + $0 }
        var unreadable: [String] = []
        let folders = sources.flatMap { file -> [(path: String, file: String)] in
            let text: String?
            do {
                text = try files.read(file)
            } catch {
                unreadable.append(file)
                return []
            }
            guard let text else { return [] }
            return text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && !$0.hasPrefix("#") }.map { ($0, file) }
        }
        return (folders, unreadable)
    }

    /// A folder compared without a trailing slash.
    static func normalized(_ path: String) -> String {
        path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    /// Applies start-up lines to a PATH being built.
    struct Builder {
        struct Item: Equatable {
            let path: String
            let source: Source
        }

        let home: String
        private(set) var items: [Item] = []
        private(set) var unread: [UnreadLine] = []

        init(home: String) { self.home = home }

        /// `path_helper` puts the system folders first and keeps the earlier entries after them, without repeats.
        mutating func applyPathHelper(_ folders: [(path: String, file: String)]) {
            var seen = Set<String>()
            var result: [Item] = []
            for folder in folders where seen.insert(normalized(folder.path)).inserted {
                result.append(Item(path: folder.path, source: .system(file: folder.file)))
            }
            for item in items where seen.insert(normalized(item.path)).inserted { result.append(item) }
            items = result
        }

        mutating func apply(_ text: String, file: String) {
            for (offset, rawLine) in text.components(separatedBy: "\n").enumerated() {
                let line = rawLine.trimmingCharacters(in: .whitespaces)
                guard !line.isEmpty, !line.hasPrefix("#") else { continue }
                let source = Source.shellFile(file: file, line: offset + 1)
                switch ShellPathLine.parse(line, home: home) {
                case .none:
                    continue
                case .change(let change):
                    apply(change, source: source)
                case .unreadable:
                    unread.append(UnreadLine(file: file, line: offset + 1, text: String(line.prefix(160))))
                }
            }
        }

        private mutating func apply(_ change: ShellPathLine.Change, source: Source) {
            switch change {
            case .set(let before, let keepsExisting, let after):
                let wrap = { (paths: [String]) in paths.map { Item(path: $0, source: source) } }
                items = wrap(before) + (keepsExisting ? items : []) + wrap(after)
            }
        }
    }
}

/// How one start-up line changes PATH.
enum ShellPathLine: Equatable {
    enum Change: Equatable {
        /// PATH becomes `before`, the existing PATH when `keepsExisting`, then `after`.
        case set(before: [String], keepsExisting: Bool, after: [String])
    }

    /// The line does not touch PATH.
    case none
    case change(Change)
    /// It may change PATH, but only running it would tell how.
    case unreadable

    /// Tool set-ups whose PATH effect is fixed: the folders they put first.
    static func knownSetup(_ line: String, home: String) -> [String]? {
        guard line.hasPrefix("eval") || line.hasPrefix("source ") || line.hasPrefix(". ") else { return nil }
        if line.contains("brew shellenv") {
            let prefix = line.contains("/usr/local/") ? "/usr/local" : "/opt/homebrew"
            return [prefix + "/bin", prefix + "/sbin"]
        }
        if line.contains("pyenv init") { return [home + "/.pyenv/shims"] }
        if line.contains("rbenv init") { return [home + "/.rbenv/shims"] }
        if line.contains("asdf.sh") { return [home + "/.asdf/shims"] }
        return nil
    }

    static func parse(_ line: String, home: String) -> ShellPathLine {
        if let setup = knownSetup(line, home: home) { return .change(.set(before: setup, keepsExisting: true, after: [])) }
        if let assignment = assignmentValue(line) { return parseValue(assignment, home: home) }
        if let zsh = zshArray(line, home: home) { return zsh }
        if let fish = fishPath(line, home: home) { return fish }
        // Anything else that names PATH, or runs another file or command whose output is evaluated, could change it.
        let mentionsPath = line.range(of: #"\bPATH\b|\bpath\+?="#, options: .regularExpression) != nil
        let runsSomething = line.hasPrefix("eval") || line.hasPrefix("source ") || line.hasPrefix(". ")
        return mentionsPath || runsSomething ? .unreadable : .none
    }

    /// The value of `PATH=…` or `export PATH=…`, quotes kept.
    static func assignmentValue(_ line: String) -> Substring? {
        var rest = Substring(line)
        if rest.hasPrefix("export ") { rest = rest.dropFirst("export ".count).drop { $0 == " " } }
        guard rest.hasPrefix("PATH=") else { return nil }
        return rest.dropFirst("PATH=".count)
    }

    /// `A:$PATH:B` with `$HOME`, `${HOME}` and `~` resolved; any other expansion makes the line unreadable.
    static func parseValue(_ value: Substring, home: String) -> ShellPathLine {
        var text = String(value).trimmingCharacters(in: .whitespaces)
        // `export PATH="…"  # comment` and a trailing `;`.
        if let comment = text.range(of: " #") { text = String(text[..<comment.lowerBound]) }
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: " ;"))
        if text.count >= 2, let first = text.first, first == text.last, first == "\"" || first == "'" {
            text = String(text.dropFirst().dropLast())
        }
        guard !text.contains("\"") && !text.contains("'") && !text.contains("`") && !text.contains(" ") else { return .unreadable }
        var before: [String] = [], after: [String] = []
        var keepsExisting = false
        for part in text.split(separator: ":", omittingEmptySubsequences: true).map(String.init) {
            if part == "$PATH" || part == "${PATH}" {
                guard !keepsExisting else { return .unreadable }
                keepsExisting = true
                continue
            }
            guard let folder = expandHome(part, home: home) else { return .unreadable }
            if keepsExisting { after.append(folder) } else { before.append(folder) }
        }
        return .change(.set(before: before, keepsExisting: keepsExisting, after: after))
    }

    /// zsh's array form: `path=(A $path B)` and `path+=(A)`.
    static func zshArray(_ line: String, home: String) -> ShellPathLine? {
        let appending = line.hasPrefix("path+=(")
        guard appending || line.hasPrefix("path=(") || line.hasPrefix("export path=(") else { return nil }
        guard let open = line.firstIndex(of: "("), let close = line.lastIndex(of: ")"), open < close else { return .unreadable }
        let words = line[line.index(after: open)..<close].split(whereSeparator: \.isWhitespace).map { word in
            String(word).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        }
        var before: [String] = [], after: [String] = []
        var keepsExisting = appending
        for word in words {
            if word == "$path" || word == "${path[@]}" {
                guard !keepsExisting else { return .unreadable }
                keepsExisting = true
                continue
            }
            guard let folder = expandHome(word, home: home) else { return .unreadable }
            if keepsExisting { after.append(folder) } else { before.append(folder) }
        }
        return .change(.set(before: before, keepsExisting: keepsExisting, after: after))
    }

    /// fish: `fish_add_path A` (puts A first) and `set -gx PATH A $PATH`.
    static func fishPath(_ line: String, home: String) -> ShellPathLine? {
        let words = line.split(whereSeparator: \.isWhitespace).map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: "\"'")) }
        guard let command = words.first else { return nil }
        if command == "fish_add_path" {
            let folders = words.dropFirst().filter { !$0.hasPrefix("-") }
            guard !folders.isEmpty, !words.contains("--append") && !words.contains("-a") else { return .unreadable }
            let expanded = folders.compactMap { expandHome($0, home: home) }
            return expanded.count == folders.count ? .change(.set(before: expanded, keepsExisting: true, after: [])) : .unreadable
        }
        guard command == "set", let nameIndex = words.dropFirst().firstIndex(where: { !$0.hasPrefix("-") }), words[nameIndex] == "PATH" else {
            return nil
        }
        var before: [String] = [], after: [String] = []
        var keepsExisting = false
        for word in words[(nameIndex + 1)...] {
            if word == "$PATH" {
                guard !keepsExisting else { return .unreadable }
                keepsExisting = true
                continue
            }
            guard let folder = expandHome(word, home: home) else { return .unreadable }
            if keepsExisting { after.append(folder) } else { before.append(folder) }
        }
        return .change(.set(before: before, keepsExisting: keepsExisting, after: after))
    }

    /// `~`, `$HOME` and `${HOME}` resolved; nil when anything else would need the shell.
    static func expandHome(_ word: String, home: String) -> String? {
        var text = word
        if text == "~" { text = home } else if text.hasPrefix("~/") { text = home + text.dropFirst() }
        text = text.replacingOccurrences(of: "${HOME}", with: home).replacingOccurrences(of: "$HOME", with: home)
        guard !text.contains("$"), !text.contains("`"), !text.isEmpty else { return nil }
        return text
    }
}
