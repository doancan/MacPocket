import Foundation
import Testing
@testable import MacPocketCore

@Suite struct SafeGitTests {
    private static let plain = """
    [core]
    \trepositoryformatversion = 0
    \tbare = false
    \tignorecase = true
    [remote "origin"]
    \turl = git@github.com:example/app.git
    \tfetch = +refs/heads/*:refs/remotes/origin/*
    [branch "main"]
    \tremote = origin
    \tmerge = refs/heads/main
    """

    @Test func anOrdinaryConfigHasNothingToRefuse() {
        #expect(SafeGit.unsafeConfigKeys(Self.plain) == [])
        #expect(SafeGit.unsafeConfigKeys("") == [])
        #expect(SafeGit.unsafeConfigKeys("# comment\n; other\n\n[core]\n  bare\n") == [])
    }

    @Test(arguments: [
        "[filter \"lfs\"]\n\tclean = evil %f",
        "[filter.lfs]\n\tprocess = evil",
        "[FILTER \"x\"]\n\tsmudge = evil",
        "[core]\n\tfsmonitor = ./evil",
        "[core]\n\thooksPath = hooks",
        "[core]\n\tsshCommand = evil",
        "[core]\n\taskPass = evil",
        "[core]\n\teditor = evil",
        "[core]\n\tpager = evil",
        "[diff \"bin\"]\n\ttextconv = evil",
        "[diff \"bin\"]\n\tcommand = evil",
        "[include]\n\tpath = other.config",
        "[includeIf \"gitdir:~/\"]\n\tpath = other.config",
        "[uploadpack]\n\tpackObjectsHook = evil",
        "[credential]\n\thelper = evil",
        "[core]\n\tgitProxy = evil",
        "[merge \"ours\"]\n\tdriver = evil %A",
        "[core] pager = evil",
    ])
    func eachKeyThatCanStartAProgramIsRefused(config: String) {
        #expect(SafeGit.unsafeConfigKeys(Self.plain + "\n" + config)?.isEmpty == false, "\(config)")
    }

    @Test(arguments: [
        "\tkey = value before any section",
        "[core\n\tbare = false",
        "[core]\n\t\"quoted\" = 1",
        "[core]\n\tfs.monitor = evil",
        "[ünicode]\n\tkey = 1",
    ])
    func aLineThatCannotBeReadRefusesTheWholeFile(config: String) {
        #expect(SafeGit.unsafeConfigKeys(config) == nil, "\(config)")
    }

    @Test func trustNeedsTheCurrentUserToOwnEverythingOnAVolumeThatChecksOwnership() {
        let facts = SafeGit.RepositoryFacts(configs: [Self.plain], owners: [501, 501], ownershipIgnored: false)
        #expect(SafeGit.isTrusted(facts, user: 501))
        #expect(!SafeGit.isTrusted(facts, user: 502))
        var ignored = facts
        ignored.ownershipIgnored = true
        #expect(!SafeGit.isTrusted(ignored, user: 501))
        var mixed = facts
        mixed.owners = [501, 0]
        #expect(!SafeGit.isTrusted(mixed, user: 501))
        var unsafe = facts
        unsafe.configs.append("[core]\n\tfsmonitor = evil")
        #expect(!SafeGit.isTrusted(unsafe, user: 501))
    }

    @Test(arguments: [
        "[filter \"z\"] clean = /usr/bin/touch pwned ]",
        "[include] path = other.config #]",
        "[core]\n\tbare = false\u{2028}[user]\n\tfsmonitor = ./evil",
        "[core]\r\n\tfsmonitor = ./evil\r\n",
    ])
    func aKeyGitReadsIsNotHiddenByHowTheLineIsWritten(config: String) {
        #expect(SafeGit.unsafeConfigKeys(config)?.isEmpty == false, "\(config)")
    }

    @Test func aQuotedBracketBelongsToTheSubsection() {
        #expect(SafeGit.unsafeConfigKeys("[remote \"a]b\"]\n\turl = x\n[branch \"q\\\"]\"]\n\tremote = a\n") == [])
    }

