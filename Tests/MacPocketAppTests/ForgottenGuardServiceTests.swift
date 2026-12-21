import Darwin
import Synchronization
import SwiftUI
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore
import MacPocketTestSupport

/// A process table and a stop path in memory: what the guard service sees and what its stopper signals.
final class ForgottenFakeWorld: ProcessTableReading, ProcessSignaling, @unchecked Sendable {
    private let state = Mutex<(rows: [Int32: ProcessTableRow], cpu: [Int32: Double], sent: [(Int32, Int32)])>(([:], [:], []))
    static let user = getuid()

    func add(_ pid: Int32, parent: Int32, path: String, cpu: Double = 0, start: UInt64 = 1_000, uid: UInt32 = user) {
        let row = ProcessTableRow(identity: ProcessIdentity(pid: pid, startSeconds: start, startMicroseconds: 0, effectiveUserID: uid,
                                                            realUserID: uid, executablePath: path), parentPID: parent)
        state.withLock { $0.rows[pid] = row; $0.cpu[pid] = cpu }
    }

    func remove(_ pid: Int32) { state.withLock { $0.rows[pid] = nil } }
    var sent: [(signal: Int32, pid: Int32)] { state.withLock { $0.sent.map { (signal: $0.0, pid: $0.1) } } }

    func rows() -> [ProcessTableRow] { state.withLock { Array($0.rows.values) } }
    func row(of pid: Int32) -> ProcessTableRow? { state.withLock { $0.rows[pid] } }

    func send(_ signal: Int32, to process: ProcessStamp) {
        state.withLock { state in
            guard let row = state.rows[process.pid], row.identity.startSeconds == process.startSeconds else { return }
            state.sent.append((signal, process.pid))
            state.rows[process.pid] = nil
        }
    }

    func snapshot(at date: Date) -> ProcessSnapshot {
        let (rows, cpu) = state.withLock { ($0.rows, $0.cpu) }
        let entries = rows.values.sorted { $0.pid < $1.pid }.map { row in
            ProcessEntry(pid: row.pid, name: URL(fileURLWithPath: row.identity.executablePath).lastPathComponent, user: "me",
                         state: "running", cpuPercent: cpu[row.pid] ?? 0, cpuSampleAvailable: true, residentBytes: 0,
                         memorySampleAvailable: true, threadCount: 1, parentPID: row.parentPID, command: row.identity.executablePath,
                         identity: row.identity, canTerminate: true)
        }
        return ProcessSnapshot(capturedAt: date, processes: entries, listedProcessCount: entries.count, unreadableProcessCount: 0)
    }
}

@MainActor
final class ForgottenFakeSampler: ForgottenSampling {
    let world: ForgottenFakeWorld
    let clock: ForgottenFakeClock
    var apps: [Int32: String] = [:]
    var terminals: [Int32: UInt32] = [:]
    var terminalInput: [UInt32: Date] = [:]
    var samples = 0

    init(world: ForgottenFakeWorld, clock: ForgottenFakeClock) {
        self.world = world
        self.clock = clock
    }

    func sample() async -> ForgottenSample? {
        samples += 1
        let context = ForgottenContext(onBattery: false, visibleAppPIDs: Set(apps.keys), appNames: apps, protectedPaths: [],
                                       simulatorAppName: nil, xcodeName: nil, ownPID: 2, currentUserID: ForgottenFakeWorld.user,
                                       controllingTerminals: terminals, terminalLastInput: terminalInput)
        return ForgottenSample(snapshot: world.snapshot(at: clock.now), simulators: [], context: context, costSeconds: 0.002)
    }
}

@MainActor
final class ForgottenFakeNotifier: ForgottenNotifying {
    private(set) var posted: [ForgottenNotificationContent] = []
    private(set) var withdrawn: [String] = []
    func post(_ notice: ForgottenNotificationContent) { posted.append(notice) }
    func withdraw(identifier: String) { withdrawn.append(identifier) }
    func kinds() -> [ForgottenNotificationContent.Kind] { posted.map(\.kind) }
}

@MainActor
final class ForgottenFakeClock {
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    func advance(_ seconds: TimeInterval) { now += seconds }
}

@MainActor
final class ForgottenGuardServiceTests: XCTestCase {
    private var world = ForgottenFakeWorld()
    private var clock = ForgottenFakeClock()
    private var notifier = ForgottenFakeNotifier()
    private var sampler: ForgottenFakeSampler!
    private var defaults: UserDefaults!
    /// What the service asked the main window to show.
    private var shownInMainWindow: [CatalogTarget] = []

