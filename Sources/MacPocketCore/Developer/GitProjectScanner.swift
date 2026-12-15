import Foundation

/// One repository's result: its status, or why it could not be read.
public enum GitProjectResult: Equatable, Sendable, Identifiable {
    case read(GitRepositoryStatus)
    case unreadable(path: String, reason: String)
    /// Left alone before any git ran in it.
    case skipped(path: String, reason: SafeGit.Refusal)

    public var id: String { path }
    public var path: String {
        switch self {
        case .read(let status): status.path
        case .unreadable(let path, _), .skipped(let path, _): path
        }
    }
}

/// Reads many repositories with a few git processes at a time. A repository whose git metadata did not change since
/// the last read is answered from memory for half a minute, so switching tabs back and forth costs nothing; an edit to
/// a working file changes no metadata, so the memory is kept short.
public actor GitProjectScanner {
    static let refFormat = "%(refname)%00%(upstream:short)%00%(upstream:track,nobracket)%00%(committerdate:unix)%00%(objectname)"
    /// Enough commits to hold every branch tip that is on no remote; bounded so a long local history stays cheap.
    static let maximumUnpushedCommits = 20_000
    public static let cacheLifetime: TimeInterval = 30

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

    public init(runner: any GitRunning = SafeGit(), timeout: TimeInterval = 10, concurrency: Int = 4,
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.runner = runner
        self.timeout = timeout
        self.concurrency = max(1, concurrency)
        self.now = now
    }

    /// False when git is not installed: the page says so once instead of failing every repository.
    public nonisolated var isGitAvailable: Bool { runner.isAvailable }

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
        // The fingerprint is taken before reading, so a change made during the read is seen next time.
        let fresh = await SystemDataScanner.concurrentMap(pending, limit: concurrency) { path -> (String, [Date?], GitProjectResult)? in
            let fingerprint = Self.fingerprint(path)
            guard let result = await Self.read(path, runner: runner, timeout: timeout) else { return nil }
            return (path, fingerprint, result)
        }
        // A scan that was cancelled may hold reads that were cut short; none of them is remembered.
        let remember = !Task.isCancelled
        for (path, fingerprint, result) in fresh {
            results[path] = result
            if remember { cache[path] = Cached(fingerprint: fingerprint, readAt: moment, result: result) }
        }
        cache = cache.filter { repositories.contains($0.key) }
        return repositories.compactMap { results[$0] }
    }

    /// Nil when the read was cancelled: a cut-short read says nothing about the repository and is neither shown nor
    /// remembered.
    static func read(_ path: String, runner: any GitRunning, timeout: TimeInterval) async -> GitProjectResult? {
        if let reason = await runner.refusal(for: path) {
            // A check cut short by cancellation reads as an unreadable config; it is not one.
            return Task.isCancelled ? nil : .skipped(path: path, reason: reason)
        }
        do {
            let status = GitOutputParser.status(try await runner.run(["status", "--porcelain=v2", "--branch", "--ignore-submodules=all"], in: path, timeout: timeout))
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
                                                                           "--no-contains=" + defaultBranch, "refs/heads"], in: path, timeout: timeout))
            }
            return .read(GitOutputParser.repository(path: path, status: status, refs: refs, worktrees: worktrees, merged: merged,
                                                    commitsOnNoRemote: commitsOnNoRemote, defaultBranch: defaultBranch, indexChanged: modificationDate(gitPath(path, "index"))))
        } catch .cancelled {
            return nil
        } catch {
            if Task.isCancelled { return nil }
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
    /// Branches, the stash and remote refs are shared by every worktree, so they are read from the common folder.
    static func fingerprint(_ path: String) -> [Date?] {
        let gitDirectory = SafeGit.gitDirectory(path)
        let common = SafeGit.commonDirectory(of: gitDirectory)
        return ["index", "HEAD", "logs/HEAD"].map { modificationDate(gitDirectory + "/" + $0) }
            + ["packed-refs", "FETCH_HEAD", "refs/heads", "refs/stash", "refs/remotes"].map { modificationDate(common + "/" + $0) }
    }

    /// `.git/<name>`, also for a linked worktree whose `.git` is a file pointing elsewhere.
    static func gitPath(_ repository: String, _ name: String) -> String { SafeGit.gitDirectory(repository) + "/" + name }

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
