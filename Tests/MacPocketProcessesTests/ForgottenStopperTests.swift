import Darwin
import Synchronization
import XCTest
@testable import MacPocketCore
@testable import MacPocketProcesses
import MacPocketTestSupport

/// The stop path with a fake table and signaler: order, refusals and identity checks, without signalling anything.
final class ForgottenStopperTests: XCTestCase {
    private static let user: UInt32 = 501

    /// A table that processes leave when the signals they do not ignore arrive.
    private final class World: ProcessTableReading, ProcessSignaling, @unchecked Sendable {
        private let state: Mutex<(rows: [Int32: ProcessTableRow], ignoresTerm: Set<Int32>, sent: [(Int32, Int32)])>
        /// A process that exits on SIGTERM and whose PID is taken by the given newcomer at that very moment.
        private let reusedOnTerm: [Int32: ProcessTableRow]

        init(_ rows: [ProcessTableRow], ignoresTerm: Set<Int32> = [], reusedOnTerm: [ProcessTableRow] = []) {
            state = Mutex((Dictionary(uniqueKeysWithValues: rows.map { ($0.pid, $0) }), ignoresTerm, []))
            self.reusedOnTerm = Dictionary(uniqueKeysWithValues: reusedOnTerm.map { ($0.pid, $0) })
        }

        func rows() -> [ProcessTableRow] { state.withLock { Array($0.rows.values) } }
        func row(of pid: Int32) -> ProcessTableRow? { state.withLock { $0.rows[pid] } }
        var sent: [(signal: Int32, pid: Int32)] { state.withLock { $0.sent.map { (signal: $0.0, pid: $0.1) } } }
        func replace(_ row: ProcessTableRow) { state.withLock { $0.rows[row.pid] = row } }

        func send(_ signal: Int32, to process: ProcessStamp) {
            state.withLock { state in
                // Like DarwinProcessSignaler: only a PID that still has the recorded start time.
                guard let row = state.rows[process.pid], row.identity.startSeconds == process.startSeconds,
                      row.identity.startMicroseconds == process.startMicroseconds else { return }
                state.sent.append((signal, process.pid))
                if signal == SIGKILL || !state.ignoresTerm.contains(process.pid) { state.rows[process.pid] = nil }
                if signal == SIGTERM, let newcomer = reusedOnTerm[process.pid] { state.rows[process.pid] = newcomer }
            }
        }
    }

    private final class FakeSimulators: SimulatorControlling {
        let world: World
        let failure: SimulatorControlFailure?
        let calls = Mutex<[String]>([])

        init(world: World, failure: SimulatorControlFailure?) {
            self.world = world
            self.failure = failure
        }

        func shutdown(_ simulator: BootedSimulator) async throws(SimulatorControlFailure) {
            calls.withLock { $0.append(simulator.deviceSetPath + "|" + simulator.udid) }
            if let failure { throw failure }
            for row in world.rows() where row.pid == simulator.launchdPID || row.parentPID == simulator.launchdPID {
                world.send(SIGKILL, to: ProcessStamp(pid: row.pid, startSeconds: row.identity.startSeconds,
                                                     startMicroseconds: row.identity.startMicroseconds))
            }
        }
    }

    private static func row(_ pid: Int32, parent: Int32, path: String = "/usr/local/bin/worker", uid: UInt32 = user,
                            start: UInt64 = 1_000, terminalJob: Bool = false) -> ProcessTableRow {
        ProcessTableRow(identity: ProcessIdentity(pid: pid, startSeconds: start, startMicroseconds: 0, effectiveUserID: uid,
                                                  realUserID: uid, executablePath: path), parentPID: parent,
                        leadsTerminalJob: terminalJob)
    }