    override func setUp() async throws {
        world = ForgottenFakeWorld()
        clock = ForgottenFakeClock()
        notifier = ForgottenFakeNotifier()
        sampler = ForgottenFakeSampler(world: world, clock: clock)
        defaults = temporaryDefaults()
        world.add(1, parent: 0, path: "/sbin/launchd", uid: 0)
    }

    /// A service with a five-minute window (the shortest setting) and the in-memory world.
    private func service(_ configure: (inout ForgottenGuardSettings) -> Void = { _ in }) -> ForgottenGuardService {
        var settings = ForgottenGuardSettings()
        settings.sustainedMinutes = 5
        configure(&settings)
        settings.save(to: defaults)
        let stopper = ForgottenStopper(table: world, signals: world, simulators: DarwinSimulatorControl(), ownPID: 2,
                                       userID: ForgottenFakeWorld.user, protectedPaths: [], terminationGrace: .milliseconds(20),
                                       pollInterval: .milliseconds(2))
        let clock = clock
        return ForgottenGuardService(sampler: sampler, notifier: notifier, stopper: stopper, defaults: defaults, interval: 60,
                                     now: { clock.now }, showInMainWindow: { [weak self] in self?.shownInMainWindow.append($0) })
    }

    private func ticks(_ service: ForgottenGuardService, _ count: Int) async {
        for _ in 0..<count {
            await service.tick()
            clock.advance(60)
        }
    }

    /// Lets the stop tasks the service started finish.
    private func settle(_ service: ForgottenGuardService) async {
        for _ in 0..<200 where !service.busy.isEmpty || world.sent.isEmpty && service.history.isEmpty {
            try? await Task.sleep(for: .milliseconds(5))
        }
        for _ in 0..<50 where !service.busy.isEmpty { try? await Task.sleep(for: .milliseconds(5)) }
    }

    func testAFindingIsNotifiedOnceAndWithdrawnWhenItsGroupEnds() async {
        world.add(500, parent: 1, path: "/usr/local/bin/worker", cpu: 90)
        let service = service()
        await ticks(service, 4)
        XCTAssertTrue(notifier.posted.isEmpty, "not before five minutes")
        await ticks(service, 3)
        XCTAssertEqual(service.findings.map(\.title), ["worker"])
        XCTAssertEqual(notifier.kinds(), [.finding], "once, not every minute")
        XCTAssertTrue(notifier.posted[0].canStop)
        XCTAssertTrue(notifier.posted[0].title.contains("worker"))
        XCTAssertFalse(notifier.posted[0].body.contains("--"), "no command line")

        world.remove(500)
        await ticks(service, 1)
        XCTAssertTrue(service.findings.isEmpty)
        XCTAssertEqual(notifier.withdrawn, [notifier.posted[0].identifier])
    }

    func testAutomaticStopWaitsForTheGraceThenStopsAndRecordsIt() async {
        world.add(500, parent: 1, path: "/usr/local/bin/worker", cpu: 90)
        world.add(501, parent: 500, path: "/usr/local/bin/worker", cpu: 1)
        let service = service { $0.policies[.other] = .auto; $0.autoGraceSeconds = 60 }
        await ticks(service, 5)
        XCTAssertEqual(notifier.kinds(), [.finding, .grace])
        XCTAssertNotNil(service.graceDeadlines.values.first)
        XCTAssertTrue(world.sent.isEmpty, "nothing before the grace is over")
        await ticks(service, 1)
        await settle(service)
        XCTAssertEqual(world.sent.map(\.pid), [501, 500], "leaves first")
        XCTAssertEqual(service.history.first?.kind, .stoppedAutomatically)
        XCTAssertEqual(service.history.first?.outcome, .stopped)
        XCTAssertEqual(notifier.kinds().last, .stopped)
        XCTAssertTrue(service.findings.isEmpty)
        XCTAssertEqual(ForgottenHistoryEntry.load(from: defaults).count, 1, "kept across launches")
        await ticks(service, 2)
        XCTAssertTrue(notifier.withdrawn.isEmpty, "the person who was away still finds what was stopped")
    }

