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
    /// How far back the default branch is searched for a squash of a branch; one merged earlier stays unpushed.
    static let maximumSquashSearchCommits = 2_000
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
    /// Whether a branch tip's changes are in the default branch depends only on the two commits, so the answer is
    /// kept for as long as the scanner lives; a repository with dozens of merged branches is otherwise compared again
    /// on every read.
    private let appliedVerdicts = AppliedBranchVerdicts()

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
        let runner = runner, timeout = timeout, verdicts = appliedVerdicts
        // The fingerprint is taken before reading, so a change made during the read is seen next time.
        let fresh = await SystemDataScanner.concurrentMap(pending, limit: concurrency) { path -> (String, [Date?], GitProjectResult)? in
            let fingerprint = Self.fingerprint(path)
            guard let result = await Self.read(path, runner: runner, timeout: timeout, verdicts: verdicts) else { return nil }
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
    static func read(_ path: String, runner: any GitRunning, timeout: TimeInterval,
                     verdicts: AppliedBranchVerdicts = AppliedBranchVerdicts()) async -> GitProjectResult? {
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
            var applied: Set<String> = []
            // Commits made on a detached HEAD are on no branch, so the branches alone do not show them.
            var detachedTip: String?
            if status.branch == nil, let head = status.headCommit {
                let ownCommits = GitOutputParser.commitNames(try await runner.run(
                    ["rev-list", "--max-count=1", "HEAD", "--not", "--branches", "--tags", "--remotes"], in: path, timeout: timeout))
                if !ownCommits.isEmpty { detachedTip = head }
            }
            if let defaultBranch {
                let candidates = GitOutputParser.branchesOnNoRemote(refs: refs, commitsOnNoRemote: commitsOnNoRemote)
                let defaultTip = candidates.isEmpty && detachedTip == nil ? ""
                    : try await runner.run(["rev-parse", "--verify", "--quiet", defaultBranch], in: path, timeout: timeout)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                func isMerged(_ ref: String, tip: String) async throws(GitCommandError) -> Bool {
                    let key = path + "\u{0}" + tip + "\u{0}" + defaultTip
                    if let known = await verdicts.verdict(for: key) { return known }
                    let verdict = try await Self.isApplied(ref, to: defaultBranch, in: path, runner: runner, timeout: timeout)
                    if let verdict { await verdicts.remember(verdict, for: key) }
                    return verdict == true
                }
                for branch in candidates {
                    let ref = "refs/heads/" + branch
                    guard let tip = refs.first(where: { $0.name == ref })?.objectName else { continue }
                    if try await isMerged(ref, tip: tip) { applied.insert(branch) }
                }
                if let tip = detachedTip, try await isMerged("HEAD", tip: tip) { detachedTip = nil }
            }
            var repository = GitOutputParser.repository(path: path, status: status, refs: refs, worktrees: worktrees, merged: merged,
                                                        commitsOnNoRemote: commitsOnNoRemote, appliedToDefault: applied,
                                                        defaultBranch: defaultBranch, indexChanged: modificationDate(gitPath(path, "index")))
            repository.hasDetachedCommits = detachedTip != nil
            repository.identity = try await identity(in: path, runner: runner, timeout: timeout)
            return .read(repository)
        } catch .cancelled {
            return nil
        } catch {
            if Task.isCancelled { return nil }
            return .unreadable(path: path, reason: error.localizedDescription)
        }
    }

    /// Whether the default branch already holds everything `ref` changed: each of its commits was rebased or
    /// cherry-picked there, or one commit there makes exactly the branch's whole change, blob for blob (a squash
    /// merge). A squash that also took other changes, or any doubt, leaves the branch unpushed. Nil when git did not
    /// answer in time: unknown, so not remembered.
    static func isApplied(_ ref: String, to defaultBranch: String, in path: String, runner: any GitRunning,
                          timeout: TimeInterval) async throws(GitCommandError) -> Bool? {
        do {
            if GitOutputParser.everyCommitIsApplied(try await runner.run(["cherry", defaultBranch, ref], in: path, timeout: timeout)) {
                return true
            }
            let base = try await runner.run(["merge-base", defaultBranch, ref], in: path, timeout: timeout)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !base.isEmpty else { return false }
            let change = GitOutputParser.rawChanges(try await runner.run(["diff", "--raw", "--no-renames", "--no-abbrev", "--no-ext-diff",
                                                                          base, ref], in: path, timeout: timeout))
            guard !change.isEmpty else { return false }
            let commits = GitOutputParser.commitRawChanges(try await runner.run(
                ["log", "--raw", "--no-renames", "--no-abbrev", "--no-show-signature", "--format=%x00",
                 "--max-count=\(maximumSquashSearchCommits)", base + ".." + defaultBranch], in: path, timeout: timeout))
            return commits.contains(change)
        } catch .cancelled {
            throw .cancelled
        } catch .failed {
            // Unrelated histories (no merge base) or a branch git cannot compare: not proven merged.
            return false
        } catch {
            return nil
        }
    }

    /// The identity is extra: a repository whose config cannot be read this way still shows its status.
    static func identity(in path: String, runner: any GitRunning, timeout: TimeInterval) async throws(GitCommandError) -> GitIdentity? {
        do {
            return try await runner.identity(in: path, timeout: timeout)
        } catch .cancelled {
            throw .cancelled
        } catch {
            return nil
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

    /// The git metadata that changes when the status can change: index, HEAD, refs, the last fetch and the config.
    /// Branches, the stash and remote refs are shared by every worktree, so they are read from the common folder.
    static func fingerprint(_ path: String) -> [Date?] {
        let gitDirectory = SafeGit.gitDirectory(path)
        let common = SafeGit.commonDirectory(of: gitDirectory)
        return ["index", "HEAD", "logs/HEAD", "config.worktree"].map { modificationDate(gitDirectory + "/" + $0) }
            + ["packed-refs", "FETCH_HEAD", "refs/heads", "refs/stash", "refs/remotes", "config"].map { modificationDate(common + "/" + $0) }
            + nestedFolderDates(in: ["refs/heads", "refs/remotes"].map { common + "/" + $0 })
    }

    /// The most nested ref folders the fingerprint looks at under each of `refs/heads` and `refs/remotes`. Writing a
    /// ref changes the folder that holds it, which for `feat/x` is `refs/heads/feat`, not `refs/heads`.
    static let fingerprintFolderLimit = 200

    /// Modification dates of the folders below each root, in name order; links are not followed. Every root has its
    /// own budget, so many remote folders cannot hide a change to a local branch.
    private static func nestedFolderDates(in roots: [String]) -> [Date?] {
        roots.flatMap { root -> [Date?] in
            var dates: [Date?] = []
            var pending = [root]
            while let folder = pending.popLast(), dates.count < fingerprintFolderLimit {
                for name in subfolderNames(of: folder).sorted(by: >) where dates.count < fingerprintFolderLimit {
                    let path = folder + "/" + name
                    dates.append(modificationDate(path))
                    pending.append(path)
                }
            }
            return dates
        }
    }

    /// The folders directly inside `path`. The entry type comes with the listing, so loose ref files cost no `stat`.
    private static func subfolderNames(of path: String) -> [String] {
        guard let directory = opendir(path) else { return [] }
        defer { closedir(directory) }
        var names: [String] = []
        while let entry = readdir(directory) {
            guard entry.pointee.d_type == UInt8(DT_DIR) else { continue }
            let name = withUnsafePointer(to: &entry.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) { String(cString: $0) }
            }
            if name != "." && name != ".." { names.append(name) }
        }
        return names
    }

    /// `.git/<name>`, also for a linked worktree whose `.git` is a file pointing elsewhere.
    static func gitPath(_ repository: String, _ name: String) -> String { SafeGit.gitDirectory(repository) + "/" + name }

    static func modificationDate(_ path: String) -> Date? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        return Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9)
    }
}

