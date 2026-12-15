import Darwin
import Foundation
import os
import Synchronization

public enum GitCommandError: Error, Equatable, Sendable, LocalizedError {
    /// No git without a prompt: the command line tools are not installed.
    case gitMissing
    case timedOut
    /// The task waiting for git was cancelled (the page was left); a result of nothing, not a failure to report.
    case cancelled
    case failed(String)
    /// Refused before git started: running git in this repository could start a program it names.
    case refused(SafeGit.Refusal)

    public var errorDescription: String? {
        switch self {
        case .gitMissing: String(localized: "git bulunamadı. Xcode’u ya da komut satırı araçlarını kur.")
        case .timedOut: String(localized: "git zamanında yanıt vermedi.")
        case .cancelled: String(localized: "İşlem durduruldu.")
        case .refused(let refusal): refusal.localizedDescription
        case .failed(let detail): detail.isEmpty ? String(localized: "git bu klasörü okuyamadı.") : detail
        }
    }
}

/// Runs one read-only git command in a repository. `Sendable`: repositories are read in parallel.
public protocol GitRunning: Sendable {
    /// Why git must not run in `repository`, or nil when it may.
    func refusal(for repository: String) async -> SafeGit.Refusal?
    func run(_ arguments: [String], in repository: String, timeout: TimeInterval) async throws(GitCommandError) -> String
    /// False when no git can run without the install prompt: every read would fail the same way.
    var isAvailable: Bool { get }
    /// Who commits in `repository` and whether commits are signed, from the repository's and the user's config.
    func identity(in repository: String, timeout: TimeInterval) async throws(GitCommandError) -> GitIdentity
}

extension GitRunning {
    public var isAvailable: Bool { true }

    public func identity(in repository: String, timeout: TimeInterval) async throws(GitCommandError) -> GitIdentity {
        GitIdentity.parse(try await run(GitIdentity.arguments, in: repository, timeout: timeout))
    }
}

/// The committer email and signing setting a repository's commits get. The email is only shown on screen; it is
/// never logged or stored.
public struct GitIdentity: Equatable, Sendable {
    public var email: String?
    public var signsCommits: Bool

    public init(email: String?, signsCommits: Bool) {
        self.email = email
        self.signsCommits = signsCommits
    }

    /// The only configuration MacPocket reads, both keys in one command. `git config` starts no program.
    static let arguments = ["config", "--null", "--get-regexp", #"^(user\.email|commit\.gpgsign)$"#]

    /// `--null --get-regexp` output: `key\nvalue\0` per entry, the last one of a key winning as it does for git.
    static func parse(_ output: String) -> GitIdentity {
        var email: String?
        var signs = false
        for entry in output.split(separator: "\0", omittingEmptySubsequences: true) {
            let parts = entry.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
            let key = parts[0].lowercased()
            let value = parts.count > 1 ? String(parts[1]) : nil
            switch key {
            case "user.email":
                let trimmed = value?.trimmingCharacters(in: .whitespaces) ?? ""
                email = trimmed.isEmpty ? nil : trimmed
            case "commit.gpgsign":
                signs = isTrue(value)
            default:
                continue
            }
        }
        return GitIdentity(email: email, signsCommits: signs)
    }

    /// git's booleans: a key with no value is true; yes, on, true and non-zero numbers are true.
    static func isTrue(_ value: String?) -> Bool {
        guard let value = value?.trimmingCharacters(in: .whitespaces).lowercased() else { return true }
        if ["true", "yes", "on"].contains(value) { return true }
        if let number = Int(value) { return number != 0 }
        return false
    }
}

/// Read-only git for any feature that looks inside a person's repositories. A repository's own configuration can
/// name programs git starts (clean and smudge filters, hooks, an fsmonitor, a pager, a credential helper), so a
/// repository someone else prepared, cloned or brought on a drive could run code just by being read. `SafeGit`
/// refuses such repositories before git starts, and runs every command with fixed options and a fixed environment.
///
/// The git that ships with Xcode or the command line tools is run directly so a missing install never brings up the
/// "install command line tools" prompt that `/usr/bin/git` shows. No optional locks (the index is never refreshed or
/// written), no hooks, no file system monitor, no pager, no system configuration and no prompts.
public struct SafeGit: GitRunning {
    private let executable: String?