    private func finding(root: ProcessTableRow, members: [ProcessTableRow], simulator: BootedSimulator? = nil,
                         preset: ForgottenPreset? = nil) -> ForgottenFinding {
        var actions: Set<ForgottenAction> = [.exempt, .snooze, .openProcesses]
        actions.insert(simulator.map { .shutdownSimulator(udid: $0.udid) } ?? .stop)
        return ForgottenFinding(key: ForgottenGroupKey(root: root.identity, simulatorUDID: simulator?.udid), category: .other,
                                title: "worker", executablePath: root.identity.executablePath, preset: preset, memberCount: members.count,
                                cpuPercent: 90, runningFor: 3_600, highSince: .distantPast, supervisor: nil, restartsItself: false,
                                allowedActions: actions, members: members.map(\.identity), simulator: simulator,
                                exemptionTarget: .executablePath(root.identity.executablePath))
    }

    private struct FakeArguments: ProcessArgumentsReading {
        var vectors: [Int32: [String]] = [:]
        func arguments(of pid: Int32) -> [String]? { vectors[pid] }
    }

    private func stopper(_ world: World, simulators: (any SimulatorControlling)? = nil, ownPID: Int32 = 50,
                         arguments: [Int32: [String]] = [:]) -> ForgottenStopper {
        ForgottenStopper(table: world, signals: world, simulators: simulators ?? FakeSimulators(world: world, failure: nil),
                         arguments: FakeArguments(vectors: arguments), ownPID: ownPID, userID: Self.user, protectedPaths: ["/Applications/MacPocket.app/"],
                         terminationGrace: .milliseconds(50), pollInterval: .milliseconds(5), simulatorGrace: .milliseconds(50))
    }

    private func base() -> [ProcessTableRow] {
        [Self.row(1, parent: 0, path: "/sbin/launchd", uid: 0), Self.row(40, parent: 1, path: "/bin/zsh"),
         Self.row(50, parent: 40, path: "/Applications/MacPocket.app/Contents/MacOS/MacPocket")]
    }

    func testAnUnconfirmedStopThatWouldReachAContainerVMIsRefusedButAConfirmedOneRuns() async {
        let root = Self.row(100, parent: 1)
        let vm = Self.row(101, parent: 100, path: "/Applications/Docker.app/Contents/MacOS/com.docker.virtualization")
        let world = World(base() + [root, vm])
        // The finding was made before the VM showed up in it: the live tree decides.
        let unconfirmed = await stopper(world).stop(finding(root: root, members: [root, vm]), confirmed: false)
        XCTAssertTrue(world.sent.isEmpty, "nothing is signalled")
        XCTAssertEqual(unconfirmed.summary, .failed)
        XCTAssertEqual(unconfirmed.members.map(\.identity.pid), [100, 101])
        XCTAssertEqual(Set(unconfirmed.members.map(\.outcome)), [.refused])

        let manual = await stopper(world).stop(finding(root: root, members: [root, vm]))
        XCTAssertEqual(manual.summary, .stopped)
        XCTAssertEqual(world.sent.map(\.pid), [101, 100])
    }

    func testWorkHeldInMemoryIsStoppedOnlyWithAConfirmation() async {
        for preset in [ForgottenPreset.ollama, .lmStudio, .jupyterKernel] {
            let root = Self.row(100, parent: 1, path: "/opt/homebrew/bin/python3")
            let world = World(base() + [root])
            let finding = finding(root: root, members: [root], preset: preset)
            var automatic = ForgottenGuardSettings()
            for category in ForgottenCategory.allCases { automatic.policies[category] = .auto }
            XCTAssertFalse(finding.allowsAutomaticStop(under: automatic), "\(preset)")
            XCTAssertFalse(finding.canStopFromNotification, "\(preset)")
            let unconfirmed = await stopper(world).stop(finding, confirmed: false)
            XCTAssertTrue(world.sent.isEmpty, "\(preset): nothing is signalled without a confirmation")
            XCTAssertEqual(unconfirmed.members.map(\.outcome), [.refused])
            let confirmed = await stopper(world).stop(finding)
            XCTAssertEqual(confirmed.summary, .stopped)
        }
    }

