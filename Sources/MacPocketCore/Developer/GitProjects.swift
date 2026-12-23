import Foundation

/// One linked or main worktree of a repository (`git worktree list --porcelain`).
public struct GitWorktree: Equatable, Sendable, Identifiable {
    public let path: String
    /// Short branch name; nil for a detached HEAD or a bare entry.
    public let branch: String?
    public let isMain: Bool
    /// Git already knows its folder is gone (`git worktree prune` would remove it).
    public let isPrunable: Bool
    public var id: String { path }

    public init(path: String, branch: String?, isMain: Bool, isPrunable: Bool) {
        self.path = path
        self.branch = branch
        self.isMain = isMain
        self.isPrunable = isPrunable
    }
}

/// What the Projeler tab knows about one git repository, read without changing it.
public struct GitRepositoryStatus: Equatable, Sendable, Identifiable {
    public let path: String
    /// Nil for a detached HEAD.
    public let branch: String?
    public let upstream: String?
    public let ahead: Int
    public let behind: Int
    /// Tracked files with staged or unstaged changes, conflicts included.
    public let changedFiles: Int
    public let untrackedFiles: Int
    /// Local branches whose tip is on no remote branch: their newest commits exist only on this Mac.
    public let unpushedBranches: [String]
    /// Local branches whose tip is on no remote branch but whose changes the default branch already holds, merged by
    /// squash or rebase: deleting them loses no work.
    public let mergedBranches: [String]
    /// HEAD is detached and holds commits that no branch, tag or remote has: nothing else keeps them.
    public var hasDetachedCommits = false
    /// False when the repository has no remote at all: nothing in it exists anywhere else.
    public let hasRemote: Bool
    public let hasStash: Bool
    /// The branch merges are judged against (`origin/main`, `main`, …); nil when none could be told.
    public let defaultBranch: String?
    public let worktrees: [GitWorktree]
    /// Linked worktrees whose branch is already merged into the default branch: safe to remove with git.
    public let mergedWorktrees: [GitWorktree]
    /// The newest of the last commit and the last change of the index.
    public let lastActivity: Date?
    /// Who new commits are made as; nil when it could not be read.
    public var identity: GitIdentity?

    public var id: String { path }
    public var name: String { (path as NSString).lastPathComponent }
    public var isClean: Bool { changedFiles == 0 && untrackedFiles == 0 }
    /// Everything committed also exists on a remote: the current branch is not ahead, no other branch and no detached
    /// HEAD holds unpushed commits and nothing is stashed.
    public var isPushed: Bool { hasRemote && unpushedBranches.isEmpty && !hasDetachedCommits && !hasStash }
    public var needsAttention: Bool { !isClean || !isPushed || !mergedWorktrees.isEmpty }

    public init(path: String, branch: String?, upstream: String?, ahead: Int, behind: Int, changedFiles: Int, untrackedFiles: Int,
                unpushedBranches: [String], mergedBranches: [String] = [], hasRemote: Bool, hasStash: Bool, defaultBranch: String?, worktrees: [GitWorktree],
                mergedWorktrees: [GitWorktree], lastActivity: Date?) {
        self.path = path
        self.branch = branch
        self.upstream = upstream
        self.ahead = ahead
        self.behind = behind
        self.changedFiles = changedFiles
        self.untrackedFiles = untrackedFiles
        self.unpushedBranches = unpushedBranches
        self.mergedBranches = mergedBranches
        self.hasRemote = hasRemote
        self.hasStash = hasStash
        self.defaultBranch = defaultBranch
        self.worktrees = worktrees
        self.mergedWorktrees = mergedWorktrees
        self.lastActivity = lastActivity
    }
}

/// Parses the porcelain output of read-only git commands. Pure; the scanner decides what to run.
public enum GitOutputParser {
    public struct Status: Equatable, Sendable {
        /// The commit HEAD is at; nil in a repository without commits.
        public var headCommit: String?
        public var branch: String?
        public var upstream: String?
        public var ahead = 0
        public var behind = 0
        public var changedFiles = 0
        public var untrackedFiles = 0
    }

    public struct Ref: Equatable, Sendable {
        public let name: String
        public let upstream: String?
        public let ahead: Int
        public let isGone: Bool
        public let committed: Date?
        public let objectName: String
    }