    func testKeepRunningDuringTheGraceCancelsTheStopForThisRun() async {
        world.add(500, parent: 1, path: "/usr/local/bin/worker", cpu: 90)
        let service = service { $0.policies[.other] = .auto }
        await ticks(service, 5)
        let identifier = notifier.posted[0].identifier
        await service.handleNotificationAction(.keepRunning, identifier: identifier)
        XCTAssertTrue(service.graceDeadlines.isEmpty)
        await ticks(service, 10)
        XCTAssertTrue(world.sent.isEmpty)
        XCTAssertTrue(service.findings.isEmpty, "snoozed")
        XCTAssertTrue(notifier.withdrawn.contains(identifier))

        // A relaunch remembers the snooze while the run lasts.
        let relaunched = self.service { $0.policies[.other] = .auto }
        await ticks(relaunched, 6)
        XCTAssertTrue(relaunched.findings.isEmpty)
    }

    func testPausingDuringTheGraceWithdrawsTheStopNotice() async {
        world.add(500, parent: 1, path: "/usr/local/bin/worker", cpu: 90)
        let service = service { $0.policies[.other] = .auto; $0.autoGraceSeconds = 60 }
        await ticks(service, 5)
        XCTAssertEqual(notifier.kinds(), [.finding, .grace])
        let identifier = notifier.posted[1].identifier
        service.pause(.oneHour)
        XCTAssertTrue(service.graceDeadlines.isEmpty)
        XCTAssertTrue(notifier.withdrawn.contains(identifier), "no promise of a stop that won't happen")
        XCTAssertTrue(world.sent.isEmpty)
    }

    func testAPolicyChangeDuringTheGraceTurnsTheStopNoticeBackIntoAFinding() async {
        world.add(500, parent: 1, path: "/usr/local/bin/worker", cpu: 90)
        let service = service { $0.policies[.other] = .auto; $0.autoGraceSeconds = 60 }
        await ticks(service, 5)
        XCTAssertEqual(notifier.kinds(), [.finding, .grace])
        service.settings.policies[.other] = .notify
        await ticks(service, 1)
        XCTAssertEqual(notifier.kinds(), [.finding, .grace, .finding], "the notice no longer says it will be stopped")
        XCTAssertEqual(notifier.posted.last?.identifier, notifier.posted[1].identifier)
        XCTAssertTrue(world.sent.isEmpty)
    }

    func testSupervisedWorkIsNeverStoppedAutomatically() async {
        world.add(300, parent: 1, path: "/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal")
        world.add(302, parent: 300, path: "/bin/zsh")
        world.add(500, parent: 302, path: "/usr/local/bin/worker", cpu: 90)
        sampler.apps = [300: "Terminal"]
        let service = service { $0.policies[.other] = .auto }
        await ticks(service, 10)
        XCTAssertEqual(service.findings.first?.supervisor, "Terminal")
        XCTAssertEqual(notifier.kinds(), [.finding])
        XCTAssertFalse(notifier.posted[0].canStop, "Stop only from the app, after the warning that says what ends")
        XCTAssertTrue(world.sent.isEmpty)
    }

    /// Someone typing in the tab keeps the work off the list and out of notifications; once nobody has typed for the
    /// window it is reported, and still never stopped automatically.
    func testWorkInATabSomeoneTypesInIsAttended() async {
        world.add(300, parent: 1, path: "/Applications/Ghostty.app/Contents/MacOS/ghostty")
        world.add(302, parent: 300, path: "/bin/zsh")
        world.add(600, parent: 302, path: "/opt/homebrew/bin/claude", cpu: 3)
        world.add(601, parent: 600, path: "/bin/zsh")
        world.add(602, parent: 601, path: "/usr/bin/swift-build", cpu: 90)
        sampler.apps = [300: "Ghostty"]
        sampler.terminals = [302: 4, 600: 4]
        let service = service { $0.policies[.buildTool] = .auto }
        for _ in 0..<12 {
            sampler.terminalInput = [4: clock.now - 30]
            await ticks(service, 1)
        }
        XCTAssertTrue(service.findings.isEmpty)
        XCTAssertTrue(notifier.posted.isEmpty)

        await ticks(service, 6)
        XCTAssertEqual(service.findings.map(\.title), ["swift-build"])
        XCTAssertEqual(service.findings.first?.supervisor, "claude")
        XCTAssertFalse(notifier.posted[0].canStop)
        await ticks(service, 5)
        XCTAssertTrue(world.sent.isEmpty, "never stopped automatically")
    }

