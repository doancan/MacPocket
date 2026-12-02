import Foundation

/// One private key found in the folder being imported and what importing it will do.
public struct ImportKey: Identifiable, Equatable, Sendable {
    public enum Disposition: Equatable, Sendable {
        /// Copied under its own name.
        case copy
        /// The destination already holds a byte-identical key: nothing to copy, hosts keep the name.
        case alreadyPresent
        /// The name is taken by a different key: copied under `name` instead and the hosts are rewritten.
        case renamed(to: String)
    }

    public let source: URL
    public let publicSource: URL?
    public let disposition: Disposition
    public var id: String { source.path }
    public var name: String { source.lastPathComponent }
}

/// A host block that will be added to the active configuration.
public struct ImportHost: Identifiable, Equatable, Sendable {
    public let draft: HostDraft
    public let group: String?
    /// The file it came from when it is not the root config (an `Include`d file); it is flattened on import.
    public let origin: URL?
    public var id: String { draft.patterns.joined(separator: " ") }
}

/// What importing a folder or config file would do, computed without touching anything.
public struct SSHImportPlan: Equatable, Sendable {
    public var hosts: [ImportHost] = []
    public var skippedHosts: [String] = []
    public var keys: [ImportKey] = []
    /// Things the user should know: unreadable files, Match blocks, settings a merge leaves out.
    public var warnings: [ImportWarning] = []
    /// The source config's whole text, when it becomes the configuration as is: the destination has no
    /// configuration yet (a restore onto a new Mac), the source has no Include and no key was renamed. Global
    /// settings, `Host *` and Match blocks then come along; otherwise only `hosts` are added.
    public var configReplacement: String?
    /// Files the replaced config `Include`s from inside the source folder, as paths relative to it (for example
    /// `conf.d/work`); copied to the same place under `~/.ssh` so the Include lines keep working.
    public var includeFiles: [String] = []
    /// known_hosts lines of the source that the destination's known_hosts lacks (appended, never replacing).
    public var knownHostsToAdd: [String] = []
    /// Source known_hosts lines whose host has a different key of the same type in the destination; added only
    /// when the user chooses to.
    public var knownHostsConflicts: [KnownHostsConflict] = []
    public let sourceConfig: URL?
    public let sourceDirectory: URL

    public var isEmpty: Bool {
        hosts.isEmpty && configReplacement == nil && knownHostsToAdd.isEmpty && knownHostsConflicts.isEmpty
            && keys.allSatisfy { $0.disposition == .alreadyPresent }
    }
}

public enum ImportWarning: Equatable, Sendable {
    case noConfigFound
    case unreadable(String)
    case notUTF8(String)
    case matchBlocksSkipped(Int)
    /// Global settings and wildcard `Host` blocks of the source that a merge does not bring (count of lines and
    /// blocks).
    case settingsSkipped(Int)
    case missingKey(host: String, path: String)
}

public struct ImportResult: Equatable, Sendable {
    public var copiedKeys: [String] = []
    public var addedHosts: [String] = []
}

/// Brings hosts, keys and known_hosts entries from another Mac's `~/.ssh` (or a backup of it, or any config
/// file) into this one. Planning only reads; applying copies keys with the permissions ssh requires,
/// never overwrites an existing file, and leaves the host edits to the caller so they go through the normal
/// diff, validation and backup of a save.
public struct SSHImporter: Sendable {
    private let home: URL
    private let destination: URL
    private let knownHostsFile: URL

    /// - Parameters:
    ///   - home: the user's home; `~` in imported IdentityFile values resolves here.
    ///   - destination: the directory keys are copied into (`~/.ssh`).
    ///   - knownHostsFile: the known_hosts file entries are added to; `destination/known_hosts` when nil.
    public init(home: URL, destination: URL, knownHostsFile: URL? = nil) {
        self.home = home
        self.destination = destination
        self.knownHostsFile = knownHostsFile ?? destination.appending(path: "known_hosts")
    }

    // MARK: Planning

