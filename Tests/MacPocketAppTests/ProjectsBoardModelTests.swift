import Foundation
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore
import MacPocketTestSupport

/// Answers git from fixtures; nothing runs git on this Mac.
private struct MissingGit: GitRunning {
    var isAvailable: Bool { false }
    func refusal(for repository: String) async -> SafeGit.Refusal? { nil }
    func run(_ arguments: [String], in repository: String, timeout: TimeInterval) async throws(GitCommandError) -> String { throw .gitMissing }
}

private struct FixtureGit: GitRunning {
    func refusal(for repository: String) async -> SafeGit.Refusal? { repository.hasSuffix("Foreign") ? .foreignOwner : nil }

    func run(_ arguments: [String], in repository: String, timeout: TimeInterval) async throws(GitCommandError) -> String {
        if repository.hasSuffix("Broken") { throw .failed("fatal: bad object") }
        let dirty = repository.hasSuffix("Dirty")
        switch arguments.first {
        case "status": return "# branch.head main\n# branch.upstream origin/main\n# branch.ab +0 -0\n" + (dirty ? "? new.txt\n" : "")
        case "for-each-ref":
            if arguments.contains("refs/remotes") { return "refs/remotes/origin/main\n" }
            return arguments.contains { $0.hasPrefix("--merged") } ? "refs/heads/main\n"
            : "refs/heads/main\u{0}origin/main\u{0}\u{0}\(repository.hasSuffix("Old") ? 1_700_000_000 : 1_796_000_000)\u{0}c1\n"
        case "worktree": return "worktree \(repository)\nbranch refs/heads/main\n\n"
        case "symbolic-ref": return "origin/main\n"
        case "rev-list": return "c2\n"
        default: return ""
        }
    }
}

@MainActor
final class ProjectsBoardModelTests: XCTestCase {
    private func model(_ paths: [String]) -> ProjectsBoardModel {
        ProjectsBoardModel(scanner: GitProjectScanner(runner: FixtureGit()), findRepositories: { _ in GitRepositorySearchResult(repositories: paths) }, footprints: { [] }, scanServers: { LocalServerScan(servers: [], lanAddress: nil) })
    }

    func testProjectsThatNeedSomethingComeFirstThenTheRecentOnesAndUnreadableLast() async {
        let board = model(["/p/Old", "/p/Broken", "/p/New", "/p/Dirty"])
        await board.load()
        XCTAssertEqual(board.phase, .loaded)
        XCTAssertEqual(board.results.map(\.path), ["/p/Dirty", "/p/New", "/p/Old", "/p/Broken"])
        XCTAssertEqual(board.summary.projects, 4)
        XCTAssertEqual(board.summary.dirty, 1)
    }

    func testTheAttentionFilterAndSearchNarrowTheList() async {
        let board = model(["/p/Old", "/p/Broken", "/p/Dirty"])
        await board.load()
        board.filter = .attention
        XCTAssertEqual(board.visible.map(\.path), ["/p/Dirty", "/p/Broken"], "an unreadable project needs a look too")
        board.filter = .all
        board.search = "old"
        XCTAssertEqual(board.visible.map(\.path), ["/p/Old"])
        board.search = "main"
        XCTAssertEqual(board.visible.count, 2, "the branch name matches")
    }

    func testARefusedRepositoryIsListedLastAndNeedsALook() async {
        let board = ProjectsBoardModel(scanner: GitProjectScanner(runner: FixtureGit()),
                                       findRepositories: { _ in GitRepositorySearchResult(repositories: ["/p/Foreign", "/p/New"]) }, footprints: { [] }, scanServers: { LocalServerScan(servers: [], lanAddress: nil) })
        await board.load()
        XCTAssertEqual(board.results, [board.results[0], .skipped(path: "/p/Foreign", reason: .foreignOwner)])
        XCTAssertEqual(board.results.first?.path, "/p/New")
        board.filter = .attention
        XCTAssertEqual(board.visible.map(\.path), ["/p/Foreign"])
    }

    func testRunningServersOfTheProjectsAreListedAndAFailedListingSaysWhy() async {
        let servers = [(Int32(1), 4000, "/p/New/web"), (Int32(2), 9000, "/elsewhere")].map { pid, port, folder in
            LocalServer(owner: PortOwner(pid: pid, command: "node", sockets: [ListeningSocket(transport: .tcp, address: "127.0.0.1", port: port, isIPv6: false)]),
                        workingDirectory: folder, kind: nil)
        }
        let board = ProjectsBoardModel(scanner: GitProjectScanner(runner: FixtureGit()), findRepositories: { _ in GitRepositorySearchResult(repositories: ["/p/New"]) }, footprints: { [] },
                                       scanServers: { LocalServerScan(servers: servers, lanAddress: "192.168.1.20") })
        await board.load()
        XCTAssertEqual(board.localServers.map(\.id), [1], "only a server inside a project, or of a known kind")
        XCTAssertNil(board.serverError)

        let failing = ProjectsBoardModel(scanner: GitProjectScanner(runner: FixtureGit()), findRepositories: { _ in GitRepositorySearchResult(repositories: ["/p/New"]) }, footprints: { [] },
                                         scanServers: { () async throws(LocalServerScanError) -> LocalServerScan in throw .timedOut })
        await failing.load()
        XCTAssertEqual(failing.phase, .loaded, "the projects still show")
        XCTAssertEqual(failing.serverError, LocalServerScanError.timedOut.localizedDescription)
    }

