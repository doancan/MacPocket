import Foundation

/// A file or folder of the SSH setup whose owner or mode is not what ssh expects.
public struct PermissionIssue: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case sshDirectory, config, knownHosts, privateKey, publicFile
    }

    public enum Problem: Equatable, Sendable {
        /// Others can read or write it; `fixed` is the mode a fix sets.
        case tooOpen(mode: UInt16, fixed: UInt16)
        /// Another user owns it: ssh refuses such a config or key. Only `chown` (as an administrator) fixes it.
        case wrongOwner
    }

    public let url: URL
    public let kind: Kind
    public let problem: Problem

    public var id: String { url.path + "#" + String(describing: problem) }

    public var isFixable: Bool {
        if case .tooOpen = problem { true } else { false }
    }
}

/// Checks the modes and owners ssh cares about, and fixes modes with `chmod` only (nothing is ever deleted,
/// moved or rewritten).
///
/// - `~/.ssh`: owner-only (0700).
/// - Private keys: owner-only (0600); ssh refuses a key others can read. A symlinked key is left alone: what it
///   points at may be outside `~/.ssh`.
/// - `config` and every file its Include lines read: ssh follows links and refuses one that group or others can
///   write, or that a user other than this one or root owns. The check judges the link's target, and a fix
///   changes that target when this user owns it.
/// - `known_hosts` and `.pub` files: not writable by others.
public struct SSHPermissionAudit: Sendable {
    private let sshDirectory: URL
    private let configFile: URL
    private let knownHostsFile: URL
    private let uid: uid_t
    private let includedFiles: [URL]

    private static let publicNames: Set<String> = ["known_hosts", "known_hosts.old", "authorized_keys"]

    public init(sshDirectory: URL, configFile: URL, knownHostsFile: URL, includedFiles: [URL] = [], uid: uid_t = getuid()) {
        self.includedFiles = includedFiles
        self.sshDirectory = sshDirectory
        self.configFile = configFile
        self.knownHostsFile = knownHostsFile
        self.uid = uid
    }

    public func issues() -> [PermissionIssue] {
        var result: [PermissionIssue] = []
        var seen = Set<String>()
        func check(_ url: URL, as kind: PermissionIssue.Kind?) {
            guard seen.insert(url.standardizedFileURL.path).inserted else { return }
            var info = stat()
            guard lstat(url.path, &info) == 0 else { return }
            let type = info.st_mode & S_IFMT
            guard type == S_IFDIR || type == S_IFREG else { return }   // symlinks, sockets: left alone
            guard let kind = kind ?? Self.kind(of: url) else { return }
            if info.st_uid != uid { result.append(PermissionIssue(url: url, kind: kind, problem: .wrongOwner)) }
            let mode = UInt16(info.st_mode & 0o7777)
            if let fixed = Self.fixedMode(mode, for: kind) {
                result.append(PermissionIssue(url: url, kind: kind, problem: .tooOpen(mode: mode, fixed: fixed)))
            }
        }

        /// ssh's own rule for a config file, on the file a link points at.
        func checkConfig(_ url: URL) {
            let target = url.resolvingSymlinksInPath()
            guard seen.insert(target.standardizedFileURL.path).inserted else { return }
            var info = stat()
            guard stat(target.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return }
            if info.st_uid != uid && info.st_uid != 0 { result.append(PermissionIssue(url: target, kind: .config, problem: .wrongOwner)) }
            let mode = UInt16(info.st_mode & 0o7777)
            if let fixed = Self.fixedMode(mode, for: .config) {
                result.append(PermissionIssue(url: target, kind: .config, problem: .tooOpen(mode: mode, fixed: fixed)))
            }
        }

        let configFiles = Set(([configFile] + includedFiles).map(\.standardizedFileURL))
        var info = stat()
        if lstat(sshDirectory.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR {
            check(sshDirectory, as: .sshDirectory)
            let names = (try? FileManager.default.contentsOfDirectory(atPath: sshDirectory.path)) ?? []
            for name in names.sorted() where !name.hasPrefix(".") {
                let url = sshDirectory.appending(path: name)
                if configFiles.contains(url.standardizedFileURL) { continue }
                if url.standardizedFileURL == knownHostsFile.standardizedFileURL { check(url, as: .knownHosts) }
                else { check(url, as: nil) }
            }
        }
        checkConfig(configFile)
        includedFiles.forEach(checkConfig)
        check(knownHostsFile, as: .knownHosts)
        return result
    }

    /// `config`, known_hosts-like names, `.pub` files and private keys (by their header); nil for anything else.
    private static func kind(of url: URL) -> PermissionIssue.Kind? {
        let name = url.lastPathComponent
        if name == "config" { return .config }
        if publicNames.contains(name) || name.hasSuffix(".pub") { return .publicFile }
        guard let head = try? KeyFileInspector.readHead(of: url), KeyFileInspector.isPrivateKeyHeader(head) else { return nil }
        return .privateKey
    }

    /// The mode a fix sets, or nil when `mode` is fine. Owner bits are kept; only others' access is removed.
    static func fixedMode(_ mode: UInt16, for kind: PermissionIssue.Kind) -> UInt16? {
        switch kind {
        case .sshDirectory, .privateKey:
            return mode & 0o077 == 0 ? nil : mode & 0o700
        case .config, .knownHosts, .publicFile:
            return mode & 0o022 == 0 ? nil : mode & ~0o022
        }
    }

    /// Makes one private key owner-only by the same rule as the audit: only others' access goes, so 0400 stays
    /// 0400. The person asked for this key, so a link is followed to the file ssh reads; the file must be a
    /// regular file this user owns. Returns false when the key could not be changed.
    public func restrictPrivateKey(_ url: URL) -> Bool {
        let target = url.resolvingSymlinksInPath()
        var info = stat()
        guard stat(target.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == uid else { return false }
        let mode = UInt16(info.st_mode & 0o7777)
        guard let fixed = Self.fixedMode(mode, for: .privateKey) else { return true }
        return fix([PermissionIssue(url: target, kind: .privateKey, problem: .tooOpen(mode: mode, fixed: fixed))]).isEmpty
    }

    /// Applies `chmod` to the fixable issues, each only if the item is still the same kind of file (not
    /// replaced by a symlink meanwhile) and owned by this user. Returns the issues that could not be fixed.
    @discardableResult
    public func fix(_ issues: [PermissionIssue]) -> [PermissionIssue] {
        issues.filter { issue in
            guard case .tooOpen(_, let fixed) = issue.problem else { return false }
            var info = stat()
            guard lstat(issue.url.path, &info) == 0, info.st_uid == uid else { return true }
            let type = info.st_mode & S_IFMT
            guard type == S_IFREG || type == S_IFDIR else { return true }
            // AT_SYMLINK_NOFOLLOW: should the item have become a symlink since lstat, the link itself changes,
            // never what it points at.
            return fchmodat(AT_FDCWD, issue.url.path, mode_t(fixed), AT_SYMLINK_NOFOLLOW) != 0
        }
    }
}
