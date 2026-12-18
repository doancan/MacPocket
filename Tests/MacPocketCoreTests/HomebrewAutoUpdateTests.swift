import Foundation
import Testing
import MacPocketTestSupport
@testable import MacPocketCore

@Suite struct HomebrewAutoUpdateTests {
    private let start = Date(timeIntervalSince1970: 1_797_000_000)

    private func package(_ name: String, kind: HomebrewPackageKind = .formula, pinned: Bool = false, apps: [String] = []) -> HomebrewPackage {
        HomebrewPackage(id: .init(kind: kind, name: name), title: name, summary: nil, homepage: nil, installedVersion: "1", latestVersion: "2",
                        installedOnRequest: true, pinned: pinned, outdated: true, deprecated: false, disabled: false, dependencies: [],
                        caveats: nil, hasService: false, installedAt: nil, autoUpdates: false, appNames: apps)
    }

    private func outdated(_ name: String, kind: HomebrewPackageKind = .formula, pinned: Bool = false) -> HomebrewOutdatedItem {
        HomebrewOutdatedItem(id: .init(kind: kind, name: name), installedVersions: ["1"], latestVersion: "2", pinned: pinned)
    }

    @Test func onlyRunsWithNewsAreWorthTelling() {
        let node = HomebrewPackageID(kind: .formula, name: "node")
        func record(_ results: [HomebrewAutoUpdateOutcome.Result], problem: String? = nil) -> HomebrewAutoUpdateRecord {
            .init(date: start, outcomes: results.map { .init(node, $0) }, problem: problem)
        }
        #expect(record([]).isQuiet)
        #expect(record([.skipped(.pinned), .skipped(.appRunning), .skipped(.notInstalled), .skipped(.ownApp)]).isQuiet)
        #expect(!record([.upgraded(from: "1", to: "2")]).isQuiet)
        #expect(!record([.failed("x")]).isQuiet)
        #expect(!record([.skipped(.needsPassword)]).isQuiet)
        #expect(!record([], problem: "offline").isQuiet)
    }

    @Test func onlyAPackagedReleaseAppRunsUnattended() {
        #expect(HomebrewAutoUpdatePolicy.mayRun(bundleIdentifier: "com.doancan.MacPocket", isPackagedApp: true, developmentOverride: false))
        #expect(!HomebrewAutoUpdatePolicy.mayRun(bundleIdentifier: "com.doancan.MacPocket", isPackagedApp: false, developmentOverride: true))
        #expect(!HomebrewAutoUpdatePolicy.mayRun(bundleIdentifier: "com.doancan.MacPocket.dev", isPackagedApp: true, developmentOverride: false))
        #expect(HomebrewAutoUpdatePolicy.mayRun(bundleIdentifier: "com.doancan.MacPocket.dev", isPackagedApp: true, developmentOverride: true))
        #expect(!HomebrewAutoUpdatePolicy.mayRun(bundleIdentifier: "com.apple.dt.xctest.tool", isPackagedApp: true, developmentOverride: true))
        #expect(!HomebrewAutoUpdatePolicy.mayRun(bundleIdentifier: nil, isPackagedApp: true, developmentOverride: true))
    }

