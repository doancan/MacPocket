import Foundation
import Testing
@testable import MacPocketCore

struct GitOutputParserTests {
    @Test func statusCountsChangesUntrackedFilesAndDivergence() {
        let output = """
        # branch.oid 0123456789abcdef
        # branch.head feature/ş-login
        # branch.upstream origin/feature/ş-login
        # branch.ab +2 -5
        1 .M N... 100644 100644 100644 aaa bbb Sources/A.swift
        2 R. N... 100644 100644 100644 aaa bbb R100 New.swift\tOld.swift
        u UU N... 100644 100644 100644 100644 aaa bbb ccc Conflict.swift
        ? notes.txt
        ? build/
        ! ignored.log
        """
        let status = GitOutputParser.status(output)
        #expect(status.branch == "feature/ş-login")
        #expect(status.upstream == "origin/feature/ş-login")
        #expect(status.ahead == 2)
        #expect(status.behind == 5)
        #expect(status.changedFiles == 3)
        #expect(status.untrackedFiles == 2)
    }

    @Test func aDetachedHeadWithoutUpstreamHasNoBranch() {
        let status = GitOutputParser.status("# branch.oid abc\n# branch.head (detached)\n")
        #expect(status.branch == nil)
        #expect(status.upstream == nil)
        #expect(status.ahead == 0)
    }

    @Test func refsReadUpstreamAheadGoneAndDate() {
        let output = [
            "refs/heads/main\u{0}origin/main\u{0}\u{0}1796000000\u{0}c1",
            "refs/heads/wip\u{0}\u{0}\u{0}1796000100\u{0}c2",
            "refs/heads/ahead\u{0}origin/ahead\u{0}ahead 3, behind 1\u{0}1796000200\u{0}c3",
            "refs/heads/old\u{0}origin/old\u{0}gone\u{0}1700000000\u{0}c4",
            "refs/stash\u{0}\u{0}\u{0}1796000300\u{0}c5",
            "refs/heads/short\u{0}\u{0}\u{0}1",
            "garbage",
        ].joined(separator: "\n")
        let refs = GitOutputParser.refs(output)
        #expect(refs.map(\.name) == ["refs/heads/main", "refs/heads/wip", "refs/heads/ahead", "refs/heads/old", "refs/stash"])
        #expect(refs[1].upstream == nil)
        #expect(refs[2].ahead == 3)
        #expect(refs[3].isGone)
        #expect(refs[0].committed == Date(timeIntervalSince1970: 1_796_000_000))
        #expect(refs[1].objectName == "c2")
    }

    @Test func worktreesKeepTheMainOneFirstAndMarkPrunable() {
        let output = """
        worktree /Users/me/Projects/App
        HEAD abc
        branch refs/heads/main

        worktree /Users/me/Projects/App/.tmp/wt-login
        HEAD def
        branch refs/heads/feature/login

        worktree /tmp/gone
        HEAD 123
        detached
        prunable gitdir file points to non-existent location

        """
        let trees = GitOutputParser.worktrees(output)
        #expect(trees.map(\.path) == ["/Users/me/Projects/App", "/Users/me/Projects/App/.tmp/wt-login", "/tmp/gone"])
        #expect(trees.map(\.isMain) == [true, false, false])
        #expect(trees[1].branch == "feature/login")
        #expect(trees[2].branch == nil)
        #expect(trees[2].isPrunable)
    }

    private func repository(status: GitOutputParser.Status, refs: [GitOutputParser.Ref], merged: Set<String>,
                            onNoRemote: Set<String>? = [], worktrees: [GitWorktree] = []) -> GitRepositoryStatus {
        GitOutputParser.repository(path: "/p/App", status: status, refs: refs, worktrees: worktrees, merged: merged,
                                   commitsOnNoRemote: onNoRemote, defaultBranch: "origin/main",
                                   indexChanged: Date(timeIntervalSince1970: 1_796_100_000))
    }

    /// The tip's object name is the branch name, so tests say which tips are on no remote by name.
    private func ref(_ name: String, upstream: String? = nil, ahead: Int = 0, gone: Bool = false, at seconds: TimeInterval = 1_796_000_000) -> GitOutputParser.Ref {
        GitOutputParser.Ref(name: "refs/heads/" + name, upstream: upstream, ahead: ahead, isGone: gone,
                            committed: Date(timeIntervalSince1970: seconds), objectName: name)
    }