    public init(developerDirectory: String? = SafeGit.selectedDeveloperDirectory()) {
        let candidates = [developerDirectory.map { $0 + "/usr/bin/git" }, "/Library/Developer/CommandLineTools/usr/bin/git",
                          "/opt/homebrew/bin/git", "/usr/local/bin/git"].compactMap { $0 }
        executable = candidates.first(where: FileManager.default.isExecutableFile(atPath:))
    }

    public var isAvailable: Bool { executable != nil }

    /// `xcode-select -p` without running it: the link it reads, or nil.
    public static func selectedDeveloperDirectory() -> String? {
        (try? FileManager.default.destinationOfSymbolicLink(atPath: "/var/db/xcode_select_link"))
            ?? (FileManager.default.fileExists(atPath: "/Applications/Xcode.app/Contents/Developer") ? "/Applications/Xcode.app/Contents/Developer" : nil)
    }

    /// Options that keep a read from writing anything or starting a configured helper. They also cover the user's
    /// global configuration; a repository's own configuration is checked before git starts (`refusal(for:)`).
    static let readOnlyOptions = ["--no-optional-locks", "-c", "core.fsmonitor=false", "-c", "core.untrackedCache=false",
                                  "-c", "core.hooksPath=/dev/null", "-c", "core.pager=cat", "-c", "color.ui=false",
                                  "-c", "submodule.recurse=false", "-c", "protocol.allow=never"]

    /// No system-wide configuration, no prompts, no credential helper and no transport: nothing here talks to a
    /// network or another repository, and nothing may wait for an answer. `GIT_NO_LAZY_FETCH` stops git fetching a
    /// missing object from a promisor remote, which starts the remote's upload-pack command; `GIT_ALLOW_PROTOCOL`,
    /// set and empty, allows no transport at all and, unlike `protocol.allow`, wins over the repository's config.
    static func environment(from inherited: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        var environment = inherited.filter { key, _ in ["HOME", "PATH", "USER", "LOGNAME", "TMPDIR", "LANG", "LC_ALL"].contains(key) }
        environment["GIT_CONFIG_NOSYSTEM"] = "1"
        environment["GIT_TERMINAL_PROMPT"] = "0"
        environment["GIT_ASKPASS"] = "/usr/bin/false"
        environment["SSH_ASKPASS"] = "/usr/bin/false"
        environment["GIT_OPTIONAL_LOCKS"] = "0"
        environment["GIT_PAGER"] = "cat"
        environment["GIT_NO_LAZY_FETCH"] = "1"
        environment["GIT_ALLOW_PROTOCOL"] = ""
        return environment
    }

