import Foundation
import Testing
@testable import MacPocketCore

/// Answers with fixed analytics, or fails, and counts the downloads.
private final class ScriptedAnalytics: HomebrewAnalyticsFetching, @unchecked Sendable {
    // Guarded by `lock`.
    private let lock = NSLock()
    private var count = 0
    private let reply: Result<String, HomebrewPopularError>

    init(_ reply: Result<String, HomebrewPopularError>) { self.reply = reply }

    var downloads: Int { lock.withLock { count } }

    func data(for kind: HomebrewPackageKind, period: HomebrewAnalyticsPeriod) async throws(HomebrewPopularError) -> Data {
        lock.withLock { count += 1 }
        return Data(try reply.get().utf8)
    }
}

@Suite struct HomebrewPopularTests {
    private static let formulae = #"""
    {"category":"formula_install_on_request","total_items":5,"start_date":"2026-11-17","end_date":"2026-12-17","total_count":9562020,
     "items":[{"number":1,"formula":"gh","count":"381,644","percent":"3.99"},
              {"number":2,"formula":"hashicorp/tap/terraform","count":"300,000","percent":"3"},
              {"number":3,"formula":"node","count":"280,132","percent":"2.93"},
              {"number":4,"formula":"--force","count":"1,000","percent":"0"},
              {"number":5,"formula":"gh","count":"10","percent":"0"},
              {"number":6,"formula":"ruby","count":"n/a","percent":"0"},
              {"number":7,"formula":"jq","count":"95","percent":"0"}]}
    """#
    private let start = Date(timeIntervalSince1970: 1_797_000_000)

    private func temporaryCache() -> HomebrewPopularCache {
        HomebrewPopularCache(directory: FileManager.default.temporaryDirectory.appending(path: "popular-\(UUID().uuidString)"))
    }

    @Test func readsTheCountsAndKeepsOnlyNamesBrewCanTakeFromTheCoreLists() throws {
        let list = try HomebrewAnalytics.parse(Data(Self.formulae.utf8), kind: .formula, fetchedAt: start)
        #expect(list.items.map(\.name) == ["gh", "node", "jq"], "taps, options, repeats and unreadable counts are dropped")
        #expect(list.items.map(\.installs) == [381_644, 280_132, 95])
        #expect(list.items.allSatisfy { $0.kind == .formula })
        #expect(list.fetchedAt == start)
        let casks = try HomebrewAnalytics.parse(Data(#"{"items":[{"cask":"visual-studio-code","count":"200,001"}]}"#.utf8), kind: .cask, fetchedAt: start)
        #expect(casks.items.first?.id == HomebrewPackageID(kind: .cask, name: "visual-studio-code"))
        #expect(throws: HomebrewParsers.ParseError.malformed) { try HomebrewAnalytics.parse(Data("<html>".utf8), kind: .cask, fetchedAt: start) }
        #expect(throws: HomebrewParsers.ParseError.malformed) { try HomebrewAnalytics.parse(Data(#"{"total":1}"#.utf8), kind: .cask, fetchedAt: start) }
    }

    @Test func keepsOnlyWhatBrewKnowsInTheSameOrder() throws {
        let list = try HomebrewAnalytics.parse(Data(Self.formulae.utf8), kind: .formula, fetchedAt: start)
        #expect(list.available(in: ["jq", "gh"]).map(\.name) == ["gh", "jq"])
    }

    @Test func aListIsFreshForADay() {
        let list = HomebrewPopularList(kind: .cask, items: [], fetchedAt: start)
        #expect(HomebrewPopularCache.isFresh(list, now: start))
        #expect(HomebrewPopularCache.isFresh(list, now: start.addingTimeInterval(23 * 3600)))
        #expect(!HomebrewPopularCache.isFresh(list, now: start.addingTimeInterval(24 * 3600)))
        #expect(!HomebrewPopularCache.isFresh(list, now: start.addingTimeInterval(-60)), "a list from the future is read again")
    }

    @Test func eachPeriodHasItsOwnFileAndItsOwnCachedList() async throws {
        #expect(HomebrewAnalytics.url(for: .formula, period: .month).absoluteString == "https://formulae.brew.sh/api/analytics/install-on-request/30d.json")
        #expect(HomebrewAnalytics.url(for: .formula, period: .quarter).absoluteString == "https://formulae.brew.sh/api/analytics/install-on-request/90d.json")
        #expect(HomebrewAnalytics.url(for: .cask, period: .year).absoluteString == "https://formulae.brew.sh/api/analytics/cask-install/365d.json")
        let cache = temporaryCache()
        defer { try? FileManager.default.removeItem(at: cache.directory) }
        let source = ScriptedAnalytics(.success(Self.formulae))
        let loader = HomebrewPopularLoader(source: source, cache: cache, now: { [start] in start })
        _ = try await loader.load(.formula, period: .month)
        _ = try await loader.load(.formula, period: .month)
        #expect(source.downloads == 1, "30 days is kept")
        _ = try await loader.load(.formula, period: .year)
        #expect(source.downloads == 2, "365 days is not answered with the 30-day list")
        #expect(cache.read(.formula, period: .quarter) == nil)
        #expect(cache.read(.formula, period: .year) != nil)
    }

    @Test func aFreshCacheIsUsedWithoutDownloading() async throws {
        let cache = temporaryCache()
        defer { try? FileManager.default.removeItem(at: cache.directory) }
        let source = ScriptedAnalytics(.success(Self.formulae))
        let first = HomebrewPopularLoader(source: source, cache: cache, now: { [start] in start })
        let downloaded = try await first.load(.formula, period: .month)
        #expect(!downloaded.isStale)
        #expect(source.downloads == 1)
        let later = HomebrewPopularLoader(source: source, cache: cache, now: { [start] in start.addingTimeInterval(3600) })
        let cached = try await later.load(.formula, period: .month)
        #expect(cached.list == downloaded.list)
        #expect(source.downloads == 1, "an hour later the saved list is shown")
        _ = try await later.load(.formula, period: .month, force: true)
        #expect(source.downloads == 2, "Refresh downloads again")
    }

    @Test func offlineShowsTheSavedListAsOld() async throws {
        let cache = temporaryCache()
        defer { try? FileManager.default.removeItem(at: cache.directory) }
        let saved = HomebrewPopularList(kind: .formula, items: [.init(kind: .formula, name: "gh", installs: 1)], fetchedAt: start)
        try cache.write(saved, period: .month)
        let offline = HomebrewPopularLoader(source: ScriptedAnalytics(.failure(.unreachable)), cache: cache,
                                            now: { [start] in start.addingTimeInterval(2 * 24 * 3600) })
        let result = try await offline.load(.formula, period: .month)
        #expect(result.list == saved)
        #expect(result.isStale)
        #expect(cache.read(.cask, period: .month) == nil, "each kind has its own file")
    }

    @Test func withoutASavedListTheFailureIsReported() async {
        let loader = HomebrewPopularLoader(source: ScriptedAnalytics(.failure(.http(503))), cache: temporaryCache())
        await #expect(throws: HomebrewPopularError.http(503)) { try await loader.load(.cask, period: .month) }
        let garbled = HomebrewPopularLoader(source: ScriptedAnalytics(.success("not json")), cache: nil)
        await #expect(throws: HomebrewPopularError.malformed) { try await garbled.load(.cask, period: .month) }
    }

    @Test func aStoppedDownloadIsNotShownAsAnOldList() async throws {
        let cache = temporaryCache()
        defer { try? FileManager.default.removeItem(at: cache.directory) }
        try cache.write(HomebrewPopularList(kind: .formula, items: [.init(kind: .formula, name: "gh", installs: 1)], fetchedAt: start), period: .month)
        let stopped = HomebrewPopularLoader(source: ScriptedAnalytics(.failure(.cancelled)), cache: cache,
                                            now: { [start] in start.addingTimeInterval(2 * 24 * 3600) })
        await #expect(throws: HomebrewPopularError.cancelled) { try await stopped.load(.formula, period: .month) }
    }

    @Test func aSavedListKeepsOnlyNamesBrewCanTake() throws {
        let cache = temporaryCache()
        defer { try? FileManager.default.removeItem(at: cache.directory) }
        try cache.write(HomebrewPopularList(kind: .formula, items: [.init(kind: .formula, name: "--force", installs: 9),
                                                                    .init(kind: .formula, name: "gh", installs: 1)], fetchedAt: start), period: .month)
        #expect(cache.read(.formula, period: .month)?.items.map(\.name) == ["gh"])
    }
}

@Suite struct HomebrewDiscoverRowTests {
    private func package(_ kind: HomebrewPackageKind, _ name: String, title: String? = nil, summary: String? = nil) -> HomebrewPackage {
        HomebrewPackage(id: .init(kind: kind, name: name), title: title ?? name, summary: summary, homepage: nil, installedVersion: "1",
                        latestVersion: "2", installedOnRequest: true, pinned: false, outdated: false, deprecated: false, disabled: false,
                        dependencies: [], caveats: nil, hasService: false, installedAt: nil, autoUpdates: false, isInstalled: true, tap: nil)
    }

    @Test func mergesBothKindsByInstallsAndHonoursTheFilter() {
        let formulae = [HomebrewPopularity(kind: .formula, name: "gh", installs: 300), .init(kind: .formula, name: "jq", installs: 100)]
        let casks = [HomebrewPopularity(kind: .cask, name: "zed", installs: 200), .init(kind: .cask, name: "tie", installs: 100)]
        #expect(HomebrewDiscover.popular(formulae: formulae, casks: casks, filter: .all).map(\.name) == ["gh", "zed", "jq", "tie"])
        #expect(HomebrewDiscover.popular(formulae: formulae, casks: casks, filter: .formulae).map(\.name) == ["gh", "jq"])
        #expect(HomebrewDiscover.popular(formulae: formulae, casks: casks, filter: .casks).map(\.name) == ["zed", "tie"])
        let many = (0..<80).map { HomebrewPopularity(kind: .formula, name: "tool-\($0)", installs: 1_000 - $0) }
        #expect(HomebrewDiscover.popular(formulae: many, casks: [], filter: .all).count == HomebrewDiscover.popularPerKind)
    }

    @Test func eachRowSaysWhetherItIsInstalledOrHasAnUpdate() throws {
        let node = package(.formula, "node", summary: "JavaScript runtime")
        let editor = package(.cask, "owner/tools/example-editor", title: "Example Editor")
        let jq = package(.formula, "jq")
        let outdated = HomebrewOutdatedItem(id: .init(kind: .cask, name: "example-editor"), installedVersions: ["3.2.1"], latestVersion: "3.3.0", pinned: false)
        let inventory = HomebrewInventory(packages: [node, editor, jq], outdated: [outdated], services: [])
        let wget = HomebrewPackageID(kind: .formula, name: "wget")
        let details = [wget: package(.formula, "wget", summary: "Internet file retriever")]
        let ids = [node.id, editor.id, wget, HomebrewPackageID(kind: .cask, name: "unknown")]
        let rows = HomebrewDiscover.rows(ids, installs: [node.id: 280_132], details: details, inventory: inventory, filter: .all)
        #expect(rows.map(\.state) == [.installed, .updateAvailable(outdated), .notInstalled, .notInstalled])
        #expect(rows[0].summary == "JavaScript runtime", "an installed package is described by the installed list")
        #expect(rows[0].installs == 280_132)
        #expect(rows[1].title == "Example Editor")
        #expect(rows[2].summary == "Internet file retriever")
        #expect(rows[3].title == "unknown" && rows[3].summary == nil && rows[3].installs == nil)
        #expect(HomebrewDiscover.rows(ids, installs: [:], details: details, inventory: inventory, filter: .casks).map(\.name)
                == ["owner/tools/example-editor", "unknown"])
        #expect(HomebrewDiscover.rows(ids, installs: [:], details: [:], inventory: nil, filter: .all).allSatisfy { $0.state == .notInstalled })
    }

    @Test func commandsAndPagesNameTheKind() {
        #expect(HomebrewDiscover.installCommand(.init(kind: .cask, name: "zed")) == "brew install --cask zed")
        #expect(HomebrewDiscover.webPage(.init(kind: .formula, name: "openssl@3"))?.absoluteString == "https://formulae.brew.sh/formula/openssl@3")
        #expect(HomebrewDiscover.webPage(.init(kind: .cask, name: "owner/tap/app")) == nil, "a third-party tap has no page there")
    }
}

@Suite struct HomebrewBatchInfoTests {
    private func client(_ fake: FakeBrew) -> HomebrewClient {
        HomebrewClient(executable: "/opt/homebrew/bin/brew", runner: fake, gate: HomebrewOperationGate(), modificationDate: { _ in nil })
    }

    @Test func readsManyPackagesInOneProcess() async throws {
        let fake = FakeBrew()
        fake.reads = ["info --json=v2 --formula wget node": .init(output: HomebrewFixtures.text("info-formula-not-installed.json"))]
        let packages = try await client(fake).details(["wget", "node", "-rf"], kind: .formula)
        #expect(packages.map(\.name) == ["wget"])
        #expect(fake.readCalls == [["info", "--json=v2", "--formula", "wget", "node"]], "an invalid name never reaches brew")
    }

    @Test func anUnknownNameIsLeftOutAndTheRestAskedAgain() async throws {
        let fake = FakeBrew()
        fake.reads = [
            "info --json=v2 --formula gone wget": .init(status: 1, errorOutput: "Error: No available formula with the name \"gone\".\n"),
            "info --json=v2 --formula wget": .init(output: HomebrewFixtures.text("info-formula-not-installed.json")),
            "info --json=v2 --cask old": .init(status: 1, errorOutput: "Error: Cask 'old' is unavailable: No Cask with this name exists.\n"),
        ]
        #expect(try await client(fake).details(["gone", "wget"], kind: .formula).map(\.name) == ["wget"])
        #expect(try await client(fake).details(["old"], kind: .cask).isEmpty)
        #expect(try await client(fake).details([], kind: .cask).isEmpty)
    }

    @Test func everyUnknownNameIsLeftOutHoweverManyThereAre() async throws {
        let fake = FakeBrew()
        fake.reads = [
            "info --json=v2 --formula a b c wget": .init(status: 1, errorOutput: "Error: No available formula with the name \"a\".\n"),
            "info --json=v2 --formula b c wget": .init(status: 1, errorOutput: "Error: No available formula with the name \"b\".\n"),
            "info --json=v2 --formula c wget": .init(status: 1, errorOutput: "Error: No available formula with the name \"c\".\n"),
            "info --json=v2 --formula wget": .init(output: HomebrewFixtures.text("info-formula-not-installed.json")),
        ]
        #expect(try await client(fake).details(["a", "b", "c", "wget"], kind: .formula).map(\.name) == ["wget"])
    }

    @Test func anotherFailureIsReported() async {
        let fake = FakeBrew()
        fake.reads = ["info --json=v2 --formula wget": .init(status: 1, errorOutput: "Error: Failed to download the package lists\n")]
        await #expect(throws: HomebrewCommandError.failed("Error: Failed to download the package lists")) {
            try await client(fake).details(["wget"], kind: .formula)
        }
    }

    @Test func listsTheNamesBrewCanInstall() async throws {
        let fake = FakeBrew()
        fake.reads = ["formulae": .init(output: "gh\nnode\nowner/tap/tool\n"), "casks": .init(output: "zed\n")]
        #expect(try await client(fake).availableNames(.formula) == ["gh", "node", "owner/tap/tool"])
        #expect(try await client(fake).availableNames(.cask) == ["zed"])
    }
}
