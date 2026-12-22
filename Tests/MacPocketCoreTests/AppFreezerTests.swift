import Synchronization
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
        XCTAssertNil(AppFreezer.decide(app(idle: 4.9), settings: settings, now: now, onBattery: false))
        XCTAssertEqual(AppFreezer.decide(app(idle: 5), settings: settings, now: now, onBattery: false), .freeze)
        XCTAssertNil(AppFreezer.decide(app(front: true, idle: 60), settings: settings, now: now, onBattery: false), "never the app in front")
        XCTAssertNil(AppFreezer.decide(app("com.apple.Safari", idle: 60), settings: settings, now: now, onBattery: false), "no rule, no freeze")
    }

    func testThawsWhenBroughtForwardRuleRemovedOrFeatureOff() {
        XCTAssertEqual(AppFreezer.decide(app(front: true, idle: 0, frozen: true), settings: settings, now: now, onBattery: false), .thaw)
        XCTAssertNil(AppFreezer.decide(app(idle: 10, frozen: true), settings: settings, now: now, onBattery: false), "stays frozen")
        var off = settings
        off.enabled = false
        XCTAssertEqual(AppFreezer.decide(app(idle: 10, frozen: true), settings: off, now: now, onBattery: false), .thaw)
        var noRule = settings
        noRule.rules = []
        XCTAssertEqual(AppFreezer.decide(app(idle: 10, frozen: true), settings: noRule, now: now, onBattery: false), .thaw)
    }

    func testManualFreezeIgnoresRulesAndTheSwitchAndThawsOnlyInFront() {
        var off = settings
        off.enabled = false
        off.rules = []
        XCTAssertNil(AppFreezer.decide(app("com.apple.Safari", idle: 0, manual: true), settings: off, now: now, onBattery: false))
        XCTAssertNil(AppFreezer.decide(app("com.apple.Safari", idle: 0, manual: true), settings: settings, now: now, onBattery: false))
        XCTAssertEqual(AppFreezer.decide(app("com.apple.Safari", front: true, idle: 0, manual: true), settings: off, now: now, onBattery: false), .thaw)
        XCTAssertEqual(AppFreezer.decide(app("com.apple.finder", idle: 0, manual: true), settings: off, now: now, onBattery: false), .thaw)
    }

    func testSystemAppsAndMacPocketAreNeverFrozenEvenWithARule() {
        var risky = settings
        risky.rules = [AppFreezeRule(bundleID: "com.apple.finder", delayMinutes: 1), AppFreezeRule(bundleID: "com.doancan.MacPocket", delayMinutes: 1)]
        XCTAssertNil(AppFreezer.decide(app("com.apple.finder", idle: 99), settings: risky, now: now, onBattery: false))
        XCTAssertNil(AppFreezer.decide(app("com.doancan.MacPocket", idle: 99), settings: risky, now: now, onBattery: false))
        XCTAssertEqual(AppFreezer.decide(app("com.apple.finder", idle: 99, frozen: true), settings: risky, now: now, onBattery: false), .thaw)
    }

    func testTerminalsIDEsAndBothMacPocketBuildsAreProtectedWithAReason() {
        for terminal in ["com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "dev.warp.Warp-Stable",
                         "com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "com.apple.dt.Xcode",
                         "com.jetbrains.intellij", "com.jetbrains.pycharm.ce", "com.google.android.studio", "com.google.antigravity"] {
            XCTAssertEqual(AppFreezer.protection(for: terminal), .developerTool, terminal)
            XCTAssertFalse(AppFreezer.canFreeze(terminal), terminal)
        }
        XCTAssertEqual(AppFreezer.protection(for: "com.doancan.MacPocket"), .macPocket)
        XCTAssertEqual(AppFreezer.protection(for: "com.doancan.MacPocket.dev"), .macPocket, "the development build too")
        XCTAssertEqual(AppFreezer.protection(for: "com.apple.finder"), .system)
        XCTAssertNil(AppFreezer.protection(for: "com.google.Chrome"))
        XCTAssertNil(AppFreezer.protection(for: "com.jetbrainsfake.app"), "a prefix match needs the vendor's dot")
        XCTAssertFalse(AppFreezer.canFreeze(""))
    }

    func testLoadingDropsRulesForProtectedApps() {
        let defaults = temporaryDefaults()
        var stored = settings
        stored.rules.append(AppFreezeRule(bundleID: "com.apple.dock", delayMinutes: 1))
        stored.rules.append(AppFreezeRule(bundleID: "com.googlecode.iterm2", delayMinutes: 1))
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

    func testBatteryOnlyRuleFreezesOnBatteryAndThawsWhenPluggedIn() {
        var batteryOnly = settings
        batteryOnly.rules = [AppFreezeRule(bundleID: "com.google.Chrome", delayMinutes: 5, onlyOnBattery: true)]
        XCTAssertNil(AppFreezer.decide(app(idle: 60), settings: batteryOnly, now: now, onBattery: false))
        XCTAssertEqual(AppFreezer.decide(app(idle: 60), settings: batteryOnly, now: now, onBattery: true), .freeze)
        XCTAssertEqual(AppFreezer.decide(app(idle: 60, frozen: true), settings: batteryOnly, now: now, onBattery: false), .thaw)
        XCTAssertNil(AppFreezer.decide(app(idle: 60, frozen: true), settings: batteryOnly, now: now, onBattery: true))
        XCTAssertNil(AppFreezer.decide(app("com.apple.Safari", idle: 0, manual: true), settings: batteryOnly, now: now, onBattery: false),
                     "a manual freeze does not follow the power source")
    }

    func testRulesSavedBeforeTheBatteryOptionKeepTheirDelay() throws {
        // What 1.3.0 stored: rules without `onlyOnBattery`.
        let defaults = temporaryDefaults()
        let json = #"{"enabled":true,"rules":[{"bundleID":"com.google.Chrome","delayMinutes":15},{"bundleID":"com.tinyspeck.slackmacgap","delayMinutes":1}]}"#
        defaults.set(Data(json.utf8), forKey: AppFreezerSettings.storageKey)
        let loaded = AppFreezerSettings.load(from: defaults)
        XCTAssertTrue(loaded.enabled)
        XCTAssertEqual(loaded.rules, [AppFreezeRule(bundleID: "com.google.Chrome", delayMinutes: 15),
                                      AppFreezeRule(bundleID: "com.tinyspeck.slackmacgap", delayMinutes: 1)])
        XCTAssertFalse(loaded.rules.contains(where: \.onlyOnBattery))
    }

    func testBatteryOptionSurvivesSaving() {
        let defaults = temporaryDefaults()
        var stored = settings
        stored.rules = [AppFreezeRule(bundleID: "com.google.Chrome", delayMinutes: 30, onlyOnBattery: true)]
        stored.save(to: defaults)
        XCTAssertEqual(AppFreezerSettings.load(from: defaults), stored)
    }
}

