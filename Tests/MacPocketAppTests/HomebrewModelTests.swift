import Foundation
import XCTest
@testable import MacPocketApp
import MacPocketCore
import MacPocketTestSupport

/// Answers brew with small inline JSON and records what would have run; nothing runs brew on this Mac.
final class ScriptedBrew: HomebrewRunning, @unchecked Sendable {
    // Guarded by `lock`.
    private let lock = NSLock()
    private var recordedReads: [[String]] = []
    private var recordedChanges: [[String]] = []
    private var recordedEnvironments: [[String: String]] = []
    private var held: CheckedContinuation<Void, Never>?
    private var holding = false
    var dependents = ""
    /// Replaces a read's answer, by its first argument (`info --installed` is "info-installed").
    private var replacedOutputs: [String: String] = [:]
    /// Reads whose first argument is listed wait here, in order, until the test releases them.
    private var heldReadNames: Set<String> = []
    private var heldReads: [CheckedContinuation<Void, Never>] = []
    var changeReplies: [BoundedProcess.Result] = []
    /// Plays sudo with `-A`: called with the change's environment when set; a nil answer fails the step as sudo does.
    var sudo: (@Sendable ([String: String]) async -> String?)?

    static let info = """
    {"formulae":[
      {"name":"node","full_name":"node","desc":"JavaScript runtime","homepage":"https://nodejs.org/","versions":{"stable":"26.16.0"},
       "installed":[{"version":"26.15.0","installed_on_request":true,"runtime_dependencies":[{"full_name":"abseil"}]}],
       "linked_keg":"26.15.0","pinned":false,"outdated":true},
      {"name":"abseil","full_name":"abseil","desc":"C++ Common Libraries","versions":{"stable":"1"},
       "installed":[{"version":"1","installed_on_request":false,"runtime_dependencies":[]}],"linked_keg":"1","pinned":false,"outdated":false}],
     "casks":[{"token":"example-editor","tap":"owner/tools","name":["Example Editor"],"version":"3.3.0",
               "installed":"3.2.1","outdated":true,"artifacts":[{"app":["Example Editor.app"]}]}]}
    """
    static let lookup = """
    {"formulae":[{"name":"wget","full_name":"wget","desc":"Internet file retriever","homepage":"https://www.gnu.org/software/wget/",
      "versions":{"stable":"1.25.0"},"installed":[],"dependencies":["libidn2","openssl@3"],"pinned":false,"outdated":false}],"casks":[]}
    """
    static let outdated = """
    {"formulae":[{"name":"node","installed_versions":["26.15.0"],"current_version":"26.16.0","pinned":false}],
     "casks":[{"name":"example-editor","installed_versions":["3.2.1"],"current_version":"3.3.0"}]}
    """
    static let services = #"[{"name":"postgresql@18","status":"started","user":"me","file":"/x.plist","exit_code":0}]"#

    var reads: [[String]] { lock.withLock { recordedReads } }
    var changes: [[String]] { lock.withLock { recordedChanges } }
    var environments: [[String: String]] { lock.withLock { recordedEnvironments } }

    func replaceOutput(of name: String, with output: String) { lock.withLock { replacedOutputs[name] = output } }
    func holdReads(_ name: String) { lock.withLock { _ = heldReadNames.insert(name) } }
    var heldReadCount: Int { lock.withLock { heldReads.count } }
    /// Lets the held read at `index` go on; the others keep waiting.
    func releaseRead(at index: Int) {
        let continuation = lock.withLock { heldReads.remove(at: index) }
        continuation.resume()
    }
    func stopHoldingReads() {
        let waiting = lock.withLock {
            heldReadNames = []
            defer { heldReads = [] }
            return heldReads
        }
        waiting.forEach { $0.resume() }
    }

    func hold() { lock.withLock { holding = true } }
    var isHolding: Bool { lock.withLock { held != nil } }
    func release() {
        let continuation = lock.withLock {
            holding = false
            defer { held = nil }
            return held
        }
        continuation?.resume()
    }

