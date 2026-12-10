import Darwin
import Foundation

/// One process as the stopper re-reads it at the moment it acts.
public struct ProcessTableRow: Equatable, Sendable {
    public let identity: ProcessIdentity
    public let parentPID: Int32
    /// Exited and waiting for its parent to collect it: already gone for every purpose here.
    public let isZombie: Bool
    /// Has a terminal and leads its process group: a shell like this is one a person types in.
    public let leadsTerminalJob: Bool

    public init(identity: ProcessIdentity, parentPID: Int32, isZombie: Bool = false, leadsTerminalJob: Bool = false) {
        self.identity = identity
        self.parentPID = parentPID
        self.isZombie = isZombie
        self.leadsTerminalJob = leadsTerminalJob
    }

    public var pid: Int32 { identity.pid }
    var stamp: ProcessStamp {
        ProcessStamp(pid: identity.pid, startSeconds: identity.startSeconds, startMicroseconds: identity.startMicroseconds)
    }
}

/// The live process table. `Sendable` because the stopper reads it off the main thread.
public protocol ProcessTableReading: Sendable {
    func rows() -> [ProcessTableRow]
    /// One process, read again; nil when the PID is free.
    func row(of pid: Int32) -> ProcessTableRow?
}

public struct DarwinProcessTable: ProcessTableReading {
    public init() {}

    public func rows() -> [ProcessTableRow] {
        // Without a table nothing is known to belong to the group, so nothing is signalled.
        guard let pids = try? ProcessMonitor.listPIDs() else { return [] }
        return pids.compactMap(row(of:))
    }

    public func row(of pid: Int32) -> ProcessTableRow? {
        guard pid > 0, let info = ProcessMonitor.readBSD(pid: pid) else { return nil }
        let identity = ProcessIdentity(pid: pid, startSeconds: info.pbi_start_tvsec, startMicroseconds: info.pbi_start_tvusec,
                                       effectiveUserID: info.pbi_uid, realUserID: info.pbi_ruid,
                                       executablePath: ProcessMonitor.executablePath(pid: pid))
        return ProcessTableRow(identity: identity, parentPID: Int32(bitPattern: info.pbi_ppid),
                               isZombie: info.pbi_status == UInt32(SZOMB), leadsTerminalJob: Self.leadsTerminalJob(info))
    }

    /// The shells among `processes` that a person types in. Only shells are read again, a few per pass; one whose PID
    /// changed hands since the snapshot is left out.
    public static func interactiveShells(among processes: [ProcessEntry]) -> Set<Int32> {
        let shells = processes.filter { ForgottenGrouping.shells.contains(ForgottenGrouping.fileName($0.command)) }
        return Set(shells.compactMap { entry in
            guard let info = ProcessMonitor.readBSD(pid: entry.pid), info.pbi_start_tvsec == entry.identity.startSeconds,
                  info.pbi_start_tvusec == entry.identity.startMicroseconds, leadsTerminalJob(info) else { return nil }
            return entry.pid
        })
    }

    /// A job-control shell puts itself in a process group of its own on its terminal; a `sh -c` a script starts
    /// stays in its parent's group.
    private static func leadsTerminalJob(_ info: proc_bsdinfo) -> Bool {
        info.pbi_flags & UInt32(PROC_FLAG_CONTROLT) != 0 && info.pbi_pgid == info.pbi_pid
    }
}

public enum SimulatorControlFailure: Error, Equatable, Sendable {
    /// Xcode's command line tools are not installed.
    case toolMissing
    case timedOut
    case failed(status: Int32)
}

/// Shuts a simulator down the way Xcode does. `Sendable`: it runs off the main thread.
public protocol SimulatorControlling: Sendable {
    func shutdown(_ simulator: BootedSimulator) async throws(SimulatorControlFailure)
}

/// `xcrun simctl --set <set> shutdown <udid>` with a time limit. The set is always named: without it simctl looks
/// only in the standard set and does not find Previews or testing devices.
public struct DarwinSimulatorControl: SimulatorControlling {
    private let executable: String
    private let leadingArguments: [String]
    private let timeout: TimeInterval

    public init() { self.init(executable: "/usr/bin/xcrun", leadingArguments: ["simctl"], timeout: 30) }

    /// Tests point it at a stand-in tool; nothing else should.
    init(executable: String, leadingArguments: [String], timeout: TimeInterval) {
        self.executable = executable
        self.leadingArguments = leadingArguments
        self.timeout = timeout
    }