    func testAnUnconfirmedStopThatWouldReachANotebookKernelIsRefusedButAConfirmedOneRuns() async {
        let python = "/opt/homebrew/bin/python3.13"
        let server = Self.row(100, parent: 1, path: python)
        let kernel = Self.row(101, parent: 100, path: python, start: 2_000)
        let vectors: [Int32: [String]] = [100: ["python3", "/opt/homebrew/bin/jupyter-lab"],
                                          101: ["python3", "-m", "ipykernel_launcher", "-f", "k.json"]]
        let world = World(base() + [server, kernel])
        // The finding was made before the kernel started: the live tree decides.
        let unconfirmed = await stopper(world, arguments: vectors).stop(finding(root: server, members: [server]), confirmed: false)
        XCTAssertTrue(world.sent.isEmpty, "nothing is signalled")
        XCTAssertEqual(Set(unconfirmed.members.map(\.outcome)), [.refused])

        let manual = await stopper(world, arguments: vectors).stop(finding(root: server, members: [server]))
        XCTAssertEqual(manual.summary, .stopped)
        XCTAssertEqual(world.sent.map(\.pid), [101, 100])
    }

    func testUnreadableArgumentsOfAPythonBlockAnUnconfirmedStopOnly() async {
        let python = Self.row(100, parent: 1, path: "/opt/homebrew/bin/python3.13")
        let world = World(base() + [python])
        let unconfirmed = await stopper(world).stop(finding(root: python, members: [python]), confirmed: false)
        XCTAssertTrue(world.sent.isEmpty, "a python whose arguments cannot be read may be a kernel")
        XCTAssertEqual(unconfirmed.members.map(\.outcome), [.refused])

        let script = await stopper(world, arguments: [100: ["python3", "train.py"]]).stop(finding(root: python, members: [python]),
                                                                                          confirmed: false)
        XCTAssertEqual(script.summary, .stopped, "a plain script still stops automatically")
    }

    func testLeavesGetSIGTERMBeforeTheRootAndEveryoneIsReported() async {
        let root = Self.row(100, parent: 1), child = Self.row(101, parent: 100), grandchild = Self.row(102, parent: 101)
        let world = World(base() + [root, child, grandchild])
        let report = await stopper(world).stop(finding(root: root, members: [root, child]))
        XCTAssertEqual(world.sent.map(\.pid), [102, 101, 100], "deepest first, root last; a child born since is included")
        XCTAssertTrue(world.sent.allSatisfy { $0.signal == SIGTERM })
        XCTAssertEqual(report.summary, .stopped)
        XCTAssertEqual(report.members.map(\.identity.pid), [100, 101, 102])
        XCTAssertTrue(report.members.allSatisfy { $0.outcome == .stopped })
    }

    func testWhatIgnoresSIGTERMGetsSIGKILLAfterTheGrace() async {
        let root = Self.row(100, parent: 1), child = Self.row(101, parent: 100)
        let world = World(base() + [root, child], ignoresTerm: [101])
        let report = await stopper(world).stop(finding(root: root, members: [root, child]))
        XCTAssertEqual(world.sent.filter { $0.signal == SIGKILL }.map(\.pid), [101], "only the survivor")
        XCTAssertEqual(report.summary, .stopped)
    }

    func testAReusedRootPIDIsAlreadyGoneAndNothingIsSignalled() async {
        let recorded = Self.row(100, parent: 1, start: 1_000)
        let world = World(base() + [Self.row(100, parent: 1, start: 9_000), Self.row(101, parent: 100, start: 9_001)])
        let report = await stopper(world).stop(finding(root: recorded, members: [recorded]))
        XCTAssertTrue(world.sent.isEmpty, "another process holds the PID now, and its children are not ours either")
        XCTAssertEqual(report.summary, .alreadyGone)
    }