    /// Like a real process, a read started from a cancelled task is stopped at once.
    func read(_ arguments: [String], timeout: TimeInterval) async throws(HomebrewCommandError) -> BoundedProcess.Result {
        if Task.isCancelled { throw .cancelled }
        lock.withLock { recordedReads.append(arguments) }
        if arguments.first == "search", arguments.last == "nomatch" {
            return .init(status: 1, output: "", errorOutput: "Error: No formulae or casks found for \"nomatch\".\n")
        }
        let name = arguments.first == "info" && arguments.contains("--installed") ? "info-installed" : (arguments.first ?? "")
        let replaced = lock.withLock { replacedOutputs[name] }
        if lock.withLock({ heldReadNames.contains(name) }) {
            await withCheckedContinuation { continuation in lock.withLock { heldReads.append(continuation) } }
            // A process stopped while it ran gives no answer.
            if Task.isCancelled { throw .cancelled }
        }
        let output: String = if let replaced { replaced } else { switch arguments.first {
        case "info": arguments.contains("--installed") ? Self.info : Self.lookup
        case "search": arguments.contains("--formula") ? "node\nnode@22\n" : "example-editor\n"
        case "config": "HOMEBREW_VERSION: 7.0.21\nHOMEBREW_PREFIX: /opt/homebrew\nCLT: 26.0.0.0.1.1700000000\nmacOS: 26.2-arm64\n"
        case "analytics": "InfluxDB analytics are enabled.\n"
        case "tap": "owner/tools\n"
        case "bundle": "brew \"node\"\n"
        case "outdated": Self.outdated
        case "formulae": "abseil\nnode\nwget\n"
        case "casks": "example-desktop\nexample-editor\n"
        case "services": Self.services
        case "--version": "Homebrew 7.0.21\n"
        case "--prefix", "--repository": "/opt/homebrew\n"
        case "--cache": "/tmp/brew-cache\n"
        case "uses": lock.withLock { dependents }
        case "doctor": "Warning: one\nsomething\n"
        case "cleanup": "Would remove: /opt/homebrew/Cellar/node/26.14.0 (2,410 files, 98.2MB)\n==> This operation would free approximately 98.2MB of disk space.\n"
        default: ""
        } }
        return .init(status: arguments.first == "doctor" ? 1 : 0, output: output, errorOutput: "")
    }

    func change(_ arguments: [String], timeout: TimeInterval, environment: [String: String],
                onOutput: @escaping @Sendable (String) -> Void) async throws(HomebrewCommandError) -> BoundedProcess.Result {
        lock.withLock {
            recordedChanges.append(arguments)
            recordedEnvironments.append(environment)
        }
        if let sudo = lock.withLock({ self.sudo }), await sudo(environment) == nil {
            return .init(status: 1, output: "sudo: no password was provided\nsudo: a password is required\n", errorOutput: "")
        }
        if lock.withLock({ holding }) {
            await withCheckedContinuation { continuation in lock.withLock { held = continuation } }
        }
        if Task.isCancelled { throw .cancelled }
        onOutput("==> working\n")
        return lock.withLock { changeReplies.isEmpty ? .init(status: 0, output: "", errorOutput: "") : changeReplies.removeFirst() }
    }
}

@MainActor
final class HomebrewModelTests: XCTestCase {
    private var brew: ScriptedBrew!
    private var busyChanges: [Bool] = []

    private func makeModel(installed: Bool = true) -> HomebrewModel {
        brew = ScriptedBrew()
        let client = HomebrewClient(executable: "/opt/homebrew/bin/brew", runner: brew, gate: HomebrewOperationGate(), modificationDate: { _ in nil })
        return HomebrewModel(makeClient: { installed ? client : nil }, measure: { _ in .known(1_300_000_000) },
                             defaults: temporaryDefaults(), busy: { [weak self] in self?.busyChanges.append($0) },
                             now: { Date(timeIntervalSince1970: 1_797_000_000) })
    }

