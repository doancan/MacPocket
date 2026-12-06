import XCTest
@testable import MacPocketCore
import MacPocketTestSupport

final class AppFreezerTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var settings: AppFreezerSettings {
        var settings = AppFreezerSettings()
        settings.enabled = true
        settings.rules = [AppFreezeRule(bundleID: "com.google.Chrome", delayMinutes: 5)]
        return settings
    }

    private func app(_ id: String = "com.google.Chrome", front: Bool = false, idle minutes: Double, frozen: Bool = false,
                     manual: Bool = false) -> AppFreezer.AppState {
        AppFreezer.AppState(bundleID: id, isFrontmost: front, backgroundSince: now - minutes * 60,
                            frozen: frozen ? .automatic : manual ? .manual : nil)
    }

    func testFreezesOnlyAfterTheDelayInTheBackground() {
        XCTAssertNil(AppFreezer.decide(app(idle: 4.9), settings: settings, now: now))
        XCTAssertEqual(AppFreezer.decide(app(idle: 5), settings: settings, now: now), .freeze)
        XCTAssertNil(AppFreezer.decide(app(front: true, idle: 60), settings: settings, now: now), "never the app in front")
        XCTAssertNil(AppFreezer.decide(app("com.apple.Safari", idle: 60), settings: settings, now: now), "no rule, no freeze")
    }

    func testThawsWhenBroughtForwardRuleRemovedOrFeatureOff() {
        XCTAssertEqual(AppFreezer.decide(app(front: true, idle: 0, frozen: true), settings: settings, now: now), .thaw)
        XCTAssertNil(AppFreezer.decide(app(idle: 10, frozen: true), settings: settings, now: now), "stays frozen")
        var off = settings
        off.enabled = false
        XCTAssertEqual(AppFreezer.decide(app(idle: 10, frozen: true), settings: off, now: now), .thaw)
        var noRule = settings
        noRule.rules = []
        XCTAssertEqual(AppFreezer.decide(app(idle: 10, frozen: true), settings: noRule, now: now), .thaw)
    }

    func testManualFreezeIgnoresRulesAndTheSwitchAndThawsOnlyInFront() {
        var off = settings
        off.enabled = false
        off.rules = []
        XCTAssertNil(AppFreezer.decide(app("com.apple.Safari", idle: 0, manual: true), settings: off, now: now))
        XCTAssertNil(AppFreezer.decide(app("com.apple.Safari", idle: 0, manual: true), settings: settings, now: now))
        XCTAssertEqual(AppFreezer.decide(app("com.apple.Safari", front: true, idle: 0, manual: true), settings: off, now: now), .thaw)
        XCTAssertEqual(AppFreezer.decide(app("com.apple.finder", idle: 0, manual: true), settings: off, now: now), .thaw)
    }

    func testSystemAppsAndMacPocketAreNeverFrozenEvenWithARule() {
        var risky = settings
        risky.rules = [AppFreezeRule(bundleID: "com.apple.finder", delayMinutes: 1), AppFreezeRule(bundleID: "com.doancan.MacPocket", delayMinutes: 1)]
        XCTAssertNil(AppFreezer.decide(app("com.apple.finder", idle: 99), settings: risky, now: now))
        XCTAssertNil(AppFreezer.decide(app("com.doancan.MacPocket", idle: 99), settings: risky, now: now))
        XCTAssertEqual(AppFreezer.decide(app("com.apple.finder", idle: 99, frozen: true), settings: risky, now: now), .thaw)
    }

    func testLoadingDropsRulesForProtectedApps() {
        let defaults = temporaryDefaults()
        var stored = settings
        stored.rules.append(AppFreezeRule(bundleID: "com.apple.dock", delayMinutes: 1))
        stored.save(to: defaults)
        XCTAssertEqual(AppFreezerSettings.load(from: defaults).rules.map(\.bundleID), ["com.google.Chrome"])
    }

    func testHasWorkNeedsEnabledAndRules() {
        XCTAssertFalse(AppFreezerSettings().hasWork)
        var enabledWithoutRules = AppFreezerSettings()
        enabledWithoutRules.enabled = true
        XCTAssertFalse(enabledWithoutRules.hasWork)
        XCTAssertTrue(settings.hasWork)
        var disabled = settings
        disabled.enabled = false
        XCTAssertFalse(disabled.hasWork)
    }
}