/// What one repository search found, and what it could not look at.
public struct GitRepositorySearchResult: Equatable, Sendable {
    public var repositories: [String]
    /// The walk stopped at its repository or folder limit; more repositories may exist.
    public var truncated: Bool
    /// Roots that exist but could not be listed, most often a privacy-protected folder (Desktop, Documents) or a
    /// folder MacPocket was not allowed to read.
    public var unreadableRoots: [String]

    public init(repositories: [String], truncated: Bool = false, unreadableRoots: [String] = []) {
        self.repositories = repositories
        self.truncated = truncated
        self.unreadableRoots = unreadableRoots
    }
}

/// How a root folder of the repository search reads on disk.
public enum GitSearchRootState: Equatable, Sendable {
    /// A folder that can be listed; `resolved` is where a symlinked root points.
    case readable(resolved: String?)
    case missing
    /// Not a folder (a file, or a link to one).
    case notAFolder
    /// A folder that cannot be listed: no permission, or a privacy-protected folder.
    case unreadable

    /// Follows a symlink at the root itself only; folders below a root are never followed.
    public static func of(_ path: String) -> GitSearchRootState {
        var link = stat()
        guard lstat(path, &link) == 0 else { return .missing }
        var resolved: String?
        if (link.st_mode & S_IFMT) == S_IFLNK {
            guard let real = realpath(path, nil) else { return .missing }
            resolved = String(cString: real)
            free(real)
        }
        var info = stat()
        guard stat(path, &info) == 0 else { return .missing }
        guard (info.st_mode & S_IFMT) == S_IFDIR else { return .notAFolder }
        guard (try? FileManager.default.contentsOfDirectory(atPath: resolved ?? path)) != nil else { return .unreadable }
        return .readable(resolved: resolved)
    }
}

