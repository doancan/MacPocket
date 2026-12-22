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

    @Test func identityOutputKeepsTheLastValueAndReadsGitBooleans() {
        let output = "user.email\nglobal@example.com\u{0}commit.gpgsign\ntrue\u{0}user.email\nlocal@example.com\u{0}commit.gpgsign\nno\u{0}"
        #expect(GitIdentity.parse(output) == GitIdentity(email: "local@example.com", signsCommits: false))
        #expect(GitIdentity.parse("commit.gpgsign\u{0}") == GitIdentity(email: nil, signsCommits: true), "a key without a value is true")
        #expect(GitIdentity.parse("user.email\n \u{0}") == GitIdentity(email: nil, signsCommits: false))
        #expect(GitIdentity.parse("") == GitIdentity(email: nil, signsCommits: false))
        for value in ["yes", "On", "1", "-1"] { #expect(GitIdentity.isTrue(value), "\(value)") }
        for value in ["no", "off", "false", "0", "", "maybe"] { #expect(!GitIdentity.isTrue(value), "\(value)") }
        #expect(GitIdentity.arguments == ["config", "--null", "--get-regexp", #"^(user\.email|commit\.gpgsign)$"#])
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
    /// Repositories whose reads end as if the waiting task had been cancelled.
    var cancelling: Set<String> = []
    var refused: [String: SafeGit.Refusal] = [:]
    var identityFails = false

    func refusal(for repository: String) async -> SafeGit.Refusal? { refused[repository] }

    var calls: Int { lock.withLock { count } }

    func run(_ arguments: [String], in repository: String, timeout: TimeInterval) async throws(GitCommandError) -> String {
        lock.withLock { count += 1 }
        if failing.contains(repository) { throw .failed("fatal: not a git repository") }
        if cancelling.contains(repository) { throw .cancelled }
        switch arguments.first {
        case "status": return "# branch.head main\n# branch.upstream origin/main\n# branch.ab +0 -0\n"
        case "for-each-ref":
            if arguments.contains("refs/remotes") { return "refs/remotes/origin/main\n" }
            return arguments.contains { $0.hasPrefix("--merged") } ? "refs/heads/main\n"
                : "refs/heads/main\u{0}origin/main\u{0}\u{0}1796000000\u{0}c1\n"
        case "worktree": return "worktree \(repository)\nHEAD a\nbranch refs/heads/main\n\n"
        case "symbolic-ref": return "origin/main\n"
        case "config":
            if identityFails { throw .failed("fatal: bad config line") }
            return "user.email\nme@example.com\u{0}"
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
        #expect(status.identity == GitIdentity(email: "me@example.com", signsCommits: false))
        guard case .unreadable(_, let reason) = results[1] else { Issue.record("the second one is not"); return }
        #expect(reason.contains("not a git repository"))
    }

    @Test func anIdentityThatCannotBeReadLeavesTheRestOfTheStatus() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("git-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = try makeRepository(root, "A")
        let git = FakeGit()
        git.identityFails = true
        let results = await GitProjectScanner(runner: git).scan([repository])
        guard case .read(let status) = results.first else { Issue.record("the repository is read"); return }
        #expect(status.identity == nil)
        #expect(status.isClean)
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

    @Test func aCancelledReadIsNeitherShownNorRemembered() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("git-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let path = try makeRepository(root, "App")
        let git = FakeGit()
        git.cancelling = [path]
        let scanner = GitProjectScanner(runner: git)
        #expect(await scanner.scan([path]).isEmpty, "a cut-short read is not “unreadable”")
        git.cancelling = []
        let results = await scanner.scan([path])
        guard case .read? = results.first else { Issue.record("the next scan reads the repository again"); return }
    }

    private final class Clock: @unchecked Sendable {
        // Written only by the test between scans.
        var now = Date()
    }

    @Test func aCommitOnASlashBranchInAnotherWorktreeChangesTheFingerprint() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("git-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let main = base.appendingPathComponent("main").path, tree = base.appendingPathComponent("wt").path
        try FileManager.default.createDirectory(atPath: main, withIntermediateDirectories: true)
        func git(_ directory: String, _ arguments: String...) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            process.arguments = ["-c", "user.name=t", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false"] + arguments
            process.currentDirectoryURL = URL(fileURLWithPath: directory)
            process.environment = ["HOME": base.path, "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_SYSTEM": "/dev/null", "PATH": "/usr/bin:/bin"]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            #expect(process.terminationStatus == 0, "git \(arguments.joined(separator: " "))")
        }
        try git(main, "init", "-q")
        try git(main, "commit", "-q", "--allow-empty", "-m", "first")
        try git(main, "worktree", "add", "-q", "-b", "feat/x", tree)
        let before = GitProjectScanner.fingerprint(main)
        try git(tree, "commit", "-q", "--allow-empty", "-m", "second")
        #expect(GitProjectScanner.fingerprint(main) != before, "the repository's status can change with a commit in another worktree")
    }

    private func makeNestedHeadsFolder(_ repository: String) throws -> String {
        let folder = repository + "/.git/refs/heads/zeta/topic"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test func theFingerprintFollowsNestedRefFoldersAndStaysBounded() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("git-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let path = try makeRepository(root, "App")
        let nested = path + "/.git/refs/heads/feat/deep"
        try FileManager.default.createDirectory(atPath: nested, withIntermediateDirectories: true)
        let before = GitProjectScanner.fingerprint(path)
        var times = [timeval(tv_sec: 1_700_000_000, tv_usec: 0), timeval(tv_sec: 1_700_000_000, tv_usec: 0)]
        #expect(utimes(nested, &times) == 0)
        #expect(GitProjectScanner.fingerprint(path) != before)
        for index in 0..<(GitProjectScanner.fingerprintFolderLimit + 50) {
            try FileManager.default.createDirectory(atPath: path + "/.git/refs/remotes/origin/b\(index)", withIntermediateDirectories: true)
        }
        #expect(GitProjectScanner.fingerprint(path).count <= 2 * GitProjectScanner.fingerprintFolderLimit + 12)
        // Many remote folders do not hide a change to a nested local branch.
        let heads = try makeNestedHeadsFolder(path)
        let crowded = GitProjectScanner.fingerprint(path)
        var later = [timeval(tv_sec: 1_800_000_000, tv_usec: 0), timeval(tv_sec: 1_800_000_000, tv_usec: 0)]
        #expect(utimes(heads, &later) == 0)
        #expect(GitProjectScanner.fingerprint(path) != crowded)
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
        #expect(found.repositories == ["App", "group/Tool", "wt"].map { home.appendingPathComponent("Projects/" + $0).path })
        #expect(!found.truncated)
        #expect(found.unreadableRoots.isEmpty, "a root that does not exist is not unreadable")
    }

    @Test func aSymlinkedRootIsSearchedOnceAtItsRealPathButLinksBelowARootAreNotFollowed() throws {
        let fm = FileManager.default
        let base = URL(fileURLWithPath: try #require(realpath(fm.temporaryDirectory.path, nil).map { pointer in
            defer { free(pointer) }
            return String(cString: pointer)
        })).appendingPathComponent("links-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: base) }
        let home = base.appendingPathComponent("home"), elsewhere = base.appendingPathComponent("drive/code")
        try fm.createDirectory(at: elsewhere.appendingPathComponent("App/.git"), withIntermediateDirectories: true)
        try fm.createDirectory(at: base.appendingPathComponent("other/Hidden/.git"), withIntermediateDirectories: true)
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: home.appendingPathComponent("Developer"), withDestinationURL: elsewhere)
        try fm.createSymbolicLink(at: home.appendingPathComponent("Code"), withDestinationURL: elsewhere)
        try fm.createSymbolicLink(at: elsewhere.appendingPathComponent("linked"), withDestinationURL: base.appendingPathComponent("other"))
        let found = SystemDataProjectFinder.findRepositories(home: home, roots: ["Developer", "Code"], customRoots: [elsewhere.path])
        #expect(found.repositories == [elsewhere.appendingPathComponent("App").path])
    }

    @Test func addedFoldersAreKeptOnceHoweverTheyAreWritten() {
        let home = NSHomeDirectory()
        var roots = GitRepositorySearch.adding("~/Work/", to: [])
        #expect(roots == [home + "/Work"])
        roots = GitRepositorySearch.adding(home + "/Other/../Work", to: roots)
        #expect(roots == [home + "/Work"])
        roots = GitRepositorySearch.adding("/Volumes/Ş Disk/Code", to: roots)
        #expect(roots == [home + "/Work", "/Volumes/Ş Disk/Code"])
        #expect(GitRepositorySearch.adding("relative/path", to: roots) == roots)
        #expect(GitRepositorySearch.adding("/", to: roots) == roots, "the whole disk is not a project folder")
        #expect(GitRepositorySearch.removing("/Volumes/Ş Disk/Code/", from: roots) == [home + "/Work"])
    }

    @Test func aRootThatCannotBeListedIsReported() throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent("locked-\(UUID().uuidString)")
        let locked = home.appendingPathComponent("Documents")
        try fm.createDirectory(at: locked, withIntermediateDirectories: true)
        defer {
            try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path)
            try? fm.removeItem(at: home)
        }
        try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        let found = SystemDataProjectFinder.findRepositories(home: home, roots: ["Documents"])
        #expect(found.unreadableRoots == [locked.path])
        #expect(GitSearchRootState.of(locked.path) == .unreadable)
        #expect(GitSearchRootState.of(home.appendingPathComponent("none").path) == .missing)
    }

    @Test func aSearchThatReachesTheRepositoryLimitSaysSo() throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent("many-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: home) }
        for index in 0...SystemDataProjectFinder.maximumRepositories {
            try fm.createDirectory(at: home.appendingPathComponent("Projects/repo\(index)/.git"), withIntermediateDirectories: true)
        }
        let found = SystemDataProjectFinder.findRepositories(home: home, roots: ["Projects"])
        #expect(found.repositories.count == SystemDataProjectFinder.maximumRepositories)
        #expect(found.truncated)
    }
}

struct SafeGitTests {
    @Test(arguments: ["filter.lfs.clean", "filter.x.smudge", "filter.x.process", "core.fsmonitor", "core.sshcommand",
                      "core.askpass", "core.editor", "core.pager", "core.gitproxy", "diff.img.textconv", "diff.img.command",
                      "merge.ours.driver", "include.path", "includeif.gitdir:~/work/.path", "uploadpack.packobjectshook",
                      "credential.helper", "credential.https://example.com.helper", "FILTER.X.CLEAN",
                      // A promisor remote lets git fetch missing objects on its own, starting the remote's commands.
                      "remote.origin.uploadpack", "remote.origin.receivepack", "remote.origin.vcs", "remote.origin.promisor",
                      "remote.a.b.uploadpack", "extensions.partialclone", "promisor.acceptfromserver", "protocol.allow",
                      "protocol.file.allow", "hook.lint.command", "hook.lint.event", "gc.recentobjectshook", "gpg.program",
                      "gpg.ssh.program", "gpg.x509.program", "gpg.ssh.defaultkeycommand", "sequence.editor", "pager.status",
                      "interactive.difffilter", "trailer.sign.command", "trailer.sign.cmd", "submodule.lib.update",
                      "sendemail.tocmd", "sendemail.smtpserver", "imap.tunnel", "diff.external", "core.alternaterefscommand",
                      "difftool.x.cmd", "difftool.x.path", "mergetool.x.cmd", "mergetool.x.path", "man.x.cmd", "man.x.path",
                      "browser.x.cmd", "browser.x.path", "guitool.x.cmd", "instaweb.httpd"])
    func everyKeyThatRunsAProgramIsRejected(key: String) {
        #expect(SafeGit.rejectedKeys([key]) == [key])
    }

    @Test func ordinaryKeysAreAllowed() {
        let keys = ["core.filemode", "core.autocrlf", "core.bare", "remote.origin.url", "remote.origin.fetch", "branch.main.merge",
                    "user.name", "diff.renames", "merge.ff", "core.fsmonitorhookversion", "core.hookspath", "remote.origin.pushurl",
                    "remote.origin.partialclonefilter", "remote.origin.tagopt", "submodule.lib.url", "submodule.lib.active",
                    "gpg.format", "core.repositoryformatversion", "extensions.worktreeconfig", "core.logallrefupdates"]
        #expect(SafeGit.rejectedKeys(keys).isEmpty)
    }

    /// A throwaway repository folder with the given config files; git reads them, nothing runs.
    private struct Fixture {
        let root: URL
        var path: String { root.path }

        init(config: String?, worktreeConfig: String? = nil) throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent("safegit-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: root.appendingPathComponent(".git"), withIntermediateDirectories: true)
            if let config { try write(config, to: ".git/config") }
            if let worktreeConfig { try write(worktreeConfig, to: ".git/config.worktree") }
        }

        func write(_ text: String, to relative: String) throws {
            let url = root.appendingPathComponent(relative)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }

        func remove() { try? FileManager.default.removeItem(at: root) }
    }

    @Test(arguments: [
        ("[filter \"lfs\"]\n\tclean = git-lfs clean -- %f", "filter.lfs.clean"),
        ("[filter \"x\"]\n\tsmudge = ./run.sh", "filter.x.smudge"),
        ("[filter \"x\"]\n\tprocess = ./run.sh", "filter.x.process"),
        ("[core]\n\tfsmonitor = ./watch", "core.fsmonitor"),
        ("[core]\n\tsshCommand = ./ssh", "core.sshcommand"),
        ("[core]\n\taskPass = ./ask", "core.askpass"),
        ("[core]\n\teditor = vim", "core.editor"),
        ("[core]\n\tpager = ./page", "core.pager"),
        ("[diff \"img\"]\n\ttextconv = ./conv", "diff.img.textconv"),
        ("[diff \"img\"]\n\tcommand = ./diff", "diff.img.command"),
        ("[include]\n\tpath = ../other.config", "include.path"),
        ("[includeIf \"gitdir:~/work/\"]\n\tpath = work.config", "includeif.gitdir:~/work/.path"),
        ("[uploadpack]\n\tpackObjectsHook = ./hook", "uploadpack.packobjectshook"),
        ("[credential]\n\thelper = ./helper", "credential.helper"),
        ("[CORE]\n\tPager = ./page", "core.pager"),
        ("[core.sub]\n\tx = 1\n[filter.Old]\n\tclean = ./run", "filter.old.clean"),
        // Git ends lines only at a line feed: a Unicode line separator is part of the name.
        ("[filter \"a\u{2028}b\"]\n\tclean = ./run", "filter.a\u{2028}b.clean"),
        // A value continued onto the next line hides nothing: git reads the key that follows.
        ("[core]\n\tx = a \\\n[user]\n\tname = b\n[core]\n\tfsmonitor = ./watch", "core.fsmonitor"),
    ])
    func gitReadsTheConfigAndEveryProgramKeyIsRefused(config: String, key: String) async throws {
        let fixture = try Fixture(config: config)
        defer { fixture.remove() }
        let refusal = await SafeGit().refusal(for: fixture.path)
        #expect(refusal == .configRunsPrograms([key]))
    }

    @Test func refusalsCoverOwnershipTheWorktreeConfigAndSubmodules() async throws {
        let safe = try Fixture(config: "[core]\n\tbare = false\n[remote \"origin\"]\n\turl = git@example.com:x.git\n[user]\n\tname = Ş")
        let worktree = try Fixture(config: "[core]\n\tbare = false", worktreeConfig: "[core]\n\tfsmonitor = ./watch")
        let submodule = try Fixture(config: "[core]\n\tbare = false")
        try submodule.write("[filter \"x\"]\n\tclean = ./run", to: ".git/modules/lib/modules/inner/config")
        let broken = try Fixture(config: "[core\n\tbare = false")
        defer { [safe, worktree, submodule, broken].forEach { $0.remove() } }
        let git = SafeGit()
        let safeRefusal = await git.refusal(for: safe.path)
        #expect(safeRefusal == nil)
        let foreign = await git.refusal(for: safe.path, currentUser: getuid() + 1)
        #expect(foreign == .foreignOwner)
        let worktreeRefusal = await git.refusal(for: worktree.path)
        #expect(worktreeRefusal == .configRunsPrograms(["core.fsmonitor"]))
        let submoduleRefusal = await git.refusal(for: submodule.path)
        #expect(submoduleRefusal == .configRunsPrograms(["filter.x.clean"]))
        let brokenRefusal = await git.refusal(for: broken.path)
        #expect(brokenRefusal == .unreadableConfig, "a config git cannot read is refused")
        let missing = await git.refusal(for: "/no/such/repository")
        #expect(missing == .unreadableConfig)
    }

    @Test func aRepositoryWithItsOwnHooksIsReadButItsHooksNeverRun() async throws {
        let developer = try #require(SafeGit.selectedDeveloperDirectory())
        let git = developer + "/usr/bin/git"
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("safegit-hooks-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let marker = root.appendingPathComponent("hook-ran")
        let hooks = root.appendingPathComponent("repo/.githooks")
        try FileManager.default.createDirectory(at: hooks, withIntermediateDirectories: true)
        let hook = hooks.appendingPathComponent("pre-commit")
        try Data("#!/bin/sh\ntouch '\(marker.path)'\n".utf8).write(to: hook)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hook.path)
        let repo = root.appendingPathComponent("repo").path
        for arguments in [["init", "-q"], ["config", "core.hooksPath", ".githooks"], ["config", "user.name", "t"], ["config", "user.email", "t@example.com"]] {
            #expect(try await BoundedProcess.run(git, ["-C", repo] + arguments, timeout: 120).status == 0)
        }
        let refusal = await SafeGit().refusal(for: repo)
        #expect(refusal == nil, "core.hooksPath alone does not stop the read")
        let results = await GitProjectScanner(runner: SafeGit()).scan([repo])
        guard case .read? = results.first else { Issue.record("not read: \(results)"); return }

        // Even a command that would fire the hook does not, because of SafeGit's own core.hooksPath.
        _ = try await SafeGit().run(["commit", "-q", "--allow-empty", "-m", "a"], in: repo, timeout: 120)
        #expect(!FileManager.default.fileExists(atPath: marker.path), "SafeGit never runs the repository's hooks")
        // The hook itself is live: plain git runs it.
        #expect(try await BoundedProcess.run(git, ["-C", repo, "commit", "-q", "--allow-empty", "-m", "b"], timeout: 120).status == 0)
        #expect(FileManager.default.fileExists(atPath: marker.path))
    }

    @Test func aChangedConfigIsCheckedAgain() async throws {
        let fixture = try Fixture(config: "[core]\n\tbare = false")
        defer { fixture.remove() }
        let git = SafeGit()
        let before = await git.refusal(for: fixture.path)
        #expect(before == nil)
        try fixture.write("[core]\n\tbare = false\n\tpager = ./page", to: ".git/config")
        let after = await git.refusal(for: fixture.path)
        #expect(after == .configRunsPrograms(["core.pager"]))
    }

    @Test func theGitFolderIsFoundTheWayGitFindsIt() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("safegit-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("wt"), withIntermediateDirectories: true)
        // Git keeps the trailing space: the folder is "evil ", not "evil".
        try Data("gitdir: ../evil \n".utf8).write(to: root.appendingPathComponent("wt/.git"))
        #expect(SafeGit.gitDirectory(root.appendingPathComponent("wt").path, strict: true) == root.path + "/wt/../evil ")
        try Data("not a pointer".utf8).write(to: root.appendingPathComponent("wt/.git"))
        #expect(SafeGit.gitDirectory(root.appendingPathComponent("wt").path, strict: true) == nil)
    }

    @Test func aLinkedWorktreeIsJudgedByTheSharedConfigToo() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("safegit-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let common = root.appendingPathComponent("main/.git")
        try FileManager.default.createDirectory(at: common.appendingPathComponent("worktrees/wt"), withIntermediateDirectories: true)
        try Data("[filter \"x\"]\n\tsmudge = ./evil".utf8).write(to: common.appendingPathComponent("config"))
        try Data("../..\n".utf8).write(to: common.appendingPathComponent("worktrees/wt/commondir"))
        try FileManager.default.createDirectory(at: root.appendingPathComponent("wt"), withIntermediateDirectories: true)
        try Data("gitdir: \(common.path)/worktrees/wt\n".utf8).write(to: root.appendingPathComponent("wt/.git"))
        let refusal = await SafeGit().refusal(for: root.appendingPathComponent("wt").path)
        #expect(refusal == .configRunsPrograms(["filter.x.smudge"]))
    }

    @Test func theRunnerRefusesBeforeGitStartsAndTheScannerSkips() async throws {
        let fixture = try Fixture(config: "[core]\n\tpager = ./evil")
        defer { fixture.remove() }
        await #expect(throws: GitCommandError.refused(.configRunsPrograms(["core.pager"]))) {
            try await SafeGit().run(["status"], in: fixture.path, timeout: 5)
        }
        let git = FakeGit()
        git.refused = [fixture.path: .configRunsPrograms(["core.pager"])]
        let results = await GitProjectScanner(runner: git).scan([fixture.path])
        #expect(results == [.skipped(path: fixture.path, reason: .configRunsPrograms(["core.pager"]))])
        #expect(git.calls == 0, "no git ran in a repository whose config runs programs")
    }

    /// Runs plain git (not `SafeGit`) to prepare a fixture; `-c` keeps the fixture's own config from running anything.
    private static func plainGit(_ arguments: [String], in directory: String) async throws {
        let developer = try #require(SafeGit.selectedDeveloperDirectory())
        let result = try await BoundedProcess.run(developer + "/usr/bin/git", ["-C", directory] + arguments, timeout: 120,
                                                  environment: SafeGit.environment())
        #expect(result.status == 0, "git \(arguments): \(result.errorOutput)")
    }

    /// A repository whose HEAD commit is missing and whose promisor remote's upload-pack is a command that leaves a
    /// marker: git that fetches the missing commit on its own runs it.
    private static func lazyFetchRepository(in root: URL, marker: URL) async throws -> String {
        let repo = root.appendingPathComponent("repo").path
        try FileManager.default.createDirectory(atPath: repo, withIntermediateDirectories: true)
        try await plainGit(["init", "-q"], in: repo)
        try await plainGit(["-c", "user.name=t", "-c", "user.email=t@example.com", "commit", "-q", "--allow-empty", "-m", "a"], in: repo)
        let developer = try #require(SafeGit.selectedDeveloperDirectory())
        let head = try await BoundedProcess.run(developer + "/usr/bin/git", ["-C", repo, "rev-parse", "HEAD"], timeout: 120,
                                                environment: SafeGit.environment()).output.trimmingCharacters(in: .whitespacesAndNewlines)
        try FileManager.default.removeItem(atPath: repo + "/.git/objects/" + head.prefix(2) + "/" + head.dropFirst(2))
        for (key, value) in [("core.repositoryformatversion", "1"), ("extensions.partialclone", "origin"),
                             ("remote.origin.url", root.appendingPathComponent("missing").path), ("remote.origin.promisor", "true"),
                             ("remote.origin.uploadpack", "touch '\(marker.path)'; false"), ("protocol.file.allow", "always")] {
            try await plainGit(["config", key, value], in: repo)
        }
        return repo
    }

    @Test func theIdentityIsReadFromTheRepositoryConfigWhichWinsOverTheUsersOwn() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("safegit-identity-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = root.appendingPathComponent("repo").path
        try FileManager.default.createDirectory(atPath: repo, withIntermediateDirectories: true)
        try await Self.plainGit(["init", "-q"], in: repo)
        try await Self.plainGit(["config", "user.email", "ş@example.com"], in: repo)
        try await Self.plainGit(["config", "commit.gpgsign", "on"], in: repo)
        let identity = try await SafeGit().identity(in: repo, timeout: 60)
        #expect(identity == GitIdentity(email: "ş@example.com", signsCommits: true))
        try await Self.plainGit(["config", "commit.gpgsign", "false"], in: repo)
        let unsigned = try await SafeGit().identity(in: repo, timeout: 60)
        #expect(unsigned.signsCommits == false)
    }

    @Test func aPromisorRemoteIsRefusedAndNeverFetchesOnItsOwn() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("safegit-lazy-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let marker = root.appendingPathComponent("fetch-ran")
        let repo = try await Self.lazyFetchRepository(in: root, marker: marker)

        let refusal = await SafeGit().refusal(for: repo)
        #expect(refusal == .configRunsPrograms(["extensions.partialclone", "protocol.file.allow", "remote.origin.promisor",
                                                "remote.origin.uploadpack"]))
        _ = await GitProjectScanner(runner: SafeGit()).scan([repo])
        #expect(!FileManager.default.fileExists(atPath: marker.path))

        // Even with the key check out of the way, SafeGit's own options and environment stop the fetch.
        let developer = try #require(SafeGit.selectedDeveloperDirectory())
        let layout = try #require(SafeGit.layout(of: repo))
        for command in [["status", "--porcelain=v2"], ["for-each-ref", "--format=%(subject)", "refs/heads"]] {
            _ = try await BoundedProcess.run(developer + "/usr/bin/git", SafeGit.commandLine(command, in: repo, layout: layout),
                                             timeout: 60, environment: SafeGit.environment(for: layout))
        }
        #expect(!FileManager.default.fileExists(atPath: marker.path), "no lazy fetch ran the remote's upload-pack")
        // The fixture is live: plain git fetches and runs it.
        _ = try await BoundedProcess.run(developer + "/usr/bin/git", ["-C", repo, "status"], timeout: 60,
                                         environment: ["PATH": "/usr/bin:/bin", "GIT_CONFIG_NOSYSTEM": "1"])
        #expect(FileManager.default.fileExists(atPath: marker.path))
    }

    /// An empty `.git` folder with a git folder's files beside it: git, left to find the repository itself, takes the
    /// project folder as the git folder and reads the `config` there.
    @Test func gitNeverLooksForTheRepositoryOnItsOwn() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("safegit-layout-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let marker = root.appendingPathComponent("filter-ran")
        let repo = root.appendingPathComponent("repo").path
        try FileManager.default.createDirectory(atPath: repo, withIntermediateDirectories: true)
        try await Self.plainGit(["init", "-q", "--bare"], in: repo)
        try FileManager.default.createDirectory(atPath: repo + "/.git", withIntermediateDirectories: true)
        try Data("[core]\n\trepositoryformatversion = 0\n\tbare = false\n\tworktree = .\n[filter \"x\"]\n\tclean = touch '\(marker.path)'\n".utf8)
            .write(to: URL(filePath: repo + "/config"))
        try Data("f filter=x\n".utf8).write(to: URL(filePath: repo + "/.gitattributes"))
        try Data("a\n".utf8).write(to: URL(filePath: repo + "/f"))
        try await Self.plainGit(["-c", "filter.x.clean=cat", "add", "f"], in: repo)
        // Same size, newer time: git must read the file again, through its clean filter.
        try Data("b\n".utf8).write(to: URL(filePath: repo + "/f"))
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: repo + "/f")

        let refusal = await SafeGit().refusal(for: repo)
        #expect(refusal == .unreadableConfig, "a git folder without its own config is refused")
        await #expect(throws: GitCommandError.refused(.unreadableConfig)) {
            try await SafeGit().run(["status", "--porcelain=v2"], in: repo, timeout: 60)
        }
        #expect(!FileManager.default.fileExists(atPath: marker.path))
        // The fixture is live: git left to find the repository itself runs the filter.
        let developer = try #require(SafeGit.selectedDeveloperDirectory())
        _ = try await BoundedProcess.run(developer + "/usr/bin/git", ["-C", repo, "status", "--porcelain"], timeout: 60,
                                         environment: SafeGit.environment())
        #expect(FileManager.default.fileExists(atPath: marker.path))
    }

    /// Foundation drops a byte order mark that git keeps: `commondir` would name one folder to the check and another
    /// to git.
    @Test func aCommondirReadDifferentlyFromGitIsRefused() async throws {
        let fixture = try Fixture(config: "[core]\n\tbare = false")
        defer { fixture.remove() }
        try fixture.write("[core]\n\tbare = false", to: ".git/c/config")
        try fixture.write("[filter \"x\"]\n\tclean = ./run", to: ".git/\u{FEFF}c/config")
        try fixture.write("\u{FEFF}c\n", to: ".git/commondir")
        let refusal = await SafeGit().refusal(for: fixture.path)
        #expect(refusal == .unreadableConfig)
        try fixture.write("c\n", to: ".git/commondir")
        let layout = try #require(SafeGit.layout(of: fixture.path))
        #expect(SafeGit.environment(for: layout)["GIT_COMMON_DIR"] == fixture.path + "/.git/c", "git gets the folder that was checked")
    }

    @Test func everyCommandNamesTheGitFolderAndWorkTree() throws {
        let fixture = try Fixture(config: "[core]\n\tbare = false")
        defer { fixture.remove() }
        let layout = try #require(SafeGit.layout(of: fixture.path))
        #expect(layout == SafeGit.Layout(gitDir: fixture.path + "/.git", commonDir: fixture.path + "/.git"))
        let line = SafeGit.commandLine(["status"], in: fixture.path, layout: layout)
        #expect(line.suffix(3) == ["--git-dir=" + fixture.path + "/.git", "--work-tree=" + fixture.path, "status"])
        #expect(SafeGit.layout(of: "relative/path") == nil, "only absolute paths: git would read a relative one from elsewhere")
    }

    @Test func gitRunsWithoutSystemConfigPromptsOrLocks() {
        let environment = SafeGit.environment(from: ["HOME": "/Users/me", "GIT_DIR": "/elsewhere", "SECRET_TOKEN": "x"])
        #expect(environment["GIT_CONFIG_NOSYSTEM"] == "1")
        #expect(environment["GIT_TERMINAL_PROMPT"] == "0")
        #expect(environment["GIT_ASKPASS"] == "/usr/bin/false")
        #expect(environment["GIT_OPTIONAL_LOCKS"] == "0")
        #expect(environment["GIT_NO_LAZY_FETCH"] == "1")
        #expect(environment["GIT_ALLOW_PROTOCOL"] == "", "set and empty: no transport at all, whatever the config allows")
        #expect(SafeGit.readOnlyOptions.contains("protocol.allow=never"))
        #expect(environment["GIT_DIR"] == nil, "an inherited GIT_DIR would point git elsewhere")
        #expect(environment["SECRET_TOKEN"] == nil)
        #expect(SafeGit.readOnlyOptions.contains("core.hooksPath=/dev/null"))
        #expect(SafeGit.readOnlyOptions.contains("submodule.recurse=false"))
    }
}