final class AppProcessFamilyTests: XCTestCase {
    private func row(_ pid: pid_t, parent: pid_t, responsible: pid_t? = nil) -> ProcessLineage {
        ProcessLineage(pid: pid, parentPID: parent, responsiblePID: responsible ?? pid)
    }

    func testIncludesLaunchdStartedHelpersTheAppIsResponsibleFor() {
        // Safari (100) with two WebKit XPC services that launchd started for it.
        let table = [row(100, parent: 1), row(201, parent: 1, responsible: 100), row(202, parent: 1, responsible: 100),
                     row(300, parent: 1)]
        XCTAssertEqual(AppProcessFamily.helpers(of: 100, in: table, ownPID: 999, otherApps: []), [201, 202])
    }

    func testIncludesTheWholeDescendantTreeWhenResponsibilityIsUnknown() {
        let table = [ProcessLineage(pid: 100, parentPID: 1, responsiblePID: nil),
                     ProcessLineage(pid: 110, parentPID: 100, responsiblePID: nil),
                     ProcessLineage(pid: 111, parentPID: 110, responsiblePID: nil),
                     ProcessLineage(pid: 200, parentPID: 1, responsiblePID: nil)]
        XCTAssertEqual(AppProcessFamily.helpers(of: 100, in: table, ownPID: 999, otherApps: []), [110, 111])
    }

    func testNeverIncludesMacPocketOrWhatItRunsEvenWhenStartedFromTheApp() {
        // A terminal (100) is responsible for MacPocket (500) started in it, and for MacPocket's own child (501).
        let table = [row(100, parent: 1), row(150, parent: 100, responsible: 100), row(500, parent: 150, responsible: 100),
                     row(501, parent: 500, responsible: 100)]
        XCTAssertEqual(AppProcessFamily.helpers(of: 100, in: table, ownPID: 500, otherApps: []), [150])
    }

    func testLeavesOtherAppsToTheirOwnFreezeState() {
        // An app (300) launched from another (100) is listed on its own and is frozen or resumed on its own.
        let table = [row(100, parent: 1), row(300, parent: 100, responsible: 100), row(301, parent: 300, responsible: 300)]
        XCTAssertEqual(AppProcessFamily.helpers(of: 100, in: table, ownPID: 999, otherApps: [300]), [])
    }

    func testTheLiveTableKnowsThisProcessItsParentAndWhoIsResponsible() throws {
        let own = try XCTUnwrap(DarwinProcessLineageReader().lineages().first { $0.pid == getpid() })
        XCTAssertEqual(own.parentPID, getppid())
        XCTAssertNotNil(own.responsiblePID, "the responsibility lookup resolved on this macOS")
    }

    func testIgnoresLaunchdKernelAndPIDCycles() {
        let table = [row(0, parent: 0), row(1, parent: 0), row(100, parent: 1), row(110, parent: 120, responsible: 100),
                     row(120, parent: 110, responsible: 100)]
        XCTAssertEqual(AppProcessFamily.helpers(of: 100, in: table, ownPID: 999, otherApps: []), [110, 120])
        XCTAssertEqual(AppProcessFamily.helpers(of: 1, in: table, ownPID: 999, otherApps: []), [], "never launchd's tree")
    }
}

@MainActor
final class AppFreezerControllerTests: XCTestCase {
    private final class Apps: RunningAppsReading {
        var list: [FreezerRunningApp] = []
        func runningApps() -> [FreezerRunningApp] { list }
    }

    private final class Lineage: ProcessLineageReading {
        var table: [ProcessLineage] = []
        func lineages() -> [ProcessLineage] { table }
    }