    func testStopFromANotificationHoursLaterReChecksTheProcess() async {
        world.add(500, parent: 1, path: "/usr/local/bin/worker", cpu: 90)
        let service = service()
        await ticks(service, 5)
        let identifier = notifier.posted[0].identifier
        // The process exited and another took its PID before the click.
        world.remove(500)
        world.add(500, parent: 1, path: "/usr/local/bin/other", cpu: 0, start: 9_999)
        await service.handleNotificationAction(.stop, identifier: identifier)
        XCTAssertTrue(world.sent.isEmpty, "the newcomer is not touched")
        XCTAssertEqual(service.history.first?.outcome, .alreadyGone)
        XCTAssertNotNil(service.notice)
    }

    func testExemptAndPauseFromNotifications() async {
        world.add(500, parent: 1, path: "/usr/local/bin/worker", cpu: 90)
        let service = service()
        await ticks(service, 5)
        await service.handleNotificationAction(.exempt, identifier: notifier.posted[0].identifier)
        XCTAssertEqual(service.settings.exemptions.map(\.target), [.executablePath("/usr/local/bin/worker")])
        XCTAssertEqual(ForgottenGuardSettings.load(from: defaults).exemptions.count, 1, "saved")
        XCTAssertEqual(service.history.first?.kind, .exempted)
        await ticks(service, 6)
        XCTAssertTrue(service.findings.isEmpty)

        service.removeExemption(service.settings.exemptions[0])
        world.add(600, parent: 1, path: "/usr/local/bin/other", cpu: 90)
        await ticks(service, 6)
        XCTAssertFalse(service.findings.isEmpty)
        await service.handleNotificationAction(.pauseOneHour, identifier: "anything")
        XCTAssertEqual(service.settings.pausedUntil, clock.now + 3_600)
        XCTAssertTrue(service.findings.isEmpty)
        await ticks(service, 2)
        XCTAssertTrue(service.findings.isEmpty, "paused")
    }

    func testOpenProcessesShowsTheTaskManagerInTheMainWindowAndStopsNothing() async throws {
        world.add(500, parent: 1, path: "/usr/local/bin/worker", cpu: 90)
        let service = service()
        await ticks(service, 5)
        let finding = try XCTUnwrap(service.findings.first)
        await service.perform(.openProcesses, on: finding)
        XCTAssertEqual(shownInMainWindow, [.performance(.processes)])
        XCTAssertTrue(world.sent.isEmpty)
    }

    func testClickingANotificationShowsTheTaskManagerInTheMainWindow() {
        service().showInApp()
        XCTAssertEqual(shownInMainWindow, [.performance(.processes)])
    }

    func testAnActionForWorkThatIsGoneSaysSo() async {
        let service = service()
        await service.handleNotificationAction(.stop, identifier: "MacPocket.forgotten.1.2.3")
        XCTAssertEqual(service.notice, String(localized: "Bu iş artık çalışmıyor."))
        XCTAssertTrue(world.sent.isEmpty)
    }

    func testAStopCannotRunTwiceAtOnce() async throws {
        world.add(500, parent: 1, path: "/usr/local/bin/worker", cpu: 90)
        let service = service()
        await ticks(service, 5)
        let finding = try XCTUnwrap(service.findings.first)
        async let first: Void = service.perform(.stop, on: finding)
        async let second: Void = service.perform(.stop, on: finding)
        _ = await (first, second)
        XCTAssertEqual(world.sent.count, 1)
        XCTAssertEqual(service.history.count, 1)
    }

    func testAPlainStopFromTheAppIsRefusedWhenWorkThatNeedsTheWarningStartedSince() async throws {
        world.add(500, parent: 1, path: "/usr/local/bin/worker", cpu: 90)
        let service = service()
        await ticks(service, 5)
        let finding = try XCTUnwrap(service.findings.first)
        XCTAssertFalse(finding.needsExplicitConfirmation)
        // Started after the last pass, so the finding and its plain confirmation do not mention it.
        world.add(501, parent: 500, path: "/opt/homebrew/bin/ollama", start: 2_000)
        await service.perform(.stop, on: finding)
        XCTAssertTrue(world.sent.isEmpty, "nothing is signalled without the warning that names the loss")
        XCTAssertEqual(service.notice, String(localized: "\(finding.title) durdurulmadı: altında bir Jupyter çekirdeği, model ya da sanal makine çalışıyor. Liste güncellenince yeniden dene; MacPocket önce neyin kaybolacağını söyler."))
    }