    func testAChildThatStartedBeforeItsParentIsLeftAlone() async {
        let root = Self.row(100, parent: 1, start: 2_000)
        let impostor = Self.row(101, parent: 100, start: 1_500)   // its real parent died; 100 was reused since
        let world = World(base() + [root, impostor, Self.row(102, parent: 101, start: 2_100)])
        _ = await stopper(world).stop(finding(root: root, members: [root]))
        XCTAssertEqual(world.sent.map(\.pid), [100])
    }

    func testForeignSystemAndOwnProcessesAreRefusedButTheRestStops() async {
        let root = Self.row(100, parent: 1)
        let rows = [root,
                    Self.row(101, parent: 100, uid: 0),                                     // setuid child
                    Self.row(102, parent: 100, path: "/usr/libexec/xpcproxy"),
                    Self.row(103, parent: 100, path: "/Applications/MacPocket.app/Contents/MacOS/MacPocketHelper"),
                    Self.row(104, parent: 100)]
        let world = World(base() + rows)
        let report = await stopper(world).stop(finding(root: root, members: rows))
        XCTAssertEqual(Set(world.sent.map(\.pid)), [100, 104])
        XCTAssertEqual(report.members.filter { $0.outcome == .refused }.map(\.identity.pid), [101, 102, 103])
        XCTAssertEqual(report.summary, .partial)
    }

    func testMacPocketAndItsAncestorsAreNeverStoppedEvenInsideTheGroup() async {
        // A finding rooted at the shell MacPocket was started from (a dev build run from a terminal).
        let shell = Self.row(40, parent: 1, path: "/bin/zsh")
        let world = World([Self.row(1, parent: 0, path: "/sbin/launchd", uid: 0), shell,
                           Self.row(50, parent: 40, path: "/Users/me/MacPocket/.build/debug/MacPocket"), Self.row(60, parent: 40)])
        let report = await stopper(world).stop(finding(root: shell, members: [shell]))
        XCTAssertEqual(world.sent.map(\.pid), [60])
        XCTAssertEqual(report.members.first { $0.identity.pid == 40 }?.outcome, .refused)
        XCTAssertEqual(report.members.first { $0.identity.pid == 50 }?.outcome, .refused)
    }

    func testPlacesPeopleWorkInAreNeitherSignalledNorWalkedThrough() async {
        // A host the guard has no name for, with a shell someone types in, a tmux and an app it opened.
        let root = Self.row(100, parent: 1, path: "/opt/homebrew/bin/term-host")
        let typing = Self.row(101, parent: 100, path: "/bin/zsh", terminalJob: true)
        let rows = [root, typing, Self.row(102, parent: 101, path: "/usr/bin/make"),
                    Self.row(103, parent: 100, path: "/opt/homebrew/bin/tmux"), Self.row(104, parent: 103),
                    Self.row(105, parent: 100, path: "/Applications/Slack.app/Contents/MacOS/Slack"),
                    Self.row(106, parent: 100), Self.row(107, parent: 106, path: "/bin/sh")]
        let world = World(base() + rows)
        let report = await stopper(world).stop(finding(root: root, members: [root, rows[6]]))
        XCTAssertEqual(Set(world.sent.map(\.pid)), [100, 106, 107], "a shell the work started still goes")
        XCTAssertEqual(Set(report.members.map(\.identity.pid)), [100, 106, 107])
        XCTAssertEqual(report.summary, .stopped)
    }

    func testAnAgentSessionIsNeverSignalledEvenWhenAFindingIsRootedAtIt() async {
        // A finding recorded by an earlier version, rooted at the Claude Code session that ran the build.
        let agent = Self.row(100, parent: 1, path: "/opt/homebrew/Caskroom/claude-code@latest/2.1.341/claude")
        let shell = Self.row(101, parent: 100, path: "/bin/zsh")
        let build = Self.row(102, parent: 101, path: "/usr/bin/swift-build")
        let world = World(base() + [agent, shell, build])
        let report = await stopper(world).stop(finding(root: agent, members: [agent, shell, build]))
        XCTAssertFalse(world.sent.map(\.pid).contains(100), "the session someone works in stays")
        XCTAssertEqual(report.members.first { $0.identity.pid == 100 }?.outcome, .refused)
    }