    public func shutdown(_ simulator: BootedSimulator) async throws(SimulatorControlFailure) {
        guard FileManager.default.isExecutableFile(atPath: executable) else { throw .toolMissing }
        let result: BoundedProcess.Result
        do {
            result = try await BoundedProcess.run(executable, leadingArguments + ["--set", simulator.deviceSetPath, "shutdown", simulator.udid],
                                                  timeout: timeout)
        } catch BoundedProcess.Failure.timedOut {
            throw .timedOut
        } catch {
            throw .failed(status: -1)
        }
        // simctl exits non-zero for a device that is already shut down; the caller checks launchd_sim instead.
        guard result.status == 0 else { throw .failed(status: result.status) }
    }
}

/// What happened to one process.
public enum ForgottenMemberOutcome: String, Equatable, Sendable {
    case stopped
    /// It had exited (or its PID belongs to another process now) before anything was sent.
    case alreadyGone
    /// Not ours to stop: another user's, Apple's, MacPocket or one of its ancestors.
    case refused
    /// Still there after SIGKILL, or a simulator that did not shut down in time.
    case stillRunning
}

public struct ForgottenStopReport: Equatable, Sendable {
    public struct Member: Equatable, Sendable {
        public let identity: ProcessIdentity
        public let outcome: ForgottenMemberOutcome
    }

    public enum Summary: Equatable, Sendable {
        /// Everything that could be stopped is gone, and at least one thing was stopped.
        case stopped
        /// Nothing was running any more.
        case alreadyGone
        /// Some of it is still running or was refused.
        case partial
        /// Nothing was stopped (the simulator tool failed, or every member was refused).
        case failed
    }

    public let members: [Member]
    public let simulatorFailure: SimulatorControlFailure?
    /// Refused as a whole: the live tree reaches a container VM or work held in memory, and the person did not see the
    /// warning that names the loss.
    public var needsConfirmation = false

    public var summary: Summary {
        if simulatorFailure != nil { return .failed }
        let outcomes = members.map(\.outcome)
        if outcomes.allSatisfy({ $0 == .alreadyGone }) { return .alreadyGone }
        let stopped = outcomes.contains(.stopped)
        if outcomes.contains(.stillRunning) || outcomes.contains(.refused) { return stopped ? .partial : .failed }
        return .stopped
    }
}

/// Ends a finding's work. Every process is checked again at the moment it is signalled, because a notification can
/// be acted on hours after it was made:
/// - the root must still have the start time the finding recorded, or its PID belongs to someone else now;
/// - the group is read again from the live table (descendants of the root plus recorded members that still have
///   their identity), and a child that claims to have started before its parent is a reused PID and is left alone;
/// - processes that are not the person's own, Apple's code, MacPocket and its ancestors are refused;
/// - SIGTERM goes to the leaves first and the root last, so a supervisor does not restart what was just stopped;
///   after `terminationGrace` whatever still has its identity gets SIGKILL.
/// A simulator is shut down with simctl; its daemons are never signalled. A stop the person did not confirm in the app
/// (an automatic one, or Stop in a notification) that would reach a container VM (Docker, OrbStack) or work held in
/// memory (a notebook kernel, a model server), recorded or found in the live tree, is refused as a whole. A `python`
/// or `java` whose arguments cannot be read then counts as such work.
public struct ForgottenStopper: Sendable {
    private let table: any ProcessTableReading
    private let signals: any ProcessSignaling & Sendable
    private let simulators: any SimulatorControlling
    private let arguments: any ProcessArgumentsReading
    private let ownPID: Int32
    private let userID: UInt32
    private let protectedPaths: [String]
    private let terminationGrace: Duration
    private let pollInterval: Duration
    private let simulatorGrace: Duration

    public init(table: any ProcessTableReading = DarwinProcessTable(),
                signals: any ProcessSignaling & Sendable = DarwinProcessSignaler(),
                simulators: any SimulatorControlling = DarwinSimulatorControl(),
                arguments: any ProcessArgumentsReading = DarwinProcessArguments(),
                ownPID: Int32 = getpid(), userID: UInt32 = getuid(), protectedPaths: [String],
                terminationGrace: Duration = .seconds(5), pollInterval: Duration = .milliseconds(100),
                simulatorGrace: Duration = .seconds(15)) {
        self.table = table
        self.signals = signals
        self.simulators = simulators
        self.arguments = arguments
        self.ownPID = ownPID
        self.userID = userID
        self.protectedPaths = protectedPaths
        self.terminationGrace = terminationGrace
        self.pollInterval = pollInterval
        self.simulatorGrace = simulatorGrace
    }