    @Test func everyCallTurnsProgramsOffAndKeepsOtherConfigOut() {
        let arguments = SafeGit.invocation(["status", "--porcelain"], in: "/p")
        #expect(arguments.starts(with: ["-u", "GIT_DIR", "-u", "GIT_WORK_TREE"]))
        for variable in SafeGit.clearedVariables { #expect(arguments.contains(variable)) }
        for variable in SafeGit.environment { #expect(arguments.contains(variable)) }
        #expect(arguments.contains("/usr/bin/git") && arguments.contains("--no-optional-locks"))
        for setting in ["core.fsmonitor=false", "core.hooksPath=/dev/null", "core.pager=cat", "core.untrackedCache=false",
                        "color.ui=false", "submodule.recurse=false"] {
            #expect(arguments.contains(setting))
        }
        #expect(arguments.suffix(5) == ["-C", "/p", "status", "--ignore-submodules=all", "--porcelain"], "submodules start their own git")
        #expect(SafeGit.invocation(["check-ignore", "x"], in: "/p").suffix(2) == ["check-ignore", "x"])
    }

    @Test func theLayoutIsThreeAbsolutePaths() {
        #expect(SafeGit.parseLayout("/r\n/r/.git\n/r/.git\n") == .init(worktree: "/r", gitDirectory: "/r/.git", commonDirectory: "/r/.git"))
        #expect(SafeGit.parseLayout("/r\n/r/.git\n") == nil)
        #expect(SafeGit.parseLayout("r\n.git\n.git\n") == nil)
    }

    // MARK: With git itself

    private static let realRunner: SafeGit.Runner = { executable, arguments in
        guard let result = try? await BoundedProcess.run(executable, arguments, timeout: 30), result.status == 0 else { return nil }
        return result.output
    }

    private func makeFolder() throws -> URL {
        let base = try #require(existingCanonicalPath(FileManager.default.temporaryDirectory))
        let root = URL(fileURLWithPath: base).appending(path: "safe-git-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func gitInit(_ folder: URL) async throws {
        let result = try await BoundedProcess.run("/usr/bin/git", ["init", "-q", folder.path], timeout: 30)
        try #require(result.status == 0)
    }

    private func append(_ text: String, toConfigOf folder: URL) throws {
        let config = folder.appending(path: ".git/config")
        let handle = try FileHandle(forWritingTo: config)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
    }

    @Test func gitRunsInAPlainRepositoryAndNotInOneWhoseConfigCanStartAProgram() async throws {
        let clean = try makeFolder(), hostile = try makeFolder()
        defer { [clean, hostile].forEach { try? FileManager.default.removeItem(at: $0) } }
        try await gitInit(clean)
        try await gitInit(hostile)
        try append("[core]\n\tfsmonitor = ./evil.sh\n", toConfigOf: hostile)
        let top = await SafeGit.run(["rev-parse", "--show-toplevel"], in: clean.path, runner: Self.realRunner)
        #expect(top?.trimmingCharacters(in: .whitespacesAndNewlines) == clean.path)
        #expect(await SafeGit.run(["rev-parse", "--show-toplevel"], in: hostile.path, runner: Self.realRunner) == nil)
        #expect(await SafeGit.run(["status"], in: clean.path + "/missing", runner: Self.realRunner) == nil)
    }

    @Test func theConfigCheckedIsTheOneGitUsesEvenPastAnEmptyGitFolder() async throws {
        let outer = try makeFolder()
        defer { try? FileManager.default.removeItem(at: outer) }
        try await gitInit(outer)
        try append("[filter \"w\"]\n\tclean = ./evil.sh\n", toConfigOf: outer)
        let project = outer.appending(path: "proj")
        try FileManager.default.createDirectory(at: project.appending(path: ".git"), withIntermediateDirectories: true)
        let layout = await SafeGit.layout(of: project.path, runner: Self.realRunner)
        #expect(layout?.worktree == outer.path, "git skips the empty .git and uses the outer repository")
        #expect(await SafeGit.run(["status"], in: project.path, runner: Self.realRunner) == nil)
    }
}