    func testARecordedMemberThatIsNowAPlaceSomeoneWorksInIsRefused() async {
        let root = Self.row(100, parent: 1)
        let shell = Self.row(101, parent: 100, path: "/bin/bash", terminalJob: true)
        let recordedApp = Self.row(102, parent: 100, path: "/Applications/Tool.app/Contents/MacOS/Tool")
        let world = World(base() + [root, shell, recordedApp])
        let report = await stopper(world).stop(finding(root: root, members: [root, shell, recordedApp]))
        XCTAssertEqual(Set(world.sent.map(\.pid)), [100, 102], "an app the finding recorded is part of the work")
        XCTAssertEqual(report.members.first { $0.identity.pid == 101 }?.outcome, .refused)
    }

    func testMembersLeftBehindByAnExitedRootAreStillStoppedIfTheyAreTheSameProcesses() async {
        let root = Self.row(100, parent: 1), orphan = Self.row(101, parent: 100), replaced = Self.row(102, parent: 100)
        let world = World(base() + [Self.row(101, parent: 1), Self.row(102, parent: 1, start: 7_000)])
        let report = await stopper(world).stop(finding(root: root, members: [root, orphan, replaced]))
        XCTAssertEqual(world.sent.map(\.pid), [101], "102 has a new owner")
        XCTAssertEqual(report.members.map(\.outcome), [.alreadyGone, .stopped, .alreadyGone])
        XCTAssertEqual(report.summary, .stopped)
    }

    func testIdentityThatChangesBeforeSIGKILLIsNotKilled() async {
        let root = Self.row(100, parent: 1)
        // The recorded process exits on SIGTERM and its PID comes round again before the grace period ends.
        let world = World(base() + [root], reusedOnTerm: [Self.row(100, parent: 1, start: 5_000)])
        let stopper = ForgottenStopper(table: world, signals: world, simulators: FakeSimulators(world: world, failure: nil),
                                       ownPID: 50, userID: Self.user, protectedPaths: [], terminationGrace: .milliseconds(30),
                                       pollInterval: .milliseconds(5))
        let report = await stopper.stop(finding(root: root, members: [root]))
        XCTAssertEqual(world.sent.map(\.signal), [SIGTERM], "no SIGKILL for the newcomer")
        XCTAssertEqual(report.summary, .stopped, "the recorded process is gone")
    }

    // MARK: Simulators

    private func simulator(launchd: Int32 = 700) -> BootedSimulator {
        BootedSimulator(udid: "442416DC-A5AE-4A27-BE44-CB76E4A72A48", name: "iPhone 18 Pro",
                        runtimeIdentifier: "com.apple.CoreSimulator.SimRuntime.iOS-27-2", launchdPID: launchd, deviceSet: .previews,
                        deviceSetPath: "/Users/me/Library/Developer/Xcode/UserData/Previews/Simulator Devices")
    }

    func testASimulatorIsShutDownInItsOwnSetAndItsDaemonsAreNeverSignalled() async {
        let launchd = Self.row(700, parent: 1, path: "/x/RuntimeRoot/sbin/launchd_sim")
        let world = World(base() + [launchd, Self.row(701, parent: 700, path: "/x/RuntimeRoot/usr/libexec/locationd")])
        let simulators = FakeSimulators(world: world, failure: nil)
        let report = await stopper(world, simulators: simulators).stop(finding(root: launchd, members: [launchd], simulator: simulator()))
        XCTAssertEqual(simulators.calls.withLock { $0 }, ["/Users/me/Library/Developer/Xcode/UserData/Previews/Simulator Devices|442416DC-A5AE-4A27-BE44-CB76E4A72A48"])
        XCTAssertEqual(world.sent.filter { $0.signal == SIGTERM }.count, 0, "no signals from the stopper")
        XCTAssertEqual(report.summary, .stopped)
    }