    /// `git status --porcelain=v2 --branch`.
    public static func status(_ output: String) -> Status {
        var status = Status()
        for line in output.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("# branch.oid ") {
                let commit = String(line.dropFirst("# branch.oid ".count))
                status.headCommit = commit == "(initial)" ? nil : commit
            } else if line.hasPrefix("# branch.head ") {
                let head = String(line.dropFirst("# branch.head ".count))
                status.branch = head == "(detached)" ? nil : head
            } else if line.hasPrefix("# branch.upstream ") {
                status.upstream = String(line.dropFirst("# branch.upstream ".count))
            } else if line.hasPrefix("# branch.ab ") {
                let parts = line.dropFirst("# branch.ab ".count).split(separator: " ")
                status.ahead = parts.first.flatMap { Int($0.dropFirst()) } ?? 0
                status.behind = parts.dropFirst().first.flatMap { Int($0.dropFirst()) } ?? 0
            } else if line.hasPrefix("1 ") || line.hasPrefix("2 ") || line.hasPrefix("u ") {
                status.changedFiles += 1
            } else if line.hasPrefix("? ") {
                status.untrackedFiles += 1
            }
        }
        return status
    }

    /// The format `GitProjectScanner.refFormat` asks for: refname, upstream, track, committer date, object name,
    /// NUL-separated.
    public static func refs(_ output: String) -> [Ref] {
        output.split(whereSeparator: \.isNewline).compactMap { line -> Ref? in
            let fields = line.split(separator: "\u{0}", omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 5, !fields[0].isEmpty else { return nil }
            let track = fields[2]
            let ahead = track.range(of: #"ahead (\d+)"#, options: .regularExpression)
                .flatMap { Int(track[$0].dropFirst("ahead ".count)) } ?? 0
            return Ref(name: fields[0], upstream: fields[1].isEmpty ? nil : fields[1], ahead: ahead, isGone: track == "gone",
                       committed: TimeInterval(fields[3]).map(Date.init(timeIntervalSince1970:)), objectName: fields[4])
        }
    }

    /// `git worktree list --porcelain`. The first entry is the main worktree.
    public static func worktrees(_ output: String) -> [GitWorktree] {
        var result: [GitWorktree] = []
        var path: String?, branch: String?, prunable = false
        func flush() {
            if let path { result.append(GitWorktree(path: path, branch: branch, isMain: result.isEmpty, isPrunable: prunable)) }
            path = nil; branch = nil; prunable = false
        }
        for line in output.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.isEmpty { flush(); continue }
            if line.hasPrefix("worktree ") { flush(); path = String(line.dropFirst("worktree ".count)) }
            else if line.hasPrefix("branch refs/heads/") { branch = String(line.dropFirst("branch refs/heads/".count)) }
            else if line.hasPrefix("prunable") { prunable = true }
        }
        flush()
        return result
    }

    /// Branch names (one `refs/heads/…` per line), as `for-each-ref --merged` prints them.
    public static func branchNames(_ output: String) -> Set<String> {
        Set(output.split(whereSeparator: \.isNewline).compactMap { line in
            line.hasPrefix("refs/heads/") ? String(line.dropFirst("refs/heads/".count)) : nil
        })
    }

    /// Commit names, one per line (`git rev-list`).
    public static func commitNames(_ output: String) -> Set<String> {
        Set(output.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
    }

    /// Branches whose tip is on no remote branch, whatever their upstream says: a branch whose remote branch was
    /// deleted, or one merged only into a local main, can still hold the only copy of a commit.
    public static func branchesOnNoRemote(refs: [Ref], commitsOnNoRemote: Set<String>?) -> [String] {
        refs.compactMap { ref -> String? in
            guard ref.name.hasPrefix("refs/heads/"), let commitsOnNoRemote, commitsOnNoRemote.contains(ref.objectName) else { return nil }
            return String(ref.name.dropFirst("refs/heads/".count))
        }.sorted()
    }

    /// `git cherry` marks with `-` each commit whose change the other branch already has; all of them means a rebase
    /// or cherry-pick merge. No commit at all proves nothing.
    public static func everyCommitIsApplied(_ cherryOutput: String) -> Bool {
        let lines = cherryOutput.split(whereSeparator: \.isNewline).filter { !$0.isEmpty }
        return !lines.isEmpty && lines.allSatisfy { $0.hasPrefix("- ") }
    }

    /// The file changes of `git diff --raw --no-abbrev`: mode, blob before and after, and path per line, sorted. The
    /// same lines mean byte-for-byte the same change.
    public static func rawChanges(_ output: String) -> [String] {
        output.split(whereSeparator: \.isNewline).filter { $0.hasPrefix(":") }.map { String($0) }.sorted()
    }

    /// Each commit's changes from `git log --raw --no-abbrev --format=%x00`, in the form `rawChanges` gives.
    public static func commitRawChanges(_ output: String) -> [[String]] {
        output.split(separator: "\u{0}").map { rawChanges(String($0)) }.filter { !$0.isEmpty }
    }

    /// Puts the pieces together. `merged` holds the branches already merged into `defaultBranch` and behind it (a branch
    /// just created at its tip has no work in it yet, merged or not); `commitsOnNoRemote`
    /// the commits of local branches no remote-tracking branch reaches, or nil when the repository has no remote;
    /// `appliedToDefault` the branches among those whose changes the default branch holds (squash or rebase merges).
    public static func repository(path: String, status: Status, refs: [Ref], worktrees: [GitWorktree], merged: Set<String>,
                                  commitsOnNoRemote: Set<String>?, appliedToDefault: Set<String> = [], defaultBranch: String?,
                                  indexChanged: Date?) -> GitRepositoryStatus {
        let heads = refs.filter { $0.name.hasPrefix("refs/heads/") }
        let onNoRemote = branchesOnNoRemote(refs: refs, commitsOnNoRemote: commitsOnNoRemote)
        let unpushed = onNoRemote.filter { !appliedToDefault.contains($0) }
        // `origin/release/1.x` → `release/1.x`; a local default is already a branch name.
        let defaultName = defaultBranch.map { name in
            refs.contains { $0.name == "refs/heads/" + name } ? name : name.split(separator: "/", maxSplits: 1).dropFirst().first.map(String.init) ?? name
        }
        let mergedWorktrees = worktrees.filter { tree in
            guard !tree.isMain, let branch = tree.branch, branch != defaultName else { return false }
            return merged.contains(branch)
        }
        let lastCommit = heads.first { $0.name == "refs/heads/" + (status.branch ?? "") }?.committed
        return GitRepositoryStatus(path: path, branch: status.branch, upstream: status.upstream, ahead: status.ahead, behind: status.behind,
                                   changedFiles: status.changedFiles, untrackedFiles: status.untrackedFiles, unpushedBranches: unpushed,
                                   mergedBranches: onNoRemote.filter { appliedToDefault.contains($0) },
                                   hasRemote: commitsOnNoRemote != nil,
                                   hasStash: refs.contains { $0.name == "refs/stash" }, defaultBranch: defaultBranch,
                                   worktrees: worktrees, mergedWorktrees: mergedWorktrees,
                                   lastActivity: [lastCommit, indexChanged].compactMap { $0 }.max())
    }
}

/// Whether a project can be left alone safely: nothing in it is only on this Mac and nobody worked on it lately.
public enum ProjectQuietness {
    /// - Parameters:
    ///   - hasLockfile: the dependencies are pinned (package-lock.json, Cargo.lock, …), so what an install downloads can be
    ///     downloaded again the same way.
    ///   - isGitClean: no changed or untracked files.
    ///   - isGitPushed: every commit also exists on a remote and nothing is stashed.
    ///   - lastActivity: the newest change to the project; nil counts as unknown, which is never quiet.
    ///   - idleDays: how many whole days without activity make a project quiet; at least 1.
    public static func isProjectQuiet(hasLockfile: Bool, isGitClean: Bool, isGitPushed: Bool, lastActivity: Date?, idleDays: Int,
                                      now: Date = Date()) -> Bool {
        guard hasLockfile, isGitClean, isGitPushed, let lastActivity, idleDays >= 1 else { return false }
        return now.timeIntervalSince(lastActivity) >= TimeInterval(idleDays) * 86_400
    }

    /// The same, from a repository read by `GitProjectScanner`; a project that is not a git repository is never quiet.
    public static func isProjectQuiet(_ repository: GitRepositoryStatus?, hasLockfile: Bool, idleDays: Int, now: Date = Date()) -> Bool {
        guard let repository else { return false }
        return isProjectQuiet(hasLockfile: hasLockfile, isGitClean: repository.isClean, isGitPushed: repository.isPushed,
                              lastActivity: repository.lastActivity, idleDays: idleDays, now: now)
    }

    /// Lockfiles that pin a project's dependencies.
    public static let lockfileNames: Set<String> = ["package-lock.json", "yarn.lock", "pnpm-lock.yaml", "bun.lockb", "bun.lock",
                                                    "Package.resolved", "Podfile.lock", "Cargo.lock", "poetry.lock", "uv.lock",
                                                    "Gemfile.lock"]

    /// Whether `directory` holds one of `lockfileNames` at its top level.
    public static func hasLockfile(in directory: String, fileManager: FileManager = .default) -> Bool {
        guard let names = try? fileManager.contentsOfDirectory(atPath: directory) else { return false }
        return names.contains(where: lockfileNames.contains)
    }
}