    private func waitUntilIdle(_ model: HomebrewModel) async throws {
        let deadline = Date().addingTimeInterval(5)
        while model.isRunning || model.refreshing {
            guard Date() < deadline else { return XCTFail("still running") }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    private func waitFor(_ condition: () -> Bool, _ message: String = "condition never held") async throws {
        let deadline = Date().addingTimeInterval(5)
        while !condition() {
            guard Date() < deadline else { return XCTFail(message) }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    private static let infoWithWget = ScriptedBrew.info.replacingOccurrences(of: #"{"formulae":["#, with: #"""
        {"formulae":[{"name":"wget","full_name":"wget","desc":"Internet file retriever","versions":{"stable":"1.25.0"},
         "installed":[{"version":"1.25.0","installed_on_request":true,"runtime_dependencies":[]}],"linked_keg":"1.25.0","pinned":false,"outdated":false},
        """#)

    /// A refresh that started before ⌘R reads the older state: when it ends last it must not replace what ⌘R read,
    /// and Refresh stays busy until both have ended.
    func testARefreshThatEndsAfterANewerLoadDoesNotOverwriteIt() async throws {
        let model = makeModel()
        await model.load()
        brew.holdReads("info-installed")
        model.refreshAfterAutomaticUpdate()
        try await waitFor({ brew.heldReadCount == 1 }, "the refresh reads the list")
        brew.replaceOutput(of: "info-installed", with: Self.infoWithWget)
        let loading = Task { await model.load() }
        try await waitFor({ brew.heldReadCount == 2 }, "⌘R reads the list")
        brew.releaseRead(at: 1)
        await loading.value
        XCTAssertTrue(model.inventory?.packages.contains { $0.name == "wget" } == true)
        XCTAssertTrue(model.refreshing, "the earlier refresh is still reading")

        brew.stopHoldingReads()
        try await waitUntilIdle(model)
        XCTAssertTrue(model.inventory?.packages.contains { $0.name == "wget" } == true, "the older read does not win")
    }

    /// ⌘R measures the download cache again: a cleanup in Terminal may have emptied it.
    func testRefreshMeasuresTheCacheAgain() async throws {
        let brew = ScriptedBrew()
        self.brew = brew
        let measured = MeasureCounter()
        let client = HomebrewClient(executable: "/opt/homebrew/bin/brew", runner: brew, gate: HomebrewOperationGate(), modificationDate: { _ in nil })
        let model = HomebrewModel(makeClient: { client }, measure: { _ in .known(measured.next()) }, defaults: temporaryDefaults(), busy: { _ in },
                                  now: { Date(timeIntervalSince1970: 1_797_000_000) })
        await model.load()
        try await waitFor({ model.cacheSize == .known(1) }, "the first measurement")
        await model.load()
        try await waitFor({ model.cacheSize == .known(2) }, "Refresh measures again")
    }

    /// A dry run or doctor report started before a change describes Homebrew as it was: it is not shown after it.
    func testAPreviewOrDoctorReportStartedBeforeAChangeIsNotShownAfterIt() async throws {
        let model = makeModel()
        await model.load()
        try await waitUntilIdle(model)
        brew.holdReads("cleanup")
        brew.holdReads("doctor")
        let preview = Task { await model.previewCleanup() }
        let doctor = Task { await model.runDoctor() }
        try await waitFor({ brew.heldReadCount == 2 }, "the dry run and the doctor are reading")
        model.upgradeAll()
        brew.stopHoldingReads()
        await preview.value
        await doctor.value
        try await waitUntilIdle(model)
        XCTAssertNil(model.cleanupPreview, "the cleanup list is from before the upgrade")
        XCTAssertNil(model.doctorReport, "the doctor's report is from before the upgrade")
        XCTAssertFalse(model.previewing)
        XCTAssertFalse(model.doctorRunning)
    }

    func testLoadsOncePerSession() async {
        let model = makeModel()
        await model.loadIfNeeded()
        XCTAssertEqual(model.phase, .loaded)
        XCTAssertEqual(model.inventory?.formulaCount, 2)
        XCTAssertEqual(model.inventory?.outdated.count, 2)
        XCTAssertEqual(model.summary?.version, "7.0.21")
        let reads = brew.reads.count
        await model.loadIfNeeded()
        XCTAssertEqual(brew.reads.count, reads, "coming back to the tab reads nothing")
        await model.load()
        XCTAssertGreaterThan(brew.reads.count, reads, "Refresh reads again")
    }

    func testRemembersTheSectionAcrossLaunches() {
        let defaults = temporaryDefaults()
        let client = HomebrewClient(executable: "/opt/homebrew/bin/brew", runner: ScriptedBrew(), gate: HomebrewOperationGate(), modificationDate: { _ in nil })
        let first = HomebrewModel(makeClient: { client }, measure: { _ in nil }, defaults: defaults, busy: { _ in })
        XCTAssertEqual(first.section, .overview)
        first.section = .discover
        let reopened = HomebrewModel(makeClient: { client }, measure: { _ in nil }, defaults: defaults, busy: { _ in })
        XCTAssertEqual(reopened.section, .discover)
        defaults.set("retired-section", forKey: HomebrewModel.sectionKey)
        XCTAssertEqual(HomebrewModel(makeClient: { client }, measure: { _ in nil }, defaults: defaults, busy: { _ in }).section, .overview)
    }

    func testDiscoverListsPopularPackagesWithTheirInstalledState() async {
        brew = ScriptedBrew()
        let client = HomebrewClient(executable: "/opt/homebrew/bin/brew", runner: brew, gate: HomebrewOperationGate(), modificationDate: { _ in nil })
        let model = HomebrewModel(makeClient: { client }, measure: { _ in nil }, defaults: temporaryDefaults(), busy: { _ in },
                                  popularLoader: HomebrewPopularLoader(source: FixedAnalytics(), cache: nil))
        await model.load()
        await model.loadPopular()
        guard case .loaded(_, stale: false) = model.popularState else { return XCTFail("\(model.popularState)") }
        let rows = model.discoverRows
        XCTAssertEqual(rows.map(\.name), ["node", "example-desktop", "wget", "example-editor", "abseil"],
                       "both kinds by installs; a third-party tap's formula is left out")
        XCTAssertEqual(rows.first?.installs, 280_132)
        XCTAssertEqual(rows.first { $0.name == "wget" }?.summary, "Internet file retriever", "described by one batched brew info")
        XCTAssertEqual(rows.first { $0.name == "abseil" }?.state, .installed)
        XCTAssertEqual(rows.first { $0.name == "wget" }?.state, .notInstalled)
        if case .updateAvailable = rows.first(where: { $0.name == "node" })?.state {} else { XCTFail("node has an update") }
        let infoReads = brew.reads.filter { $0.first == "info" && !$0.contains("--installed") }
        XCTAssertEqual(infoReads.count, 2, "one brew info per kind, for the packages not installed")
        model.discoverKind = .casks
        XCTAssertEqual(model.discoverRows.map(\.name), ["example-desktop", "example-editor"])
        model.discoverKind = .all
        model.discoverQuery = "node"
        await model.search("node")
        XCTAssertEqual(model.discoverRows.map(\.name), ["node", "node@22", "example-editor"], "a query shows the search results")
        model.showInInstalled(.init(kind: .cask, name: "example-editor"))
        XCTAssertEqual(model.section, .installed)
        XCTAssertEqual(model.kind, .cask)
        XCTAssertEqual(model.installedSearch, "example-editor")
    }

    /// Leaving Discover while the descriptions are read stops that read; coming back reads them, although the
    /// popular list itself is still fresh.
    func testDescriptionsCutShortByLeavingDiscoverAreReadOnReturn() async throws {
        brew = ScriptedBrew()
        let client = HomebrewClient(executable: "/opt/homebrew/bin/brew", runner: brew, gate: HomebrewOperationGate(), modificationDate: { _ in nil })
        let model = HomebrewModel(makeClient: { client }, measure: { _ in nil }, defaults: temporaryDefaults(), busy: { _ in },
                                  popularLoader: HomebrewPopularLoader(source: FixedAnalytics(), cache: nil))
        await model.load()
        brew.holdReads("info")
        let visit = Task { await model.loadPopular() }
        try await waitFor({ brew.heldReadCount == 2 }, "both kinds are described")
        visit.cancel()
        brew.stopHoldingReads()
        await visit.value
        XCTAssertNil(model.discoverRows.first { $0.name == "wget" }?.summary, "the stopped read gave nothing")

        await model.loadPopular()
        XCTAssertEqual(model.discoverRows.first { $0.name == "wget" }?.summary, "Internet file retriever")
    }

    /// Pressing Return on a search that already ran must not stop the description read it started.
    func testRepeatingASearchKeepsItsDescriptions() async throws {
        let model = makeModel()
        await model.load()
        brew.holdReads("info")
        model.discoverQuery = "node"
        let first = Task { await model.search("node") }
        try await waitFor({ brew.heldReadCount == 1 }, "node@22 is described")
        let again = Task { await model.search("node") }
        await Task.yield()
        brew.stopHoldingReads()
        await first.value
        await again.value
        XCTAssertFalse(model.discoverDetails.isEmpty, "the rows keep their descriptions")
    }

    private func popularModel(_ source: SwitchingAnalytics, cache: HomebrewPopularCache? = nil) -> HomebrewModel {
        brew = ScriptedBrew()
        let client = HomebrewClient(executable: "/opt/homebrew/bin/brew", runner: brew, gate: HomebrewOperationGate(), modificationDate: { _ in nil })
        return HomebrewModel(makeClient: { client }, measure: { _ in nil }, defaults: temporaryDefaults(), busy: { _ in },
                             popularLoader: HomebrewPopularLoader(source: source, cache: cache))
    }

    func testAnOldListIsReadAgainAndRefreshDownloadsAgain() async throws {
        let cache = HomebrewPopularCache(directory: FileManager.default.temporaryDirectory.appending(path: "popular-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: cache.directory) }
        let fetched = Date().addingTimeInterval(-3 * 24 * 3600)
        try cache.write(HomebrewPopularList(kind: .formula, items: [.init(kind: .formula, name: "wget", installs: 5)], fetchedAt: fetched), period: .month)
        try cache.write(HomebrewPopularList(kind: .cask, items: [.init(kind: .cask, name: "example-desktop", installs: 3)], fetchedAt: fetched), period: .month)
        let source = SwitchingAnalytics()
        source.failure = .unreachable
        let model = popularModel(source, cache: cache)
        await model.load()
        await model.loadPopular()
        XCTAssertEqual(model.popularState, .loaded(fetchedAt: fetched, stale: true), "offline: the saved list, marked old")

        source.failure = nil
        await model.loadPopular()
        guard case .loaded(_, stale: false) = model.popularState else { return XCTFail("coming back reads an old list again: \(model.popularState)") }
        XCTAssertEqual(model.discoverRows.first?.name, "node")
        let downloads = source.downloads
        await model.loadPopular()
        XCTAssertEqual(source.downloads, downloads, "a fresh list is not downloaded again")

        await model.load()
        XCTAssertEqual(source.downloads, downloads + 2, "Refresh downloads both kinds again")
    }

    func testChoosingAnotherPeriodReadsItsListAndIsRemembered() async {
        let defaults = temporaryDefaults()
        let source = SwitchingAnalytics()
        brew = ScriptedBrew()
        let client = HomebrewClient(executable: "/opt/homebrew/bin/brew", runner: brew, gate: HomebrewOperationGate(), modificationDate: { _ in nil })
        let loader = HomebrewPopularLoader(source: source, cache: nil)
        let model = HomebrewModel(makeClient: { client }, measure: { _ in nil }, defaults: defaults, busy: { _ in }, popularLoader: loader)
        await model.load()
        XCTAssertEqual(model.popularPeriod, .month, "30 days until another is chosen")
        await model.loadPopular()
        XCTAssertEqual(Set(source.periods), [.month])
        await model.choosePopularPeriod(.year)
        XCTAssertEqual(model.popularPeriod, .year)
        XCTAssertEqual(source.periods.suffix(2).map(\.days), [365, 365], "both kinds are asked for the chosen period")
        guard case .loaded(_, stale: false) = model.popularState else { return XCTFail("\(model.popularState)") }
        XCTAssertFalse(model.discoverRows.isEmpty)
        let reopened = HomebrewModel(makeClient: { client }, measure: { _ in nil }, defaults: defaults, busy: { _ in }, popularLoader: loader)
        XCTAssertEqual(reopened.popularPeriod, .year, "the choice outlives the app")
    }

    func testAKindThatCouldNotBeReadSaysSo() async {
        let source = SwitchingAnalytics()
        source.failingKind = .cask
        let model = popularModel(source)
        await model.load()
        await model.loadPopular()
        guard case .loaded(_, stale: false) = model.popularState else { return XCTFail("\(model.popularState)") }
        XCTAssertNotNil(model.popularFailures[.cask])
        XCTAssertNil(model.popularFailures[.formula])
        model.discoverKind = .casks
        XCTAssertTrue(model.discoverRows.isEmpty)

        source.failingKind = nil
        await model.loadPopular()
        XCTAssertTrue(model.popularFailures.isEmpty, "a list with a missing kind is read again")
        XCTAssertEqual(model.discoverRows.map(\.name), ["example-desktop", "example-editor"])
    }

    func testLeavingDiscoverDuringTheDownloadReportsNothing() async {
        let source = SwitchingAnalytics()
        source.failure = .cancelled
        let model = popularModel(source)
        await model.load()
        await model.loadPopular()
        XCTAssertEqual(model.popularState, .idle, "a stopped download is neither a failure nor an old list")
        XCTAssertTrue(model.popularFailures.isEmpty)
    }

    func testDescriptionsAreTrimmedOnceThereAreMany() async throws {
        let model = popularModel(SwitchingAnalytics())
        await model.load()
        await model.loadPopular()
        let wget = HomebrewPackageID(kind: .formula, name: "wget")
        let described = try XCTUnwrap(model.discoverDetails[wget])
        for index in 0..<HomebrewModel.discoverDetailsLimit {
            model.discoverDetails[HomebrewPackageID(kind: .formula, name: "earlier\(index)")] = described
        }
        await model.loadDiscoverDetails([HomebrewPackageID(kind: .formula, name: "node@22")])
        XCTAssertNil(model.discoverDetails[HomebrewPackageID(kind: .formula, name: "earlier0")], "earlier searches' answers are let go")
        XCTAssertNotNil(model.discoverDetails[wget], "the popular list keeps its descriptions")
    }

    func testWithoutAnAnalyticsSourceDiscoverDownloadsNothing() async {
        let model = makeModel()
        await model.load()
        await model.loadPopular()
        XCTAssertEqual(model.popularState, .idle)
        XCTAssertTrue(model.discoverRows.isEmpty)
    }

    func testWithoutBrewTheTabSaysSo() async {
        let model = makeModel(installed: false)
        await model.loadIfNeeded()
        XCTAssertEqual(model.phase, .notInstalled)
    }

    func testFiltersInstalledPackages() async {
        let model = makeModel()
        await model.load()
        XCTAssertEqual(model.visiblePackages.map(\.name), ["abseil", "node"])
        model.requestFilter = .requested
        XCTAssertEqual(model.visiblePackages.map(\.name), ["node"])
        model.requestFilter = .dependencies
        XCTAssertEqual(model.visiblePackages.map(\.name), ["abseil"])
        model.requestFilter = .all
        model.installedSearch = "runtime"
        XCTAssertEqual(model.visiblePackages.map(\.name), ["node"])
        model.installedSearch = ""
        model.kind = .cask
        XCTAssertEqual(model.visiblePackages.map(\.title), ["Example Editor"])
    }

    func testTheFormulaFilterDoesNotHideCasks() async {
        let model = makeModel()
        await model.load()
        for filter in [HomebrewModel.RequestFilter.dependencies, .leaves, .requested] {
            model.requestFilter = filter
            model.kind = .cask
            XCTAssertEqual(model.visiblePackages.map(\.name), ["example-editor"], "the filter is shown for formulae only")
            model.kind = .formula
        }
    }

    func testAChangeRunsHoldsTheQuitGuardAndRefreshes() async throws {
        let model = makeModel()
        await model.load()
        let readsBefore = brew.reads.count
        model.perform(.upgrade(.init(kind: .formula, name: "node")))
        XCTAssertTrue(model.isRunning)
        try await waitUntilIdle(model)
        XCTAssertEqual(brew.changes, [["upgrade", "--formula", "node"]])
        XCTAssertEqual(model.run?.state, .succeeded)
        XCTAssertEqual(busyChanges, [true, false])
        XCTAssertTrue(model.log.text.contains("$ /opt/homebrew/bin/brew upgrade --formula node"))
        XCTAssertTrue(model.log.text.contains("==> working"))
        XCTAssertGreaterThan(brew.reads.count, readsBefore, "the lists were read again")
    }

    func testDiscoverSearchesAgainAfterTheCatalogChanges() async throws {
        for operation in [HomebrewOperation.update, .tap("owner/more"), .untap("owner/tools")] {
            let model = makeModel()
            await model.load()
            model.discoverQuery = "node"
            await model.search("node")
            let searchesBefore = brew.reads.filter { $0.first == "search" }.count
            model.perform(operation)
            try await waitUntilIdle(model)
            XCTAssertEqual(brew.reads.filter { $0.first == "search" }.count, searchesBefore * 2,
                           "\(operation) asks brew for the same search again")
            guard case .results = model.searchState else { return XCTFail("results are shown again: \(model.searchState)") }
        }
    }

    func testDiscoverSearchesAgainAfterAScheduledUpdate() async throws {
        let model = makeModel()
        await model.load()
        model.discoverQuery = "node"
        await model.search("node")
        let searchesBefore = brew.reads.filter { $0.first == "search" }.count
        model.refreshAfterAutomaticUpdate()
        let deadline = ContinuousClock.now + .seconds(5)
        while brew.reads.filter({ $0.first == "search" }).count < searchesBefore * 2, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(brew.reads.filter { $0.first == "search" }.count, searchesBefore * 2,
                       "the scheduled run's brew update can add packages")
    }

    func testAChangeThatLeavesTheCatalogAloneKeepsTheSearchResults() async throws {
        let model = makeModel()
        await model.load()
        model.discoverQuery = "node"
        await model.search("node")
        let searchesBefore = brew.reads.filter { $0.first == "search" }.count
        model.perform(.cleanup)
        try await waitUntilIdle(model)
        XCTAssertEqual(brew.reads.filter { $0.first == "search" }.count, searchesBefore)
    }

    func testASecondChangeWaitsForTheFirst() async throws {
        let model = makeModel()
        await model.load()
        brew.hold()
        model.perform(.update)
        while !brew.isHolding { try await Task.sleep(for: .milliseconds(10)) }
        model.perform(.cleanup)
        XCTAssertEqual(model.notice?.tone, .warning)
        XCTAssertEqual(model.run?.operation, .update, "the running change stays on screen")
        brew.release()
        try await waitUntilIdle(model)
        XCTAssertEqual(brew.changes, [["update"]])
    }

    func testUpgradeAllUpgradesTheListedPackages() async throws {
        let model = makeModel()
        await model.load()
        model.upgradeAll()
        try await waitUntilIdle(model)
        XCTAssertEqual(brew.changes, [["upgrade", "--formula", "node"], ["upgrade", "--cask", "example-editor"]])
    }

    func testAPasswordStepIsHandedOff() async throws {
        let model = makeModel()
        await model.load()
        brew.changeReplies = [.init(status: 1, output: "sudo: a terminal is required to read the password\n", errorOutput: "")]
        model.perform(.upgrade(.init(kind: .cask, name: "example-editor")))
        try await waitUntilIdle(model)
        XCTAssertEqual(model.run?.state, .needsPassword(command: "/opt/homebrew/bin/brew upgrade --cask example-editor"))
        XCTAssertEqual(busyChanges, [true, false])
    }

    func testALockedBrewCanBeRetried() async throws {
        let model = makeModel()
        await model.load()
        brew.changeReplies = [.init(status: 1, output: "Error: Another `brew update` process is already running.\n", errorOutput: "")]
        model.perform(.update)
        try await waitUntilIdle(model)
        XCTAssertEqual(model.run?.state, .locked)
        model.retry()
        try await waitUntilIdle(model)
        XCTAssertEqual(model.run?.state, .succeeded)
        XCTAssertEqual(brew.changes, [["update"], ["update"]])
    }

    func testCancellingStopsTheChange() async throws {
        let model = makeModel()
        await model.load()
        brew.hold()
        model.perform(.update)
        while !brew.isHolding { try await Task.sleep(for: .milliseconds(10)) }
        let readsBefore = brew.reads.count
        model.cancelRun()
        brew.release()
        try await waitUntilIdle(model)
        XCTAssertEqual(busyChanges, [true, false])
        XCTAssertEqual(model.run?.state, .cancelled)
        XCTAssertGreaterThan(brew.reads.count, readsBefore, "what the stopped change touched is read again")
        XCTAssertNil(model.notice, "the reads after Stop are not themselves stopped")
        XCTAssertEqual(model.summary?.version, "7.0.21")
        XCTAssertEqual(model.summary?.cachePath, "/tmp/brew-cache")
    }

    func testADryRunIsDroppedWhenAnotherChangeStarts() async throws {
        let model = makeModel()
        await model.load()
        await model.previewCleanup()
        XCTAssertEqual(model.cleanupPreview?.items.count, 1)
        model.upgradeAll()
        XCTAssertNil(model.cleanupPreview, "the list a cleanup confirms is never older than the last change")
        try await waitUntilIdle(model)
    }

    func testRemovalAsksForDependentsFirst() async throws {
        let model = makeModel()
        await model.load()
        let abseil = try XCTUnwrap(model.inventory?.packages.first { $0.name == "abseil" })
        brew.dependents = "node\n"
        await model.requestUninstall(abseil)
        XCTAssertEqual(model.removal, .blocked(abseil, dependents: ["node"]))

        let node = try XCTUnwrap(model.inventory?.packages.first { $0.name == "node" })
        brew.dependents = ""
        await model.requestUninstall(node)
        XCTAssertEqual(model.removal, .confirm(node))
        model.confirmUninstall(node)
        try await waitUntilIdle(model)
        XCTAssertEqual(brew.changes, [["uninstall", "--formula", "node"]])
        XCTAssertNil(model.removal)
    }

    func testDoctorIsRememberedForTheSummary() async {
        let defaults = temporaryDefaults()
        brew = ScriptedBrew()
        let client = HomebrewClient(executable: "/opt/homebrew/bin/brew", runner: brew, gate: HomebrewOperationGate(), modificationDate: { _ in nil })
        let model = HomebrewModel(makeClient: { client }, measure: { _ in nil }, defaults: defaults, busy: { _ in },
                                  now: { Date(timeIntervalSince1970: 1_797_000_000) })
        await model.load()
        await model.runDoctor()
        XCTAssertEqual(model.doctorReport?.warnings.map(\.title), ["one"])
        let reopened = HomebrewModel(makeClient: { client }, defaults: defaults, busy: { _ in })
        XCTAssertEqual(reopened.lastDoctor, .init(date: Date(timeIntervalSince1970: 1_797_000_000), warningCount: 1))
    }

    func testADoctorReportIsClearedWhenAChangeRuns() async throws {
        let model = makeModel()
        await model.load()
        await model.runDoctor()
        XCTAssertNotNil(model.doctorReport)
        model.perform(.cleanup)
        XCTAssertNil(model.doctorReport, "the same repair is not offered again for a problem that was just changed")
        try await waitUntilIdle(model)
        XCTAssertNil(model.doctorReport)
        XCTAssertEqual(model.lastDoctor?.warningCount, 1, "the summary keeps when the doctor last ran")
    }

    func testTheRetiredGreedyChoiceIsRemoved() async {
        let defaults = temporaryDefaults()
        defaults.set(true, forKey: HomebrewModel.retiredGreedyKey)
        let model = makeModel()
        _ = HomebrewModel(makeClient: { nil }, defaults: defaults, busy: { _ in })
        XCTAssertNil(defaults.object(forKey: HomebrewModel.retiredGreedyKey))
        await model.load()
        XCTAssertTrue(brew.reads.contains(["outdated", "--json=v2", "--greedy-auto-updates"]), "self-updating casks are always listed")
    }

    func testTheLogKeepsOrderAndItsLimit() async throws {
        let log = HomebrewLog()
        let sink = log.sink
        DispatchQueue.global().async {
            for index in 0..<200 { sink("line \(index)\n") }
        }
        let deadline = Date().addingTimeInterval(5)
        while !log.text.hasSuffix("line 199\n"), Date() < deadline { try await Task.sleep(for: .milliseconds(10)) }
        let lines = log.text.split(separator: "\n")
        XCTAssertEqual(lines.count, 200)
        XCTAssertEqual(lines.first, "line 0")
        log.append(String(repeating: "x", count: HomebrewLog.characterLimit + 10))
        XCTAssertEqual(log.text.count, HomebrewLog.characterLimit)
    }
}

/// Fixed analytics that can fail, for every kind or for one, and count the downloads.
private final class SwitchingAnalytics: HomebrewAnalyticsFetching, @unchecked Sendable {
    // Guarded by `lock`.
    private let lock = NSLock()
    private var state: (failure: HomebrewPopularError?, failingKind: HomebrewPackageKind?, downloads: Int) = (nil, nil, 0)

    var failure: HomebrewPopularError? {
        get { lock.withLock { state.failure } }
        set { lock.withLock { state.failure = newValue } }
    }
    var failingKind: HomebrewPackageKind? {
        get { lock.withLock { state.failingKind } }
        set { lock.withLock { state.failingKind = newValue } }
    }
    var downloads: Int { lock.withLock { state.downloads } }

    /// The periods asked for, in order.
    var periods: [HomebrewAnalyticsPeriod] { lock.withLock { requested } }
    private var requested: [HomebrewAnalyticsPeriod] = []

    func data(for kind: HomebrewPackageKind, period: HomebrewAnalyticsPeriod) async throws(HomebrewPopularError) -> Data {
        let (failure, failingKind) = lock.withLock {
            state.downloads += 1
            requested.append(period)
            return (state.failure, state.failingKind)
        }
        if let failure { throw failure }
        if failingKind == kind { throw .http(503) }
        return try await FixedAnalytics().data(for: kind, period: period)
    }
}

/// Hands out 1, 2, 3… for each cache measurement.
private final class MeasureCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count: Int64 = 0
    func next() -> Int64 { lock.withLock { count += 1; return count } }
}
