import XCTest
@testable import MacPocketCore
@testable import MacPocketProcesses

/// A process table built by hand: every test drives the detector with a fake clock, one snapshot a minute.
private struct FakeTable {
    static let user: UInt32 = 501
    var rows: [Int32: ProcessEntry] = [:]

    mutating func add(_ pid: Int32, parent: Int32, path: String, cpu: Double? = 0, uid: UInt32 = user, start: UInt64 = 1_000,
                      name: String? = nil, memory: UInt64? = 0) {
        let identity = ProcessIdentity(pid: pid, startSeconds: start, startMicroseconds: 0, effectiveUserID: uid,
                                       realUserID: uid, executablePath: path)
        rows[pid] = ProcessEntry(pid: pid, name: name ?? URL(fileURLWithPath: path).lastPathComponent, user: "\(uid)",
                                 state: "running", cpuPercent: cpu ?? 0, cpuSampleAvailable: cpu != nil, residentBytes: memory ?? 0,
                                 memorySampleAvailable: memory != nil, threadCount: 1, parentPID: parent, command: path,
                                 identity: identity, canTerminate: true)
    }

    mutating func setCPU(_ pid: Int32, _ cpu: Double?) {
        guard let row = rows[pid] else { return }
        add(pid, parent: row.parentPID, path: row.command, cpu: cpu, uid: row.identity.effectiveUserID,
            start: row.identity.startSeconds, name: row.name, memory: row.memorySampleAvailable ? row.residentBytes : nil)
    }

    func snapshot(at date: Date) -> ProcessSnapshot {
        ProcessSnapshot(capturedAt: date, processes: rows.values.sorted { $0.pid < $1.pid }, listedProcessCount: rows.count,
                        unreadableProcessCount: 0)
    }

    /// launchd, a Terminal window with a login shell, as on a real Mac.
    static func base() -> FakeTable {
        var table = FakeTable()
        table.add(1, parent: 0, path: "/sbin/launchd", uid: 0)
        table.add(300, parent: 1, path: "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal")
        table.add(301, parent: 300, path: "/usr/bin/login", uid: 0)
        table.add(302, parent: 301, path: "/bin/zsh")
        return table
    }
}