extension SystemDataProjectFinder {
    /// The most repositories one search returns; enough for any person's projects, bounded for the UI.
    static let maximumRepositories = 500

    /// Git repositories under the usual project folders of `home`, each extra root (such as an external drive's
    /// project folders) and each folder the person added, with the same depth, skip and size limits as the
    /// build-folder search. A repository's own folders are not searched further: nested repositories are
    /// submodules or vendored code. A root that is a symlink is followed and searched at its real path once, however
    /// many roots lead there; folders below a root are never followed.
    static func findRepositories(home: URL, roots: [String], extraRoots: [(volume: URL, folders: [String])] = [],
                                 customRoots: [String] = [], control: StorageScanControl = StorageScanControl()) -> GitRepositorySearchResult {
        let fm = FileManager.default
        var results: [String] = []
        var visited = 0
        var truncated = false
        func walk(_ directory: String, depth: Int) {
            guard depth <= maximumDepth, !control.isCancelled else { return }
            guard visited < maximumDirectories, results.count < maximumRepositories else { truncated = true; return }
            guard let names = try? fm.contentsOfDirectory(atPath: directory) else { return }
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
            + customRoots
        var seen = Set<String>()
        var unreadable: [String] = []
        for start in starts {
            switch GitSearchRootState.of(start) {
            case .readable(let resolved):
                let path = resolved ?? start
                guard seen.insert(path).inserted else { continue }
                walk(path, depth: 0)
            case .unreadable:
                if !unreadable.contains(start) { unreadable.append(start) }
            case .missing, .notAFolder:
                continue
            }
        }
        return GitRepositorySearchResult(repositories: Array(Set(results)).sorted(), truncated: truncated, unreadableRoots: unreadable)
    }
}

/// Where the Projeler tab looks: the usual project folders of the home folder, those at the top of external drives
/// when Disk Temizleyici is allowed to look there, and the folders the person added.
public enum GitRepositorySearch {
    /// The most repositories one search lists.
    public static let repositoryLimit = SystemDataProjectFinder.maximumRepositories

    /// The folders the person added, as absolute paths without a trailing slash; one already listed is not added
    /// again, also when written differently (`~/x`, `/a/../x`).
    public static func adding(_ folder: String, to roots: [String]) -> [String] {
        let path = normalized(folder)
        guard path.hasPrefix("/"), path != "/", !roots.contains(where: { normalized($0) == path }) else { return roots }
        return roots + [path]
    }

    public static func removing(_ folder: String, from roots: [String]) -> [String] {
        let path = normalized(folder)
        return roots.filter { normalized($0) != path }
    }

    static func normalized(_ path: String) -> String {
        let standard = ((path as NSString).expandingTildeInPath as NSString).standardizingPath
        return standard.count > 1 && standard.hasSuffix("/") ? String(standard.dropLast()) : standard
    }

    public static func projectFolders(home: URL = FileManager.default.homeDirectoryForCurrentUser, customRoots: [String] = [],
                                      defaults: UserDefaults = .standard) -> GitRepositorySearchResult {
        let volumes = SystemDataExternalVolumes.isEnabled(defaults) ? SystemDataExternalVolumes.eligibleVolumeURLs() : []
        return SystemDataProjectFinder.findRepositories(home: home, roots: SystemDataCatalog.projectRoots,
                                                        extraRoots: volumes.map { ($0, SystemDataExternalVolumes.projectFolderNames) },
                                                        customRoots: customRoots)
    }
}

/// Answers already worked out by `GitProjectScanner.isApplied`, keyed by repository, branch tip and default tip.
actor AppliedBranchVerdicts {
    private var verdicts: [String: Bool] = [:]

    func verdict(for key: String) -> Bool? { verdicts[key] }
    /// Old tips pile up as branches move; past this many answers they are dropped and worked out again when asked.
    static let limit = 10_000

    func remember(_ verdict: Bool, for key: String) {
        if verdicts.count >= Self.limit { verdicts.removeAll() }
        verdicts[key] = verdict
    }
}