    private final class Signals: ProcessSignaling {
        private(set) var sent: [(signal: Int32, pid: pid_t)] = []
        func send(_ signal: Int32, to pid: pid_t) { sent.append((signal, pid)) }
        func pids(_ signal: Int32) -> [pid_t] { sent.filter { $0.signal == signal }.map(\.pid) }
        func clear() { sent = [] }
    }

    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let ownPID: pid_t = 900
    private let chrome: pid_t = 100
    private let safari: pid_t = 200
    private let apps = Apps()
    private let lineage = Lineage()
    private let signals = Signals()
    private var store = UserDefaults()

    override func setUp() async throws {
        store = temporaryDefaults()
        apps.list = [FreezerRunningApp(pid: chrome, bundleID: "com.google.Chrome", isFrontmost: false),
                     FreezerRunningApp(pid: safari, bundleID: "com.apple.Safari", isFrontmost: false),
                     FreezerRunningApp(pid: 300, bundleID: "com.apple.finder", isFrontmost: true)]
    }

    private func settings(enabled: Bool = true,
                          rules: [AppFreezeRule] = [AppFreezeRule(bundleID: "com.google.Chrome", delayMinutes: 5)]) -> AppFreezerSettings {
        var settings = AppFreezerSettings()
        settings.enabled = enabled
        settings.rules = rules
        return settings
    }

    private func controller(_ settings: AppFreezerSettings, signals: (any ProcessSignaling)? = nil) -> AppFreezerController {
        AppFreezerController(settings: settings, apps: apps, processes: lineage, signals: signals ?? self.signals,
                             store: store, ownPID: ownPID)
    }

    private func bringForward(_ pid: pid_t) {
        apps.list = apps.list.map { FreezerRunningApp(pid: $0.pid, bundleID: $0.bundleID, isFrontmost: $0.pid == pid) }
    }

    private var record: Set<String> { Set(store.stringArray(forKey: AppFreezerController.recordKey) ?? []) }

    private let safariWithWebKit = [ProcessLineage(pid: 200, parentPID: 1, responsiblePID: 200),
                                    ProcessLineage(pid: 201, parentPID: 1, responsiblePID: 200),
                                    ProcessLineage(pid: 202, parentPID: 1, responsiblePID: 200),
                                    ProcessLineage(pid: 100, parentPID: 1, responsiblePID: 100)]

    func testManualFreezeStaysWithoutARuleOrWithTheFeatureOff() {
        let freezer = controller(settings(enabled: false, rules: []))
        XCTAssertTrue(freezer.freezeNow(safari, now: start))
        XCTAssertEqual(signals.pids(SIGSTOP), [safari])
        freezer.evaluate(now: start + 15)
        freezer.evaluate(now: start + 3600)
        XCTAssertEqual(freezer.frozen[safari]?.origin, .manual)
        XCTAssertTrue(signals.pids(SIGCONT).isEmpty, "nothing resumes a manual freeze but the person")
    }

    func testManualFreezeThawsWhenTheAppComesForward() {
        let freezer = controller(settings())
        XCTAssertTrue(freezer.freezeNow(safari, now: start))
        bringForward(safari)
        freezer.evaluate(now: start + 15)
        XCTAssertNil(freezer.frozen[safari])
        XCTAssertEqual(signals.pids(SIGCONT), [safari])
    }

    func testManualFreezeRefusesTheFrontmostAppProtectedAppsAndMacPocket() {
        apps.list.append(FreezerRunningApp(pid: ownPID, bundleID: "com.example.Other", isFrontmost: false))
        let freezer = controller(settings())
        XCTAssertFalse(freezer.freezeNow(300, now: start), "Finder is protected and in front")
        bringForward(safari)
        XCTAssertFalse(freezer.freezeNow(safari, now: start), "the app in front")
        XCTAssertFalse(freezer.freezeNow(ownPID, now: start), "MacPocket itself")
        XCTAssertFalse(freezer.freezeNow(4242, now: start), "an app that is no longer running")
        XCTAssertTrue(signals.sent.isEmpty)
    }