    @Test func aRunIsDueAfterTheLaunchDelayAndTheInterval() {
        var settings = HomebrewAutoUpdateSettings()
        var state = HomebrewAutoUpdateState()
        let later = start.addingTimeInterval(HomebrewAutoUpdatePolicy.launchDelay)
        #expect(!HomebrewAutoUpdatePolicy.isDue(settings, state: state, now: later, startedAt: start), "off until a package is chosen")
        settings.set(.init(kind: .formula, name: "gh"), chosen: true)
        #expect(!HomebrewAutoUpdatePolicy.isDue(settings, state: state, now: start.addingTimeInterval(60), startedAt: start))
        #expect(HomebrewAutoUpdatePolicy.isDue(settings, state: state, now: later, startedAt: start))
        state.lastAttempt = later
        #expect(!HomebrewAutoUpdatePolicy.isDue(settings, state: state, now: later.addingTimeInterval(3_600), startedAt: start))
        #expect(HomebrewAutoUpdatePolicy.isDue(settings, state: state, now: later.addingTimeInterval(86_400), startedAt: start))
        settings.schedule = .weekly
        #expect(!HomebrewAutoUpdatePolicy.isDue(settings, state: state, now: later.addingTimeInterval(86_400), startedAt: start))
        #expect(HomebrewAutoUpdatePolicy.isDue(settings, state: state, now: later.addingTimeInterval(-86_400 * 3), startedAt: start.addingTimeInterval(-86_400 * 4)),
                "a clock set back does not stop the runs")
    }

    @Test func thePlanLeavesOutWhatMustNotBeUpgraded() {
        var settings = HomebrewAutoUpdateSettings()
        for (name, kind) in [("gh", HomebrewPackageKind.formula), ("pinned-tool", .formula), ("example-editor", .cask), ("macpocket", .cask),
                             ("renamed-pocket", .cask), ("example-viewer", .cask), ("gone", .formula), ("current", .formula)] {
            settings.set(.init(kind: kind, name: name), chosen: true)
        }
        let inventory = HomebrewInventory(packages: [
            package("gh"), package("pinned-tool", pinned: true), package("example-editor", kind: .cask, apps: ["Example Editor.app"]),
            package("macpocket", kind: .cask, apps: ["MacPocket.app"]), package("renamed-pocket", kind: .cask, apps: ["MacPocket.app"]),
            package("example-viewer", kind: .cask, apps: ["Example Viewer.app"]), package("current"),
        ], outdated: [outdated("gh"), outdated("pinned-tool", pinned: true), outdated("example-editor", kind: .cask), outdated("macpocket", kind: .cask),
                      outdated("renamed-pocket", kind: .cask), outdated("example-viewer", kind: .cask)], services: [])
        let plan = HomebrewAutoUpdatePolicy.plan(settings, inventory: inventory, runningApps: ["Example Editor.app"], ownApps: ["MacPocket.app"])
        #expect(plan.upgrades.map(\.name) == ["gh", "example-viewer"])
        let skipped = Dictionary(uniqueKeysWithValues: plan.skipped.map { ($0.package, $0.result) })
        #expect(skipped["pinned-tool"] == .skipped(.pinned))
        #expect(skipped["example-editor"] == .skipped(.appRunning))
        #expect(skipped["macpocket"] == .skipped(.ownApp))
        #expect(skipped["renamed-pocket"] == .skipped(.ownApp))
        #expect(skipped["gone"] == .skipped(.notInstalled))
        #expect(skipped["current"] == nil, "an up-to-date package is not news")
    }

    @Test func aPasswordOrABusyBrewIsASkipNotAFailure() {
        let id = HomebrewPackageID(kind: .cask, name: "example-driver")
        #expect(HomebrewAutoUpdatePolicy.outcome(for: id, error: .needsPassword(command: "x")).result == .skipped(.needsPassword))
        #expect(HomebrewAutoUpdatePolicy.outcome(for: id, error: .busy(running: "x")).result == .skipped(.busy))
        #expect(HomebrewAutoUpdatePolicy.outcome(for: id, error: .locked).result == .skipped(.busy))
        #expect(HomebrewAutoUpdatePolicy.outcome(for: id, error: .failed("Error: x")).isFailure)
    }

    @Test func settingsAndHistoryAreKeptAndBounded() throws {
        let store = try TemporaryDefaults()
        defer { #expect(throws: Never.self) { try store.remove() } }
        let defaults = store.defaults
        var settings = HomebrewAutoUpdateSettings.load(from: defaults)
        #expect(!settings.isActive)
        #expect(!settings.notifies, "notifications are opt-in like the feature")
        settings.set(.init(kind: .cask, name: "example-editor"), chosen: true)
        settings.set(.init(kind: .cask, name: "example-editor"), chosen: true)
        settings.save(to: defaults)
        #expect(HomebrewAutoUpdateSettings.load(from: defaults).chosen == [.init(kind: .cask, name: "example-editor")])
        defaults.set(Data(#"{"packages":["cask:x","formula:--force","nonsense"],"schedule":"hourly"}"#.utf8), forKey: HomebrewAutoUpdateSettings.key)
        let repaired = HomebrewAutoUpdateSettings.load(from: defaults)
        #expect(repaired.chosen == [.init(kind: .cask, name: "x")], "an unreadable entry never reaches brew")
        #expect(repaired.schedule == .daily)
        var state = HomebrewAutoUpdateState()
        for index in 0..<30 { state.record(.init(date: start.addingTimeInterval(Double(index)), outcomes: [], problem: nil)) }
        #expect(state.history.count == HomebrewAutoUpdateState.historyLimit)
        #expect(state.history.first?.date == start.addingTimeInterval(29))
    }
}