final class ForgottenDetectorTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let minute: TimeInterval = 60

    private func context(onBattery: Bool = false, apps: [Int32: String] = [300: "Terminal"], visible: Set<Int32> = [300],
                         simulatorApp: String? = nil, xcode: String? = nil, interactiveShells: Set<Int32> = [],
                         argumentPresets: [Int32: ForgottenPreset] = [:], terminals: [Int32: UInt32] = [:],
                         terminalInput: [UInt32: Date] = [:]) -> ForgottenContext {
        ForgottenContext(onBattery: onBattery, visibleAppPIDs: visible, appNames: apps,
                         protectedPaths: ["/Applications/MacPocket.app/"], simulatorAppName: simulatorApp, xcodeName: xcode,
                         ownPID: 999, currentUserID: FakeTable.user, interactiveShellPIDs: interactiveShells,
                         argumentPresets: argumentPresets, controllingTerminals: terminals, terminalLastInput: terminalInput)
    }

    private func detector(_ configure: (inout ForgottenGuardSettings) -> Void = { _ in },
                          bundleIDs: [String: String] = [:]) -> ForgottenDetector {
        var settings = ForgottenGuardSettings()
        configure(&settings)
        return ForgottenDetector(settings: settings, sampleInterval: 60, bundleIdentifier: { bundleIDs[$0] })
    }

    /// Feeds `minutes` one-minute samples starting at `from` and returns the findings after each.
    @discardableResult
    private func run(_ detector: inout ForgottenDetector, _ table: FakeTable, minutes: Int, from: Int = 0,
                     simulators: [BootedSimulator] = [], context: ForgottenContext? = nil) -> [[ForgottenFinding]] {
        (0..<minutes).map { step in
            detector.ingest(table.snapshot(at: start + Double(from + step) * minute), simulators: simulators,
                            context: context ?? self.context(), at: start + Double(from + step) * minute)
        }
    }

    private func orphan(cpu: Double?, path: String = "/usr/bin/yes") -> FakeTable {
        var table = FakeTable.base()
        table.add(500, parent: 1, path: path, cpu: cpu)
        return table
    }

    // MARK: Sustained, not bursts

    func testABurstIsNotAFindingButSustainedWorkIsAfterTheFullWindow() {
        var detector = detector()
        let busy = orphan(cpu: 90)
        let results = run(&detector, busy, minutes: 31)
        XCTAssertTrue(results.prefix(29).allSatisfy(\.isEmpty), "not before the window is covered")
        let finding = try? XCTUnwrap(results[29].first)
        XCTAssertEqual(finding?.title, "yes")
        XCTAssertEqual(finding?.category, .other)
        XCTAssertEqual(finding?.isOrphan, true)
        XCTAssertEqual(finding?.cpuPercent ?? 0, 90, accuracy: 0.01)
        XCTAssertEqual(finding?.highSince, start + 29 * minute - 30 * minute)

        var burst = self.detector()
        run(&burst, busy, minutes: 10)
        let quiet = run(&burst, orphan(cpu: 1), minutes: 40, from: 10)
        XCTAssertTrue(quiet.allSatisfy(\.isEmpty), "ten busy minutes are a burst")
    }

    func testSubThresholdMembersAddUpOverTheLimit() {
        var detector = detector()
        var table = FakeTable.base()
        table.add(500, parent: 1, path: "/opt/homebrew/bin/node", cpu: 10)
        table.add(501, parent: 500, path: "/opt/homebrew/bin/node", cpu: 9)
        table.add(502, parent: 500, path: "/bin/sh", cpu: 0)
        table.add(503, parent: 502, path: "/opt/homebrew/bin/esbuild", cpu: 8)
        let finding = run(&detector, table, minutes: 30).last?.first
        XCTAssertEqual(finding?.memberCount, 4, "a shell started by the tree belongs to it")
        XCTAssertEqual(finding?.cpuPercent ?? 0, 27, accuracy: 0.01)
        XCTAssertEqual(finding?.category, .devServer)
        XCTAssertEqual(finding?.members.first?.pid, 500, "root first")
    }

    func testShortDipsAreToleratedButLongOnesAreNot() {
        var detector = detector()
        for step in 0..<30 {
            let cpu: Double = step % 10 == 3 ? 2 : 80   // three dips in thirty minutes
            _ = detector.ingest(orphan(cpu: cpu).snapshot(at: start + Double(step) * minute), simulators: [], context: context(),
                                at: start + Double(step) * minute)
        }
        XCTAssertEqual(detector.ingest(orphan(cpu: 80).snapshot(at: start + 30 * minute), simulators: [], context: context(),
                                       at: start + 30 * minute).count, 1)

        var dippy = self.detector()
        var last: [ForgottenFinding] = []
        for step in 0..<40 {
            let cpu: Double = step % 3 == 0 ? 2 : 80   // a third of the time idle
            last = dippy.ingest(orphan(cpu: cpu).snapshot(at: start + Double(step) * minute), simulators: [], context: context(),
                                at: start + Double(step) * minute)
            XCTAssertTrue(last.isEmpty, "minute \(step)")
        }
    }

    func testAMissingCPUSampleCountsAsNotBusy() {
        var detector = detector()
        let results = run(&detector, orphan(cpu: nil), minutes: 40)
        XCTAssertTrue(results.allSatisfy(\.isEmpty), "no baseline is not a measurement")
    }

    // MARK: Gaps, pause, snooze

    func testASleepGapRestartsTheWindowAndIsNeverCountedAsCPU() {
        var detector = detector()
        run(&detector, orphan(cpu: 90), minutes: 20)
        // The Mac slept for ten minutes: the next sample is 11 minutes after the last.
        let after = run(&detector, orphan(cpu: 90), minutes: 29, from: 30)
        XCTAssertTrue(after.allSatisfy(\.isEmpty), "the window starts again after the gap")
        XCTAssertEqual(run(&detector, orphan(cpu: 90), minutes: 1, from: 59).last?.count, 1)
    }

    func testAClockThatGoesBackRestartsTheWindow() {
        var detector = detector()
        run(&detector, orphan(cpu: 90), minutes: 25, from: 100)
        XCTAssertTrue(run(&detector, orphan(cpu: 90), minutes: 25).allSatisfy(\.isEmpty))
    }

    func testTrackedKeysListLiveGroupsAndTheOverrideShortensTheWindow() {
        var detector = detector()
        detector.sustainedDurationOverride = 3 * minute
        let results = run(&detector, orphan(cpu: 90), minutes: 3)
        XCTAssertEqual(results.map(\.count), [0, 0, 1])
        XCTAssertEqual(detector.trackedKeys.map(\.root.pid), [500])
        run(&detector, FakeTable.base(), minutes: 1, from: 3)
        XCTAssertTrue(detector.trackedKeys.isEmpty, "the group ended")
    }

    func testPauseHidesFindingsUntilItExpires() {
        var detector = detector { $0.pausedUntil = self.start + 40 * self.minute }
        let results = run(&detector, orphan(cpu: 90), minutes: 41)
        XCTAssertTrue(results.prefix(40).allSatisfy(\.isEmpty), "paused")
        XCTAssertEqual(results[40].count, 1, "the work was tracked while paused and shows the moment it ends")
    }

    func testSnoozeHidesOneRunAndARestartIsANewRun() {
        var detector = detector()
        var table = orphan(cpu: 90)
        guard let finding = run(&detector, table, minutes: 30).last?.first else { return XCTFail("no finding") }
        detector.snooze(finding.key)
        XCTAssertTrue(run(&detector, table, minutes: 30, from: 30).allSatisfy(\.isEmpty))

        // Same PID, later start: a new run that may alert again once it is busy long enough.
        table.add(500, parent: 1, path: "/usr/bin/yes", cpu: 90, start: 9_000)
        let restarted = run(&detector, table, minutes: 30, from: 60)
        XCTAssertEqual(restarted.last?.count, 1)
        XCTAssertFalse(detector.snoozed.contains(finding.key), "a snooze ends with its run")
    }

    // MARK: Identity

    func testAReusedPIDStartsAFreshWindow() {
        var detector = detector()
        var table = orphan(cpu: 90)
        run(&detector, table, minutes: 20)
        table.add(500, parent: 1, path: "/usr/bin/yes", cpu: 90, start: 5_000)
        XCTAssertTrue(run(&detector, table, minutes: 20, from: 20).allSatisfy(\.isEmpty), "another process took the PID")
    }

    func testAMemberThatExitsMidWindowStopsCounting() {
        var detector = detector()
        var table = FakeTable.base()
        table.add(500, parent: 1, path: "/usr/local/bin/worker", cpu: 15)
        table.add(501, parent: 500, path: "/usr/local/bin/worker", cpu: 15)
        run(&detector, table, minutes: 20)
        table.rows[501] = nil
        XCTAssertTrue(run(&detector, table, minutes: 20, from: 20).allSatisfy(\.isEmpty), "15 % alone is below the limit")
        table.rows[500] = nil
        XCTAssertTrue(run(&detector, table, minutes: 1, from: 40).allSatisfy(\.isEmpty))
    }

    // MARK: Supervisors

    func testWorkInALiveTerminalNamesItsSupervisorAndLeavesTheShellOut() {
        var detector = detector()
        var table = FakeTable.base()
        table.add(500, parent: 302, path: "/usr/bin/yes", cpu: 90)
        let finding = run(&detector, table, minutes: 30).last?.first
        XCTAssertEqual(finding?.supervisor, "Terminal")
        XCTAssertEqual(finding?.isOrphan, false)
        XCTAssertEqual(finding?.members.map(\.pid), [500], "the interactive shell is not part of the job")
        XCTAssertEqual(finding?.allowsAutomaticStop(under: autoSettings()), false, "never stopped automatically")
    }

    func testTmuxAndSSHSupervise() {
        for (path, name) in [("/opt/homebrew/bin/tmux", "tmux"), ("/usr/sbin/sshd-session", "sshd-session"),
                             ("/opt/homebrew/bin/dtach", "dtach"), ("/Applications/WezTerm.app/Contents/MacOS/wezterm-mux-server",
                                                                     "wezterm-mux-server")] {
            var detector = detector()
            var table = FakeTable.base()
            table.add(400, parent: 1, path: path, uid: path.hasPrefix("/usr/sbin") ? 0 : FakeTable.user)
            table.add(401, parent: 400, path: "/bin/bash")
            table.add(500, parent: 401, path: "/usr/bin/yes", cpu: 90)
            XCTAssertEqual(run(&detector, table, minutes: 30).last?.first?.supervisor, name, path)
        }
    }

    /// A coding agent session (Claude Code, Codex…) is a place the person works in, like a shell: a build or test run it
    /// started can be forgotten, the session itself never is. Stopping the tree once ended the session and its tab.
    func testAnAgentSessionInATerminalSupervisesItsWorkAndIsNeverPartOfIt() throws {
        for path in ["/opt/homebrew/Caskroom/claude-code@latest/2.1.341/claude", "/Users/me/.local/share/claude/versions/2.1.341",
                     "/opt/homebrew/bin/codex", "/opt/homebrew/Caskroom/antigravity-cli/1.5.27,6126849739325440/antigravity"] {
            var detector = detector()
            var table = FakeTable.base()
            table.add(600, parent: 302, path: path, cpu: 5)
            table.add(601, parent: 600, path: "/bin/zsh")
            table.add(602, parent: 601, path: "/usr/bin/swift-build", cpu: 90)
            let finding = try XCTUnwrap(run(&detector, table, minutes: 30).last?.first, path)
            XCTAssertEqual(finding.key.root.pid, 602, "the cut is below the session: \(path)")
            XCTAssertFalse(finding.members.map(\.pid).contains(600), path)
            XCTAssertEqual(finding.supervisor, path.contains("codex") ? "codex" : path.contains("antigravity") ? "antigravity" : "claude", path)
        }
    }

    func testAShellSomeoneTypesInUnderAnUnknownHostIsNeverPartOfTheWork() throws {
        // A host the guard has no name for (a mux server reparented to launchd) with a terminal shell and a build in it.
        var table = FakeTable.base()
        table.add(400, parent: 1, path: "/opt/homebrew/bin/term-host")
        table.add(401, parent: 400, path: "/bin/zsh")
        table.add(500, parent: 401, path: "/usr/bin/yes", cpu: 90)
        var unaware = detector()
        XCTAssertEqual(run(&unaware, table, minutes: 30).last?.first?.key.root.pid, 400, "without the terminal fact")

        var detector = detector()
        let finding = try XCTUnwrap(run(&detector, table, minutes: 30, context: context(interactiveShells: [401])).last?.first)
        XCTAssertEqual(finding.key.root.pid, 500, "the cut is at the shell someone types in")
        XCTAssertEqual(finding.members.map(\.pid), [500])
        XCTAssertFalse(finding.members.contains { $0.pid == 400 || $0.pid == 401 })
    }

    func testAnAppThatStartedATreeSupervisesIt() {
        var detector = detector()
        var table = FakeTable.base()
        table.add(600, parent: 1, path: "/Applications/Claude.app/Contents/MacOS/Claude")
        table.add(601, parent: 600, path: "/Applications/Claude.app/Contents/Frameworks/Claude Helper.app/Contents/MacOS/Claude Helper")
        table.add(602, parent: 601, path: "/opt/homebrew/bin/node", cpu: 50)
        let context = context(apps: [300: "Terminal", 600: "Claude"], visible: [300, 600, 601])
        XCTAssertEqual(run(&detector, table, minutes: 30, context: context).last?.first?.supervisor, "Claude",
                       "the walk passes the helper and finds the app")
    }

    func testAnOrphanUnderLaunchdMayBeStoppedAutomaticallyOnlyWhenOptedIn() throws {
        var detector = detector()
        let finding = try XCTUnwrap(run(&detector, orphan(cpu: 90), minutes: 30).last?.first)
        XCTAssertTrue(finding.isOrphan)
        XCTAssertTrue(finding.allowedActions.isSuperset(of: [.stop, .exempt, .snooze, .openProcesses]))
        XCTAssertFalse(finding.allowsAutomaticStop(under: ForgottenGuardSettings()), "notify is the default")
        XCTAssertTrue(finding.allowsAutomaticStop(under: autoSettings()))
    }

    // MARK: Terminal attention

    /// The incident: Claude Code in a Ghostty tab, a person typing in it, and the builds it started (which have no
    /// terminal of their own) busy for an hour. Work in a tab someone typed in within the window is attended.
    private func agentBuildTable() -> FakeTable {
        var table = FakeTable.base()
        table.rows[300] = nil
        table.add(300, parent: 1, path: "/Applications/Ghostty.app/Contents/MacOS/ghostty")
        table.add(600, parent: 302, path: "/opt/homebrew/bin/claude", cpu: 5)
        table.add(601, parent: 600, path: "/bin/zsh")
        table.add(602, parent: 601, path: "/usr/bin/swift-build", cpu: 10)
        for pid: Int32 in 603...605 { table.add(pid, parent: 602, path: "/usr/bin/swift-frontend", cpu: 30) }
        return table
    }

    private let ghosttyTab: UInt32 = 0x1000_0003
    private var agentTerminals: [Int32: UInt32] { [301: ghosttyTab, 302: ghosttyTab, 600: ghosttyTab] }

    func testWorkInATerminalTabSomeoneTypedInWithinTheWindowIsNeverAFinding() {
        var detector = detector()
        let table = agentBuildTable()
        for step in 0..<90 {
            let now = start + Double(step) * minute
            // The person types every ten minutes.
            let input = start + Double(step / 10 * 10) * minute
            let found = detector.ingest(table.snapshot(at: now), simulators: [],
                                        context: context(apps: [300: "Ghostty"], terminals: agentTerminals,
                                                         terminalInput: [ghosttyTab: input]), at: now)
            XCTAssertTrue(found.isEmpty, "minute \(step)")
        }
    }

    /// Attention suppresses the report, it does not restart the measurement: once nobody has typed for the window the
    /// work is reported, with the busy stretch it really had.
    func testOnceNobodyTypedForTheWindowTheWorkIsReportedWithItsRealBusyStretch() throws {
        var detector = detector()
        let table = agentBuildTable()
        let lastInput = start + 20 * minute
        let context = context(apps: [300: "Ghostty"], terminals: agentTerminals, terminalInput: [ghosttyTab: lastInput])
        let results = run(&detector, table, minutes: 51, context: context)
        XCTAssertTrue(results[..<50].allSatisfy(\.isEmpty), "typed in at minute 20: attended until minute 50")
        let finding = try XCTUnwrap(results[50].first)
        XCTAssertEqual(finding.highSince, start - minute, "busy since the window first filled, not since the last input")
        XCTAssertEqual(finding.terminalIdleFor, 30 * minute)
        XCTAssertTrue(finding.runsInTerminal)
        XCTAssertEqual(finding.supervisor, "claude")
        XCTAssertEqual(finding.supervisorHost, "Ghostty", "the app the session runs in")
        XCTAssertEqual(finding.busiestName, "swift-frontend", "three compilers at 30% outweigh the driver at 10%")
        XCTAssertEqual(finding.title, "swift-build", "the tree is still named after what Stop ends")
        XCTAssertFalse(finding.allowsAutomaticStop(under: autoSettings()))
        XCTAssertFalse(finding.canStopFromNotification, "a live terminal's work is stopped only after the app's warning")
    }

    func testABusiestMemberThatIsTheRootLeavesNoSeparateName() throws {
        var detector = detector()
        let finding = try XCTUnwrap(run(&detector, orphan(cpu: 90), minutes: 30).last?.first)
        XCTAssertNil(finding.busiestName)
        XCTAssertFalse(finding.runsInTerminal)
        XCTAssertNil(finding.terminalIdleFor)
    }

    func testATerminalWhoseInputTimeIsUnknownStillCountsAsATerminalButNotAsAttention() throws {
        var detector = detector()
        let finding = try XCTUnwrap(run(&detector, agentBuildTable(), minutes: 30,
                                        context: context(apps: [300: "Ghostty"], terminals: agentTerminals)).last?.first)
        XCTAssertTrue(finding.runsInTerminal)
        XCTAssertNil(finding.terminalIdleFor)
    }

    /// An orphan's terminal is gone; the device number it remembers may belong to a new tab someone types in now.
    func testAnOrphanUnderLaunchdIsNeverAttendedThroughATerminalNumberItRemembers() throws {
        var detector = detector()
        let context = context(terminals: [500: ghosttyTab], terminalInput: [ghosttyTab: start + 100 * minute])
        let finding = try XCTUnwrap(run(&detector, orphan(cpu: 90), minutes: 30, context: context).last?.first)
        XCTAssertFalse(finding.runsInTerminal)
        XCTAssertTrue(finding.allowsAutomaticStop(under: autoSettings()))
    }

    /// A terminal shell under a host the guard has no name for: no supervisor, but a terminal, so never automatic.
    func testWorkOnATerminalIsNeverStoppedAutomaticallyEvenWithoutANamedSupervisor() throws {
        var table = FakeTable.base()
        table.add(400, parent: 1, path: "/opt/homebrew/bin/term-host")
        table.add(401, parent: 400, path: "/bin/zsh")
        table.add(500, parent: 401, path: "/usr/bin/yes", cpu: 90)
        var detector = detector()
        let context = context(interactiveShells: [401], terminals: [401: 7, 500: 7], terminalInput: [7: start - 600 * minute])
        let finding = try XCTUnwrap(run(&detector, table, minutes: 30, context: context).last?.first)
        XCTAssertNil(finding.supervisor)
        XCTAssertTrue(finding.runsInTerminal)
        XCTAssertFalse(finding.allowsAutomaticStop(under: autoSettings()))
        XCTAssertFalse(finding.canStopFromNotification)
    }

    /// An agent the guard has no name for is the root of its own work, on its own terminal.
    func testAnUnlistedAgentOnItsOwnTerminalIsAttendedWhileSomeoneTypesInIt() throws {
        var table = FakeTable.base()
        table.add(600, parent: 302, path: "/opt/homebrew/bin/some-new-agent", cpu: 20)
        table.add(601, parent: 600, path: "/opt/homebrew/bin/node", cpu: 80)
        let terminals: [Int32: UInt32] = [301: 9, 302: 9, 600: 9]
        var attended = detector()
        let typing = context(interactiveShells: [302], terminals: terminals, terminalInput: [9: start + 39 * minute])
        XCTAssertTrue(run(&attended, table, minutes: 40, context: typing).allSatisfy(\.isEmpty))

        var idle = detector()
        let finding = try XCTUnwrap(run(&idle, table, minutes: 30, context: context(interactiveShells: [302], terminals: terminals,
                                                                                      terminalInput: [9: start - 120 * minute]))
            .last?.first)
        XCTAssertEqual(finding.key.root.pid, 600)
        XCTAssertTrue(finding.runsInTerminal)
        XCTAssertFalse(finding.allowsAutomaticStop(under: autoSettings()))
        XCTAssertFalse(finding.canStopFromNotification)
        XCTAssertTrue(finding.stopsWorkWhereAPersonWorks)
    }

    /// A preset or an app names its tree; a busier helper does not rename it.
    func testABusierMemberNeverRenamesAPresetOrAnApp() throws {
        var table = FakeTable.base()
        table.add(500, parent: 1, path: "/opt/homebrew/bin/ollama", cpu: 5)
        table.add(501, parent: 500, path: "/opt/homebrew/lib/ollama/runner", cpu: 90)
        var detector = detector()
        let finding = try XCTUnwrap(run(&detector, table, minutes: 30).last?.first)
        XCTAssertNotNil(finding.preset)
        XCTAssertNil(finding.busiestName)

        var appTable = FakeTable.base()
        appTable.add(500, parent: 1, path: "/Applications/Tool.app/Contents/MacOS/Tool", cpu: 5)
        appTable.add(501, parent: 500, path: "/usr/local/bin/worker", cpu: 90)
        var appDetector = self.detector()
        XCTAssertNil(try XCTUnwrap(run(&appDetector, appTable, minutes: 30).last?.first).busiestName)
    }

    func testOnlyInputCountsAsAttentionNotOutput() {
        let now = start
        let read = ForgottenTerminalTimes(device: 7, lastInput: now - 3_600, lastOutput: now)
        XCTAssertEqual(ForgottenTerminals.lastInput(read, device: 7), now - 3_600, "a dev server printing logs is not a person")
        XCTAssertNil(ForgottenTerminals.lastInput(read, device: 8), "a /dev node that is another device now is not trusted")
    }

    // MARK: What is never a finding

    func testSystemOtherUsersAppsAndMacPocketAreNeverFindings() {
        var table = FakeTable.base()
        table.add(510, parent: 1, path: "/usr/bin/yes", cpu: 90, uid: 502)                     // another user
        table.add(511, parent: 1, path: "/usr/local/bin/rootd", cpu: 90, uid: 0)               // root
        table.add(512, parent: 1, path: "/System/Library/CoreServices/Spotlight.app/Contents/MacOS/Spotlight", cpu: 90)
        table.add(513, parent: 1, path: "/usr/libexec/trustd", cpu: 90)
        table.add(514, parent: 1, path: "/usr/sbin/cfprefsd", cpu: 90)
        table.add(515, parent: 1, path: "/Applications/MacPocket.app/Contents/MacOS/MacPocket", cpu: 90)
        table.add(999, parent: 1, path: "/Users/me/MacPocket/.build/debug/MacPocket", cpu: 90)  // ourselves
        table.add(516, parent: 1, path: "/Applications/Safari.app/Contents/MacOS/Safari", cpu: 90)
        table.add(517, parent: 1, path: "/System/Library/Frameworks/WebKit.framework/XPCServices/WebContent.xpc/WebContent", cpu: 90)
        table.add(518, parent: 1, path: "/Applications/Bad.app/Contents/MacOS/Bad", cpu: 90)
        table.add(519, parent: 1, path: "", cpu: 90)                                             // unreadable path
        table.add(520, parent: 1, path: "/Library/Apple/System/Library/CoreServices/XProtect.app/Contents/MacOS/XProtect", cpu: 90)
        var detector = detector()
        let context = context(apps: [300: "Terminal", 516: "Safari", 518: "Bad"], visible: [300, 516, 517, 518])
        XCTAssertTrue(run(&detector, table, minutes: 40, context: context).allSatisfy(\.isEmpty))
    }

    func testExemptionsByPathBundleAndSimulator() {
        let app = "/Applications/Render.app/Contents/MacOS/Render"
        var table = FakeTable.base()
        table.add(500, parent: 1, path: "/usr/bin/yes", cpu: 90)
        table.add(600, parent: 1, path: app, cpu: 90)
        var detector = detector({
            $0.exemptions = [ForgottenExemption(target: .executablePath("/usr/bin/yes"), label: "yes", addedAt: self.start),
                             ForgottenExemption(target: .bundleID("com.example.render"), label: "Render", addedAt: self.start)]
        }, bundleIDs: ["/Applications/Render.app": "com.example.render"])
        XCTAssertTrue(run(&detector, table, minutes: 40).allSatisfy(\.isEmpty))

        var simulator = self.detector { $0.exemptions = [ForgottenExemption(target: .simulatorUDID(Self.udid), label: "", addedAt: self.start)] }
        XCTAssertTrue(run(&simulator, simulatorTable(), minutes: 40, simulators: [booted()]).allSatisfy(\.isEmpty))
    }

    func testAnAppBundleRootIsExemptedByBundleIDAndNamedAfterTheApp() throws {
        var table = FakeTable.base()
        table.add(600, parent: 1, path: "/Applications/Render Farm.app/Contents/MacOS/render", cpu: 90)
        var detector = detector(bundleIDs: ["/Applications/Render Farm.app": "com.example.render"])
        let finding = try XCTUnwrap(run(&detector, table, minutes: 30).last?.first)
        XCTAssertEqual(finding.title, "Render Farm")
        XCTAssertEqual(finding.exemptionTarget, .bundleID("com.example.render"))
    }

    func testOffPolicyHidesACategory() {
        var detector = detector { $0.policies[.other] = .off }
        XCTAssertTrue(run(&detector, orphan(cpu: 90), minutes: 40).allSatisfy(\.isEmpty))
    }

    func testTurningTheGuardOffForgetsEverything() {
        var detector = detector()
        run(&detector, orphan(cpu: 90), minutes: 29)
        detector.settings.enabled = false
        XCTAssertTrue(run(&detector, orphan(cpu: 90), minutes: 1, from: 29).allSatisfy(\.isEmpty))
        detector.settings.enabled = true
        XCTAssertTrue(run(&detector, orphan(cpu: 90), minutes: 29, from: 30).allSatisfy(\.isEmpty), "counting starts over")
    }

    func testOnBatteryHalfTheTimeIsEnoughWhenAsked() {
        var detector = detector()
        XCTAssertEqual(run(&detector, orphan(cpu: 90), minutes: 15, context: context(onBattery: true)).last?.count, 1)
        var relaxed = self.detector { $0.stricterOnBattery = false }
        XCTAssertEqual(run(&relaxed, orphan(cpu: 90), minutes: 15, context: context(onBattery: true)).last?.count, 0)
    }

    // MARK: Categories

    func testCategoriesFromTheExecutables() {
        let cases: [(String, ForgottenCategory)] = [
            ("/Users/me/Library/Caches/ms-playwright/chromium_headless_shell-1200/chrome-mac/headless_shell", .headlessBrowser),
            ("/Users/me/.cache/puppeteer/chrome/mac_arm-131/chrome-mac-arm64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing", .headlessBrowser),
            ("/opt/tools/chrome-headless-shell", .headlessBrowser),
            ("/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swift-frontend", .buildTool),
            ("/Users/me/.cargo/bin/cargo", .buildTool),
            ("/opt/homebrew/bin/bun", .devServer),
            ("/opt/homebrew/Cellar/python@3.13/3.13.1/Frameworks/Python.framework/Versions/3.13/bin/python3.13", .devServer),
            ("/usr/local/bin/ffmpeg", .other),
        ]
        for (path, category) in cases {
            var detector = detector()
            XCTAssertEqual(run(&detector, orphan(cpu: 90, path: path), minutes: 30).last?.first?.category, category, path)
        }
    }

    func testAHeadlessBrowserUnderATestRunnerMakesTheGroupAHeadlessBrowser() {
        var detector = detector()
        var table = FakeTable.base()
        table.add(500, parent: 302, path: "/opt/homebrew/bin/node", cpu: 5)
        table.add(501, parent: 500, path: "/Users/me/Library/Caches/ms-playwright/chromium_headless_shell-1200/chrome-mac/chrome-headless-shell", cpu: 60)
        table.add(502, parent: 501, path: "/Users/me/Library/Caches/ms-playwright/chromium_headless_shell-1200/chrome-mac/chrome-headless-shell", cpu: 30)
        let finding = run(&detector, table, minutes: 30).last?.first
        XCTAssertEqual(finding?.category, .headlessBrowser)
        XCTAssertEqual(finding?.title, "node")
        XCTAssertEqual(finding?.memberCount, 3)
    }

    func testUnicodeNamesSurviveIntoTheTitle() {
        var detector = detector()
        let finding = run(&detector, orphan(cpu: 90, path: "/Users/ayşe/Projeler/Çalışan Sunucu/bin/İşçi-ğüşöç 🚀"), minutes: 30).last?.first
        XCTAssertEqual(finding?.title, "İşçi-ğüşöç 🚀")
        XCTAssertEqual(finding?.executablePath, "/Users/ayşe/Projeler/Çalışan Sunucu/bin/İşçi-ğüşöç 🚀")
    }

    // MARK: Simulators

    static let udid = "442416DC-A5AE-4A27-BE44-CB76E4A72A48"
    private static let runtime = "/private/var/run/com.apple.security.cryptexd/mnt/com.apple.iPhoneOS.SimulatorRuntime/Library/Developer/CoreSimulator/Profiles/Runtimes/iOS 27.2.simruntime/Contents/Resources/RuntimeRoot"

    private func simulatorTable(launchd: Int32 = 700) -> FakeTable {
        var table = FakeTable.base()
        table.add(launchd, parent: 1, path: Self.runtime + "/sbin/launchd_sim", cpu: 0.5)
        table.add(launchd + 1, parent: launchd, path: Self.runtime + "/usr/libexec/locationd", cpu: 12)
        table.add(launchd + 2, parent: launchd, path: Self.runtime + "/usr/libexec/diagnosticd", cpu: 9)
        table.add(launchd + 3, parent: launchd, path: Self.runtime + "/System/Library/PrivateFrameworks/PairedSync.framework/pairedsyncd", cpu: 8)
        return table
    }

    private func booted(set: BootedSimulator.DeviceSet = .previews, launchd: Int32 = 700) -> BootedSimulator {
        BootedSimulator(udid: Self.udid, name: "iPhone 18 Pro", runtimeIdentifier: "com.apple.CoreSimulator.SimRuntime.iOS-27-2",
                        launchdPID: launchd, deviceSet: set, deviceSetPath: "/Users/me/Library/Developer/Xcode/UserData/Previews/Simulator Devices")
    }

    func testASimulatorsRuntimeDaemonsAreOneGroupWithItsDeviceName() throws {
        var detector = detector()
        let finding = try XCTUnwrap(run(&detector, simulatorTable(), minutes: 30, simulators: [booted()]).last?.first)
        XCTAssertEqual(finding.category, .simulator)
        XCTAssertEqual(finding.memberCount, 4)
        XCTAssertEqual(finding.cpuPercent, 29.5, accuracy: 0.01, "daemons below the limit each add up")
        XCTAssertTrue(finding.title.contains("iPhone 18 Pro"))
        XCTAssertTrue(finding.title.contains("iOS 27.2"))
        XCTAssertEqual(finding.key.simulatorUDID, Self.udid)
        XCTAssertEqual(finding.stopAction, .shutdownSimulator(udid: Self.udid))
        XCTAssertFalse(finding.allowedActions.contains(.stop), "runtime daemons are never signalled one by one")
        XCTAssertEqual(finding.exemptionTarget, .simulatorUDID(Self.udid))
        XCTAssertTrue(finding.isOrphan, "no Xcode, no Simulator.app")
    }

    func testXcodeSupervisesPreviewDevicesAndSimulatorAppTheStandardOnes() {
        var previews = detector()
        XCTAssertEqual(run(&previews, simulatorTable(), minutes: 30, simulators: [booted()],
                           context: context(simulatorApp: "Simulator", xcode: "Xcode")).last?.first?.supervisor, "Xcode")
        var standard = detector()
        XCTAssertEqual(run(&standard, simulatorTable(), minutes: 30, simulators: [booted(set: .standard)],
                           context: context(simulatorApp: "Simulator", xcode: "Xcode")).last?.first?.supervisor, "Simulator")
        var unattended = detector()
        XCTAssertNil(run(&unattended, simulatorTable(), minutes: 30, simulators: [booted(set: .standard)],
                         context: context(xcode: "Xcode")).last?.first?.supervisor, "Xcode alone does not show standard devices")
    }

    func testASimulatorThatCannotBeIdentifiedIsShownButNeverStopped() throws {
        var detector = detector()
        let finding = try XCTUnwrap(run(&detector, simulatorTable(), minutes: 30, simulators: []).last?.first)
        XCTAssertEqual(finding.category, .simulator)
        XCTAssertNil(finding.stopAction)
        XCTAssertNil(finding.key.simulatorUDID)
        XCTAssertFalse(finding.allowsAutomaticStop(under: autoSettings()))
    }

    // MARK: Respawn

    func testSomethingThatComesBackAfterThreeAutomaticStopsIsNoLongerStoppedAutomatically() throws {
        var detector = detector { $0.sustainedMinutes = 5 }
        var table = orphan(cpu: 90)
        for run in 0..<3 {
            table.add(500, parent: 1, path: "/usr/bin/yes", cpu: 90, start: UInt64(1_000 + run))
            let finding = try XCTUnwrap(self.run(&detector, table, minutes: 5, from: run * 5).last?.first)
            XCTAssertFalse(finding.restartsItself, "run \(run)")
            detector.recordStop(of: finding, automatic: true, at: start + Double(run * 5 + 4) * minute)
        }
        table.add(500, parent: 1, path: "/usr/bin/yes", cpu: 90, start: 2_000)
        let again = try XCTUnwrap(run(&detector, table, minutes: 5, from: 15).last?.first)
        XCTAssertTrue(again.restartsItself)
        XCTAssertFalse(again.allowsAutomaticStop(under: autoSettings()))
        XCTAssertTrue(again.allowedActions.contains(.stop), "the person can still stop it")
    }

    func testALoopIsNoticedAtTheDefaultWindowToo() throws {
        // Each restart must stay busy for the whole 30 minutes again, then waits the grace: stops are ~31 minutes apart.
        var detector = detector()
        var table = orphan(cpu: 90)
        for run in 0..<3 {
            table.add(500, parent: 1, path: "/usr/bin/yes", cpu: 90, start: UInt64(1_000 + run))
            let finding = try XCTUnwrap(self.run(&detector, table, minutes: 31, from: run * 32).last?.first)
            XCTAssertFalse(finding.restartsItself, "run \(run)")
            detector.recordStop(of: finding, automatic: true, at: start + Double(run * 32 + 31) * minute)
        }
        table.add(500, parent: 1, path: "/usr/bin/yes", cpu: 90, start: 2_000)
        let again = try XCTUnwrap(run(&detector, table, minutes: 31, from: 96).last?.first)
        XCTAssertTrue(again.restartsItself)
        XCTAssertFalse(again.allowsAutomaticStop(under: autoSettings()))
        let later = try XCTUnwrap(run(&detector, table, minutes: 120, from: 127).last?.first)
        XCTAssertTrue(later.restartsItself, "a loop stays known while the app runs")
    }

    func testStopsSpreadOverMoreThanHalfAnHourDoNotCountAsALoop() throws {
        var detector = detector { $0.sustainedMinutes = 5 }
        var table = orphan(cpu: 90)
        for run in 0..<4 {
            table.add(500, parent: 1, path: "/usr/bin/yes", cpu: 90, start: UInt64(1_000 + run))
            let finding = try XCTUnwrap(self.run(&detector, table, minutes: 5, from: run * 20).last?.first)
            XCTAssertFalse(finding.restartsItself, "run \(run)")
            detector.recordStop(of: finding, automatic: run.isMultiple(of: 2), at: start + Double(run * 20 + 4) * minute)
        }
    }

    // MARK: Scale

    func testTwoThousandProcessesAreCheap() {
        var table = FakeTable.base()
        for index in 0..<2_000 {
            let pid = Int32(1_000 + index)
            // Chains of ten under launchd, every tenth one busy.
            let parent: Int32 = index % 10 == 0 ? 1 : pid - 1
            table.add(pid, parent: parent, path: "/usr/local/bin/tool\(index % 7)", cpu: index % 10 == 0 ? 30 : 0.1)
        }
        var detector = detector()
        let clock = ContinuousClock()
        var findings: [ForgottenFinding] = []
        let snapshots = (0..<30).map { table.snapshot(at: start + Double($0) * minute) }
        let context = context()
        let elapsed = clock.measure {
            for (step, snapshot) in snapshots.enumerated() {
                findings = detector.ingest(snapshot, simulators: [], context: context, at: start + Double(step) * minute)
            }
        }
        XCTAssertEqual(findings.count, 200)
        // The bound catches work that grows with the square of the table (2000² steps take seconds), not small
        // differences between machines: a debug build under a parallel run on CI took 74 ms, a laptop under 60 ms.
        XCTAssertLessThan(elapsed / 30, .milliseconds(500), "one pass over 2000 processes")
    }

    // MARK: Named presets

    private static let sourceKit = "/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/"
        + "sourcekitd.framework/Versions/A/XPCServices/SourceKitService.xpc/Contents/MacOS/SourceKitService"
    private static let java = "/Library/Java/JavaVirtualMachines/temurin-21.jdk/Contents/Home/bin/java"
    private static let python = "/opt/homebrew/Cellar/python@3.13/3.13.1/Frameworks/Python.framework/Versions/3.13/bin/python3.13"
    private static let dockerBackend = "/Applications/Docker.app/Contents/MacOS/com.docker.backend"

    func testAPresetNamesItsRootAndShowsTheGroupsMemory() throws {
        var table = FakeTable.base()
        table.add(500, parent: 1, path: Self.sourceKit, cpu: 60, memory: 900_000_000)
        table.add(501, parent: 500, path: "/usr/bin/yes", cpu: 0, memory: 100_000_000)
        table.add(502, parent: 500, path: "/usr/bin/true", cpu: 0, memory: nil)
        var detector = detector()
        let finding = try XCTUnwrap(run(&detector, table, minutes: 30).last?.first)
        XCTAssertEqual(finding.preset, .sourceKit)
        XCTAssertEqual(finding.title, ForgottenPreset.sourceKit.title)
        XCTAssertEqual(finding.residentBytes, 1_000_000_000, "members whose memory cannot be read are left out")
        XCTAssertEqual(finding.category, .other, "a preset does not move work to another category")
        XCTAssertEqual(finding.exemptionTarget, .executablePath(Self.sourceKit))
    }

    func testMemoryIsUnknownWhenNoMemberCouldBeRead() throws {
        var table = FakeTable.base()
        table.add(500, parent: 1, path: Self.sourceKit, cpu: 60, memory: nil)
        var detector = detector()
        XCTAssertNil(try XCTUnwrap(run(&detector, table, minutes: 30).last?.first).residentBytes)
    }

    func testAnArgumentPresetNamesAJavaRootAndIsIgnoredOnItsOwn() throws {
        var table = FakeTable.base()
        table.add(500, parent: 1, path: Self.java, cpu: 60)
        table.add(600, parent: 1, path: Self.java, cpu: 60, start: 2_000)
        let context = context(argumentPresets: [500: .gradleDaemon])
        var detector = detector()
        let findings = try XCTUnwrap(run(&detector, table, minutes: 30, context: context).last)
        let gradle = try XCTUnwrap(findings.first { $0.key.root.pid == 500 })
        XCTAssertEqual(gradle.preset, .gradleDaemon)
        XCTAssertEqual(gradle.title, ForgottenPreset.gradleDaemon.title)
        XCTAssertEqual(gradle.category, .devServer)
        XCTAssertEqual(gradle.exemptionTarget, .preset(.gradleDaemon), "ignoring it must not silence every Java program")
        let plain = try XCTUnwrap(findings.first { $0.key.root.pid == 600 })
        XCTAssertNil(plain.preset)
        XCTAssertEqual(plain.title, "java")

        var exempt = self.detector { $0.exemptions = [ForgottenExemption(target: .preset(.gradleDaemon), label: "", addedAt: self.start)] }
        let left = try XCTUnwrap(run(&exempt, table, minutes: 30, context: context).last)
        XCTAssertEqual(left.map(\.key.root.pid), [600])
    }

    func testAMemberPresetNeverRenamesTheTreeItBelongsTo() throws {
        var table = FakeTable.base()
        table.add(500, parent: 1, path: Self.python, cpu: 10)    // a Jupyter server
        table.add(501, parent: 500, path: Self.python, cpu: 50)  // its kernel
        var detector = detector()
        let finding = try XCTUnwrap(run(&detector, table, minutes: 30, context: context(argumentPresets: [501: .jupyterKernel])).last?.first)
        XCTAssertNil(finding.preset, "Stop ends the server too; the title must not say kernel")
        XCTAssertEqual(finding.title, "python3.13")
        XCTAssertFalse(finding.containsVirtualMachine)
    }

    func testAKernelAnywhereUnderAJupyterServerIsNeverStoppedWithoutAConfirmation() throws {
        var table = FakeTable.base()
        table.add(500, parent: 1, path: Self.python, cpu: 10)    // jupyter lab
        table.add(501, parent: 500, path: "/bin/sh", cpu: 0)     // a wrapper the kernel spec runs
        table.add(502, parent: 501, path: Self.python, cpu: 50)  // the kernel, two levels down
        var detector = detector()
        let context = context(argumentPresets: [502: .jupyterKernel])
        let finding = try XCTUnwrap(run(&detector, table, minutes: 30, context: context).last?.first)
        XCTAssertTrue(finding.isOrphan)
        XCTAssertNil(finding.preset)
        XCTAssertEqual(finding.heldWork, .jupyterKernel)
        XCTAssertTrue(finding.needsExplicitConfirmation)
        XCTAssertFalse(finding.allowsAutomaticStop(under: autoSettings()))
        XCTAssertFalse(finding.canStopFromNotification)
        XCTAssertEqual(finding.stopAction, .stop, "the person can still stop it from the app")
    }

    func testATreeWithoutWorkInMemoryHoldsNone() throws {
        var table = FakeTable.base()
        table.add(500, parent: 1, path: Self.python, cpu: 10)
        table.add(501, parent: 500, path: Self.java, cpu: 50)
        var detector = detector()
        let finding = try XCTUnwrap(run(&detector, table, minutes: 30, context: context(argumentPresets: [501: .gradleDaemon])).last?.first)
        XCTAssertNil(finding.heldWork)
        XCTAssertTrue(finding.allowsAutomaticStop(under: autoSettings()))
    }

    func testAContainerVMIsNeverStoppedAutomaticallyNorFromANotification() throws {
        var table = FakeTable.base()
        table.add(500, parent: 1, path: Self.dockerBackend, cpu: 60)
        table.add(501, parent: 500, path: "/Applications/Docker.app/Contents/MacOS/com.docker.virtualization", cpu: 10)
        var detector = detector()
        let finding = try XCTUnwrap(run(&detector, table, minutes: 30).last?.first)
        XCTAssertEqual(finding.preset, .docker)
        XCTAssertTrue(finding.isOrphan)
        XCTAssertTrue(finding.containsVirtualMachine)
        XCTAssertFalse(finding.allowsAutomaticStop(under: autoSettings()))
        XCTAssertFalse(finding.canStopFromNotification)
        XCTAssertEqual(finding.stopAction, .stop, "the person can still stop it from the app")
    }

    func testAVMBelowAnotherRootStillBlocksAutomaticStops() throws {
        var table = FakeTable.base()
        table.add(500, parent: 1, path: "/usr/local/bin/launcher", cpu: 60)
        table.add(501, parent: 500, path: "/Applications/OrbStack.app/Contents/Frameworks/OrbStack Helper.app/Contents/MacOS/OrbStack Helper",
                  cpu: 10)
        var detector = detector()
        let finding = try XCTUnwrap(run(&detector, table, minutes: 30).last?.first)
        XCTAssertNil(finding.preset)
        XCTAssertTrue(finding.containsVirtualMachine)
        XCTAssertFalse(finding.allowsAutomaticStop(under: autoSettings()))
    }

    func testPresetsDoNotPullInWhatAnAppOrASimulatorOwns() throws {
        var table = FakeTable.base()
        table.add(400, parent: 1, path: "/Applications/Xcode.app/Contents/MacOS/Xcode")
        table.add(500, parent: 1, path: Self.sourceKit, cpu: 90)
        var detector = detector()
        let withXcode = context(apps: [300: "Terminal", 400: "Xcode"], visible: [300, 400, 500])
        XCTAssertTrue(run(&detector, table, minutes: 40, context: withXcode).allSatisfy(\.isEmpty), "Xcode's family")

        var simulatorTable = simulatorTable()
        simulatorTable.add(710, parent: 700, path: "/opt/homebrew/bin/ollama", cpu: 90)
        var simulator = self.detector()
        let finding = try XCTUnwrap(run(&simulator, simulatorTable, minutes: 30, simulators: [booted()]).last?.first)
        XCTAssertEqual(finding.category, .simulator)
        XCTAssertNil(finding.preset)
        XCTAssertFalse(finding.containsVirtualMachine)
    }

    private func autoSettings() -> ForgottenGuardSettings {
        var settings = ForgottenGuardSettings()
        for category in ForgottenCategory.allCases { settings.policies[category] = .auto }
        return settings
    }
}