    @Test func unpushedBranchesAreThoseWhoseCommitsExistOnlyHere() {
        var status = GitOutputParser.Status()
        status.branch = "main"
        status.upstream = "origin/main"
        let refs = [ref("main", upstream: "origin/main"), ref("wip"), ref("ahead", upstream: "origin/ahead", ahead: 2),
                    ref("old", upstream: "origin/old", gone: true), ref("merged-local"), ref("synced", upstream: "origin/synced"),
                    ref("pushed-elsewhere", upstream: "origin/main", ahead: 4)]
        let repo = repository(status: status, refs: refs, merged: ["main", "merged-local"],
                              onNoRemote: ["wip", "ahead", "old", "merged-local", "unrelated"])
        #expect(repo.unpushedBranches == ["ahead", "merged-local", "old", "wip"],
                "a tip on no remote is unpushed even when its remote branch was deleted or it is merged into a local main; a tip on another remote branch is pushed")
        #expect(!repo.isPushed)
        #expect(repo.isClean)
        #expect(repo.needsAttention)
    }

    @Test func mergedWorktreesExcludeTheMainWorktreeAndTheDefaultBranch() {
        let trees = [GitWorktree(path: "/p/App", branch: "main", isMain: true, isPrunable: false),
                     GitWorktree(path: "/p/App/.tmp/wt-a", branch: "feature/a", isMain: false, isPrunable: false),
                     GitWorktree(path: "/p/App/.tmp/wt-b", branch: "feature/b", isMain: false, isPrunable: false),
                     GitWorktree(path: "/p/App/.tmp/wt-main", branch: "main", isMain: false, isPrunable: false)]
        var status = GitOutputParser.Status()
        status.branch = "main"
        status.upstream = "origin/main"
        let repo = repository(status: status, refs: [ref("main", upstream: "origin/main")], merged: ["main", "feature/a"], worktrees: trees)
        #expect(repo.mergedWorktrees.map(\.path) == ["/p/App/.tmp/wt-a"])
    }

    @Test func aStashOrAnAheadBranchIsNotPushedAndActivityIsTheNewestDate() {
        var status = GitOutputParser.Status()
        status.branch = "main"
        status.upstream = "origin/main"
        let stash = GitOutputParser.Ref(name: "refs/stash", upstream: nil, ahead: 0, isGone: false, committed: nil, objectName: "s")
        let repo = repository(status: status, refs: [ref("main", upstream: "origin/main", at: 1_796_200_000), stash], merged: ["main"])
        #expect(repo.hasStash)
        #expect(!repo.isPushed)
        #expect(repo.unpushedBranches.isEmpty, "the stash is not a branch")
        #expect(repo.lastActivity == Date(timeIntervalSince1970: 1_796_200_000))
        #expect(!repository(status: status, refs: [ref("main", upstream: "origin/main")], merged: [], onNoRemote: ["main"]).isPushed)
    }

    @Test func aRepositoryWithoutARemoteIsNeverPushed() {
        var status = GitOutputParser.Status()
        status.branch = "main"
        let repo = repository(status: status, refs: [ref("main")], merged: ["main"], onNoRemote: nil)
        #expect(!repo.hasRemote)
        #expect(repo.unpushedBranches.isEmpty)
        #expect(!repo.isPushed)
        #expect(repo.needsAttention)
    }

    @Test func commitNamesIgnoreBlankLines() {
        #expect(GitOutputParser.commitNames("a1\n\n b2 \n") == ["a1", "b2"])
    }
}

struct ProjectQuietnessTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func quietNeedsALockfileACleanPushedTreeAndEnoughIdleDays() {
        let tenDaysAgo = now.addingTimeInterval(-10 * 86_400)
        #expect(ProjectQuietness.isProjectQuiet(hasLockfile: true, isGitClean: true, isGitPushed: true, lastActivity: tenDaysAgo, idleDays: 10, now: now))
        #expect(!ProjectQuietness.isProjectQuiet(hasLockfile: true, isGitClean: true, isGitPushed: true, lastActivity: tenDaysAgo, idleDays: 11, now: now))
        #expect(!ProjectQuietness.isProjectQuiet(hasLockfile: false, isGitClean: true, isGitPushed: true, lastActivity: tenDaysAgo, idleDays: 1, now: now))
        #expect(!ProjectQuietness.isProjectQuiet(hasLockfile: true, isGitClean: false, isGitPushed: true, lastActivity: tenDaysAgo, idleDays: 1, now: now))
        #expect(!ProjectQuietness.isProjectQuiet(hasLockfile: true, isGitClean: true, isGitPushed: false, lastActivity: tenDaysAgo, idleDays: 1, now: now))
        #expect(!ProjectQuietness.isProjectQuiet(hasLockfile: true, isGitClean: true, isGitPushed: true, lastActivity: nil, idleDays: 1, now: now))
        #expect(!ProjectQuietness.isProjectQuiet(hasLockfile: true, isGitClean: true, isGitPushed: true, lastActivity: tenDaysAgo, idleDays: 0, now: now),
                "zero days would call a project quiet the moment work stops")
        #expect(!ProjectQuietness.isProjectQuiet(hasLockfile: true, isGitClean: true, isGitPushed: true, lastActivity: now.addingTimeInterval(86_400),
                                                 idleDays: 1, now: now), "a date in the future is not idle")
    }

    @Test func aMissingRepositoryIsNeverQuiet() {
        #expect(!ProjectQuietness.isProjectQuiet(nil, hasLockfile: true, idleDays: 1, now: now))
    }

    @Test func lockfilesAreFoundAtTheTopOfTheProjectOnly() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("lock-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("sub"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data().write(to: root.appendingPathComponent("sub/Cargo.lock"))
        #expect(!ProjectQuietness.hasLockfile(in: root.path))
        try Data().write(to: root.appendingPathComponent("pnpm-lock.yaml"))
        #expect(ProjectQuietness.hasLockfile(in: root.path))
        #expect(!ProjectQuietness.hasLockfile(in: root.appendingPathComponent("missing").path))
    }
}