    func testASimulatorThatIsAlreadyOffIsNotShutDownAgain() async {
        let launchd = Self.row(700, parent: 1, path: "/x/launchd_sim")
        let world = World(base())
        let simulators = FakeSimulators(world: world, failure: nil)
        let report = await stopper(world, simulators: simulators).stop(finding(root: launchd, members: [launchd], simulator: simulator()))
        XCTAssertEqual(simulators.calls.withLock { $0 }, [])
        XCTAssertEqual(report.summary, .alreadyGone)
    }

    func testAMissingOrHangingSimctlIsReported() async {
        for failure in [SimulatorControlFailure.toolMissing, .timedOut, .failed(status: 164)] {
            let launchd = Self.row(700, parent: 1, path: "/x/launchd_sim")
            let world = World(base() + [launchd])
            let report = await stopper(world, simulators: FakeSimulators(world: world, failure: failure))
                .stop(finding(root: launchd, members: [launchd], simulator: simulator()))
            XCTAssertEqual(report.simulatorFailure, failure)
            XCTAssertEqual(report.summary, .failed)
        }
    }

    func testAFindingWithoutAStopActionIsRefused() async {
        let launchd = Self.row(700, parent: 1, path: "/x/launchd_sim")
        let world = World(base() + [launchd])
        var unidentified = finding(root: launchd, members: [launchd])
        unidentified = ForgottenFinding(key: unidentified.key, category: .simulator, title: "", executablePath: "", memberCount: 1,
                                        cpuPercent: 50, runningFor: 0, highSince: .distantPast, supervisor: nil, restartsItself: false,
                                        allowedActions: [.exempt, .snooze], members: [launchd.identity], simulator: nil,
                                        exemptionTarget: .executablePath(""))
        let report = await stopper(world).stop(unidentified)
        XCTAssertTrue(world.sent.isEmpty)
        XCTAssertEqual(report.summary, .failed)
    }
}

/// The real stop path on processes this test starts itself. Nothing else is ever signalled: each finding is built
/// from the live table below a child of this test process.
final class ForgottenStopperProcessTests: XCTestCase {
    private var children: [SpawnedChild] = []

    override func tearDown() {
        for child in children { child.killIfRunning() }
        children = []
        super.tearDown()
    }

    private func spawn(_ script: String) throws -> SpawnedChild {
        let child = try SpawnedChild("/bin/sh", ["-c", script])
        children.append(child)
        return child
    }

