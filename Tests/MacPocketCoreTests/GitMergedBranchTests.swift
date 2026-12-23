import Foundation
import Testing
@testable import MacPocketCore

/// Branches merged by squash or rebase keep their own tips, which no remote branch reaches. These repositories are
/// real: each scenario is made with git, then read the way the Projects tab reads it.
struct GitMergedBranchTests {
    private struct Repository {
        let path: String

        init() async throws {
            path = FileManager.default.temporaryDirectory.appendingPathComponent("git-merged-\(UUID().uuidString)").path
            try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
            try await git("init", "-q", "-b", "main")
            try await commit("a", "base")
        }

        func git(_ arguments: String...) async throws {
            let developer = try #require(SafeGit.selectedDeveloperDirectory())
            let result = try await BoundedProcess.run(developer + "/usr/bin/git",
                                                      ["-C", path, "-c", "user.name=t", "-c", "user.email=t@example.com"] + arguments,
                                                      timeout: 60, environment: SafeGit.environment())
            #expect(result.status == 0, "git \(arguments): \(result.errorOutput)")
        }

        /// Writes `file` and commits it.
        func commit(_ file: String, _ text: String) async throws {
            try Data((text + "\n").utf8).write(to: URL(fileURLWithPath: path).appendingPathComponent(file))
            try await git("add", file)
            try await git("commit", "-q", "-m", "\(file): \(text)")
        }

        /// What the remote holds: the local main, as if it had just been pushed.
        func publishMain() async throws {
            try await git("update-ref", "refs/remotes/origin/main", "main")
            try await git("symbolic-ref", "refs/remotes/origin/HEAD", "refs/remotes/origin/main")
        }

        func read() async throws -> GitRepositoryStatus {
            let results = await GitProjectScanner().scan([path], force: true)
            guard case .read(let status) = results.first else { throw ReadFailed(result: results.first) }
            return status
        }

        func remove() { try? FileManager.default.removeItem(atPath: path) }
    }

    private struct ReadFailed: Error { let result: GitProjectResult? }

    /// Commits made on a detached HEAD are on no branch, so a list of branches alone does not show them.
    @Test func aDetachedHeadWithItsOwnCommitsIsNotPushed() async throws {
        let repo = try await Repository()
        defer { repo.remove() }
        try await repo.publishMain()
        try await repo.git("switch", "-q", "--detach", "main")
        #expect(try await repo.read().isPushed, "the commit is on the remote")
        try await repo.commit("w", "mine only")
        let status = try await repo.read()
        #expect(status.isClean)
        #expect(!status.isPushed)
        #expect(status.needsAttention)
    }

    /// A release tag often points at a commit that no branch has; checking it out leaves nothing unsaved.
    @Test func aCheckedOutTagIsPushed() async throws {
        let repo = try await Repository()
        defer { repo.remove() }
        try await repo.publishMain()
        try await repo.git("switch", "-q", "--detach", "main")
        try await repo.commit("v", "release")
        try await repo.git("tag", "v1.0")
        #expect(try await repo.read().isPushed)
    }

    @Test func squashedAndRebasedBranchesAreMergedWhileRealWorkStaysUnpushed() async throws {
        let repo = try await Repository()
        defer { repo.remove() }
        try await repo.git("switch", "-q", "-c", "squashed")
        try await repo.commit("s", "one")
        try await repo.commit("s", "two")
        try await repo.git("switch", "-q", "-c", "rebased", "main")
        try await repo.commit("r", "one")
        try await repo.git("switch", "-q", "-c", "unpushed", "main")
        try await repo.commit("u", "mine only")
        try await repo.git("switch", "-q", "-c", "grown", "main")
        try await repo.commit("g", "merged part")
        try await repo.git("switch", "-q", "-c", "different", "main")
        try await repo.commit("d", "branch version")

        try await repo.git("switch", "-q", "main")
        try await repo.commit("m", "someone else's work")
        try await repo.git("merge", "--squash", "-q", "squashed")
        try await repo.git("commit", "-q", "-m", "squashed (#1)")
        try await repo.git("cherry-pick", "rebased")
        try await repo.git("merge", "--squash", "-q", "grown")
        try await repo.git("commit", "-q", "-m", "grown (#2)")
        try await repo.commit("d", "main version")
        try await repo.commit("m", "later work")
        try await repo.publishMain()
        try await repo.git("switch", "-q", "grown")
        try await repo.commit("g", "added after the merge")
        try await repo.git("switch", "-q", "main")

        let status = try await repo.read()
        #expect(status.mergedBranches == ["rebased", "squashed"])
        #expect(status.unpushedBranches == ["different", "grown", "unpushed"],
                "a commit added after the squash, or the same file changed another way, is still only here")
        #expect(!status.isPushed)
    }

    @Test func aRepositoryWhoseOnlyLocalBranchesAreMergedIsPushed() async throws {
        let repo = try await Repository()
        defer { repo.remove() }
        try await repo.git("switch", "-q", "-c", "feature")
        try await repo.commit("f", "one")
        try await repo.commit("f", "two")
        try await repo.git("switch", "-q", "main")
        try await repo.git("merge", "--squash", "-q", "feature")
        try await repo.git("commit", "-q", "-m", "feature (#3)")
        try await repo.publishMain()

        let status = try await repo.read()
        #expect(status.mergedBranches == ["feature"])
        #expect(status.unpushedBranches.isEmpty)
        #expect(status.isPushed)
    }

    @Test func aSquashOnlyInTheLocalMainIsNotOnARemote() async throws {
        let repo = try await Repository()
        defer { repo.remove() }
        try await repo.publishMain()
        try await repo.git("switch", "-q", "-c", "feature")
        try await repo.commit("f", "one")
        try await repo.git("switch", "-q", "main")
        try await repo.git("merge", "--squash", "-q", "feature")
        try await repo.git("commit", "-q", "-m", "feature, not pushed")

        let status = try await repo.read()
        #expect(status.mergedBranches.isEmpty, "the squash commit exists only in the local main")
        #expect(status.unpushedBranches == ["feature", "main"])
    }
}
