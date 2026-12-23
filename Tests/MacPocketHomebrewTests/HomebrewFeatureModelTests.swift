import Foundation
import XCTest
import MacPocketCore
@testable import MacPocketHomebrew
import MacPocketHomebrewTestSupport
import MacPocketTestSupport

/// Files in memory, so configuration tests never read or write the home folder.
final class MemoryFiles: @unchecked Sendable {
    // Guarded by `lock`.
    private let lock = NSLock()
    private var contents: [String: String]
    private var recordedWrites: [String] = []
    var writes: [String] { lock.withLock { recordedWrites } }

    init(_ contents: [String: String] = [:]) { self.contents = contents }

    subscript(path: String) -> String? { lock.withLock { contents[path] } }

    func localFiles(home: String = "/Users/test", loginPath: [String] = ["/opt/homebrew/bin", "/usr/bin"],
                    startup: [String] = []) -> HomebrewLocalFiles {
        HomebrewLocalFiles(home: home, read: { path in self[path] }, write: { path, text in
            self.lock.withLock {
                self.contents[path] = text
                self.recordedWrites.append(path)
            }
        }, loginPath: { loginPath }, startupTexts: { startup })
    }
}

@MainActor
final class HomebrewFeatureModelTests: XCTestCase {
    private var brew: ScriptedBrew!

    private func makeModel(files: HomebrewLocalFiles = MemoryFiles().localFiles(), defaults: UserDefaults? = nil,
                           autoUpdater: HomebrewAutoUpdater? = nil) -> HomebrewModel {
        brew = ScriptedBrew()
        let defaults = defaults ?? temporaryDefaults()
        let client = HomebrewClient(executable: "/opt/homebrew/bin/brew", runner: brew, gate: HomebrewOperationGate(), modificationDate: { _ in nil })
        return HomebrewModel(makeClient: { client }, measure: { _ in nil }, defaults: defaults, busy: { _ in },
                             files: files, autoUpdater: autoUpdater)
    }

    /// ⌘R reads Configuration again once it was shown: a tap added in Terminal appears.
    func testRefreshReadsTheConfigurationAgain() async {
        let model = makeModel()
        await model.load()
        await model.loadConfiguration()
        XCTAssertEqual(model.configuration?.taps, ["owner/tools"])
        brew.replaceOutput(of: "tap", with: "owner/tools\nother/tap\n")
        await model.load()
        XCTAssertEqual(model.configuration?.taps, ["owner/tools", "other/tap"])
    }

    // MARK: Discover

    func testSearchListsBothKindsAndMarksInstalledOnes() async {
        let model = makeModel()
        await model.load()
        model.discoverQuery = "node"
        await model.search("node")
        guard case .results(let found) = model.searchState else { return XCTFail("no results: \(model.searchState)") }
        XCTAssertEqual(found.formulae.map(\.name), ["node", "node@22"])
        XCTAssertEqual(found.formulae.first?.isInstalled, true)
        XCTAssertEqual(found.casks.map(\.name), ["example-editor"])
        XCTAssertTrue(brew.reads.contains(["search", "--formula", "node"]))
        XCTAssertTrue(brew.reads.contains(["search", "--cask", "node"]))
    }

    func testANameThatCannotBeAPackageNeverReachesBrew() async {
        let model = makeModel()
        await model.load()
        for text in ["--force", "a b", "x;rm", String(repeating: "a", count: 65)] {
            model.discoverQuery = text
            await model.search(text)
            XCTAssertEqual(model.searchState, .invalid, text)
        }
        XCTAssertFalse(brew.reads.contains { $0.first == "search" })
    }

    func testNoMatchIsAnEmptyResultNotAFailure() async {
        let model = makeModel()
        await model.load()
        model.discoverQuery = "nomatch"
        await model.search("nomatch")
        guard case .results(let found) = model.searchState else { return XCTFail("\(model.searchState)") }
        XCTAssertTrue(found.isEmpty)
    }

    func testDetailsOfAPackageNotInstalledComeFromBrewInfo() async throws {
        let model = makeModel()
        await model.load()
        let wget = HomebrewPackageID(kind: .formula, name: "wget")
        model.showDetails(wget)
        let deadline = Date().addingTimeInterval(5)
        while case .loading = model.lookup, Date() < deadline { try await Task.sleep(for: .milliseconds(10)) }
        guard case .loaded(let package) = model.lookup else { return XCTFail("\(String(describing: model.lookup))") }
        XCTAssertFalse(package.isInstalled)
        XCTAssertEqual(package.dependencies, ["libidn2", "openssl@3"])
        XCTAssertTrue(brew.reads.contains(["info", "--json=v2", "--formula", "wget"]))
    }