final class AudioActivityTests: XCTestCase {
    private typealias State = AudioActivity.ProcessState

    func testOnlyProcessesWithSoundRunningCount() {
        let states = [State(pid: 10, runningInput: false, runningOutput: true), State(pid: 11, runningInput: true, runningOutput: false),
                      State(pid: 12, runningInput: false, runningOutput: false)]
        XCTAssertEqual(AudioActivity.clients(states), [10, 11])
    }

    func testAnUnreadableStateIsUnknownNotSilent() {
        XCTAssertNil(AudioActivity.clients(nil), "no process list")
        XCTAssertNil(AudioActivity.clients([State(pid: 10, runningInput: false, runningOutput: nil)]),
                     "one process whose state can't be read may be the one playing")
        XCTAssertEqual(AudioActivity.clients([State(pid: nil, runningInput: nil, runningOutput: nil)]), [],
                       "an object without a PID belongs to a process that has exited")
    }
}

/// Process rows shaped like the real table: paths as `proc_pidpath` reports them.
enum ProcessRows {
    static let safariBundle = "/Applications/Safari.app"
    static let webContent = "/System/Cryptexes/OS/System/Library/Frameworks/WebKit.framework/Versions/A/XPCServices/"
        + "com.apple.WebKit.WebContent.xpc/Contents/MacOS/com.apple.WebKit.WebContent"
    static let webKitGPU = "/System/Library/Frameworks/WebKit.framework/Versions/A/XPCServices/"
        + "com.apple.WebKit.GPU.xpc/Contents/MacOS/com.apple.WebKit.GPU"
    static let terminalBundle = "/System/Applications/Utilities/Terminal.app"
    static let electronBundle = "/Users/me/project/node_modules/electron/dist/Electron.app"

    static func row(_ pid: pid_t, parent: pid_t, responsible: pid_t? = nil, path: String) -> ProcessLineage {
        ProcessLineage(stamp: stamp(pid), parentPID: parent, responsiblePID: responsible ?? pid, executablePath: path)
    }

    static func stamp(_ pid: pid_t) -> ProcessStamp {
        ProcessStamp(pid: pid, startSeconds: 1_700_000_000 + UInt64(pid), startMicroseconds: 7)
    }
}

final class AppProcessFamilyTests: XCTestCase {
    private typealias R = ProcessRows

    private func helpers(of app: pid_t, bundle: String?, _ table: [ProcessLineage], ownPID: pid_t = 999,
                         otherApps: Set<pid_t> = []) -> [pid_t] {
        AppProcessFamily.helpers(of: app, appBundlePath: bundle, in: table, ownPID: ownPID, otherApps: otherApps).map(\.pid)
    }

    func testIncludesTheWebKitProcessesLaunchdStartedForSafari() {
        let table = [R.row(200, parent: 1, path: R.safariBundle + "/Contents/MacOS/Safari"),
                     R.row(201, parent: 1, responsible: 200, path: R.webContent),
                     R.row(202, parent: 1, responsible: 200, path: R.webKitGPU),
                     R.row(300, parent: 1, path: R.webContent)]
        XCTAssertEqual(helpers(of: 200, bundle: R.safariBundle, table), [201, 202], "300 renders pages for another app")
    }

    func testIncludesHelperAppsInsideTheBundleAndTheirChildren() {
        let chrome = "/Applications/Google Chrome.app"
        let helper = chrome + "/Contents/Frameworks/Google Chrome Framework.framework/Helpers/Google Chrome Helper (Renderer).app/Contents/MacOS/x"
        let table = [R.row(100, parent: 1, path: chrome + "/Contents/MacOS/Google Chrome"),
                     R.row(110, parent: 100, responsible: 100, path: helper),
                     R.row(111, parent: 110, responsible: 100, path: helper)]
        XCTAssertEqual(helpers(of: 100, bundle: chrome, table), [110, 111])
    }

    func testNothingStartedInATerminalIsAHelperEvenThoughTheTerminalIsResponsible() {
        // Everything run in a terminal reports the terminal as responsible and descends from it.
        let table = [R.row(100, parent: 1, path: R.terminalBundle + "/Contents/MacOS/Terminal"),
                     R.row(110, parent: 100, responsible: 100, path: "/usr/bin/login"),
                     R.row(111, parent: 110, responsible: 100, path: "/bin/zsh"),
                     R.row(112, parent: 111, responsible: 100, path: "/opt/homebrew/bin/python3.13"),
                     R.row(113, parent: 111, responsible: 100, path: "/usr/bin/ssh"),
                     // A server left running after its shell closed: launchd adopted it, responsibility stayed.
                     R.row(114, parent: 1, responsible: 100, path: "/Users/me/.nvm/versions/node/v22/bin/node"),
                     // A tool from inside the terminal's own bundle, run by hand from the shell.
                     R.row(115, parent: 111, responsible: 100, path: R.terminalBundle + "/Contents/MacOS/Terminal")]
        XCTAssertEqual(helpers(of: 100, bundle: R.terminalBundle, table), [])
    }