    /// - Parameters:
    ///   - source: a folder (a copy of `.ssh`) or a config file.
    ///   - document: the active configuration; aliases it or its `Include`s already define are skipped.
    ///   - existingAliases: aliases from the active configuration's included files.
    public func plan(source: URL, into document: ConfigDocument, existingAliases: Set<String> = []) -> SSHImportPlan {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        fm.fileExists(atPath: source.path, isDirectory: &isDirectory)
        let directory = isDirectory.boolValue ? source : source.deletingLastPathComponent()
        // A single known_hosts file (for example a backup of it) is recognized by its content, whatever its name.
        let sourceIsKnownHosts = !isDirectory.boolValue && Self.looksLikeKnownHosts(source)
        let configFile: URL? = isDirectory.boolValue ? Self.configFile(in: directory) : (sourceIsKnownHosts ? nil : source)
        var plan = SSHImportPlan(sourceConfig: configFile, sourceDirectory: directory)
        var warnings: [ImportWarning] = []

        // Keys first: hosts are rewritten against what the key plan decided.
        plan.keys = discoverKeys(in: directory, warnings: &warnings)

        let known = Set(document.hosts.flatMap(\.patterns)).union(existingAliases)
        var seen = Set<String>()
        if let configFile {
            switch Self.readText(configFile) {
            case .success(let text):
                let root = ConfigDocument(parsing: text)
                let resolver = IncludeResolver(homeDirectory: home, relativeBase: directory)
                var entries = root.hosts.map { SourceHost(entry: $0, group: root.group(ofHostAt: $0.headerLine), origin: nil) }
                for included in resolver.includedHosts(of: root, rootFile: configFile) {
                    entries.append(SourceHost(entry: included.entry, group: nil, origin: included.file))
                }
                warnings.append(contentsOf: Self.matchWarning(root))
                for source in entries where !source.entry.isPattern {
                    let (entry, group, origin) = (source.entry, source.group, source.origin)
                    let alias = entry.patterns.joined(separator: " ")
                    guard !known.contains(entry.alias), seen.insert(alias).inserted else {
                        plan.skippedHosts.append(alias)
                        continue
                    }
                    let draft = HostDraft(patterns: entry.patterns, directives: rewrittenDirectives(of: entry, keys: plan.keys, warnings: &warnings))
                    plan.hosts.append(ImportHost(draft: draft, group: group, origin: origin))
                }
                // The file is taken as is only when nothing in it needs rewriting: no key was renamed and every
                // IdentityFile already names the copy (an absolute path from another account would not).
                let destinationIsEmpty = document.render().trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                var ignored: [ImportWarning] = []
                let pathsHold = entries.allSatisfy { source in
                    rewrittenDirectives(of: source.entry, keys: plan.keys, warnings: &ignored).map(\.value) == source.entry.directives.map(\.value)
                }
                if destinationIsEmpty && pathsHold, let files = restorableIncludeFiles(of: root, in: directory) {
                    plan.configReplacement = text
                    plan.includeFiles = files
                } else {
                    let skipped = root.globalDirectives.count + root.hosts.filter(\.isPattern).count
                    if skipped > 0 { warnings.append(.settingsSkipped(skipped)) }
                }
            case .failure(.unreadable):
                warnings.append(.unreadable(configFile.path))
            case .failure(.notUTF8):
                warnings.append(.notUTF8(configFile.path))
            }
        } else if plan.keys.isEmpty && !sourceIsKnownHosts {
            warnings.append(.noConfigFound)
        }
        let knownHostsSource = sourceIsKnownHosts ? source : directory.appending(path: "known_hosts")
        (plan.knownHostsToAdd, plan.knownHostsConflicts) = knownHostsMerge(from: knownHostsSource, warnings: &warnings)
        plan.warnings = warnings
        return plan
    }

    /// known_hosts lines and no Host blocks.
    static func looksLikeKnownHosts(_ url: URL) -> Bool {
        guard case .success(let text) = readText(url) else { return false }
        return !KnownHostsDocument(parsing: text).entries.isEmpty && ConfigDocument(parsing: text).hosts.isEmpty
    }