    func testInstallNamesTheKindExplicitly() async throws {
        let model = makeModel()
        await model.load()
        model.install(.init(kind: .cask, name: "example-tool"))
        let deadline = Date().addingTimeInterval(5)
        while model.isRunning || model.refreshing, Date() < deadline { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(brew.changes.first, ["install", "--cask", "example-tool"])
    }

    // MARK: Configuration

    func testConfigurationReadsBrewAndTheEnvironmentFiles() async {
        let memory = MemoryFiles(["/Users/test/.homebrew/brew.env": "HOMEBREW_NO_ANALYTICS=1\n",
                                  "/opt/homebrew/etc/homebrew/brew.env": "HOMEBREW_NO_AUTO_UPDATE=1\n"])
        let model = makeModel(files: memory.localFiles(loginPath: ["/usr/bin", "/opt/homebrew/bin"],
                                                       startup: ["export XDG_CONFIG_HOME=$HOME/.config\n"]))
        await model.load()
        await model.loadConfiguration()
        let configuration = try? XCTUnwrap(model.configuration)
        XCTAssertEqual(configuration?.config?["HOMEBREW_VERSION"], "7.0.21")
        XCTAssertEqual(configuration?.analyticsEnabled, true)
        XCTAssertEqual(configuration?.taps, ["owner/tools"])
        XCTAssertEqual(configuration?.effective["HOMEBREW_NO_ANALYTICS"]?.scope, .user)
        XCTAssertEqual(configuration?.effective["HOMEBREW_NO_AUTO_UPDATE"]?.scope, .prefix)
        XCTAssertEqual(configuration?.shellFinding, .afterSystem)
        XCTAssertEqual(configuration?.shellMovesUserFile, true)
        XCTAssertEqual(configuration?.problems, [])
    }

    func testASettingIsWrittenOnlyAfterTheLineWasShown() async {
        let path = "/Users/test/.homebrew/brew.env"
        let memory = MemoryFiles([path: "# mine\nHOMEBREW_NO_ENV_HINTS=1\n"])
        let model = makeModel(files: memory.localFiles())
        await model.load()
        await model.loadConfiguration()
        model.proposeSetting(.noAutoUpdate, value: "1")
        let edit = try? XCTUnwrap(model.environmentEdit)
        XCTAssertEqual(edit?.path, path)
        XCTAssertNil(edit?.removedLine)
        XCTAssertEqual(edit?.addedLine, "HOMEBREW_NO_AUTO_UPDATE=1")
        XCTAssertEqual(edit?.exportLine, "export HOMEBREW_NO_AUTO_UPDATE=1")
        XCTAssertEqual(memory.writes, [], "nothing is written before the person confirms")
        guard let edit else { return }
        await model.confirmEnvironmentEdit(edit)
        XCTAssertEqual(memory[path], "# mine\nHOMEBREW_NO_ENV_HINTS=1\nHOMEBREW_NO_AUTO_UPDATE=1\n")
        XCTAssertEqual(model.configuration?.effective["HOMEBREW_NO_AUTO_UPDATE"]?.value, "1")
    }

    func testTurningASettingBackOffRemovesItsLine() async {
        let path = "/Users/test/.homebrew/brew.env"
        let memory = MemoryFiles([path: "HOMEBREW_NO_INSTALL_CLEANUP=1\nHOMEBREW_NO_ENV_HINTS=1\n"])
        let model = makeModel(files: memory.localFiles())
        await model.load()
        await model.loadConfiguration()
        model.proposeSetting(.noInstallCleanup, value: nil)
        XCTAssertEqual(model.environmentEdit?.removedLine, "HOMEBREW_NO_INSTALL_CLEANUP=1")
        XCTAssertNil(model.environmentEdit?.addedLine)
        guard let edit = model.environmentEdit else { return XCTFail("no edit") }
        await model.confirmEnvironmentEdit(edit)
        XCTAssertEqual(memory[path], "HOMEBREW_NO_ENV_HINTS=1\n")
    }

    func testAnUnsafeValueIsNotProposed() async {
        let model = makeModel()
        await model.load()
        await model.loadConfiguration()
        model.proposeSetting(.caskOptions, value: "--appdir=$(touch /tmp/x)")
        XCTAssertNil(model.environmentEdit)
        model.proposeSetting(.autoUpdateSeconds, value: "1\nHOMEBREW_X=1")
        XCTAssertNil(model.environmentEdit)
    }

    func testATapNeedsTheOwnerRepoForm() async throws {
        let model = makeModel()
        await model.load()
        XCTAssertFalse(model.addTap("https://example.com/repo.git"))
        XCTAssertFalse(model.addTap("--force"))
        XCTAssertTrue(model.addTap(" owner/more-tools "))
        let deadline = Date().addingTimeInterval(5)
        while model.isRunning || model.refreshing, Date() < deadline { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(brew.changes, [["tap", "owner/more-tools"]])
    }

    func testATapWithAnInstalledPackageIsKept() async throws {
        let model = makeModel()
        await model.load()
        model.confirmUntap("owner/tools")
        var deadline = Date().addingTimeInterval(5)
        while model.isRunning || model.refreshing, Date() < deadline { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(brew.changes, [], "example-editor comes from owner/tools")
        model.confirmUntap("owner/unused")
        deadline = Date().addingTimeInterval(5)
        while model.isRunning || model.refreshing, Date() < deadline { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(brew.changes, [["untap", "owner/unused"]], "never forced")
    }

    func testAReloadAskedForDuringARead() async {
        let model = makeModel()
        await model.load()
        async let first: Void = model.loadConfiguration()
        async let second: Void = model.loadConfiguration()
        async let third: Void = model.loadConfiguration()
        _ = await (first, second, third)
        XCTAssertEqual(brew.reads.filter { $0 == ["config"] }.count, 2, "read once more after the first read, not dropped and not three times")
    }

    // MARK: Automatic updates

    private func makeUpdater(defaults: UserDefaults, runningApps: Set<String> = [], permitted: Bool = true,
                             notified: @escaping (HomebrewAutoUpdateRecord) -> Void = { _ in }) -> HomebrewAutoUpdater {
        brew = ScriptedBrew()
        let client = HomebrewClient(executable: "/opt/homebrew/bin/brew", runner: brew, gate: HomebrewOperationGate(), modificationDate: { _ in nil })
        return HomebrewAutoUpdater(defaults: defaults, makeClient: { client }, now: { Date(timeIntervalSince1970: 1_797_000_000) },
                                   runningApps: { runningApps }, ownApps: ["MacPocket.app"], permitted: { permitted },
                                   notify: notified, busy: { _ in })
    }

    private func waitForRun(_ updater: HomebrewAutoUpdater) async throws {
        let deadline = Date().addingTimeInterval(5)
        while updater.running, Date() < deadline { try await Task.sleep(for: .milliseconds(10)) }
    }

    func testAnUnattendedRunUpgradesOnlyTheChosenPackages() async throws {
        let defaults = temporaryDefaults()
        var notified: [HomebrewAutoUpdateRecord] = []
        let updater = makeUpdater(defaults: defaults) { notified.append($0) }
        updater.setNotifies(true)
        updater.setChosen(.init(kind: .formula, name: "node"), true)
        updater.runNow()
        try await waitForRun(updater)
        XCTAssertEqual(brew.changes, [["update"], ["upgrade", "--formula", "node"]], "example-editor is outdated but not chosen")
        XCTAssertEqual(updater.state.history.first?.upgradedCount, 1)
        XCTAssertEqual(updater.state.lastAttempt, Date(timeIntervalSince1970: 1_797_000_000))
        XCTAssertEqual(notified.count, 1)
        XCTAssertEqual(HomebrewAutoUpdateState.load(from: defaults).history.count, 1, "the history outlives the app")
    }

    /// Upgrading `node` can take many minutes; the cask after it is judged again when its turn comes.
    private func upgradesWhile(_ event: @escaping @MainActor @Sendable (HomebrewAutoUpdater) -> Void, opening app: String? = nil) async throws
        -> (changes: [[String]], outcomes: [HomebrewAutoUpdateOutcome]) {
        let brew = ScriptedBrew()
        let client = HomebrewClient(executable: "/opt/homebrew/bin/brew", runner: brew, gate: HomebrewOperationGate(), modificationDate: { _ in nil })
        let updater = HomebrewAutoUpdater(defaults: temporaryDefaults(), makeClient: { client }, runningApps: {
            guard brew.changes.contains(["upgrade", "--formula", "node"]) else { return [] }
            return Set([app].compactMap { $0 })
        }, ownApps: [], permitted: { true }, notify: { _ in }, busy: { _ in })
        updater.setChosen(.init(kind: .formula, name: "node"), true)
        updater.setChosen(.init(kind: .cask, name: "example-editor"), true)
        // Called while each change runs.
        brew.sudo = { [unowned brew] _ in
            if brew.changes.last == ["upgrade", "--formula", "node"] { await event(updater) }
            return ""
        }
        updater.runNow()
        try await waitForRun(updater)
        return (brew.changes, updater.state.history.first?.outcomes ?? [])
    }

    func testAnAppOpenedDuringTheRunIsNotReplaced() async throws {
        let run = try await upgradesWhile({ _ in }, opening: "Example Editor.app")
        XCTAssertEqual(run.changes, [["update"], ["upgrade", "--formula", "node"]])
        XCTAssertEqual(run.outcomes.last?.result, .skipped(.appRunning))
    }

    func testAPackageSwitchedOffDuringTheRunIsNotUpgraded() async throws {
        let run = try await upgradesWhile({ $0.setChosen(.init(kind: .cask, name: "example-editor"), false) })
        XCTAssertEqual(run.changes, [["update"], ["upgrade", "--formula", "node"]])
        XCTAssertEqual(run.outcomes.map(\.package), ["node"])
    }

    func testARunThatUpgradedNothingStillSaysTheListsMayHaveChanged() async throws {
        let updater = makeUpdater(defaults: temporaryDefaults())
        var finished = 0
        updater.onFinish = { finished += 1 }
        updater.setChosen(.init(kind: .formula, name: "abseil"), true)
        updater.runNow()
        try await waitForRun(updater)
        XCTAssertEqual(brew.changes, [["update"]], "the chosen package is up to date, so only the catalog is updated")
        XCTAssertEqual(finished, 1)
    }

    func testAnOpenAppIsSkippedAndAPasswordStepIsNeverRun() async throws {
        let defaults = temporaryDefaults()
        let updater = makeUpdater(defaults: defaults, runningApps: ["Example Editor.app"])
        updater.setChosen(.init(kind: .cask, name: "example-editor"), true)
        updater.setChosen(.init(kind: .formula, name: "node"), true)
        brew.changeReplies = [.init(status: 0, output: "", errorOutput: ""),
                              .init(status: 1, output: "sudo: a terminal is required to read the password\n", errorOutput: "")]
        updater.runNow()
        try await waitForRun(updater)
        let outcomes = updater.state.history.first?.outcomes ?? []
        XCTAssertEqual(outcomes.first { $0.package == "example-editor" }?.result, .skipped(.appRunning))
        XCTAssertEqual(outcomes.first { $0.package == "node" }?.result, .skipped(.needsPassword))
        XCTAssertFalse(brew.changes.contains { $0.contains("sudo") })
        XCTAssertTrue(brew.environments.allSatisfy { $0[HomebrewAskpass.helperVariable] == nil && $0[HomebrewAskpass.runVariable] == nil },
                      "an unattended run never gets the password helper")
        XCTAssertFalse(brew.changes.contains(["upgrade", "--cask", "example-editor"]))
    }

    func testASilentRunStillKeepsItsFailures() async throws {
        let defaults = temporaryDefaults()
        var notified = 0
        let updater = makeUpdater(defaults: defaults) { _ in notified += 1 }
        updater.setNotifies(false)
        updater.setChosen(.init(kind: .formula, name: "node"), true)
        brew.changeReplies = [.init(status: 0, output: "", errorOutput: ""), .init(status: 1, output: "Error: download failed\n", errorOutput: "")]
        updater.runNow()
        try await waitForRun(updater)
        XCTAssertEqual(notified, 0)
        XCTAssertEqual(updater.state.history.first?.failureCount, 1)
    }

    func testARunWithNothingToTellLeavesNoRecord() async throws {
        let defaults = temporaryDefaults()
        var notified = 0
        let updater = makeUpdater(defaults: defaults, runningApps: ["Example Editor.app"]) { _ in notified += 1 }
        updater.setNotifies(true)
        updater.setChosen(.init(kind: .cask, name: "example-editor"), true)
        updater.setChosen(.init(kind: .formula, name: "gone"), true)
        updater.runNow()
        try await waitForRun(updater)
        XCTAssertEqual(updater.state.history, [], "an open app and a removed package repeat every run")
        XCTAssertEqual(notified, 0)
        XCTAssertNotNil(updater.state.lastAttempt)
    }

    func testAChosenTapCaskIsMarkedInUpdates() async {
        let defaults = temporaryDefaults()
        let updater = makeUpdater(defaults: defaults)
        updater.setChosen(.init(kind: .cask, name: "owner/tools/example-editor"), true)
        let model = makeModel(defaults: defaults, autoUpdater: updater)
        await model.load()
        let item = model.inventory?.outdated.first { $0.kind == .cask }
        XCTAssertEqual(item?.name, "example-editor")
        XCTAssertEqual(item.map(model.isChosenForAutoUpdate), true)
    }

    func testASettingFromAnotherFileIsExplainedNotIgnored() async {
        let memory = MemoryFiles(["/opt/homebrew/etc/homebrew/brew.env": "HOMEBREW_NO_AUTO_UPDATE=1\n"])
        let model = makeModel(files: memory.localFiles())
        await model.load()
        await model.loadConfiguration()
        model.proposeSetting(.noAutoUpdate, value: nil)
        XCTAssertNil(model.environmentEdit)
        XCTAssertEqual(model.notice?.tone, .warning)
        XCTAssertEqual(memory.writes, [])
    }

    func testABusyHomebrewLeavesNoRecordAndTriesAgainLater() async throws {
        let defaults = temporaryDefaults()
        let gate = HomebrewOperationGate()
        _ = await gate.enter("Another change")
        brew = ScriptedBrew()
        let client = HomebrewClient(executable: "/opt/homebrew/bin/brew", runner: brew, gate: gate, modificationDate: { _ in nil })
        let updater = HomebrewAutoUpdater(defaults: defaults, makeClient: { client }, permitted: { true }, notify: { _ in }, busy: { _ in })
        updater.setChosen(.init(kind: .formula, name: "node"), true)
        updater.runNow()
        try await waitForRun(updater)
        XCTAssertEqual(brew.changes, [])
        XCTAssertNil(updater.state.lastAttempt)
        XCTAssertEqual(updater.state.history, [])
        XCTAssertEqual(updater.notStarted?.contains("Another change"), true, "Run Now says why nothing happened")
    }

    func testARunHeldOffByHomebrewsLockSaysWhy() async throws {
        let defaults = temporaryDefaults()
        let updater = makeUpdater(defaults: defaults)
        updater.setChosen(.init(kind: .formula, name: "node"), true)
        brew.changeReplies = [.init(status: 1, output: "Error: Another `brew update` process is already running.\n", errorOutput: "")]
        updater.runNow()
        try await waitForRun(updater)
        XCTAssertNotNil(updater.notStarted)
        XCTAssertEqual(updater.state.history, [])
        brew.changeReplies = []
        updater.runNow()
        try await waitForRun(updater)
        XCTAssertNil(updater.notStarted, "the next run clears it")
    }

    func testTheDevelopmentBuildNeverRunsUnattended() async throws {
        let defaults = temporaryDefaults()
        let updater = makeUpdater(defaults: defaults, permitted: false)
        updater.setChosen(.init(kind: .formula, name: "node"), true)
        updater.runNow()
        updater.start()
        updater.tick()
        try await waitForRun(updater)
        updater.stop()
        XCTAssertEqual(brew.changes, [])
        XCTAssertFalse(HomebrewAutoUpdatePolicy.mayRun(bundleIdentifier: "com.doancan.MacPocket.dev", isPackagedApp: true, developmentOverride: false))
    }

    func testAChangeFromTheTabWaitsForAnUnattendedRun() async throws {
        let defaults = temporaryDefaults()
        let updater = makeUpdater(defaults: defaults)
        let unattended: ScriptedBrew = brew
        let model = makeModel(defaults: defaults, autoUpdater: updater)
        await model.load()
        updater.setChosen(.init(kind: .formula, name: "node"), true)
        unattended.hold()
        updater.runNow()
        XCTAssertTrue(model.changesBlocked)
        model.perform(.upgrade(.init(kind: .cask, name: "example-editor")))
        unattended.release()
        try await waitForRun(updater)
        XCTAssertEqual(brew.changes, [], "the tab's change was refused while the run held Homebrew")
        XCTAssertNotNil(model.notice)
    }
}