    func testAnAppStartedFromATerminalKeepsItsHelpersOutOfTheTerminalsFamily() {
        // `npm start` in a terminal: Electron (300) and its helpers report the terminal (100) as responsible.
        let electronHelper = R.electronBundle + "/Contents/Frameworks/Electron Helper (Renderer).app/Contents/MacOS/Electron Helper (Renderer)"
        let table = [R.row(100, parent: 1, path: R.terminalBundle + "/Contents/MacOS/Terminal"),
                     R.row(111, parent: 100, responsible: 100, path: "/bin/zsh"),
                     R.row(300, parent: 111, responsible: 100, path: R.electronBundle + "/Contents/MacOS/Electron"),
                     R.row(301, parent: 300, responsible: 100, path: electronHelper),
                     R.row(302, parent: 300, responsible: 100, path: electronHelper)]
        XCTAssertEqual(helpers(of: 100, bundle: R.terminalBundle, table, otherApps: [300]), [])
        XCTAssertEqual(helpers(of: 300, bundle: R.electronBundle, table, otherApps: [100]), [301, 302],
                       "the Electron app itself still stops with its own helpers")
    }

    func testNeverIncludesMacPocketOrWhatItRuns() {
        // MacPocket (500) started from inside an app's bundle tools, with a child of its own.
        let bundle = "/Applications/Some.app"
        let table = [R.row(100, parent: 1, path: bundle + "/Contents/MacOS/Some"),
                     R.row(150, parent: 100, responsible: 100, path: bundle + "/Contents/MacOS/Helper"),
                     R.row(500, parent: 150, responsible: 100, path: bundle + "/Contents/MacOS/Helper"),
                     R.row(501, parent: 500, responsible: 100, path: bundle + "/Contents/MacOS/Helper")]
        XCTAssertEqual(helpers(of: 100, bundle: bundle, table, ownPID: 500), [150])
    }

    func testAnUnreadablePathOrUnknownBundleNeverMakesAHelper() {
        let bundle = "/Applications/Some.app"
        let table = [R.row(100, parent: 1, path: bundle + "/Contents/MacOS/Some"),
                     R.row(110, parent: 100, responsible: 100, path: ""),
                     R.row(111, parent: 100, responsible: 100, path: bundle + "/Contents/MacOS/Helper"),
                     R.row(201, parent: 1, responsible: 100, path: R.webContent)]
        XCTAssertEqual(helpers(of: 100, bundle: bundle, table), [111, 201])
        XCTAssertEqual(helpers(of: 100, bundle: nil, table), [201], "without the bundle only XPC services count")
        XCTAssertEqual(helpers(of: 100, bundle: "/Applications/Some", table), [201], "a name prefix is not the bundle")
    }

    func testTheLiveTableKnowsThisProcessItsParentPathAndWhoIsResponsible() throws {
        let own = try XCTUnwrap(DarwinProcessLineageReader().lineages().first { $0.pid == getpid() })
        XCTAssertEqual(own.parentPID, getppid())
        XCTAssertNotNil(own.responsiblePID, "the responsibility lookup resolved on this macOS")
        XCTAssertFalse(own.executablePath.isEmpty)
        XCTAssertEqual(DarwinProcessLineageReader.stamp(of: getpid()), own.stamp)
    }

    func testIgnoresLaunchdKernelAndPIDCycles() {
        let bundle = "/Applications/Some.app"
        let table = [R.row(0, parent: 0, path: bundle), R.row(1, parent: 0, path: bundle),
                     R.row(100, parent: 1, path: bundle + "/Contents/MacOS/Some"),
                     R.row(110, parent: 120, responsible: 100, path: bundle + "/Contents/MacOS/A"),
                     R.row(120, parent: 110, responsible: 100, path: bundle + "/Contents/MacOS/B")]
        XCTAssertEqual(helpers(of: 100, bundle: bundle, table), [], "a cycle never reaches the app")
        XCTAssertEqual(helpers(of: 1, bundle: bundle, table), [], "never launchd's tree")
    }

    func testAnXPCServiceIsAnExecutableInsideAnXPCBundle() {
        XCTAssertTrue(AppProcessFamily.isXPCService(R.webContent))
        XCTAssertTrue(AppProcessFamily.isXPCService("/Library/Frameworks/X.framework/XPCServices/Flat.xpc/Flat"),
                      "flat in the bundle")
        XCTAssertFalse(AppProcessFamily.isXPCService("/usr/local/bin/tool.xpc"), "named like a bundle, not inside one")
        XCTAssertFalse(AppProcessFamily.isXPCService("/Users/me/Project.xpcache/bin/tool"))
        XCTAssertFalse(AppProcessFamily.isXPCService(""))
    }
}

final class DarwinProcessSignalerTests: XCTestCase {
    func testNeverSignalsAPIDThatNowBelongsToAnotherProcess() throws {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sleep")
        child.arguments = ["30"]
        try child.run()
        defer { if child.isRunning { child.terminate() } }
        let live = try XCTUnwrap(DarwinProcessLineageReader.stamp(of: child.processIdentifier))
        let reused = ProcessStamp(pid: live.pid, startSeconds: live.startSeconds - 60, startMicroseconds: live.startMicroseconds)

        DarwinProcessSignaler().send(SIGTERM, to: reused)
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertTrue(child.isRunning, "the recorded process is gone; the one with its PID is left alone")

        DarwinProcessSignaler().send(SIGTERM, to: live)
        child.waitUntilExit()
        XCTAssertEqual(child.terminationReason, .uncaughtSignal)
    }

    func testRefusesLaunchdAndItself() {
        let asked = Mutex<[pid_t]>([])
        let signaler = DarwinProcessSignaler { pid in
            asked.withLock { $0.append(pid) }
            return ProcessStamp(pid: pid, startSeconds: 1, startMicroseconds: 1)
        }
        signaler.send(SIGCONT, to: ProcessStamp(pid: 1, startSeconds: 1, startMicroseconds: 1))
        signaler.send(SIGCONT, to: ProcessStamp(pid: 0, startSeconds: 1, startMicroseconds: 1))
        signaler.send(SIGCONT, to: ProcessStamp(pid: getpid(), startSeconds: 1, startMicroseconds: 1))
        XCTAssertEqual(asked.withLock { $0 }, [], "rejected before the process is even looked up")
    }
}