    /// - Parameter confirmed: the person confirmed this stop in the app after the warning that names what is lost. Only
    ///   such a stop may reach a container VM or work held in memory.
    public func stop(_ finding: ForgottenFinding, confirmed: Bool = true) async -> ForgottenStopReport {
        if let simulator = finding.simulator, simulator.launchdPID == finding.key.root.pid,
           finding.allowedActions.contains(.shutdownSimulator(udid: simulator.udid)) {
            return await shutdown(simulator, root: finding.key.root)
        }
        guard finding.allowedActions.contains(.stop) else {
            return ForgottenStopReport(members: [.init(identity: finding.key.root, outcome: .refused)], simulatorFailure: nil)
        }
        return await stopTree(finding, confirmed: confirmed)
    }

    // MARK: Simulators

    private func shutdown(_ simulator: BootedSimulator, root: ProcessIdentity) async -> ForgottenStopReport {
        guard isAlive(root) else {
            return ForgottenStopReport(members: [.init(identity: root, outcome: .alreadyGone)], simulatorFailure: nil)
        }
        do {
            try await simulators.shutdown(simulator)
        } catch {
            // simctl can fail because the device shut down on its own meanwhile.
            guard isAlive(root) else {
                return ForgottenStopReport(members: [.init(identity: root, outcome: .stopped)], simulatorFailure: nil)
            }
            return ForgottenStopReport(members: [.init(identity: root, outcome: .stillRunning)], simulatorFailure: error)
        }
        let gone = await waitUntilGone([root], within: simulatorGrace).isEmpty
        return ForgottenStopReport(members: [.init(identity: root, outcome: gone ? .stopped : .stillRunning)], simulatorFailure: nil)
    }

    // MARK: Process trees