    func testHistoryKeepsTheLastFiftyAndClears() async {
        let service = service()
        for index in 0..<55 {
            world.add(Int32(1_000 + index), parent: 1, path: "/usr/local/bin/w\(index)", cpu: 90)
        }
        await ticks(service, 5)
        for finding in service.findings { await service.perform(.exempt, on: finding) }
        XCTAssertEqual(service.history.count, ForgottenHistoryEntry.limit)
        XCTAssertEqual(ForgottenHistoryEntry.load(from: defaults).count, ForgottenHistoryEntry.limit)
        service.clearHistory()
        XCTAssertTrue(ForgottenHistoryEntry.load(from: defaults).isEmpty)
    }

    func testTurningTheGuardOffClearsFindingsAndStopsSampling() async {
        world.add(500, parent: 1, path: "/usr/local/bin/worker", cpu: 90)
        let service = service()
        await ticks(service, 5)
        XCTAssertFalse(service.findings.isEmpty)
        service.settings.enabled = false
        XCTAssertTrue(service.findings.isEmpty)
        XCTAssertFalse(notifier.withdrawn.isEmpty)
        let before = sampler.samples
        await ticks(service, 3)
        XCTAssertEqual(sampler.samples, before, "nothing is read while off")
    }

    func testAPauseShowsUntilItEndsAndThenClearsItself() async {
        let service = service()
        service.pause(.oneHour)
        XCTAssertEqual(service.activePauseEnd, clock.now + 3_600)
        clock.advance(3_599)
        service.endExpiredPause()
        XCTAssertNotNil(service.settings.pausedUntil, "not over yet")
        clock.advance(1)
        XCTAssertNil(service.activePauseEnd)
        service.endExpiredPause()
        XCTAssertNil(service.settings.pausedUntil, "Sürdür is no longer offered anywhere")
        service.pause(.oneHour)
        clock.advance(3_600)
        await service.tick()
        XCTAssertNil(service.settings.pausedUntil, "the next pass clears an expired pause too")
    }

    func testPauseEndsTomorrowMorning() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Istanbul") ?? .gmt
        let evening = calendar.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 23, minute: 30)) ?? .now
        let end = ForgottenPause.untilTomorrow.end(from: evening, calendar: calendar)
        XCTAssertEqual(calendar.dateComponents([.day, .hour, .minute], from: end), DateComponents(day: 7, hour: 8, minute: 0))
        XCTAssertEqual(ForgottenPause.oneHour.end(from: evening), evening + 3_600)
    }

    func testTheWhatsNewAreaOpensTheTaskManager() {
        XCTAssertEqual(WhatsNewLink.destination(forArea: "Forgotten Processes"), .taskManager)
    }

    func testAnUnreadableHistoryEntryDropsAlone() throws {
        let good = ForgottenHistoryEntry(id: UUID(), date: clock.now, title: "Çalışan Sunucu", category: .devServer, kind: .stopped,
                                         outcome: .stopped)
        var array = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode([good])) as? [Any])
        array.append(["id": UUID().uuidString, "kind": "teleported"])
        defaults.set(try JSONSerialization.data(withJSONObject: array), forKey: ForgottenHistoryEntry.storageKey)
        XCTAssertEqual(ForgottenHistoryEntry.load(from: defaults), [good])
    }
}

/// The real sampler on this Mac: read-only (the process table, `launchctl list` when a simulator runs). Measures the
/// guard's own cost per pass and checks it stays far below 1 % of a core at the 60 s cadence.
@MainActor
final class ForgottenSamplerCostTests: XCTestCase {
    /// Measured in CPU time: on a busy machine the pass waits for a core, and wall time would count that wait.
    func testAPassCostsFarLessThanOnePercentOfACore() async throws {
        let sampler = ForgottenSystemSampler()
        _ = await sampler.sample()   // the first pass fills the caches and has no CPU baselines
        var costs: [Double] = []
        for _ in 0..<3 {
            let started = processCPUSeconds()
            let next = await sampler.sample()
            let sample = try XCTUnwrap(next)
            var detector = ForgottenDetector(settings: ForgottenGuardSettings(), sampleInterval: 60)
            _ = detector.ingest(sample.snapshot, simulators: sample.simulators, context: sample.context, at: Date())
            costs.append(processCPUSeconds() - started)
            XCTAssertGreaterThan(sample.snapshot.processes.count, 10)
        }
        let worst = costs.max() ?? 0
        let percent = worst / ForgottenGuardService.sampleInterval * 100
        print("Forgotten-process pass: worst \(String(format: "%.1f", worst * 1_000)) ms, \(String(format: "%.3f", percent)) % of a core at 60 s")
        XCTAssertLessThan(percent, 1, "the guard must cost well under 1 % of a core")
    }