    /// The finding for the tree below `child`, read from the live table once its expected size is reached.
    private func finding(for child: SpawnedChild, expectedMembers: Int) async throws -> ForgottenFinding {
        let table = DarwinProcessTable()
        var members: [ProcessTableRow] = []
        for _ in 0..<100 {
            let rows = table.rows()
            members = rows.filter { $0.pid == child.processIdentifier }
            var frontier = Set(members.map(\.pid))
            while !frontier.isEmpty {
                let next = rows.filter { frontier.contains($0.parentPID) }
                members += next
                frontier = Set(next.map(\.pid))
            }
            if members.count >= expectedMembers { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        let root = try XCTUnwrap(members.first)
        XCTAssertEqual(members.count, expectedMembers)
        XCTAssertTrue(members.allSatisfy { $0.identity.effectiveUserID == getuid() })
        return ForgottenFinding(key: ForgottenGroupKey(root: root.identity), category: .other, title: "sh",
                                executablePath: root.identity.executablePath, memberCount: members.count, cpuPercent: 50,
                                runningFor: 1, highSince: Date(), supervisor: nil, restartsItself: false,
                                allowedActions: [.stop, .exempt, .snooze, .openProcesses], members: members.map(\.identity),
                                simulator: nil, exemptionTarget: .executablePath(root.identity.executablePath))
    }

    private func stopper(grace: Duration = .seconds(2)) -> ForgottenStopper {
        ForgottenStopper(protectedPaths: [], terminationGrace: grace, pollInterval: .milliseconds(20))
    }

    func testATreeOfOwnProcessesStops() async throws {
        let child = try spawn("/bin/sleep 30 & /bin/sleep 30 & wait")
        let finding = try await finding(for: child, expectedMembers: 3)
        let report = await stopper().stop(finding)
        XCTAssertEqual(report.summary, .stopped)
        XCTAssertEqual(report.members.count, 3)
        XCTAssertTrue(report.members.allSatisfy { $0.outcome == .stopped }, "\(report.members)")
        let exit = await child.waitForExit()
        XCTAssertNotNil(exit)
        for member in finding.members { XCTAssertNil(liveRow(member), "PID \(member.pid) still there") }
    }

    func testProcessesThatIgnoreSIGTERMAreKilledAfterTheGrace() async throws {
        // An ignored signal stays ignored across exec, so the sleeping child ignores SIGTERM too.
        let child = try spawn("trap '' TERM; /bin/sleep 30 & wait; /bin/sleep 30")
        let finding = try await finding(for: child, expectedMembers: 2)
        let clock = ContinuousClock()
        let started = clock.now
        let report = await stopper(grace: .milliseconds(600)).stop(finding)
        XCTAssertGreaterThanOrEqual(clock.now - started, .milliseconds(600), "SIGTERM was given its grace first")
        XCTAssertEqual(report.summary, .stopped)
        let exit = await child.waitForExit()
        XCTAssertEqual(exit, SpawnedChild.Exit(reason: .uncaughtSignal, status: SIGKILL))
    }

    func testAReusedPIDIsNeverSignalled() async throws {
        let child = try spawn("/bin/sleep 30")
        let live = try await finding(for: child, expectedMembers: 1)
        // The same PID with another start time: the process the finding saw is gone and this one is a stranger.
        let recorded = live.key.root
        let stranger = ProcessIdentity(pid: recorded.pid, startSeconds: recorded.startSeconds - 60,
                                       startMicroseconds: recorded.startMicroseconds, effectiveUserID: recorded.effectiveUserID,
                                       realUserID: recorded.realUserID, executablePath: recorded.executablePath)
        let reused = ForgottenFinding(key: ForgottenGroupKey(root: stranger), category: .other, title: "sleep",
                                      executablePath: stranger.executablePath, memberCount: 1, cpuPercent: 50, runningFor: 1,
                                      highSince: Date(), supervisor: nil, restartsItself: false, allowedActions: [.stop],
                                      members: [stranger], simulator: nil, exemptionTarget: .executablePath(stranger.executablePath))
        let report = await stopper().stop(reused)
        XCTAssertEqual(report.summary, .alreadyGone)
        XCTAssertNil(child.exit, "left alone")
    }

    func testTheGuardsOwnProcessIsRefused() async throws {
        let own = try XCTUnwrap(DarwinProcessTable().row(of: getpid()))
        let finding = ForgottenFinding(key: ForgottenGroupKey(root: own.identity), category: .other, title: "self",
                                       executablePath: own.identity.executablePath, memberCount: 1, cpuPercent: 50, runningFor: 1,
                                       highSince: Date(), supervisor: nil, restartsItself: false, allowedActions: [.stop],
                                       members: [own.identity], simulator: nil, exemptionTarget: .executablePath(""))
        let report = await stopper().stop(finding)
        XCTAssertEqual(report.members.first?.outcome, .refused)
    }

    func testAShellOnATerminalIsReadAsOneSomeoneTypesInAndIsLeftAlone() async throws {
        // `script` gives the shell a terminal of its own, the way a terminal window does.
        let input = Pipe()
        let host = try SpawnedChild("/usr/bin/script", ["-q", "/dev/null", "/bin/sh", "-i"], input: input)
        children.append(host)
        defer { try? input.fileHandleForWriting.close() }
        let table = DarwinProcessTable()
        var shell: ProcessTableRow?
        for _ in 0..<100 where shell == nil {
            shell = table.rows().first { $0.parentPID == host.processIdentifier }
            if shell == nil { try await Task.sleep(for: .milliseconds(20)) }
        }
        let interactive = try XCTUnwrap(shell, "script did not start its shell")
        XCTAssertTrue(interactive.leadsTerminalJob)
        let plain = try spawn("/bin/sleep 30")
        let plainRow = try XCTUnwrap(table.row(of: plain.processIdentifier))
        XCTAssertFalse(plainRow.leadsTerminalJob, "a process without a terminal of its own")

        let root = try XCTUnwrap(table.row(of: host.processIdentifier))
        let finding = ForgottenFinding(key: ForgottenGroupKey(root: root.identity), category: .other, title: "script",
                                       executablePath: root.identity.executablePath, memberCount: 1, cpuPercent: 50, runningFor: 1,
                                       highSince: Date(), supervisor: nil, restartsItself: false, allowedActions: [.stop],
                                       members: [root.identity], simulator: nil, exemptionTarget: .executablePath(""))
        let report = await stopper().stop(finding)
        XCTAssertEqual(report.members.map(\.identity.pid), [host.processIdentifier], "the walk stopped at the shell")
        XCTAssertEqual(report.summary, .stopped)
    }

    private func liveRow(_ identity: ProcessIdentity) -> ProcessTableRow? {
        DarwinProcessTable().row(of: identity.pid).flatMap {
            $0.identity.startSeconds == identity.startSeconds && !$0.isZombie ? $0 : nil
        }
    }
}

final class DarwinSimulatorControlTests: XCTestCase {
    private let device = BootedSimulator(udid: "442416DC-A5AE-4A27-BE44-CB76E4A72A48", name: "x", runtimeIdentifier: "",
                                         launchdPID: 700, deviceSet: .standard, deviceSetPath: "/nonexistent/set")

    func testAMissingToolIsReportedAsMissing() async {
        let control = DarwinSimulatorControl(executable: "/nonexistent/xcrun", leadingArguments: ["simctl"], timeout: 1)
        await XCTAssertThrowsFailure(.toolMissing) { () async throws(SimulatorControlFailure) in try await control.shutdown(self.device) }
    }

    func testAToolThatHangsIsStoppedAtTheTimeLimit() async {
        let control = DarwinSimulatorControl(executable: "/bin/sh", leadingArguments: ["-c", "/bin/sleep 20", "sh"], timeout: 0.3)
        await XCTAssertThrowsFailure(.timedOut) { () async throws(SimulatorControlFailure) in try await control.shutdown(self.device) }
    }

    func testAFailingToolReportsItsStatus() async {
        let control = DarwinSimulatorControl(executable: "/bin/sh", leadingArguments: ["-c", "exit 164", "sh"], timeout: 5)
        await XCTAssertThrowsFailure(.failed(status: 164)) { () async throws(SimulatorControlFailure) in try await control.shutdown(self.device) }
    }

    func testTheSetAndDeviceArePassedToTheTool() async throws {
        // `sh -c 'test …' sh --set <set> shutdown <udid>`: succeeds only with the exact arguments.
        let script = #"[ "$1" = --set ] && [ "$2" = /nonexistent/set ] && [ "$3" = shutdown ] && [ "$4" = 442416DC-A5AE-4A27-BE44-CB76E4A72A48 ]"#
        let control = DarwinSimulatorControl(executable: "/bin/sh", leadingArguments: ["-c", script, "sh"], timeout: 5)
        try await control.shutdown(device)
    }

    private func XCTAssertThrowsFailure(_ expected: SimulatorControlFailure, file: StaticString = #filePath, line: UInt = #line,
                                        _ body: @escaping () async throws(SimulatorControlFailure) -> Void) async {
        do {
            try await body()
            XCTFail("no failure", file: file, line: line)
        } catch {
            XCTAssertEqual(error, expected, file: file, line: line)
        }
    }
}