    func testBuildFoldersBelongToTheInnermostRepository() {
        func footprint(_ path: String, _ bytes: Int64, deleted: Bool = false) -> SystemDataProjectFootprint {
            SystemDataProjectFootprint(path: path, name: "", items: [], bytes: bytes, idleDays: nil, isDeleted: deleted)
        }
        let sizes = ProjectsBoardModel.buildBytes(of: ["/p/Mono", "/p/Mono/packages/app", "/p/Other"],
                                                  footprints: [footprint("/p/Mono", 10), footprint("/p/Mono/packages/web", 5),
                                                               footprint("/p/Mono/packages/app", 7), footprint("/p/Gone", 99, deleted: true),
                                                               footprint("/p/Other2", 3)])
        XCTAssertEqual(sizes, ["/p/Mono": 15, "/p/Mono/packages/app": 7])
    }

    func testWithoutGitThePageSaysSoInsteadOfFailingEveryRow() async {
        let board = ProjectsBoardModel(scanner: GitProjectScanner(runner: MissingGit()),
                                       findRepositories: { _ in GitRepositorySearchResult(repositories: ["/p/New"]) }, footprints: { [] },
                                       scanServers: { LocalServerScan(servers: [], lanAddress: nil) })
        await board.load()
        XCTAssertEqual(board.phase, .toolMissing)
        XCTAssertTrue(board.results.isEmpty)
    }

    func testTheSearchLimitsOfTheLastSearchAreKept() async {
        let board = ProjectsBoardModel(scanner: GitProjectScanner(runner: FixtureGit()),
                                       findRepositories: { _ in GitRepositorySearchResult(repositories: ["/p/New"], truncated: true, unreadableRoots: ["/Users/me/Desktop"]) },
                                       footprints: { [] }, scanServers: { LocalServerScan(servers: [], lanAddress: nil) })
        await board.load()
        XCTAssertTrue(board.searchTruncated)
        XCTAssertEqual(board.unreadableRoots, ["/Users/me/Desktop"])
    }

    func testSearchIgnoresCaseTheSameWayInEveryLanguage() {
        // The bug: a Turkish comparison folds “I” to dotless “ı”, so “invoice” does not find “Invoice”.
        XCTAssertNil("Invoice".range(of: "invoice", options: .caseInsensitive, range: nil, locale: Locale(identifier: "tr_TR")))
        XCTAssertTrue(ProjectsBoardModel.matches("/p/Invoice", query: "invoice"))
        XCTAssertTrue(ProjectsBoardModel.matches("/p/invoice-api", query: "INVOICE"))
        XCTAssertTrue(ProjectsBoardModel.matches("feature/İstanbul", query: "istanbul"))
        XCTAssertTrue(ProjectsBoardModel.matches("/p/Café", query: "cafe"))
        XCTAssertFalse(ProjectsBoardModel.matches("/p/Billing", query: "invoice"))
    }

    func testStoppingAServerSaysWhatHappenedAndListsTheServersAgain() async {
        let scans = SearchLog()
        let server = LocalServer(owner: PortOwner(pid: 41, command: "node", sockets: [ListeningSocket(transport: .tcp, address: "*", port: 5173, isIPv6: false)]),
                                 workingDirectory: "/p/New", kind: .vite)
        let board = ProjectsBoardModel(scanner: GitProjectScanner(runner: FixtureGit()), findRepositories: { _ in GitRepositorySearchResult(repositories: ["/p/New"]) },
                                       footprints: { [] }, scanServers: { scans.append([]); return LocalServerScan(servers: [server], lanAddress: nil) },
                                       defaults: temporaryDefaults())
        await board.load()
        let before = scans.all.count
        await board.stopServer(server) { _ in (.reused, "PID 41 artık başka bir süreç; durdurulmadı. Liste yenilendi.") }
        XCTAssertEqual(board.notice?.tone, .warning)
        XCTAssertEqual(scans.all.count, before + 1, "the list is read again")
        await board.stopServer(server) { _ in (.signalled, "Vite · PID 41 sonlandı.") }
        XCTAssertEqual(board.notice, ProjectsBoardModel.Notice(text: "Vite · PID 41 sonlandı.", tone: .neutral))
        XCTAssertEqual(scans.all.count, before + 2)
    }

    /// The search receives the added folders, each shown with how it reads; one added twice is kept once.
    func testAddedFoldersAreSearchedRememberedAndRemovable() async throws {
        let defaults = temporaryDefaults()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("roots-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Work"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let work = root.appendingPathComponent("Work").path
        let gone = root.appendingPathComponent("Unplugged").path
        let searched = SearchLog()
        let board = ProjectsBoardModel(scanner: GitProjectScanner(runner: FixtureGit()),
                                       findRepositories: { roots in searched.append(roots); return GitRepositorySearchResult(repositories: []) },
                                       footprints: { [] }, scanServers: { LocalServerScan(servers: [], lanAddress: nil) }, defaults: defaults)
        await board.addRoot(work)
        await board.addRoot(work + "/")
        await board.addRoot(gone)
        XCTAssertEqual(searched.all.last, [work, gone])
        XCTAssertEqual(board.customRoots.map(\.state), [.readable(resolved: nil), .missing])
        XCTAssertEqual(defaults.stringArray(forKey: ProjectsBoardModel.customRootsKey), [work, gone], "kept across launches")
        await board.removeRoot(gone)
        XCTAssertEqual(searched.all.last, [work])
        XCTAssertEqual(board.customRoots.map(\.path), [work])
    }
}

/// The folder lists the search was given, in order.
private final class SearchLog: @unchecked Sendable {
    // Guarded by `lock`.
    private let lock = NSLock()
    private var calls: [[String]] = []
    func append(_ roots: [String]) { lock.withLock { calls.append(roots) } }
    var all: [[String]] { lock.withLock { calls } }
}