    /// User and system CPU time of this test process. Under `swift test --parallel` each XCTest case runs in a
    /// process of its own, so nothing else is counted.
    private func processCPUSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func seconds(_ time: timeval) -> Double { Double(time.tv_sec) + Double(time.tv_usec) / 1_000_000 }
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }

    /// End to end on a process this test starts: the real sampler sees a busy `yes`, the detector reports it under
    /// its living supervisor (the test runner), and the real stopper ends it. Nothing else is touched.
    func testTheRealPathFindsAndStopsABusyProcessOfItsOwn() async throws {
        let child = try SpawnedChild("/bin/sh", ["-c", "exec /usr/bin/yes"])
        defer { child.killIfRunning() }
        let sampler = ForgottenSystemSampler()
        // The lowest threshold: on a loaded machine `yes` shares its core and can stay under the default 25 %.
        var settings = ForgottenGuardSettings()
        settings.cpuPercent = ForgottenGuardSettings.cpuPercentRange.lowerBound
        var detector = ForgottenDetector(settings: settings, sampleInterval: 1)
        detector.sustainedDurationOverride = 2
        var finding: ForgottenFinding?
        // Stops at the first pass that reports it; the bound only ends a run on a machine too busy to sample at all.
        for _ in 0..<30 where finding == nil {
            try await Task.sleep(for: .seconds(1))
            let next = await sampler.sample()
            let sample = try XCTUnwrap(next)
            finding = detector.ingest(sample.snapshot, simulators: sample.simulators, context: sample.context, at: Date())
                .first { $0.key.root.pid == child.processIdentifier }
        }
        let found = try XCTUnwrap(finding, "the busy child was not reported")
        XCTAssertEqual(found.title, "yes")
        XCTAssertGreaterThanOrEqual(found.cpuPercent, settings.cpuPercent)
        XCTAssertNotNil(found.supervisor, "the test runner is alive above it")
        XCTAssertFalse(found.allowsAutomaticStop(under: settings))
        let report = await ForgottenStopper(protectedPaths: ForgottenSystemSampler.protectedPaths).stop(found)
        XCTAssertEqual(report.summary, .stopped)
        let exit = await child.waitForExit()
        XCTAssertEqual(exit, SpawnedChild.Exit(reason: .uncaughtSignal, status: SIGTERM), "SIGTERM was enough")
    }

    // MARK: Simulator lookups

    func testSimulatorsAreReadAgainUntilEveryLaunchdSimHasADevice() {
        func root(_ pid: Int32) -> ProcessIdentity {
            ProcessIdentity(pid: pid, startSeconds: 1, startMicroseconds: 0, effectiveUserID: 501, realUserID: 501,
                            executablePath: "/x/launchd_sim")
        }
        func device(_ pid: Int32) -> BootedSimulator {
            BootedSimulator(udid: "U\(pid)", name: "iPhone", runtimeIdentifier: "com.apple.CoreSimulator.SimRuntime.iOS-27-2",
                            launchdPID: pid, deviceSet: .standard, deviceSetPath: "/d")
        }
        var cache = ForgottenSimulatorCache()
        XCTAssertEqual(cache.devices(for: []), [], "no simulator, nothing to read")
        XCTAssertNil(cache.devices(for: [root(7)]))
        cache.store([], for: [root(7)])
        XCTAssertNil(cache.devices(for: [root(7)]), "a lookup that found nothing (a timeout) is asked again")
        cache.store([device(7)], for: [root(7)])
        XCTAssertEqual(cache.devices(for: [root(7)]), [device(7)], "known, no launchctl")
        XCTAssertNil(cache.devices(for: [root(7), root(8)]), "another simulator booted")
        cache.store([device(7)], for: [root(7), root(8)])
        XCTAssertNil(cache.devices(for: [root(7), root(8)]), "one still without a device")
    }
}