@MainActor
final class AppFreezerControllerTests: XCTestCase {
    private typealias R = ProcessRows

    private final class Apps: RunningAppsReading {
        var list: [FreezerRunningApp] = []
        func runningApps() -> [FreezerRunningApp] { list }
    }

    private final class Signals: ProcessSignaling {
        private(set) var sent: [(signal: Int32, pid: pid_t)] = []
        func send(_ signal: Int32, to process: ProcessStamp) { sent.append((signal, process.pid)) }
        func pids(_ signal: Int32) -> [pid_t] { sent.filter { $0.signal == signal }.map(\.pid) }
        func clear() { sent = [] }
    }

    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let ownPID: pid_t = 900
    private let chrome: pid_t = 100
    private let safari: pid_t = 200
    private let apps = Apps()
    private let signals = Signals()
    private var store = UserDefaults()

    override func setUp() async throws {
        store = temporaryDefaults()
        apps.list = [FreezerRunningApp(pid: chrome, bundleID: "com.google.Chrome", isFrontmost: false,
                                       bundlePath: "/Applications/Google Chrome.app"),
                     FreezerRunningApp(pid: safari, bundleID: "com.apple.Safari", isFrontmost: false, bundlePath: R.safariBundle),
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
        AppFreezerController(settings: settings, apps: apps, signals: signals ?? self.signals, store: store, ownPID: ownPID)
    }

    private func bringForward(_ pid: pid_t) {
        apps.list = apps.list.map {
            FreezerRunningApp(pid: $0.pid, bundleID: $0.bundleID, isFrontmost: $0.pid == pid, bundlePath: $0.bundlePath)
        }
    }

    private struct StoredEntry: Decodable, Equatable {
        let bundleID: String
        let app: ProcessStamp
        let helpers: [ProcessStamp]
    }

    private var record: [StoredEntry] {
        store.data(forKey: AppFreezerController.recordKey).flatMap { try? JSONDecoder().decode([StoredEntry].self, from: $0) } ?? []
    }

    /// Safari with two WebKit processes launchd started for it, and Chrome.
    private let table = [R.row(200, parent: 1, path: R.safariBundle + "/Contents/MacOS/Safari"),
                         R.row(201, parent: 1, responsible: 200, path: R.webContent),
                         R.row(202, parent: 1, responsible: 200, path: R.webKitGPU),
                         R.row(100, parent: 1, path: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")]

    func testManualFreezeStaysWithoutARuleOrWithTheFeatureOff() {
        let freezer = controller(settings(enabled: false, rules: []))
        XCTAssertTrue(freezer.freezeNow(safari, now: start, processes: table))
        XCTAssertEqual(signals.pids(SIGSTOP), [safari, 201, 202])
        freezer.evaluate(now: start + 15, processes: table)
        freezer.evaluate(now: start + 3600, processes: table)
        XCTAssertEqual(freezer.frozen[safari]?.origin, .manual)
        XCTAssertTrue(signals.pids(SIGCONT).isEmpty, "nothing resumes a manual freeze but the person")
    }

    func testManualFreezeThawsWhenTheAppComesForward() {
        let freezer = controller(settings())
        XCTAssertTrue(freezer.freezeNow(safari, now: start, processes: table))
        bringForward(safari)
        freezer.evaluate(now: start + 15, processes: nil)
        XCTAssertNil(freezer.frozen[safari])
        XCTAssertEqual(signals.pids(SIGCONT), [201, 202, safari])
    }

    func testManualFreezeRefusesTheFrontmostAppProtectedAppsAndMacPocket() {
        apps.list.append(FreezerRunningApp(pid: ownPID, bundleID: "com.example.Other", isFrontmost: false))
        apps.list.append(FreezerRunningApp(pid: 400, bundleID: "com.googlecode.iterm2", isFrontmost: false))
        let freezer = controller(settings())
        XCTAssertFalse(freezer.freezeNow(300, now: start, processes: table), "Finder is protected and in front")
        XCTAssertFalse(freezer.freezeNow(400, now: start, processes: table), "a terminal")
        bringForward(safari)
        XCTAssertFalse(freezer.freezeNow(safari, now: start, processes: table), "the app in front")
        XCTAssertFalse(freezer.freezeNow(ownPID, now: start, processes: table), "MacPocket itself")
        XCTAssertFalse(freezer.freezeNow(4242, now: start, processes: table), "an app that is no longer running")
        XCTAssertTrue(signals.sent.isEmpty)
    }

    func testAnAppMissingFromTheTableIsNotFrozenYet() {
        // It started after the table was read: its PID has no start time to record.
        let freezer = controller(settings())
        XCTAssertFalse(freezer.freezeNow(safari, now: start, processes: []))
        XCTAssertTrue(signals.sent.isEmpty)
        XCTAssertTrue(record.isEmpty)
    }

    func testDelayCountsFromFirstObservationNotFromTheAppsLaunch() {
        // MacPocket was just (re)started: Chrome has run for hours, but nobody knows since when it is in back.
        let freezer = controller(settings())
        freezer.evaluate(now: start, processes: table)
        freezer.evaluate(now: start + 4 * 60, processes: table)
        XCTAssertTrue(signals.sent.isEmpty, "no freeze before the delay has passed under observation")
        freezer.evaluate(now: start + 5 * 60, processes: table)
        XCTAssertEqual(freezer.frozen[chrome]?.origin, .automatic)
        XCTAssertEqual(signals.pids(SIGSTOP), [chrome])
    }

    func testAFreezeWaitsForTheProcessTableAndSaysWhenItIsDue() {
        let freezer = controller(settings())
        XCTAssertFalse(freezer.hasFreezeDue(now: start), "nothing observed yet")
        freezer.evaluate(now: start, processes: nil)
        XCTAssertFalse(freezer.hasFreezeDue(now: start + 4 * 60))
        XCTAssertTrue(freezer.hasFreezeDue(now: start + 5 * 60))
        freezer.evaluate(now: start + 5 * 60, processes: nil)
        XCTAssertTrue(signals.sent.isEmpty, "without the table the helpers are unknown: nothing is stopped")
        freezer.evaluate(now: start + 5 * 60, processes: table)
        XCTAssertNotNil(freezer.frozen[chrome])
        XCTAssertFalse(freezer.hasFreezeDue(now: start + 6 * 60), "already frozen")
    }

    func testDelayRestartsWhenTheAppWasInFront() {
        let freezer = controller(settings())
        freezer.evaluate(now: start, processes: table)
        bringForward(chrome)
        freezer.evaluate(now: start + 4 * 60, processes: table)
        bringForward(300)
        freezer.appDeactivated(chrome, now: start + 4 * 60)
        freezer.evaluate(now: start + 6 * 60, processes: table)
        XCTAssertNil(freezer.frozen[chrome])
        freezer.evaluate(now: start + 9 * 60, processes: table)
        XCTAssertNotNil(freezer.frozen[chrome])
    }

    func testAutomaticFreezeThawsWhenTheRuleIsRemoved() {
        let freezer = controller(settings())
        freezer.evaluate(now: start, processes: table)
        freezer.evaluate(now: start + 300, processes: table)
        XCTAssertNotNil(freezer.frozen[chrome])
        freezer.apply(settings(rules: []), now: start + 310)
        freezer.evaluate(now: start + 310, processes: nil)
        XCTAssertNil(freezer.frozen[chrome])
        XCTAssertEqual(signals.pids(SIGCONT), [chrome])
    }

    func testTurningTheFeatureOffReleasesManualFreezesToo() {
        let freezer = controller(settings())
        XCTAssertTrue(freezer.freezeNow(safari, now: start, processes: table))
        freezer.apply(settings(enabled: false), now: start + 1)
        XCTAssertTrue(freezer.frozen.isEmpty)
        XCTAssertEqual(signals.pids(SIGCONT), [201, 202, safari])
    }

    func testFreezeStopsTheAppFirstAndResumesItLast() {
        let freezer = controller(settings())
        XCTAssertTrue(freezer.freezeNow(safari, now: start, processes: table))
        XCTAssertEqual(signals.pids(SIGSTOP), [safari, 201, 202], "the app first, so it can't start helpers meanwhile")
        XCTAssertEqual(freezer.frozen[safari]?.helpers, [R.stamp(201), R.stamp(202)])
        XCTAssertEqual(freezer.frozen[safari]?.app, R.stamp(200))
        signals.clear()
        freezer.thaw(safari, now: start + 60)
        XCTAssertEqual(signals.pids(SIGCONT), [201, 202, safari], "helpers first, so the app finds them answering")
        XCTAssertTrue(signals.pids(SIGSTOP).isEmpty)
    }

    func testThawResumesTheHelpersStoppedAtFreezeTimeWithoutReadingTheTable() {
        let freezer = controller(settings())
        XCTAssertTrue(freezer.freezeNow(safari, now: start, processes: table))
        signals.clear()
        freezer.thawAll(now: start + 400)
        XCTAssertEqual(signals.pids(SIGCONT), [201, 202, safari])
    }

    func testThawAllResumesEverythingAndClearsTheRecord() {
        let freezer = controller(settings())
        freezer.evaluate(now: start, processes: table)
        freezer.evaluate(now: start + 300, processes: table)
        XCTAssertTrue(freezer.freezeNow(safari, now: start + 300, processes: table))
        XCTAssertEqual(record, [StoredEntry(bundleID: "com.google.Chrome", app: R.stamp(100), helpers: []),
                                StoredEntry(bundleID: "com.apple.Safari", app: R.stamp(200), helpers: [R.stamp(201), R.stamp(202)])])
        freezer.thawAll(now: start + 400)
        XCTAssertEqual(Set(signals.pids(SIGCONT)), [chrome, safari, 201, 202])
        XCTAssertTrue(freezer.frozen.isEmpty)
        XCTAssertEqual(record, [])
    }

    /// Captures the record at every signal, to check what a crash at that moment would leave behind.
    private final class RecordingSignals: ProcessSignaling {
        let store: UserDefaults
        var recordAt: [(signal: Int32, pid: pid_t, recorded: [StoredEntry])] = []
        init(store: UserDefaults) { self.store = store }
        func send(_ signal: Int32, to process: ProcessStamp) {
            let entries = store.data(forKey: AppFreezerController.recordKey)
                .flatMap { try? JSONDecoder().decode([StoredEntry].self, from: $0) } ?? []
            recordAt.append((signal, process.pid, entries))
        }
    }

    func testEveryProcessIsRecordedBeforeItIsStopped() {
        let recording = RecordingSignals(store: store)
        let freezer = controller(settings(), signals: recording)
        XCTAssertTrue(freezer.freezeNow(safari, now: start, processes: table))
        for stop in recording.recordAt where stop.signal == SIGSTOP {
            let recorded = stop.recorded.flatMap { [$0.app.pid] + $0.helpers.map(\.pid) }
            XCTAssertTrue(recorded.contains(stop.pid), "a crash right after stopping \(stop.pid) must still be recoverable")
        }
        XCTAssertEqual(recording.recordAt.count, 3)
    }

    func testTheGuardianHearsOfEveryProcessBeforeItIsStopped() {
        let recording = RecordingSignals(store: store)
        let freezer = controller(settings(), signals: recording)
        var told: [[pid_t]] = []
        freezer.recordChanged = { told.append($0.map(\.pid)) }
        XCTAssertTrue(freezer.freezeNow(safari, now: start, processes: table))
        XCTAssertEqual(told, [[safari], [201, 202, safari]], "helpers before their app, the order they are resumed in")
        for stop in recording.recordAt where stop.signal == SIGSTOP {
            XCTAssertTrue(told.contains { $0.contains(stop.pid) })
        }
        freezer.thaw(safari, now: start + 60)
        XCTAssertEqual(told.last, [], "nothing left for the guardian to resume")
    }

    func testTheRecordIsClearedOnlyAfterEverythingIsResumed() {
        let recording = RecordingSignals(store: store)
        let freezer = controller(settings(), signals: recording)
        XCTAssertTrue(freezer.freezeNow(safari, now: start, processes: table))
        recording.recordAt = []
        freezer.thaw(safari, now: start + 60)
        XCTAssertEqual(recording.recordAt.map(\.pid), [201, 202, safari])
        XCTAssertTrue(recording.recordAt.allSatisfy { !$0.recorded.isEmpty }, "a crash mid-thaw must leave the record")
        XCTAssertEqual(record, [])
    }

    func testTerminatedAppsAreForgottenAndTheirHelpersResumed() {
        let freezer = controller(settings())
        XCTAssertTrue(freezer.freezeNow(safari, now: start, processes: table))
        signals.clear()
        // A stopped app only exits when it is killed; launchd-started helpers would stay stopped with no owner.
        apps.list.removeAll { $0.pid == safari }
        freezer.appTerminated(safari)
        XCTAssertTrue(freezer.frozen.isEmpty)
        XCTAssertEqual(record, [])
        XCTAssertEqual(signals.pids(SIGCONT), [201, 202])
    }

    func testAnExitMissedByTheNotificationsStillResumesTheHelpers() {
        let freezer = controller(settings())
        XCTAssertTrue(freezer.freezeNow(safari, now: start, processes: table))
        signals.clear()
        apps.list.removeAll { $0.pid == safari }
        freezer.evaluate(now: start + 15, processes: nil)
        XCTAssertTrue(freezer.frozen.isEmpty)
        XCTAssertEqual(signals.pids(SIGCONT), [201, 202])
    }

    func testAfterTheModuleStopsAndStartsTheDelayCountsAfresh() {
        // stopForModule: thaw everything, then forget the times, which the module can't keep current while off.
        let freezer = controller(settings())
        freezer.evaluate(now: start, processes: table)
        freezer.evaluate(now: start + 300, processes: table)
        freezer.thawAll(now: start + 310)
        freezer.forgetObservations()
        freezer.evaluate(now: start + 3600, processes: table)
        XCTAssertNil(freezer.frozen[chrome], "an hour later the module starts again: not frozen at once")
        freezer.evaluate(now: start + 3600 + 300, processes: table)
        XCTAssertNotNil(freezer.frozen[chrome])
    }

    func testThawAllRestartsTheDelaySoAppsAreNotFrozenAgainAtOnce() {
        // Before logout every app is resumed; one frozen again seconds later could not answer the quit request.
        let freezer = controller(settings())
        freezer.evaluate(now: start, processes: table)
        freezer.evaluate(now: start + 300, processes: table)
        XCTAssertNotNil(freezer.frozen[chrome])
        freezer.thawAll(now: start + 310)
        freezer.evaluate(now: start + 325, processes: table)
        XCTAssertNil(freezer.frozen[chrome])
        freezer.evaluate(now: start + 610, processes: table)
        XCTAssertNotNil(freezer.frozen[chrome])
    }

    func testRecoveryResumesHelpersOfAnAppThatIsGoneAndClearsTheRecordAfterwards() {
        // MacPocket crashed with Safari frozen, then Safari was force-quit: its WebContent is still stopped.
        let freezer = controller(settings())
        XCTAssertTrue(freezer.freezeNow(safari, now: start, processes: table))
        apps.list.removeAll { $0.pid == safari }
        let recovery = RecordingSignals(store: store)
        AppFreezerController.recoverAfterCrash(store: store, apps: apps, signals: recovery, ownPID: ownPID) { _ in nil }
        XCTAssertEqual(recovery.recordAt.map(\.pid), [201, 202, safari], "helpers first; a gone PID is refused by the signaler")
        XCTAssertTrue(recovery.recordAt.allSatisfy { !$0.recorded.isEmpty }, "the record stays until everything is resumed")
        XCTAssertNil(store.data(forKey: AppFreezerController.recordKey))
    }

    func testRecoveryReadsTheRecordOfTheReleasedVersion() {
        // 1.3.0 wrote "pid:bundleID" lines and stopped only the app.
        store.set(["100:com.google.Chrome", "200:com.example.Gone", "garbage"], forKey: AppFreezerController.legacyRecordKey)
        AppFreezerController.recoverAfterCrash(store: store, apps: apps, signals: signals, ownPID: ownPID) { R.stamp($0) }
        XCTAssertEqual(signals.pids(SIGCONT), [chrome], "PID 200 now belongs to another app and is left alone")
        XCTAssertNil(store.stringArray(forKey: AppFreezerController.legacyRecordKey))
    }

    // MARK: Power source and audio

    private func quiet(onBattery: Bool = false) -> FreezeConditions { FreezeConditions(onBattery: onBattery, audioClientPIDs: []) }

    func testAnAppPlayingAudioThroughAHelperIsNotFrozen() {
        let freezer = controller(settings(rules: [AppFreezeRule(bundleID: "com.apple.Safari", delayMinutes: 1)]))
        freezer.evaluate(now: start, processes: table)
        // Safari's page (WebContent 202) is playing a video.
        freezer.evaluate(now: start + 120, conditions: FreezeConditions(onBattery: false, audioClientPIDs: [202]), processes: table)
        XCTAssertNil(freezer.frozen[safari])
        XCTAssertEqual(freezer.holds, [safari: .audioInUse])
        XCTAssertTrue(signals.sent.isEmpty)
        freezer.evaluate(now: start + 135, conditions: quiet(), processes: table)
        XCTAssertNil(freezer.frozen[safari], "the next look is a minute later")
        freezer.evaluate(now: start + 180, conditions: quiet(), processes: table)
        XCTAssertNotNil(freezer.frozen[safari], "frozen once the audio stops")
        XCTAssertEqual(freezer.holds, [:])
    }

    func testAnAppHoldingItsOutputOpenIsCheckedLessAndLessOften() {
        // A simulator keeps its audio output running for days; the table and audio must not be read every 15 s.
        let freezer = controller(settings())
        let playing = FreezeConditions(onBattery: false, audioClientPIDs: [chrome])
        freezer.evaluate(now: start, conditions: playing, processes: table)
        var now = start + 300
        var waits: [TimeInterval] = []
        for _ in 0..<6 {
            XCTAssertTrue(freezer.hasFreezeDue(now: now, onBattery: false))
            freezer.evaluate(now: now, conditions: playing, processes: table)
            var next = now + 15
            while !freezer.hasFreezeDue(now: next, onBattery: false) { next += 15 }
            waits.append(next.timeIntervalSince(now))
            now = next
        }
        XCTAssertEqual(waits, [60, 120, 240, 480, 900, 900])
        XCTAssertNil(freezer.frozen[chrome])
    }

    func testTheWaitStartsAgainOnceTheAppIsNoLongerDue() {
        let freezer = controller(settings())
        let playing = FreezeConditions(onBattery: false, audioClientPIDs: [chrome])
        freezer.evaluate(now: start, conditions: playing, processes: table)
        freezer.evaluate(now: start + 300, conditions: playing, processes: table)
        freezer.evaluate(now: start + 360, conditions: playing, processes: table)
        XCTAssertEqual(freezer.holds[chrome], .audioInUse)
        bringForward(chrome)
        freezer.evaluate(now: start + 400, conditions: playing, processes: nil)
        XCTAssertEqual(freezer.holds, [:], "in front: not due, so no reason to show")
        bringForward(300)
        freezer.appDeactivated(chrome, now: start + 400)
        freezer.evaluate(now: start + 700, conditions: quiet(), processes: table)
        XCTAssertNotNil(freezer.frozen[chrome], "a fresh delay, and no leftover wait")
    }

    func testWithoutTheProcessTableNoReasonIsRecorded() {
        let freezer = controller(settings())
        freezer.evaluate(now: start, conditions: quiet(), processes: nil)
        freezer.evaluate(now: start + 300, conditions: FreezeConditions(onBattery: false, audioClientPIDs: nil), processes: nil)
        XCTAssertEqual(freezer.holds, [:], "the 15 s pass that only thaws decides nothing about freezing")
    }

    func testNothingNewIsFrozenWhileAudioActivityIsUnknown() {
        let freezer = controller(settings())
        freezer.evaluate(now: start, processes: table)
        freezer.evaluate(now: start + 600, conditions: FreezeConditions(onBattery: false, audioClientPIDs: nil), processes: table)
        XCTAssertTrue(freezer.frozen.isEmpty)
        XCTAssertEqual(freezer.holds, [chrome: .audioUnknown], "the page says why")
        XCTAssertFalse(freezer.hasFreezeDue(now: start + 615, onBattery: false), "and does not ask again every check")
        XCTAssertEqual(freezer.freezeNow(safari, now: start + 600, audioClientPIDs: nil, processes: table), .audioUnknown)
        XCTAssertTrue(signals.sent.isEmpty)
    }

    func testFreezeNowRefusesAnAppPlayingAudio() {
        XCTAssertEqual(controller(settings()).freezeNow(safari, now: start, audioClientPIDs: [safari], processes: table), .playingAudio)
        XCTAssertTrue(signals.sent.isEmpty)
    }

    func testFreezeNowExplainsWhyAnAppCannotBeFrozen() {
        let freezer = controller(settings())
        XCTAssertEqual(freezer.freezeNow(300, now: start, audioClientPIDs: [], processes: table), .notFreezable)
        XCTAssertEqual(freezer.freezeNow(safari, now: start, audioClientPIDs: [], processes: table), .frozen)
        XCTAssertEqual(freezer.freezeNow(safari, now: start, audioClientPIDs: [], processes: table), .notFreezable, "already frozen")
    }

    func testBatteryOnlyRuleFollowsThePowerSource() {
        let freezer = controller(settings(rules: [AppFreezeRule(bundleID: "com.google.Chrome", delayMinutes: 5, onlyOnBattery: true)]))
        freezer.evaluate(now: start, conditions: quiet(), processes: table)
        freezer.evaluate(now: start + 600, conditions: quiet(onBattery: false), processes: table)
        XCTAssertNil(freezer.frozen[chrome], "plugged in")
        freezer.evaluate(now: start + 615, conditions: quiet(onBattery: true), processes: table)
        XCTAssertNotNil(freezer.frozen[chrome])
        freezer.evaluate(now: start + 630, conditions: quiet(onBattery: false), processes: nil)
        XCTAssertNil(freezer.frozen[chrome], "plugging in resumes it")
        XCTAssertEqual(signals.pids(SIGCONT), [chrome])
    }

    func testFreezeDueTellsWhetherAudioNeedsReading() {
        let freezer = controller(settings())
        XCTAssertFalse(freezer.hasFreezeDue(now: start, onBattery: false), "not observed yet")
        freezer.evaluate(now: start, conditions: quiet(), processes: nil)
        XCTAssertFalse(freezer.hasFreezeDue(now: start + 299, onBattery: false))
        XCTAssertTrue(freezer.hasFreezeDue(now: start + 300, onBattery: false))
        XCTAssertTrue(signals.sent.isEmpty, "asking changes nothing")
        freezer.evaluate(now: start + 300, conditions: quiet(), processes: table)
        XCTAssertFalse(freezer.hasFreezeDue(now: start + 400, onBattery: false), "already frozen")
    }
}

private extension AppFreezerController {
    /// The loop with nothing restricting it: on power adapter, no audio playing.
    func evaluate(now: Date, processes: [ProcessLineage]?) {
        evaluate(now: now, conditions: FreezeConditions(onBattery: false, audioClientPIDs: []), processes: processes)
    }

    func freezeNow(_ pid: pid_t, now: Date, processes: [ProcessLineage]) -> Bool {
        freezeNow(pid, now: now, audioClientPIDs: [], processes: processes) == .frozen
    }

    func hasFreezeDue(now: Date) -> Bool { hasFreezeDue(now: now, onBattery: false) }
}

/// The guardian process's loop, fed through a real pipe; the fake signaler records instead of signalling.
final class AppFreezerGuardianTests: XCTestCase {
    private final class Signals: ProcessSignaling {
        private(set) var resumed: [pid_t] = []
        func send(_ signal: Int32, to process: ProcessStamp) {
            XCTAssertEqual(signal, SIGCONT, "the guardian only ever resumes")
            resumed.append(process.pid)
        }
    }

    private func stamp(_ pid: pid_t) -> ProcessStamp { ProcessStamp(pid: pid, startSeconds: 1_800_000_000, startMicroseconds: UInt64(pid)) }

    /// Writes `text`, closes the pipe as a dying owner would, and runs the guardian to its end.
    private func run(after text: String) throws -> (code: Int32, resumed: [pid_t]) {
        let pipe = Pipe()
        try pipe.fileHandleForWriting.write(contentsOf: Data(text.utf8))
        try pipe.fileHandleForWriting.close()
        let signals = Signals()
        let code = AppFreezerGuardian.run(input: pipe.fileHandleForReading.fileDescriptor, signals: signals)
        return (code, signals.resumed)
    }

    func testAnOwnerThatDiesLeavesTheLastRecordResumedInOrder() throws {
        let first = AppFreezerGuardian.line(for: [stamp(201), stamp(200)])
        let second = AppFreezerGuardian.line(for: [stamp(201), stamp(202), stamp(200), stamp(100)])
        let result = try run(after: first + second)
        XCTAssertEqual(result.code, 0)
        XCTAssertEqual(result.resumed, [201, 202, 200, 100])
    }

    func testAnOwnerThatThawedEverythingLeavesNothingToResume() throws {
        let result = try run(after: AppFreezerGuardian.line(for: [stamp(200)]) + AppFreezerGuardian.line(for: []))
        XCTAssertEqual(result.code, 0)
        XCTAssertEqual(result.resumed, [])
    }

    func testAnUnfinishedLineIsIgnored() throws {
        let result = try run(after: AppFreezerGuardian.line(for: [stamp(200)]) + "300.1")
        XCTAssertEqual(result.resumed, [200])
    }

    func testInputTheOwnerCouldNotHaveWrittenResumesWhatIsKnown() throws {
        for garbage in ["1.1.1\n", "200.x.1\n", "200.1\n", "-5.1.1\n"] {
            let result = try run(after: AppFreezerGuardian.line(for: [stamp(200)]) + garbage)
            XCTAssertEqual(result.code, 65, garbage)
            XCTAssertEqual(result.resumed, [200], garbage)
        }
    }

    func testTheLineRoundTrips() {
        let stamps = [stamp(201), ProcessStamp(pid: 99_999, startSeconds: 0, startMicroseconds: 999_999)]
        let line = AppFreezerGuardian.line(for: stamps)
        XCTAssertEqual(AppFreezerGuardian.stamps(in: String(line.dropLast())), stamps)
        XCTAssertEqual(AppFreezerGuardian.stamps(in: ""), [])
    }
}

/// The guardian with the real signaler, on a process this test starts and stops itself.
final class AppFreezerGuardianProcessTests: XCTestCase {
    private func isStopped(_ pid: pid_t) -> Bool {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&name, 4, &info, &size, nil, 0) == 0 else { return false }
        return Int32(info.kp_proc.p_stat) == SSTOP
    }

    func testAStoppedProcessRunsAgainWhenTheOwnerGoesAway() throws {
        let victim = Process()
        victim.executableURL = URL(fileURLWithPath: "/bin/sleep")
        victim.arguments = ["30"]
        try victim.run()
        defer { victim.terminate() }
        let stamp = try XCTUnwrap(DarwinProcessLineageReader.stamp(of: victim.processIdentifier))
        kill(victim.processIdentifier, SIGSTOP)
        let deadline = Date().addingTimeInterval(2)
        while !isStopped(victim.processIdentifier), Date() < deadline { usleep(10_000) }
        XCTAssertTrue(isStopped(victim.processIdentifier))

        let pipe = Pipe()
        try pipe.fileHandleForWriting.write(contentsOf: Data(AppFreezerGuardian.line(for: [stamp]).utf8))
        try pipe.fileHandleForWriting.close()
        XCTAssertEqual(AppFreezerGuardian.run(input: pipe.fileHandleForReading.fileDescriptor), 0)
        let resumeDeadline = Date().addingTimeInterval(2)
        while isStopped(victim.processIdentifier), Date() < resumeDeadline { usleep(10_000) }
        XCTAssertFalse(isStopped(victim.processIdentifier))
    }
}

final class AppFreezerRuleAddingTests: XCTestCase {
    func testPickingTheSameAppTwiceAddsOneRule() {
        var settings = AppFreezerSettings()
        settings.addRules(for: ["com.example.foo", "com.example.foo", "com.example.bar"])
        XCTAssertEqual(settings.rules.map(\.bundleID), ["com.example.foo", "com.example.bar"])
    }

    func testAnAppThatAlreadyHasARuleKeepsIt() {
        var settings = AppFreezerSettings()
        settings.rules = [AppFreezeRule(bundleID: "com.example.foo", delayMinutes: 30)]
        settings.addRules(for: ["com.example.foo"])
        XCTAssertEqual(settings.rules, [AppFreezeRule(bundleID: "com.example.foo", delayMinutes: 30)])
    }
}