    static func configFile(in directory: URL) -> URL? {
        for name in ["config", "ssh_config", "config.txt"] {
            let url = directory.appending(path: name)
            if (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true { return url }
        }
        let nested = directory.appending(path: ".ssh/config")
        if (try? nested.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true { return nested }
        return nil
    }

    private struct SourceHost {
        let entry: HostEntry
        let group: String?
        let origin: URL?
    }

    private enum ReadFailure: Error { case unreadable, notUTF8 }

    private static func readText(_ url: URL) -> Result<String, ReadFailure> {
        guard let data = try? RegularFile.read(url, limit: 4 << 20) else { return .failure(.unreadable) }
        guard let text = String(validating: data, as: UTF8.self) else { return .failure(.notUTF8) }
        return .success(text)
    }

    private static func matchWarning(_ document: ConfigDocument) -> [ImportWarning] {
        document.matches.isEmpty ? [] : [.matchBlocksSkipped(document.matches.count)]
    }

    /// The files the Includes of `root` name inside `directory`, relative to it, when every one of them can be put
    /// at the same place under the destination: Include paths are relative or `~/.ssh/…`, and no destination
    /// file with that name differs (nothing is ever overwritten). nil otherwise: the hosts are merged instead.
    private func restorableIncludeFiles(of root: ConfigDocument, in directory: URL) -> [String]? {
        let resolver = IncludeResolver(homeDirectory: home, relativeBase: directory)
        let base = directory.standardizedFileURL.path + "/"
        var files: [String] = []
        for include in root.includes {
            for pattern in include.paths {
                let relative: String
                if pattern.hasPrefix("~/.ssh/") { relative = String(pattern.dropFirst("~/.ssh/".count)) }
                else if pattern.hasPrefix("/") || pattern.hasPrefix("~") { return nil }
                else { relative = pattern }
                for file in resolver.resolvedFiles(for: relative) {
                    let path = file.standardizedFileURL.path
                    guard path.hasPrefix(base) else { return nil }
                    let name = String(path.dropFirst(base.count))
                    let target = destination.appending(path: name)
                    if FileManager.default.fileExists(atPath: target.path) {
                        guard let ours = try? RegularFile.read(target, limit: nil), let theirs = try? RegularFile.read(file, limit: nil),
                              ours == theirs else { return nil }
                        continue
                    }
                    if !files.contains(name) { files.append(name) }
                }
            }
        }
        return files
    }

    /// Lines of the source's known_hosts the destination lacks, split into additions and conflicts; none when
    /// the source has no known_hosts.
    private func knownHostsMerge(from source: URL, warnings: inout [ImportWarning]) -> ([String], [KnownHostsConflict]) {
        guard FileManager.default.fileExists(atPath: source.path) else { return ([], []) }
        let theirs: String
        switch Self.readText(source) {
        case .success(let text): theirs = text
        case .failure(.unreadable): warnings.append(.unreadable(source.path)); return ([], [])
        case .failure(.notUTF8): warnings.append(.notUTF8(source.path)); return ([], [])
        }
        let ours: String
        if FileManager.default.fileExists(atPath: knownHostsFile.path) {
            guard case .success(let text) = Self.readText(knownHostsFile) else {
                warnings.append(.unreadable(knownHostsFile.path))
                return ([], [])
            }
            ours = text
        } else {
            ours = ""
        }
        return KnownHostsMerge.plan(from: theirs, into: ours)
    }

    private func discoverKeys(in directory: URL, warnings: inout [ImportWarning]) -> [ImportKey] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: directory.path) else { return [] }
        let visible = names.filter { !$0.hasPrefix(".") }.sorted()
        let set = Set(visible)
        var keys: [ImportKey] = []
        var taken = Set<String>()
        for name in visible where !name.hasSuffix(".pub") && !Self.nonKeyNames.contains(name) {
            let url = directory.appending(path: name)
            guard let head = try? KeyFileInspector.readHead(of: url), KeyFileInspector.isPrivateKeyHeader(head) else { continue }
            let publicURL = set.contains(name + ".pub") ? directory.appending(path: name + ".pub") : nil
            let disposition = disposition(for: url, name: name, taken: &taken)
            keys.append(ImportKey(source: url, publicSource: publicURL, disposition: disposition))
        }
        return keys
    }

    private static let nonKeyNames: Set<String> = ["config", "known_hosts", "authorized_keys", "environment"]

    private func disposition(for source: URL, name: String, taken: inout Set<String>) -> ImportKey.Disposition {
        let fm = FileManager.default
        let target = destination.appending(path: name)
        if fm.fileExists(atPath: target.path) {
            if let a = try? RegularFile.read(source, limit: nil), let b = try? RegularFile.read(target, limit: nil), a == b {
                taken.insert(name)
                return .alreadyPresent
            }
            var candidate = 2
            var alternative = "\(name)_\(candidate)"
            while fm.fileExists(atPath: destination.appending(path: alternative).path)
                    || fm.fileExists(atPath: destination.appending(path: alternative + ".pub").path) || taken.contains(alternative) {
                candidate += 1
                alternative = "\(name)_\(candidate)"
            }
            taken.insert(alternative)
            return .renamed(to: alternative)
        }
        if taken.contains(name) { return .alreadyPresent }
        taken.insert(name)
        return .copy
    }

