import Foundation

public enum GitCommandError: Error, Equatable, Sendable, LocalizedError {
    /// No git without a prompt: the command line tools are not installed.
    case gitMissing
    case timedOut
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .gitMissing: String(localized: "git bulunamadı. Xcode’u ya da komut satırı araçlarını kur.")
        case .timedOut: String(localized: "git zamanında yanıt vermedi.")
        case .failed(let detail): detail.isEmpty ? String(localized: "git bu klasörü okuyamadı.") : detail
        }
    }
}

/// Runs one read-only git command in a repository. `Sendable`: repositories are read in parallel.
public protocol GitRunning: Sendable {
    func run(_ arguments: [String], in repository: String, timeout: TimeInterval) async throws(GitCommandError) -> String
}

/// The git that ships with Xcode or the command line tools, run directly so a missing install never brings up the
/// "install command line tools" prompt that `/usr/bin/git` shows. Every call is read-only: no optional locks (the
/// index is never refreshed or written), no file system monitor hook, and no pager.
public struct SystemGit: GitRunning {
    private let executable: String?

    public init(developerDirectory: String? = SystemGit.selectedDeveloperDirectory()) {
        let candidates = [developerDirectory.map { $0 + "/usr/bin/git" }, "/Library/Developer/CommandLineTools/usr/bin/git",
                          "/opt/homebrew/bin/git", "/usr/local/bin/git"].compactMap { $0 }
        executable = candidates.first(where: FileManager.default.isExecutableFile(atPath:))
    }

    /// `xcode-select -p` without running it: the link it reads, or nil.
    public static func selectedDeveloperDirectory() -> String? {
        (try? FileManager.default.destinationOfSymbolicLink(atPath: "/var/db/xcode_select_link"))
            ?? (FileManager.default.fileExists(atPath: "/Applications/Xcode.app/Contents/Developer") ? "/Applications/Xcode.app/Contents/Developer" : nil)
    }

    /// Options that keep a status read from writing anything or starting a configured helper.
    static let readOnlyOptions = ["--no-optional-locks", "-c", "core.fsmonitor=false", "-c", "core.untrackedCache=false",
                                  "-c", "core.pager=cat", "-c", "color.ui=false"]

    public func run(_ arguments: [String], in repository: String, timeout: TimeInterval) async throws(GitCommandError) -> String {
        guard let executable else { throw .gitMissing }
        let result: BoundedProcess.Result
        do {
            result = try await BoundedProcess.run(executable, Self.readOnlyOptions + ["-C", repository] + arguments, timeout: timeout)
        } catch BoundedProcess.Failure.timedOut {
            throw .timedOut
        } catch {
            throw .failed(error.localizedDescription)
        }
        guard result.status == 0 else { throw .failed(result.errorOutput.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return result.output
    }
}

/// One repository's result: its status, or why it could not be read.
public enum GitProjectResult: Equatable, Sendable, Identifiable {
    case read(GitRepositoryStatus)
    case unreadable(path: String, reason: String)

    public var id: String { path }
    public var path: String {
        switch self {
        case .read(let status): status.path
        case .unreadable(let path, _): path
        }
    }
}

/// Reads many repositories with a few git processes at a time. A repository whose git metadata did not change since
/// the last read is answered from memory for a while, so revisiting the tab costs nothing.
public actor GitProjectScanner {
    static let refFormat = "%(refname)%00%(upstream:short)%00%(upstream:track,nobracket)%00%(committerdate:unix)%00%(objectname)"
    /// Enough commits to hold every branch tip that is on no remote; bounded so a long local history stays cheap.
    static let maximumUnpushedCommits = 20_000
    public static let cacheLifetime: TimeInterval = 300

    private struct Cached {
        let fingerprint: [Date?]
        let readAt: Date
        let result: GitProjectResult
    }

    private let runner: any GitRunning
    private let timeout: TimeInterval
    private let concurrency: Int
    private let now: @Sendable () -> Date
    private var cache: [String: Cached] = [:]

    public init(runner: any GitRunning = SystemGit(), timeout: TimeInterval = 10, concurrency: Int = 4,
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.runner = runner
        self.timeout = timeout
        self.concurrency = max(1, concurrency)
        self.now = now
    }

    /// Reads every repository; `force` ignores the cache. Results come back in the order of `repositories`.
    public func scan(_ repositories: [String], force: Bool = false) async -> [GitProjectResult] {
        var results: [String: GitProjectResult] = [:]
        var pending: [String] = []
        let moment = now()
        for path in repositories {
            if !force, let cached = cache[path], moment.timeIntervalSince(cached.readAt) < Self.cacheLifetime,
               cached.fingerprint == Self.fingerprint(path) {
                results[path] = cached.result
            } else {
                pending.append(path)
            }
        }
        let runner = runner, timeout = timeout
        let fresh = await SystemDataScanner.concurrentMap(pending, limit: concurrency) { path in
            (path, await Self.read(path, runner: runner, timeout: timeout))
        }
        for (path, result) in fresh {
            results[path] = result
            cache[path] = Cached(fingerprint: Self.fingerprint(path), readAt: moment, result: result)
        }
        cache = cache.filter { repositories.contains($0.key) }
        return repositories.compactMap { results[$0] }
    }

    static func read(_ path: String, runner: any GitRunning, timeout: TimeInterval) async -> GitProjectResult {
        do {
            let status = GitOutputParser.status(try await runner.run(["status", "--porcelain=v2", "--branch"], in: path, timeout: timeout))
            let refs = GitOutputParser.refs(try await runner.run(["for-each-ref", "--format=" + refFormat, "refs/heads", "refs/stash"],
                                                                in: path, timeout: timeout))
            let worktrees = GitOutputParser.worktrees(try await runner.run(["worktree", "list", "--porcelain"], in: path, timeout: timeout))
            let defaultBranch = await defaultBranch(in: path, refs: refs, runner: runner, timeout: timeout)
            let hasRemote = !(try await runner.run(["for-each-ref", "--count=1", "--format=%(refname)", "refs/remotes"], in: path,
                                                   timeout: timeout)).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            var commitsOnNoRemote: Set<String>?
            if hasRemote {
                commitsOnNoRemote = GitOutputParser.commitNames(try await runner.run(
                    ["rev-list", "--max-count=\(maximumUnpushedCommits)", "--branches", "--not", "--remotes"], in: path, timeout: timeout))
            }
            var merged: Set<String> = []
            if let defaultBranch {
                merged = GitOutputParser.branchNames(try await runner.run(["for-each-ref", "--format=%(refname)", "--merged=" + defaultBranch,
                                                                           "refs/heads"], in: path, timeout: timeout))
            }
            return .read(GitOutputParser.repository(path: path, status: status, refs: refs, worktrees: worktrees, merged: merged,
                                                    commitsOnNoRemote: commitsOnNoRemote, defaultBranch: defaultBranch, indexChanged: modificationDate(gitPath(path, "index"))))
        } catch {
            return .unreadable(path: path, reason: error.localizedDescription)
        }
    }

    /// The remote's default branch (`origin/main`) when it is known, otherwise a local main, master or trunk.
    static func defaultBranch(in path: String, refs: [GitOutputParser.Ref], runner: any GitRunning, timeout: TimeInterval) async -> String? {
        if let remote = try? await runner.run(["symbolic-ref", "--quiet", "--short", "refs/remotes/origin/HEAD"], in: path, timeout: timeout)
            .trimmingCharacters(in: .whitespacesAndNewlines), !remote.isEmpty, !remote.hasPrefix("-") {
            return remote
        }
        let local = Set(refs.map(\.name))
        return ["main", "master", "trunk"].first { local.contains("refs/heads/" + $0) }
    }

    /// The git metadata that changes when the status can change: index, HEAD, refs and the last fetch.
    static func fingerprint(_ path: String) -> [Date?] {
        ["index", "HEAD", "logs/HEAD", "packed-refs", "FETCH_HEAD", "refs/heads", "refs/stash", "refs/remotes"].map { modificationDate(gitPath(path, $0)) }
    }

    /// `.git/<name>`, also for a linked worktree whose `.git` is a file pointing elsewhere.
    static func gitPath(_ repository: String, _ name: String) -> String {
        let dotGit = repository + "/.git"
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: dotGit, isDirectory: &isDirectory), !isDirectory.boolValue,
           let pointer = try? String(contentsOfFile: dotGit, encoding: .utf8), pointer.hasPrefix("gitdir: ") {
            let target = pointer.dropFirst("gitdir: ".count).trimmingCharacters(in: .whitespacesAndNewlines)
            let absolute = target.hasPrefix("/") ? target : repository + "/" + target
            return absolute + "/" + name
        }
        return dotGit + "/" + name
    }

    static func modificationDate(_ path: String) -> Date? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        return Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9)
    }
}