    /// Runs one command, after `refusal(for:)` allowed the repository. The check is answered from memory while the
    /// repository's config files are unchanged, so it costs a few `stat` calls per command.
    public func run(_ arguments: [String], in repository: String, timeout: TimeInterval) async throws(GitCommandError) -> String {
        let result = try await execute(arguments, in: repository, timeout: timeout)
        guard result.status == 0 else { throw .failed(result.errorOutput.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return result.output
    }

    /// `git config --get-regexp` exits 1 when no key matches, which here means nothing is set, not a failure.
    public func identity(in repository: String, timeout: TimeInterval) async throws(GitCommandError) -> GitIdentity {
        let result = try await execute(GitIdentity.arguments, in: repository, timeout: timeout)
        switch result.status {
        case 0: return GitIdentity.parse(result.output)
        case 1: return GitIdentity(email: nil, signsCommits: false)
        default: throw .failed(result.errorOutput.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    private func execute(_ arguments: [String], in repository: String, timeout: TimeInterval) async throws(GitCommandError) -> BoundedProcess.Result {
        guard let executable else { throw .gitMissing }
        let layout: Layout
        switch await check(repository) {
        case .allowed(let checked): layout = checked
        case .refused(let refusal): throw .refused(refusal)
        }
        let result: BoundedProcess.Result
        do {
            result = try await BoundedProcess.run(executable, Self.commandLine(arguments, in: repository, layout: layout), timeout: timeout,
                                                  environment: Self.environment(for: layout))
        } catch BoundedProcess.Failure.timedOut {
            throw .timedOut
        } catch BoundedProcess.Failure.cancelled {
            throw .cancelled
        } catch is CancellationError {
            throw .cancelled
        } catch {
            throw .failed(error.localizedDescription)
        }
        return result
    }

    /// Why git was not run in a repository.
    public enum Refusal: Equatable, Sendable {
        /// The repository configuration sets keys that make git run a program; the keys are listed.
        case configRunsPrograms([String])
        /// The repository or its git folder belongs to another user.
        case foreignOwner
        /// It lives on a volume that ignores ownership, so who owns it cannot be told.
        case ownershipIgnored
        /// Its git folder or configuration could not be read.
        case unreadableConfig

        public var localizedDescription: String {
            switch self {
            case .configRunsPrograms(let keys):
                String(localized: "Depo ayarları program çalıştırıyor (\(keys.prefix(3).joined(separator: ", "))).")
            case .foreignOwner: String(localized: "Depo başka bir kullanıcıya ait.")
            case .ownershipIgnored: String(localized: "Bu diskte dosya sahipliği yok sayılıyor, depo kimin bilinemiyor.")
            case .unreadableConfig: String(localized: "Deponun git ayarları okunamadı.")
            }
        }
    }

    /// Config keys git reports (section and key lowercased, subsection as written) that make git start a program,
    /// pull in another file that could, or let git fetch from another repository on its own (a promisor remote, whose
    /// upload-pack command runs when an object is missing). Taken from git-config(1): every key whose value is a
    /// command, a program or a helper, even for commands never run here, so a new read never widens what runs.
    /// `(?s)`: a subsection may hold a Unicode line separator, which `.` must match too.
    /// `core.hooksPath` is allowed: many projects set it for their own hooks, the read-only commands run here fire no
    /// hooks, and `-c core.hooksPath=/dev/null` on every command line wins over the repository's value anyway. Hooks
    /// named in config (`hook.<name>.command`) ignore `core.hooksPath`, so those are refused.
    static let rejectedKeyPattern = #"(?s)^("#
        + #"filter\..*|include(if)?\..*|credential\..*|uploadpack\..*|hook\..*|protocol\..*|promisor\..*|pager\..*|sendemail\..*"#
        + #"|core\.(fsmonitor|sshcommand|askpass|editor|pager|gitproxy|alternaterefscommand)|sequence\.editor"#
        + #"|remote\..*\.(uploadpack|receivepack|vcs|promisor)|extensions\.partialclone"#
        + #"|diff\.external|diff\..*\.(textconv|command)|merge\..*\.driver|(diff|merge)tool\..*\.(cmd|path)"#
        + #"|gpg\.(.*\.)?program|gpg\.ssh\.defaultkeycommand|gc\.recentobjectshook|interactive\.difffilter"#
        + #"|trailer\..*\.(cmd|command)|submodule\..*\.update|imap\.tunnel|(man|browser)\..*\.(cmd|path)|guitool\..*\.cmd"#
        + #"|instaweb\..*"#
        + #")$"#

    /// The keys among `names` that make git run a program.
    public static func rejectedKeys(_ names: [String]) -> [String] {
        names.filter { $0.range(of: rejectedKeyPattern, options: [.regularExpression, .caseInsensitive]) != nil }
    }

    /// Checks the repository before any git runs in it: where its git folder is, who owns it and its git folders, the
    /// volumes they are on, and every config file the repository carries (`config`, `config.worktree`, a linked
    /// worktree's shared config and the configs of its submodules). The config files are read by git itself with
    /// includes off, so they are understood exactly as git understands them; anything that cannot be read is refused.
    public func refusal(for repository: String) async -> Refusal? {
        await refusal(for: repository, currentUser: getuid())
    }

    func refusal(for repository: String, currentUser: uid_t) async -> Refusal? {
        guard executable != nil else { return nil }  // `run` reports the missing git.
        if case .refused(let refusal) = await check(repository, currentUser: currentUser) { return refusal }
        return nil
    }

    /// The folders git reads a repository from, settled before git starts and named on every command line, so git
    /// never looks for a repository on its own: left alone, it takes the project folder itself as the git folder when
    /// `.git` is empty, and would read a `config` that was never checked.
    struct Layout: Equatable, Sendable {
        let gitDir: String
        /// The git folder holding the shared config: a linked worktree's main repository, otherwise `gitDir`.
        let commonDir: String
    }

    /// The repository's layout, or nil for one git should not be pointed at: a relative path (git would resolve it
    /// after `-C`), no usable `.git`, or a git folder without its own `config` file.
    static func layout(of repository: String) -> Layout? {
        guard repository.hasPrefix("/"), let gitDir = gitDirectory(repository, strict: true) else { return nil }
        // A `commondir` this check cannot read exactly as git does is refused rather than taken as absent.
        if FileManager.default.fileExists(atPath: gitDir + "/commondir"), pointer(in: gitDir + "/commondir", prefix: "") == nil { return nil }
        let commonDir = commonDirectory(of: gitDir)
        var info = stat()
        guard stat(commonDir + "/config", &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { return nil }
        return Layout(gitDir: gitDir, commonDir: commonDir)
    }

    /// A command's environment: the fixed one, plus the checked shared git folder, so git never reads `commondir`
    /// itself and lands somewhere the check did not look.
    static func environment(for layout: Layout) -> [String: String] {
        environment().merging(["GIT_COMMON_DIR": layout.commonDir]) { _, checked in checked }
    }

    /// A command's full argument list: the read-only options, then the git folder and work tree named outright.
    static func commandLine(_ arguments: [String], in repository: String, layout: Layout) -> [String] {
        readOnlyOptions + ["-C", repository, "--git-dir=" + layout.gitDir, "--work-tree=" + repository] + arguments
    }

    private enum Check {
        case allowed(Layout)
        case refused(Refusal)
    }

    private func check(_ repository: String, currentUser: uid_t = getuid()) async -> Check {
        guard let executable, let layout = Self.layout(of: repository) else { return .refused(.unreadableConfig) }
        if let refusal = await refusal(of: repository, layout: layout, currentUser: currentUser, executable: executable) {
            return .refused(refusal)
        }
        return .allowed(layout)
    }

    private func refusal(of repository: String, layout: Layout, currentUser: uid_t, executable: String) async -> Refusal? {
        let gitDir = layout.gitDir, commonDir = layout.commonDir
        for path in [repository, gitDir, commonDir] {
            var info = stat()
            guard stat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR else { return .unreadableConfig }
            if info.st_uid != currentUser { return .foreignOwner }
            var volume = statfs()
            if statfs(path, &volume) == 0, (volume.f_flags & UInt32(MNT_IGNORE_OWNERSHIP)) != 0 { return .ownershipIgnored }
        }
        let files = Self.configFiles(gitDir: gitDir, commonDir: commonDir)
        let fingerprint = files.map(Self.fileStamp)
        let key = "\(currentUser):\(repository)"
        if let known = Self.verdicts.withLock({ $0[key] }), known.fingerprint == fingerprint { return known.refusal }
        var rejected: Set<String> = []
        for file in files {
            // Not remembered: a config git could not read this time (for example while a cold system is slow to
            // start git) is refused now and checked again on the next read.
            guard let names = await Self.keys(inConfigFile: file, executable: executable) else {
                return .unreadableConfig
            }
            rejected.formUnion(Self.rejectedKeys(names))
        }
        let refusal: Refusal? = rejected.isEmpty ? nil : .configRunsPrograms(rejected.sorted())
        Self.verdicts.withLock { $0[key] = Verdict(fingerprint: fingerprint, refusal: refusal) }
        return refusal
    }

    private struct Verdict: Sendable {
        let fingerprint: [FileStamp]
        let refusal: Refusal?
    }

    private struct FileStamp: Equatable, Sendable {
        let inode: UInt64
        let size: Int64
        let modified: Int
        let modifiedNanoseconds: Int
    }

    /// Verdicts by repository while its config files are unchanged; shared by every `SafeGit`.
    private static let verdicts = Mutex<[String: Verdict]>([:])

    private static func fileStamp(_ path: String) -> FileStamp {
        var info = stat()
        guard stat(path, &info) == 0 else { return FileStamp(inode: 0, size: -1, modified: 0, modifiedNanoseconds: 0) }
        return FileStamp(inode: info.st_ino, size: info.st_size, modified: info.st_mtimespec.tv_sec, modifiedNanoseconds: info.st_mtimespec.tv_nsec)
    }

    /// Submodules can nest; their git folders sit under `modules/` in the common folder.
    static let maximumSubmoduleConfigs = 200

    /// The config files that exist: the repository's own, its worktree's, and every submodule's.
    static func configFiles(gitDir: String, commonDir: String) -> [String] {
        var files: [String] = []
        for directory in Array(Set([gitDir, commonDir])).sorted() {
            files += ["config", "config.worktree"].map { directory + "/" + $0 }
        }
        let modules = URL(filePath: commonDir + "/modules")
        if let enumerator = FileManager.default.enumerator(at: modules, includingPropertiesForKeys: nil) {
            for case let url as URL in enumerator where url.lastPathComponent == "config" || url.lastPathComponent == "config.worktree" {
                files.append(url.path)
                if files.count > maximumSubmoduleConfigs { break }
            }
        }
        return files.filter { FileManager.default.fileExists(atPath: $0) }
    }

    /// The key names git reads from one config file, with includes off, or nil when git cannot read it.
    /// Reading a config file is instant once git has started, but the first start of git on a cold or busy Mac can
    /// take many seconds (the system checks the binary first), so the limit matches a git command's.
    static let configReadTimeout: TimeInterval = 30

    static func keys(inConfigFile file: String, executable: String) async -> [String]? {
        let arguments = ["-C", "/", "config", "--no-includes", "--file", file, "--null", "--name-only", "--list"]
        let result: BoundedProcess.Result
        do {
            result = try await BoundedProcess.run(executable, arguments, timeout: configReadTimeout, environment: environment())
        } catch BoundedProcess.Failure.timedOut {
            logger.error("git config read timed out after \(configReadTimeout, privacy: .public) s: \(file, privacy: .private)")
            return nil
        } catch {
            logger.error("git config read failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
        guard result.status == 0 else {
            logger.error("git config read exited with \(result.status, privacy: .public): \(result.errorOutput, privacy: .private)")
            return nil
        }
        return result.output.split(separator: "\0").map(String.init).filter { !$0.isEmpty }
    }

    private static let logger = Logger(subsystem: "com.doancan.MacPocket", category: "SafeGit")

    /// The repository's git folder: `.git`, or where a linked worktree's `.git` file points. `strict` returns nil
    /// for a `.git` file git would not accept.
    static func gitDirectory(_ repository: String, strict: Bool = false) -> String? {
        let dotGit = repository + "/.git"
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dotGit, isDirectory: &isDirectory) else { return strict ? nil : dotGit }
        if isDirectory.boolValue { return dotGit }
        guard let target = pointer(in: dotGit, prefix: "gitdir: ") else { return strict ? nil : dotGit }
        return resolved(target, relativeTo: repository)
    }

    static func gitDirectory(_ repository: String) -> String { gitDirectory(repository, strict: false) ?? repository + "/.git" }

    /// A linked worktree's git folder names the shared one in `commondir`; otherwise it is its own.
    static func commonDirectory(of gitDir: String) -> String {
        guard let target = pointer(in: gitDir + "/commondir", prefix: "") else { return gitDir }
        return resolved(target, relativeTo: gitDir)
    }

    /// The path a pointer file holds, read the way git reads it: the prefix, then everything up to trailing line
    /// breaks. Spaces are part of the path. Nil for bytes Foundation would read differently from git: a byte order
    /// mark (Foundation drops it, git keeps it as part of the path), a NUL, or text that is not UTF-8.
    private static func pointer(in file: String, prefix: String) -> String? {
        guard let data = FileManager.default.contents(atPath: file), !data.starts(with: [0xEF, 0xBB, 0xBF]), !data.contains(0),
              var text = String(data: data, encoding: .utf8), text.hasPrefix(prefix) else { return nil }
        text.removeFirst(prefix.count)
        while let last = text.unicodeScalars.last, last == "\n" || last == "\r" { text.unicodeScalars.removeLast() }
        return text.isEmpty ? nil : text
    }

    /// Joined as written, not normalized: the kernel resolves `..` after symlinks, the way git's own file access does.
    private static func resolved(_ target: String, relativeTo base: String) -> String {
        target.hasPrefix("/") ? target : base + "/" + target
    }
}