    private func stopTree(_ finding: ForgottenFinding, confirmed: Bool) async -> ForgottenStopReport {
        let rows = table.rows()
        let live = Dictionary(rows.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        let shielded = shieldedPIDs(live)
        var results: [Int32: (ProcessIdentity, ForgottenMemberOutcome)] = [:]
        var targets: [(row: ProcessTableRow, depth: Int)] = []

        func consider(_ row: ProcessTableRow, depth: Int) {
            guard results[row.pid] == nil else { return }
            if isStoppable(row, shielded: shielded) {
                results[row.pid] = (row.identity, .stillRunning)
                targets.append((row, depth))
            } else {
                results[row.pid] = (row.identity, .refused)
            }
        }

        // The root and everything below it now, when the root is still the same process.
        if let root = live[finding.key.root.pid], !root.isZombie, root.identity == finding.key.root {
            consider(root, depth: 0)
            let recorded = Set(finding.members)
            for (row, depth) in descendants(of: root, in: rows, recorded: recorded) { consider(row, depth: depth) }
        }
        // Recorded members that still have their identity, also when they were left behind by a root that exited.
        for member in finding.members where results[member.pid] == nil {
            if let row = live[member.pid], !row.isZombie, row.identity == member {
                consider(row, depth: Int.max - 1)
            } else {
                results[member.pid] = (member, .alreadyGone)
            }
        }
        if results[finding.key.root.pid] == nil { results[finding.key.root.pid] = (finding.key.root, .alreadyGone) }
        let rootPID = finding.key.root.pid
        if !confirmed && (finding.needsExplicitConfirmation || targets.contains { needsConfirmation($0.row) }) {
            for target in targets { results[target.row.pid] = (target.row.identity, .refused) }
            var report = Self.report(results, rootPID: rootPID)
            report.needsConfirmation = true
            return report
        }

        // Leaves first, root last. Recorded orphans have no depth; they go before the root.
        let ordered = targets.sorted { ($0.depth == 0 ? 0 : 1, $0.depth) > ($1.depth == 0 ? 0 : 1, $1.depth) }.map(\.row)
        for row in ordered { signals.send(SIGTERM, to: row.stamp) }
        var survivors = await waitUntilGone(ordered.map(\.identity), within: terminationGrace)
        if !survivors.isEmpty {
            // The signaler checks the start time again, so a PID that changed hands is not killed.
            for identity in survivors { signals.send(SIGKILL, to: Self.stamp(identity)) }
            survivors = await waitUntilGone(survivors, within: .seconds(1))
        }
        let stillRunning = Set(survivors.map(\.pid))
        for row in ordered { results[row.pid] = (row.identity, stillRunning.contains(row.pid) ? .stillRunning : .stopped) }

        return Self.report(results, rootPID: rootPID)
    }

    private static func report(_ results: [Int32: (ProcessIdentity, ForgottenMemberOutcome)], rootPID: Int32) -> ForgottenStopReport {
        let members = results.sorted { ($0.key == rootPID ? 0 : 1, $0.key) < ($1.key == rootPID ? 0 : 1, $1.key) }
            .map { ForgottenStopReport.Member(identity: $0.value.0, outcome: $0.value.1) }
        return ForgottenStopReport(members: members, simulatorFailure: nil)
    }

    /// Descendants with their depth (1 = child). A child that started before its parent sits under a reused PID, and a
    /// place a person works in is theirs, not the work's (an app the finding did not record included): such a child
    /// and everything below it are skipped.
    private func descendants(of root: ProcessTableRow, in rows: [ProcessTableRow],
                             recorded: Set<ProcessIdentity>) -> [(ProcessTableRow, Int)] {
        let children = Dictionary(grouping: rows.filter { $0.pid != $0.parentPID && !$0.isZombie }, by: \.parentPID)
        var result: [(ProcessTableRow, Int)] = []
        var queue: [(ProcessTableRow, Int)] = [(root, 0)]
        var visited: Set<Int32> = [root.pid]
        while !queue.isEmpty {
            let (parent, depth) = queue.removeFirst()
            for child in children[parent.pid] ?? [] where visited.insert(child.pid).inserted {
                guard Self.started(child.identity, notBefore: parent.identity), !Self.isWorkplace(child),
                      recorded.contains(child.identity) || !Self.isAppBundle(child.identity.executablePath) else { continue }
                result.append((child, depth + 1))
                queue.append((child, depth + 1))
            }
        }
        return result
    }

    private func isStoppable(_ row: ProcessTableRow, shielded: Set<Int32>) -> Bool {
        let path = row.identity.executablePath
        return row.pid > 1 && !shielded.contains(row.pid)
            && row.identity.effectiveUserID == userID && row.identity.realUserID == userID && userID != 0
            && !path.isEmpty
            && !ForgottenGrouping.systemPrefixes.contains(where: path.hasPrefix)
            && !protectedPaths.contains(where: path.hasPrefix)
            && !ProcessMonitor.isSessionCritical(path)
            && !ForgottenGrouping.ownExecutables.contains(ForgottenGrouping.fileName(path))
            && !Self.isWorkplace(row)
    }

    /// A shell someone types in, a multiplexer, ssh, a test runner or a coding agent session: never stopped, whatever
    /// the finding recorded.
    private static func isWorkplace(_ row: ProcessTableRow) -> Bool {
        let path = row.identity.executablePath
        return ForgottenGrouping.workplaceName(of: path) != nil
            || (row.leadsTerminalJob && ForgottenGrouping.shells.contains(ForgottenGrouping.fileName(path)))
    }

    private static func isAppBundle(_ path: String) -> Bool { path.contains(".app/Contents/MacOS/") }

    /// A container VM or work held in memory, read again now: the finding may predate it (a kernel started since).
    /// Arguments that cannot be read count as such work, so an unconfirmed stop never guesses.
    private func needsConfirmation(_ row: ProcessTableRow) -> Bool {
        let path = row.identity.executablePath
        if ForgottenPreset.recognize(executablePath: path)?.needsExplicitConfirmation == true { return true }
        guard ForgottenPreset.needsArguments(executablePath: path) else { return false }
        guard let vector = arguments.arguments(of: row.pid) else { return true }
        return ForgottenPreset.recognize(arguments: vector)?.needsExplicitConfirmation == true
    }

    /// launchd, MacPocket and every ancestor of MacPocket: stopping one would take MacPocket (or the session) down.
    private func shieldedPIDs(_ live: [Int32: ProcessTableRow]) -> Set<Int32> {
        var shielded: Set<Int32> = [0, 1, ownPID]
        var current = live[ownPID]?.parentPID ?? 0
        while current > 1, shielded.insert(current).inserted {
            current = live[current]?.parentPID ?? 0
        }
        return shielded
    }

    /// Polls until every process is gone or the time is up; returns the ones still there.
    private func waitUntilGone(_ identities: [ProcessIdentity], within limit: Duration) async -> [ProcessIdentity] {
        var remaining = identities.filter(isAlive)
        let clock = ContinuousClock()
        let deadline = clock.now + limit
        while !remaining.isEmpty, clock.now < deadline {
            // Cancelled: report what is still there instead of spinning until the deadline.
            do { try await Task.sleep(for: pollInterval) } catch { break }
            remaining = remaining.filter(isAlive)
        }
        return remaining
    }

    private func isAlive(_ identity: ProcessIdentity) -> Bool {
        guard let row = table.row(of: identity.pid), !row.isZombie else { return false }
        return row.identity.startSeconds == identity.startSeconds && row.identity.startMicroseconds == identity.startMicroseconds
    }

    private static func started(_ child: ProcessIdentity, notBefore parent: ProcessIdentity) -> Bool {
        (child.startSeconds, child.startMicroseconds) >= (parent.startSeconds, parent.startMicroseconds)
    }

    private static func stamp(_ identity: ProcessIdentity) -> ProcessStamp {
        ProcessStamp(pid: identity.pid, startSeconds: identity.startSeconds, startMicroseconds: identity.startMicroseconds)
    }
}