    /// IdentityFile values that name an imported key are pointed at the copy in the destination; values that
    /// name nothing we have are kept and reported.
    private func rewrittenDirectives(of entry: HostEntry, keys: [ImportKey], warnings: inout [ImportWarning]) -> [DraftDirective] {
        let byName = Dictionary(keys.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        return entry.directives.map { directive in
            guard directive.key.asciiLowercased == "identityfile" else { return DraftDirective(key: directive.key, value: directive.value) }
            let name = (directive.value as NSString).lastPathComponent
            guard let key = byName[name] else {
                if !FileManager.default.fileExists(atPath: expand(directive.value).path) {
                    warnings.append(.missingKey(host: entry.alias, path: directive.value))
                }
                return DraftDirective(key: directive.key, value: directive.value)
            }
            let finalName: String
            if case .renamed(let to) = key.disposition { finalName = to } else { finalName = name }
            return DraftDirective(key: directive.key, value: displayPath(destination.appending(path: finalName)))
        }
    }

    private func expand(_ value: String) -> URL {
        KeyUsage.resolve(value, home: home) ?? URL(filePath: value)
    }

    private func displayPath(_ url: URL) -> String {
        let path = url.standardizedFileURL.path
        let base = home.standardizedFileURL.path
        return path.hasPrefix(base + "/") ? "~" + path.dropFirst(base.count) : path
    }

    // MARK: Applying

    /// Copies the keys of `plan`. Throws on the first failure; keys already copied stay (they are inert files).
    public func copyKeys(of plan: SSHImportPlan) throws -> [String] {
        let fm = FileManager.default
        if !fm.fileExists(atPath: destination.path) {
            try fm.createDirectory(at: destination, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        var copied: [String] = []
        for key in plan.keys {
            let name: String
            switch key.disposition {
            case .alreadyPresent: continue
            case .copy: name = key.name
            case .renamed(let to): name = to
            }
            let target = destination.appending(path: name)
            try write(source: key.source, to: target, mode: 0o600)
            if let pub = key.publicSource {
                let publicTarget = destination.appending(path: name + ".pub")
                if !fm.fileExists(atPath: publicTarget.path) { try write(source: pub, to: publicTarget, mode: 0o644) }
            }
            copied.append(name)
        }
        return copied
    }

    /// Copies the Include files of a replaced config (`includeFiles`) to the same relative place under the
    /// destination: folders 0700, files 0600, never replacing anything. Returns the paths copied.
    public func copyIncludeFiles(of plan: SSHImportPlan) throws -> [String] {
        let fm = FileManager.default
        var copied: [String] = []
        for name in plan.includeFiles {
            let target = destination.appending(path: name)
            if fm.fileExists(atPath: target.path) { continue }
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true,
                                   attributes: [.posixPermissions: 0o700])
            try write(source: plan.sourceDirectory.appending(path: name), to: target, mode: 0o600)
            copied.append(name)
        }
        return copied
    }

    /// Creates `target` exclusively (never replaces) with the final mode from the start, so a private key is
    /// never readable by others, even for a moment.
    private func write(source: URL, to target: URL, mode: mode_t) throws {
        let data = try RegularFile.read(source, limit: nil)
        let fd = open(target.path, O_WRONLY | O_CREAT | O_EXCL, mode)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do {
            try handle.write(contentsOf: data)
            try handle.synchronize()
        } catch {
            try? FileManager.default.removeItem(at: target)
            throw error
        }
    }

    /// Adds the planned hosts (and their groups) to `document`; returns the aliases added.
    @discardableResult
    public static func addHosts(of plan: SSHImportPlan, to document: inout ConfigDocument) throws -> [String] {
        var added: [String] = []
        for host in plan.hosts {
            let header = try document.addHost(host.draft)
            if let group = host.group, !group.isEmpty { try document.setGroup(ofHostAt: header, to: group) }
            added.append(host.id)
        }
        return added
    }
}