/// Answers git from fixtures and counts calls; nothing runs git on this Mac.
private final class FakeGit: GitRunning, @unchecked Sendable {
    // Guarded by `lock`.
    private let lock = NSLock()
    private var count = 0
    var failing: Set<String> = []

    var calls: Int { lock.withLock { count } }

    func run(_ arguments: [String], in repository: String, timeout: TimeInterval) async throws(GitCommandError) -> String {
        lock.withLock { count += 1 }
        if failing.contains(repository) { throw .failed("fatal: not a git repository") }
        switch arguments.first {
        case "status": return "# branch.head main\n# branch.upstream origin/main\n# branch.ab +0 -0\n"
        case "for-each-ref":
            if arguments.contains("refs/remotes") { return "refs/remotes/origin/main\n" }
            return arguments.contains { $0.hasPrefix("--merged") } ? "refs/heads/main\n"
                : "refs/heads/main\u{0}origin/main\u{0}\u{0}1796000000\u{0}c1\n"
        case "worktree": return "worktree \(repository)\nHEAD a\nbranch refs/heads/main\n\n"
        case "symbolic-ref": return "origin/main\n"
        default: return ""
        }
    }
}

struct GitProjectScannerTests {
    private func makeRepository(_ root: URL, _ name: String) throws -> String {
        let path = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: path.appendingPathComponent(".git"), withIntermediateDirectories: true)
        try Data("ref: refs/heads/main\n".utf8).write(to: path.appendingPathComponent(".git/HEAD"))
        return path.path
    }

    @Test func resultsKeepTheirOrderAndAnUnreadableRepositorySaysWhy() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("git-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let first = try makeRepository(root, "B"), second = try makeRepository(root, "A")
        let git = FakeGit()
        git.failing = [second]
        let results = await GitProjectScanner(runner: git).scan([first, second])
        #expect(results.map(\.path) == [first, second])
        guard case .read(let status) = results[0] else { Issue.record("the first repository is read"); return }
        #expect(status.isPushed && status.isClean)
        #expect(status.defaultBranch == "origin/main")
        guard case .unreadable(_, let reason) = results[1] else { Issue.record("the second one is not"); return }
        #expect(reason.contains("not a git repository"))
    }

    @Test func anUnchangedRepositoryIsAnsweredFromMemoryUntilForcedOrExpired() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("git-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let path = try makeRepository(root, "App")
        let git = FakeGit()
        let clock = Clock()
        let scanner = GitProjectScanner(runner: git, now: { clock.now })
        _ = await scanner.scan([path])
        let afterFirst = git.calls
        _ = await scanner.scan([path])
        #expect(git.calls == afterFirst, "nothing changed")
        _ = await scanner.scan([path], force: true)
        #expect(git.calls == afterFirst * 2)
        clock.now = clock.now.addingTimeInterval(GitProjectScanner.cacheLifetime + 1)
        _ = await scanner.scan([path])
        #expect(git.calls == afterFirst * 3, "too old")
        // A commit or checkout rewrites HEAD.
        try Data("ref: refs/heads/other\n".utf8).write(to: URL(fileURLWithPath: path + "/.git/HEAD"))
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: path + "/.git/HEAD")
        _ = await scanner.scan([path])
        #expect(git.calls == afterFirst * 4, "HEAD changed")
    }

    private final class Clock: @unchecked Sendable {
        // Written only by the test between scans.
        var now = Date()
    }

    @Test func linkedWorktreesFindTheirGitFolderThroughThePointerFile() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("git-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("tree"), withIntermediateDirectories: true)
        try Data("gitdir: /x/.git/worktrees/tree\n".utf8).write(to: root.appendingPathComponent("tree/.git"))
        #expect(GitProjectScanner.gitPath(root.appendingPathComponent("tree").path, "HEAD") == "/x/.git/worktrees/tree/HEAD")
        #expect(GitProjectScanner.gitPath("/no/such", "index") == "/no/such/.git/index")
    }
}

struct GitRepositoryFinderTests {
    @Test func repositoriesAreFoundUnderProjectRootsWithoutDescendingIntoThem() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("home-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let fm = FileManager.default
        for folder in ["Projects/App/.git", "Projects/App/vendor/lib/.git", "Projects/group/Tool/.git", "Projects/node_modules/pkg/.git",
                       "Projects/Some.app/Contents/.git", "Library/Other/.git", "Projects/plain/src"] {
            try fm.createDirectory(at: home.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        // A worktree's .git is a file.
        try fm.createDirectory(at: home.appendingPathComponent("Projects/wt"), withIntermediateDirectories: true)
        try Data("gitdir: x".utf8).write(to: home.appendingPathComponent("Projects/wt/.git"))
        let found = SystemDataProjectFinder.findRepositories(home: home, roots: ["Projects", "Missing"])
        #expect(found == ["App", "group/Tool", "wt"].map { home.appendingPathComponent("Projects/" + $0).path })
    }
}