    func testDelayCountsFromFirstObservationNotFromTheAppsLaunch() {
        // MacPocket was just (re)started: Chrome has run for hours, but nobody knows since when it is in back.
        let freezer = controller(settings())
        freezer.evaluate(now: start)
        freezer.evaluate(now: start + 4 * 60)
        XCTAssertTrue(signals.sent.isEmpty, "no freeze before the delay has passed under observation")
        freezer.evaluate(now: start + 5 * 60)
        XCTAssertEqual(freezer.frozen[chrome]?.origin, .automatic)
        XCTAssertEqual(signals.pids(SIGSTOP), [chrome])
    }

    func testDelayRestartsWhenTheAppWasInFront() {
        let freezer = controller(settings())
        freezer.evaluate(now: start)
        bringForward(chrome)
        freezer.evaluate(now: start + 4 * 60)
        bringForward(300)
        freezer.appDeactivated(chrome, now: start + 4 * 60)
        freezer.evaluate(now: start + 6 * 60)
        XCTAssertNil(freezer.frozen[chrome])
        freezer.evaluate(now: start + 9 * 60)
        XCTAssertNotNil(freezer.frozen[chrome])
    }

    func testAutomaticFreezeThawsWhenTheRuleIsRemoved() {
        let freezer = controller(settings())
        freezer.evaluate(now: start)
        freezer.evaluate(now: start + 300)
        XCTAssertNotNil(freezer.frozen[chrome])
        freezer.apply(settings(rules: []), now: start + 310)
        freezer.evaluate(now: start + 310)
        XCTAssertNil(freezer.frozen[chrome])
        XCTAssertEqual(signals.pids(SIGCONT), [chrome])
    }

    func testTurningTheFeatureOffReleasesManualFreezesToo() {
        let freezer = controller(settings())
        XCTAssertTrue(freezer.freezeNow(safari, now: start))
        freezer.apply(settings(enabled: false), now: start + 1)
        XCTAssertTrue(freezer.frozen.isEmpty)
        XCTAssertEqual(signals.pids(SIGCONT), [safari])
    }

    func testFreezeStopsTheAppFirstThenItsLaunchdStartedHelpers() {
        lineage.table = safariWithWebKit
        let freezer = controller(settings())
        XCTAssertTrue(freezer.freezeNow(safari, now: start))
        XCTAssertEqual(signals.pids(SIGSTOP), [safari, 201, 202], "the app first, so it can't start helpers meanwhile")
        XCTAssertEqual(freezer.frozen[safari]?.helpers, [201, 202])
        signals.clear()
        freezer.thaw(safari, now: start + 60)
        XCTAssertEqual(Set(signals.pids(SIGCONT)), [safari, 201, 202])
        XCTAssertTrue(signals.pids(SIGSTOP).isEmpty)
    }

    func testThawResumesHelpersStoppedAtFreezeTimeEvenIfTheyNoLongerShowUp() {
        lineage.table = safariWithWebKit
        let freezer = controller(settings())
        XCTAssertTrue(freezer.freezeNow(safari, now: start))
        signals.clear()
        lineage.table = []
        freezer.thawAll(now: start + 400)
        XCTAssertEqual(Set(signals.pids(SIGCONT)), [safari, 201, 202])
    }

    func testThawAllResumesEverythingAndClearsTheRecord() {
        let freezer = controller(settings())
        freezer.evaluate(now: start)
        freezer.evaluate(now: start + 300)
        XCTAssertTrue(freezer.freezeNow(safari, now: start + 300))
        XCTAssertEqual(record, ["100:com.google.Chrome", "200:com.apple.Safari"])
        freezer.thawAll(now: start + 400)
        XCTAssertEqual(Set(signals.pids(SIGCONT)), [chrome, safari])
        XCTAssertTrue(freezer.frozen.isEmpty)
        XCTAssertEqual(record, [])
    }