extension SystemDataProjectFinder {
    /// The most repositories one search returns; enough for any person's projects, bounded for the UI.
    static let maximumRepositories = 500

    /// Git repositories under the usual project folders of `home` (and of each extra root, such as an external
    /// drive's project folders), with the same depth, skip and size limits as the build-folder search. A repository's
    /// own folders are not searched further: nested repositories are submodules or vendored code.
    static func findRepositories(home: URL, roots: [String], extraRoots: [(volume: URL, folders: [String])] = [],
                                        control: StorageScanControl = StorageScanControl()) -> [String] {
        let fm = FileManager.default
        var results: [String] = []
        var visited = 0
        func walk(_ directory: String, depth: Int) {
            guard depth <= maximumDepth, visited < maximumDirectories, results.count < maximumRepositories, !control.isCancelled,
                  let names = try? fm.contentsOfDirectory(atPath: directory) else { return }
            visited += 1
            if names.contains(".git") {
                results.append(directory)
                return
            }
            for name in names where !name.hasPrefix(".") && !skippedDirectoryNames.contains(name)
                && !leafExtensions.contains((name as NSString).pathExtension.lowercased())
                && !kinds.contains(where: { $0.folderName == name }) {
                let child = directory + "/" + name
                if isRealDirectory(child) { walk(child, depth: depth + 1) }
            }
        }
        let starts = roots.map { home.appending(path: $0, directoryHint: .isDirectory).path }
            + extraRoots.flatMap { root in root.folders.map { root.volume.appending(path: $0, directoryHint: .isDirectory).path } }
        var seen = Set<String>()
        for start in starts where seen.insert(start).inserted && isRealDirectory(start) {
            walk(start, depth: 0)
        }
        return Array(Set(results)).sorted()
    }
}

/// Where the Projeler tab looks: the usual project folders of the home folder, and those at the top of external drives
/// when Disk Temizleyici is allowed to look there.
public enum GitRepositorySearch {
    public static func projectFolders(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                                      defaults: UserDefaults = .standard) -> [String] {
        let volumes = SystemDataExternalVolumes.isEnabled(defaults) ? SystemDataExternalVolumes.eligibleVolumeURLs() : []
        return SystemDataProjectFinder.findRepositories(home: home, roots: SystemDataCatalog.projectRoots,
                                                        extraRoots: volumes.map { ($0, SystemDataExternalVolumes.projectFolderNames) })
    }
}