    func testTheRecordIsWrittenBeforeTheAppIsStopped() {
        final class RecordingSignals: ProcessSignaling {
            let store: UserDefaults
            var recordAtStop: [String]?
            init(store: UserDefaults) { self.store = store }
            func send(_ signal: Int32, to pid: pid_t) {
                if signal == SIGSTOP, recordAtStop == nil { recordAtStop = store.stringArray(forKey: AppFreezerController.recordKey) }
            }
        }
        let recording = RecordingSignals(store: store)
        let freezer = controller(settings(), signals: recording)
        XCTAssertTrue(freezer.freezeNow(safari, now: start))
        XCTAssertEqual(recording.recordAtStop, ["200:com.apple.Safari"], "a crash right after SIGSTOP must still be recoverable")
    }

    func testTerminatedAppsAreForgottenAndTheirHelpersResumed() {
        lineage.table = safariWithWebKit
        let freezer = controller(settings())
        XCTAssertTrue(freezer.freezeNow(safari, now: start))
        signals.clear()
        // A stopped app only exits when it is killed; launchd-started helpers would stay stopped with no owner.
        apps.list.removeAll { $0.pid == safari }
        freezer.appTerminated(safari)
        XCTAssertTrue(freezer.frozen.isEmpty)
        XCTAssertEqual(record, [])
        XCTAssertEqual(signals.pids(SIGCONT), [201, 202])
    }

    func testAnExitMissedByTheNotificationsStillResumesTheHelpers() {
        lineage.table = safariWithWebKit
        let freezer = controller(settings())
        XCTAssertTrue(freezer.freezeNow(safari, now: start))
        signals.clear()
        apps.list.removeAll { $0.pid == safari }
        freezer.evaluate(now: start + 15)
        XCTAssertTrue(freezer.frozen.isEmpty)
        XCTAssertEqual(signals.pids(SIGCONT), [201, 202])
    }

    func testAfterTheModuleStopsAndStartsTheDelayCountsAfresh() {
        // stopForModule: thaw everything, then forget the times, which the module can't keep current while off.
        let freezer = controller(settings())
        freezer.evaluate(now: start)
        freezer.evaluate(now: start + 300)
        freezer.thawAll(now: start + 310)
        freezer.forgetObservations()
        freezer.evaluate(now: start + 3600)
        XCTAssertNil(freezer.frozen[chrome], "an hour later the module starts again: not frozen at once")
        freezer.evaluate(now: start + 3600 + 300)
        XCTAssertNotNil(freezer.frozen[chrome])
    }

    func testThawAllRestartsTheDelaySoAppsAreNotFrozenAgainAtOnce() {
        // Before logout every app is resumed; one frozen again seconds later could not answer the quit request.
        let freezer = controller(settings())
        freezer.evaluate(now: start)
        freezer.evaluate(now: start + 300)
        XCTAssertNotNil(freezer.frozen[chrome])
        freezer.thawAll(now: start + 310)
        freezer.evaluate(now: start + 325)
        XCTAssertNil(freezer.frozen[chrome])
        freezer.evaluate(now: start + 610)
        XCTAssertNotNil(freezer.frozen[chrome])
    }

    func testRecoveryResumesAppsAndTheirHelpersLeftStoppedByAPreviousRun() {
        store.set(["200:com.apple.Safari", "100:com.example.Gone", "garbage"], forKey: AppFreezerController.recordKey)
        lineage.table = safariWithWebKit
        AppFreezerController.recoverAfterCrash(store: store, apps: apps, processes: lineage, signals: signals, ownPID: ownPID)
        XCTAssertEqual(Set(signals.pids(SIGCONT)), [safari, 201, 202], "PID 100 now belongs to another app and is left alone")
        XCTAssertNil(store.stringArray(forKey: AppFreezerController.recordKey))
    }

    func testRecoveryReadsTheRecordOfTheReleasedVersion() {
        // 1.3.0 wrote the same "pid:bundleID" lines.
        store.set(["100:com.google.Chrome"], forKey: AppFreezerController.recordKey)
        AppFreezerController.recoverAfterCrash(store: store, apps: apps, processes: lineage, signals: signals, ownPID: ownPID)
        XCTAssertEqual(signals.pids(SIGCONT), [chrome])
    }
}
