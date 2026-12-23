import Darwin
import Foundation

/// A process identified by PID, birth time and owner rather than PID alone.
public struct ProcessIdentity: Codable, Hashable, Sendable {
    public let pid: Int32
    public let startSeconds: UInt64
    public let startMicroseconds: UInt64
    public let effectiveUserID: UInt32
    public let realUserID: UInt32
    public let executablePath: String

    package init(pid: Int32, startSeconds: UInt64, startMicroseconds: UInt64, effectiveUserID: UInt32, realUserID: UInt32,
                 executablePath: String) {
        self.pid = pid
        self.startSeconds = startSeconds
        self.startMicroseconds = startMicroseconds
        self.effectiveUserID = effectiveUserID
        self.realUserID = realUserID
        self.executablePath = executablePath
    }
}

public struct ProcessEntry: Identifiable, Codable, Sendable, Equatable {
    public var id: Int32 { pid }
    public let pid: Int32
    public let name: String
    public let user: String
    public let state: String
    /// Percentage of one logical core over this monitor's sampling interval.
    /// A multithreaded process can exceed 100%. Check cpuSampleAvailable first.
    /// It includes `shortLivedCPUPercent`.
    public let cpuPercent: Double
    public let cpuSampleAvailable: Bool
    /// Resident size (RSS): leaves out compressed and swapped pages and counts shared pages in every process.
    public let residentBytes: UInt64
    public let memorySampleAvailable: Bool
    public let threadCount: Int32?
    public let parentPID: Int32
    /// Executable path only. Command-line arguments are not collected.
    public let command: String
    public let identity: ProcessIdentity
    public let canTerminate: Bool
    /// Physical footprint, the memory the kernel charges to the process (compressed and swapped pages included,
    /// shared framework pages not), as macOS reports app memory. Nil when it could not be read.
    public var footprintBytes: UInt64? = nil
    /// The part of `cpuPercent` used by processes this one started and waited for that exited before any sample could
    /// list them. Only `snapshotAccountingForCPU` finds it; nil when there is none.
    public var shortLivedCPUPercent: Double? = nil
    /// Some of those programs, the busiest first; empty when none was seen before it exited.
    public var shortLivedNames: [String]? = nil

    /// The memory shown and sorted by: the footprint, or the resident size when the footprint is unreadable.
    public var memoryBytes: UInt64 { footprintBytes ?? residentBytes }
    /// The row shows the resident size because the footprint could not be read.
    public var memoryIsResidentSize: Bool { memorySampleAvailable && footprintBytes == nil }
}

extension ProcessEntry {
    /// One row standing for several processes of an application: it keeps the lead process's identity (so
    /// terminating it goes through the usual identity re-check) and carries the totals of the group.
    public func standingForGroup(name: String, cpuPercent: Double, residentBytes: UInt64, footprintBytes: UInt64?,
                                 threadCount: Int32?, cpuSampleAvailable: Bool, memorySampleAvailable: Bool,
                                 shortLivedCPUPercent: Double? = nil, shortLivedNames: [String]? = nil) -> ProcessEntry {
        ProcessEntry(pid: pid, name: name, user: user, state: state, cpuPercent: cpuPercent,
                     cpuSampleAvailable: cpuSampleAvailable, residentBytes: residentBytes,
                     memorySampleAvailable: memorySampleAvailable, threadCount: threadCount, parentPID: parentPID,
                     command: command, identity: identity, canTerminate: canTerminate, footprintBytes: footprintBytes,
                     shortLivedCPUPercent: shortLivedCPUPercent, shortLivedNames: shortLivedNames)
    }

    /// The same process with its CPU replaced.
    func withCPU(percent: Double, available: Bool, shortLived: Double? = nil, shortLivedNames: [String]? = nil) -> ProcessEntry {
        ProcessEntry(pid: pid, name: name, user: user, state: state, cpuPercent: percent, cpuSampleAvailable: available,
                     residentBytes: residentBytes, memorySampleAvailable: memorySampleAvailable, threadCount: threadCount,
                     parentPID: parentPID, command: command, identity: identity, canTerminate: canTerminate,
                     footprintBytes: footprintBytes, shortLivedCPUPercent: shortLived, shortLivedNames: shortLivedNames)
    }
}

public struct ProcessSnapshot: Codable, Sendable {
    public let capturedAt: Date
    public internal(set) var processes: [ProcessEntry]
    public let listedProcessCount: Int
    /// Entries may become unreadable because they exited or access was denied.
    public internal(set) var unreadableProcessCount: Int
    /// Processes of other users (root and the `_` service accounts), listed only by `snapshotAccountingForCPU`: their
    /// memory and threads cannot be read and they cannot be ended. Kept apart from `processes`, which every other
    /// reader takes to be the user's own.
    public var otherUserProcesses: [ProcessEntry] = []
    /// The share of the Mac's CPU (0-100) that no listed process accounts for; see `ProcessCPUResidual`.
    public var unattributedCPUPercent: Double? = nil
}

/// What a process is to the person: an application they run, their own background process, or the system's
/// (owned by root or another account).
public enum ProcessKind: Sendable, Equatable {
    case application, background, system

    public static func of(_ entry: ProcessEntry, isApplication: Bool, userID: UInt32) -> ProcessKind {
        if entry.identity.effectiveUserID != userID { return .system }
        return isApplication ? .application : .background
    }
}

public enum ProcessMonitorError: Error, LocalizedError, Equatable, Sendable {
    case enumerationFailed(Int32)
    case protectedProcess(Int32)
    case processNotObserved(Int32)
    case differentUser(Int32)
    case identityChanged(Int32)
    case identityUnavailable(Int32)
    case notRunning(Int32)
    case signalFailed(pid: Int32, code: Int32)
    case quitRequestFailed(Int32)

    public var errorDescription: String? {
        switch self {
        case .enumerationFailed(let code):
            return String(localized: "Süreç listesi okunamadı (\(code)).")
        case .protectedProcess(let pid):
            return String(localized: "Korunan süreç sonlandırılamaz (PID \(String(pid))).")
        case .processNotObserved(let pid):
            return String(localized: "Süreç bu izleyicide seçilmeden sonlandırılamaz (PID \(String(pid))).")
        case .differentUser(let pid):
            return String(localized: "Başka kullanıcıya ait süreç sonlandırılamaz (PID \(String(pid))).")
        case .identityChanged(let pid):
            return String(localized: "Süreç kimliği değişti; listeyi yenileyip yeniden seçin (PID \(String(pid))).")
        case .identityUnavailable(let pid):
            return String(localized: "Süreç kimliği doğrulanamadı (PID \(String(pid))).")
        case .notRunning(let pid):
            return String(localized: "Süreç artık çalışmıyor (PID \(String(pid))).")
        case .signalFailed(let pid, let code):
            return String(localized: "Sonlandırma isteği gönderilemedi (PID \(String(pid)), hata \(String(code))).")
        case .quitRequestFailed(let pid):
            return String(localized: "Uygulamaya çıkış isteği gönderilemedi (PID \(String(pid))).")
        }
    }
}

/// How a termination the person asked for reaches the process.
public enum ProcessTerminationRoute: Equatable, Sendable {
    /// Ask the application to quit, as the Dock's Quit does: it can offer to save its documents first.
    case quitRequest
    case signal(Int32)

    /// Force always sends SIGKILL; otherwise an application is asked to quit and any other process gets SIGTERM.
    public static func choose(force: Bool, isApplication: Bool) -> ProcessTerminationRoute {
        if force { return .signal(SIGKILL) }
        return isApplication ? .quitRequest : .signal(SIGTERM)
    }
}

/// Read-only libproc sampling, with explicit user-owned process termination.
///
/// `terminate(entry:)` is the selection-preserving API for a UI. `terminate(pid:)`
/// uses the identity in this actor's latest snapshot. Neither launches a shell.
/// Darwin's PID-based kill call cannot atomically bind a signal to a start time:
/// immediate identity revalidation narrows, but cannot eliminate, that race.
public actor ProcessMonitor {
    private struct CPUObservation {
        let identity: ProcessIdentity
        let counterTicks: UInt64
        let sampledAtTicks: UInt64
    }

    private var previousCPU: [Int32: CPUObservation] = [:]
    private let timebase: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }()
    private var observed: [Int32: ProcessEntry] = [:]
    /// A process's executable and whether it is session-critical do not change while it lives (same pid and
    /// start time), and reading them was most of each snapshot's cost. Termination re-reads both anyway.
    private var executables: [Int32: CachedExecutable] = [:]

    /// The path is read on every sample (about 1 ms for 800 processes): `exec` keeps the pid and the start time,
    /// so only the path itself shows that a shell became another program. What is derived from it is kept.
    private struct CachedExecutable {
        let startSeconds: UInt64, startMicroseconds: UInt64
        let path: String
        let sessionCritical: Bool
    }
    private var userNames: [UInt32: String] = [:]
    private let protectedPIDs: Set<Int32>

    /// What the next `snapshotAccountingForCPU` measures from.
    private struct AccountingBaseline {
        /// When the process table was read, on the sampling clock.
        let readAt: UInt64
        /// The start time of every process in it: one that is missing here started later.
        let started: [Int32: timeval]
        var records: [Int32: ProcessCPURecord]
        var owed: [Int32: Double]
        var names: [Int32: [String]]
        /// Whether that sample had a baseline itself. The first one knows no system process's use yet, so its remainder
        /// would blame the kernel for it.
        let measured: Bool
    }
    private var accounting: AccountingBaseline?
    /// The other users' rows of the last accounted sample, repeated by one that comes too soon after it.
    private var lastOtherUsers: [Int32: ProcessEntry] = [:]
    private let cpuTimeReader: ProcessCPUTimeReader

    private let maximumSampleGap: Double
    /// Mach ticks, the unit of the task CPU counters; tests drive it.
    private let clock: @Sendable () -> UInt64

    public init() { self.init(maximumSampleGap: Self.maximumSampleGapSeconds) }

    /// - Parameter maximumSampleGap: seconds after which a CPU baseline is discarded. A sampler with a longer
    ///   cadence than the process list (the forgotten-processes guard) needs a longer one; tests shorten it.
    public init(maximumSampleGap: Double) { self.init(maximumSampleGap: maximumSampleGap, clock: mach_absolute_time) }

    init(maximumSampleGap: Double, clock: @escaping @Sendable () -> UInt64, cpuTimeReader: ProcessCPUTimeReader = ProcessCPUTimeReader()) {
        self.cpuTimeReader = cpuTimeReader
        self.maximumSampleGap = maximumSampleGap
        self.clock = clock
        var ancestors: Set<Int32> = [0, 1, getpid()]
        var next = getppid()
        while next > 1 && ancestors.insert(next).inserted {
            guard let info = Self.readBSD(pid: next) else { break }
            next = Int32(bitPattern: info.pbi_ppid)
        }
        protectedPIDs = ancestors
    }

    /// The user's own processes, each with the CPU it used itself since the last snapshot.
    public func snapshot() throws -> ProcessSnapshot {
        // The next accounted sample must not measure from before this one: its interval would be longer than the header's.
        accounting = nil
        return try sample(pids: try Self.listPIDs(), usage: [:]).snapshot
    }

    /// Every process, with the Mac's CPU use accounted for: processes that started since the last sample count from
    /// their start, other users' processes are measured through `ps`, and what short-lived processes used is added to the
    /// process that started them. For the surfaces that show who uses the CPU, while they are visible.
    /// - Parameter systemCPUPercent: the Mac's total over the same interval, 0-100; without it nothing is attributed.
    public func snapshotAccountingForCPU(systemCPUPercent: Double?) async throws -> ProcessSnapshot {
        let started = clock()
        let repeats = accounting.map { Self.isTooSoon(previousClock: $0.readAt, currentClock: started, timebase: timebase) } ?? false
        let otherUserSeconds = repeats ? nil : await cpuTimeReader.read()
        // `ps` reads the processes one after the other: halfway through on average.
        let otherUsersReadAt = started + (clock() &- started) / 2

        // In this order a child waited for in the middle is never both listed and part of its parent's child time.
        let pids = try Self.listPIDs()
        let usage = Dictionary(uniqueKeysWithValues: pids.compactMap { pid in Self.usage(pid: pid).map { (pid, $0) } })
        let readAt = clock()
        let table = Self.processTable()
        guard !table.isEmpty else {
            // Nothing says which processes are new or gone.
            accounting = nil
            return try sample(pids: pids, usage: usage).snapshot
        }
        let (own, readings) = try sample(pids: table.keys.filter { $0 > 0 }.sorted(), usage: usage)
        var snapshot = own.listing(otherUsers: otherUserEntries(table))
        if let last = accounting, Self.isTooSoon(previousClock: last.readAt, currentClock: readAt, timebase: timebase) {
            // The baseline stays and the last percentages are repeated, as `sample` did for the user's own processes.
            snapshot.otherUserProcesses = snapshot.otherUserProcesses.map { entry in
                guard let known = lastOtherUsers[entry.pid], known.identity == entry.identity else { return entry }
                return entry.withCPU(percent: known.cpuPercent, available: known.cpuSampleAvailable)
            }
        } else {
            let baseline = accounting.flatMap {
                Self.isStale(previousClock: $0.readAt, currentClock: readAt, maximumSeconds: maximumSampleGap, timebase: timebase) ? nil : $0
            }
            let records = records(of: snapshot, readings: readings, otherUserSeconds: otherUserSeconds, otherUsersReadAt: otherUsersReadAt,
                                  table: table, baseline: baseline)
            var settlement = ShortLivedCPU.Settlement(records: records)
            if let baseline {
                settlement = account(for: &snapshot, records: records, table: table, since: baseline, readAt: readAt,
                                          systemCPUPercent: systemCPUPercent)
                observed = Dictionary(uniqueKeysWithValues: snapshot.processes.map { ($0.pid, $0) })
            }
            accounting = AccountingBaseline(readAt: readAt, started: table.mapValues(\.kp_proc.p_starttime), records: settlement.records,
                                            owed: settlement.owed, names: settlement.namesByParent,
                                            measured: baseline != nil)
            lastOtherUsers = Dictionary(uniqueKeysWithValues: snapshot.otherUserProcesses.map { ($0.pid, $0) })
        }
        guard accounting?.measured == true else { return snapshot }
        snapshot.unattributedCPUPercent = ProcessCPUResidual.wholeMacPercent(
            systemTotal: systemCPUPercent, processes: snapshot.processes + snapshot.otherUserProcesses, logicalCPUCount: Self.coreCount)
        return snapshot
    }

    /// The counters of every process in the table that could be read.
    private func records(of snapshot: ProcessSnapshot, readings: [Int32: CPUReading], otherUserSeconds: [Int32: Double]?,
                         otherUsersReadAt: UInt64, table: [Int32: kinfo_proc], baseline: AccountingBaseline?) -> [Int32: ProcessCPURecord] {
        var records: [Int32: ProcessCPURecord] = [:]
        for entry in snapshot.processes {
            guard let reading = readings[entry.pid] else { continue }
            records[entry.pid] = record(entry, cpuSeconds: seconds(reading.cpuTicks), reapedSeconds: seconds(reading.reapedTicks),
                                        sampledAt: reading.sampledAt)
        }
        for entry in snapshot.otherUserProcesses {
            guard let cpuSeconds = otherUserSeconds?[entry.pid] else { continue }
            // A PID that changed hands since the last sample may have done so after `ps` read it.
            if let start = baseline?.started[entry.pid], !Self.isStart(start, entry.identity.startSeconds, entry.identity.startMicroseconds) {
                continue
            }
            records[entry.pid] = record(entry, cpuSeconds: cpuSeconds, reapedSeconds: nil, sampledAt: otherUsersReadAt)
        }
        // Still in the table but not readable now: it exited and its parent has not waited for it, or `ps` failed.
        for (pid, old) in baseline?.records ?? [:] where records[pid] == nil {
            guard let info = table[pid], Self.isStart(info.kp_proc.p_starttime, old.startSeconds, old.startMicroseconds) else { continue }
            records[pid] = old
        }
        return records
    }

    /// Fills in the CPU of `snapshot`'s rows, measured since `baseline`. Returns what the next sample measures from.
    private func account(for snapshot: inout ProcessSnapshot, records: [Int32: ProcessCPURecord], table: [Int32: kinfo_proc],
                         since baseline: AccountingBaseline, readAt: UInt64,
                         systemCPUPercent: Double?) -> ShortLivedCPU.Settlement {
        let startedSince = Set(table.filter { pid, info in
            let start = info.kp_proc.p_starttime
            return baseline.started[pid].map { $0.tv_sec != start.tv_sec || $0.tv_usec != start.tv_usec } ?? true
        }.keys)
        let intervalStart = seconds(baseline.readAt), interval = seconds(readAt) - intervalStart
        func measured(_ entry: ProcessEntry) -> ProcessEntry {
            let percent = records[entry.pid].flatMap { record in
                ShortLivedCPU.perCorePercent(of: record, since: baseline.records[entry.pid].flatMap { $0.isSameProcess(as: record) ? $0 : nil },
                                             startedSince: startedSince.contains(entry.pid), intervalStart: intervalStart)
            }
            return entry.withCPU(percent: percent ?? 0, available: percent != nil)
        }
        var own = snapshot.processes.map(measured)
        let others = snapshot.otherUserProcesses.map(measured)
        let settlement = ShortLivedCPU.settle(previous: baseline.records, current: records, startedSince: startedSince, owed: baseline.owed,
                                              names: baseline.names,
                                              capacitySeconds: interval * Double(Self.coreCount))
        if let systemCPUPercent {
            let gap = systemCPUPercent * Double(Self.coreCount) - (own + others).reduce(0) { $0 + $1.cpuPercent }
            let shares = ShortLivedCPU.share(settlement.secondsByParent.mapValues { $0 / interval * 100 }, within: gap)
            own = own.map { entry in
                guard let share = shares[entry.pid] else { return entry }
                return entry.withCPU(percent: entry.cpuPercent + share, available: true, shortLived: share,
                                     shortLivedNames: settlement.namesByParent[entry.pid])
            }
        }
        snapshot.processes = own
        snapshot.otherUserProcesses = others
        return settlement
    }

    private static let coreCount = max(1, ProcessInfo.processInfo.activeProcessorCount)

    private func seconds(_ ticks: UInt64) -> Double {
        Double(ticks) * Double(timebase.numer) / Double(max(1, timebase.denom)) / 1_000_000_000
    }

    private func record(_ entry: ProcessEntry, cpuSeconds: Double, reapedSeconds: Double?, sampledAt: UInt64) -> ProcessCPURecord {
        ProcessCPURecord(name: entry.name, parentPID: entry.parentPID, startSeconds: entry.identity.startSeconds,
                         startMicroseconds: entry.identity.startMicroseconds, cpuSeconds: cpuSeconds, reapedSeconds: reapedSeconds ?? 0,
                         reapedIsMeasured: reapedSeconds != nil, sampledAt: seconds(sampledAt))
    }

    /// The counters `snapshotAccountingForCPU` works with, in Mach ticks.
    private struct CPUReading {
        let cpuTicks: UInt64
        let reapedTicks: UInt64
        let sampledAt: UInt64
    }

    /// - Parameter usage: what was already read for a PID; a missing one is read here.
    private func sample(pids: [Int32], usage: [Int32: ProcessUsage]) throws -> (snapshot: ProcessSnapshot, readings: [Int32: CPUReading]) {
        var entries: [ProcessEntry] = []
        var freshCPU: [Int32: CPUObservation] = [:]
        var freshExecutables: [Int32: CachedExecutable] = [:]
        var unreadableCount = 0
        var readings: [Int32: CPUReading] = [:]
        entries.reserveCapacity(pids.count)

        for pid in pids where pid > 0 {
            var task = proc_taskallinfo()
            let taskSize = Int32(MemoryLayout<proc_taskallinfo>.size)
            let bytes = proc_pidinfo(pid, PROC_PIDTASKALLINFO, 0, &task, taskSize)
            let hasTask = bytes == taskSize
            guard let bsd = hasTask ? task.pbsd : Self.readBSD(pid: pid) else {
                unreadableCount += 1
                continue
            }
            let sampledAt = clock()
            let path = Self.executablePath(pid: pid)
            let cached: CachedExecutable
            if let known = executables[pid], known.startSeconds == bsd.pbi_start_tvsec,
               known.startMicroseconds == bsd.pbi_start_tvusec, known.path == path {
                cached = known
            } else {
                cached = CachedExecutable(startSeconds: bsd.pbi_start_tvsec, startMicroseconds: bsd.pbi_start_tvusec,
                                          path: path, sessionCritical: !path.isEmpty && Self.isSessionCritical(path))
            }
            freshExecutables[pid] = cached
            let executable = cached.path
            let identity = Self.identity(pid: pid, info: bsd, executablePath: executable)
            let name = Self.displayName(kernelName: Self.name(info: bsd), executablePath: executable, pid: pid)

            var cpuPercent = 0.0
            var cpuAvailable = false
            var shortLived: (percent: Double, names: [String]?)?
            let processUsage = hasTask ? usage[pid] ?? Self.usage(pid: pid) : nil
            if hasTask {
                let sum = task.ptinfo.pti_total_user.addingReportingOverflow(task.ptinfo.pti_total_system)
                if !sum.overflow {
                    readings[pid] = CPUReading(cpuTicks: sum.partialValue, reapedTicks: processUsage?.reapedTicks ?? 0, sampledAt: sampledAt)
                    let previous = previousCPU[pid].flatMap { $0.identity == identity ? $0 : nil }
                    if let previous, Self.isTooSoon(previousClock: previous.sampledAtTicks, currentClock: sampledAt,
                                                    timebase: timebase) {
                        // The baseline stays, so the next sample measures a whole interval from it.
                        let last = observed[pid].flatMap { $0.identity == identity ? $0 : nil }
                        cpuPercent = last?.cpuPercent ?? 0
                        cpuAvailable = last?.cpuSampleAvailable ?? false
                        shortLived = last?.shortLivedCPUPercent.map { ($0, last?.shortLivedNames) }
                        freshCPU[pid] = previous
                    } else {
                        if let previous,
                           !Self.isStale(previousClock: previous.sampledAtTicks, currentClock: sampledAt,
                                         maximumSeconds: maximumSampleGap, timebase: timebase),
                           let measured = Self.cpuPercentage(
                            previousCounter: previous.counterTicks,
                            currentCounter: sum.partialValue,
                            previousClock: previous.sampledAtTicks,
                            currentClock: sampledAt
                           ) {
                            cpuPercent = measured
                            cpuAvailable = true
                        }
                        freshCPU[pid] = CPUObservation(
                            identity: identity, counterTicks: sum.partialValue, sampledAtTicks: sampledAt
                        )
                    }
                }
            }

            let eligible = !protectedPIDs.contains(pid)
                && bsd.pbi_uid == getuid() && bsd.pbi_ruid == getuid()
                && (bsd.pbi_flags & UInt32(PROC_FLAG_SYSTEM)) == 0
                && bsd.pbi_status != UInt32(SZOMB)
                && !executable.isEmpty
                && !cached.sessionCritical
            entries.append(ProcessEntry(
                pid: pid, name: name, user: userName(uid: bsd.pbi_uid),
                state: Self.stateName(bsd.pbi_status),
                cpuPercent: cpuPercent, cpuSampleAvailable: cpuAvailable,
                residentBytes: hasTask ? task.ptinfo.pti_resident_size : 0,
                memorySampleAvailable: hasTask,
                threadCount: hasTask ? task.ptinfo.pti_threadnum : nil,
                parentPID: Int32(bitPattern: bsd.pbi_ppid),
                command: executable, identity: identity, canTerminate: eligible,
                footprintBytes: processUsage?.footprintBytes,
                shortLivedCPUPercent: shortLived?.percent, shortLivedNames: shortLived?.names
            ))
        }

        previousCPU = freshCPU
        // Only live processes are kept, so a reused pid never inherits a dead process's path.
        executables = freshExecutables
        observed = Dictionary(uniqueKeysWithValues: entries.map { ($0.pid, $0) })
        let snapshot = ProcessSnapshot(
            capturedAt: Date(), processes: entries.sorted { $0.pid < $1.pid },
            listedProcessCount: pids.count, unreadableProcessCount: unreadableCount
        )
        return (snapshot, readings)
    }

    /// Rows for the processes of other users, from the kernel's process table (`KERN_PROC_ALL`, readable
    /// without privileges): name, owner, parent and start time. Their executable path is readable for most of them.
    /// One the caller could read itself (a helper running as another user the kernel lets it inspect) is already listed.
    private func otherUserEntries(_ table: [Int32: kinfo_proc]) -> [ProcessEntry] {
        let userID = getuid()
        return table.sorted { $0.key < $1.key }.compactMap { pid, info -> ProcessEntry? in
            guard pid > 0, observed[pid] == nil, info.kp_eproc.e_ucred.cr_uid != userID, info.kp_proc.p_stat != CChar(SZOMB) else { return nil }
            let start = info.kp_proc.p_starttime
            let startSeconds = UInt64(max(0, start.tv_sec)), startMicroseconds = UInt64(max(0, start.tv_usec))
            let path = Self.executablePath(pid: pid)
            let owner = info.kp_eproc.e_ucred.cr_uid
            let identity = ProcessIdentity(pid: pid, startSeconds: startSeconds, startMicroseconds: startMicroseconds,
                                           effectiveUserID: owner, realUserID: info.kp_eproc.e_pcred.p_ruid, executablePath: path)
            var comm = info.kp_proc.p_comm
            let kernelName = withUnsafeBytes(of: &comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            return ProcessEntry(
                pid: pid, name: Self.displayName(kernelName: kernelName, executablePath: path, pid: pid, capacity: Self.processTableNameCapacity),
                user: userName(uid: owner), state: Self.stateName(UInt32(info.kp_proc.p_stat)),
                cpuPercent: 0, cpuSampleAvailable: false, residentBytes: 0, memorySampleAvailable: false, threadCount: nil,
                parentPID: info.kp_eproc.e_ppid, command: path, identity: identity, canTerminate: false)
        }
    }

    private static func isStart(_ start: timeval, _ seconds: UInt64, _ microseconds: UInt64) -> Bool {
        UInt64(max(0, start.tv_sec)) == seconds && UInt64(max(0, start.tv_usec)) == microseconds
    }

    /// Every process in the kernel's table, by PID. Empty when the table cannot be read.
    static func processTable() -> [Int32: kinfo_proc] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL]
        for _ in 0..<3 {
            var size = 0
            guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 0 else { return [:] }
            // Room for processes started between the two calls.
            var capacity = size / MemoryLayout<kinfo_proc>.stride + 64
            var buffer = [kinfo_proc](repeating: kinfo_proc(), count: capacity)
            size = capacity * MemoryLayout<kinfo_proc>.stride
            let result = buffer.withUnsafeMutableBytes { sysctl(&mib, 3, $0.baseAddress, &size, nil, 0) }
            if result != 0 { if errno == ENOMEM { continue } else { return [:] } }
            capacity = size / MemoryLayout<kinfo_proc>.stride
            return Dictionary(buffer.prefix(capacity).map { ($0.kp_proc.p_pid, $0) }, uniquingKeysWith: { first, _ in first })
        }
        return [:]
    }

    /// Sends SIGTERM by default. Force termination requires `force: true`.
    public func terminate(pid: Int32, force: Bool = false) throws {
        guard !protectedPIDs.contains(pid), pid > 1 else {
            throw ProcessMonitorError.protectedProcess(pid)
        }
        guard let entry = observed[pid] else {
            throw ProcessMonitorError.processNotObserved(pid)
        }
        try terminate(entry: entry, force: force)
    }

    /// Revalidates the selected process identity, ownership and executable.
    public func terminate(entry: ProcessEntry, force: Bool = false) throws {
        let pid = entry.pid
        try validateTermination(of: entry)
        guard kill(pid, force ? SIGKILL : SIGTERM) == 0 else {
            throw ProcessMonitorError.signalFailed(pid: pid, code: errno)
        }
        // A process may ignore SIGTERM; keep it observed so "force" stays possible until the
        // next snapshot shows it gone. SIGKILL cannot be ignored.
        if force {
            observed.removeValue(forKey: pid)
            previousCPU.removeValue(forKey: pid)
        }
    }

    /// Asks an application to quit the way the Dock's Quit does, after the same checks as `terminate(entry:)`.
    /// The application can then ask to save its documents, which SIGTERM never lets it do. `quit` delivers the
    /// request (AppKit's `NSRunningApplication.terminate()` in the app) and returns false when it could not be sent.
    public func requestQuit(entry: ProcessEntry, quit: @Sendable (Int32) async -> Bool) async throws {
        try validateTermination(of: entry)
        guard await quit(entry.pid) else { throw ProcessMonitorError.quitRequestFailed(entry.pid) }
    }

    /// The checks every termination path runs right before it acts: the selection is still the same process,
    /// owned by this user, and not one the session depends on.
    private func validateTermination(of entry: ProcessEntry) throws {
        let pid = entry.pid
        guard pid > 1 && !protectedPIDs.contains(pid) else {
            throw ProcessMonitorError.protectedProcess(pid)
        }
        guard let last = observed[pid] else {
            throw ProcessMonitorError.processNotObserved(pid)
        }
        guard last.identity == entry.identity else {
            throw ProcessMonitorError.identityChanged(pid)
        }
        guard entry.identity.effectiveUserID == getuid(), entry.identity.realUserID == getuid() else {
            throw ProcessMonitorError.differentUser(pid)
        }
        guard let current = Self.readBSD(pid: pid) else {
            throw ProcessMonitorError.notRunning(pid)
        }
        guard current.pbi_uid == getuid(), current.pbi_ruid == getuid() else {
            throw ProcessMonitorError.differentUser(pid)
        }
        guard (current.pbi_flags & UInt32(PROC_FLAG_SYSTEM)) == 0,
              current.pbi_status != UInt32(SZOMB) else {
            throw ProcessMonitorError.protectedProcess(pid)
        }
        let executable = Self.executablePath(pid: pid)
        guard !executable.isEmpty else {
            throw ProcessMonitorError.identityUnavailable(pid)
        }
        guard !Self.isSessionCritical(executable) else {
            throw ProcessMonitorError.protectedProcess(pid)
        }
        guard Self.identity(pid: pid, info: current, executablePath: executable) == entry.identity else {
            throw ProcessMonitorError.identityChanged(pid)
        }
    }

    /// User-owned processes whose termination logs the user out or breaks the session.
    /// OS daemons and agents are never a cleanup target. Apps in /System/Applications (Mail, Music…)
    /// and relaunching shells like Finder/Dock stay terminable, as in Activity Monitor.
    package static func isSessionCritical(_ executable: String) -> Bool {
        let systemRoots = ["/System/Library/PrivateFrameworks/", "/System/Library/Frameworks/",
                           "/usr/libexec/", "/usr/sbin/", "/sbin/"]
        if systemRoots.contains(where: executable.hasPrefix) { return true }
        let critical: Set<String> = ["loginwindow", "launchd", "WindowServer", "SystemUIServer", "ControlCenter",
                                     "cfprefsd", "distnoted", "UserEventAgent", "secd", "trustd"]
        return critical.contains(URL(fileURLWithPath: executable, isDirectory: false).lastPathComponent)
    }

    /// The longest gap between two samples that still gives a meaningful CPU percentage. Processes are only
    /// sampled while a surface that shows them is open, and the longest refresh interval a person can choose is
    /// 10 s; after three times that, the counters describe a stretch no one was watching and their average over
    /// it says nothing about now.
    static let maximumSampleGapSeconds = 30.0

    /// True when `currentClock` is more than `maximumSeconds` after `previousClock`. A clock that did not move
    /// forward is not stale; `cpuPercentage` rejects it on its own.
    static func isStale(previousClock: UInt64, currentClock: UInt64, maximumSeconds: Double, timebase: mach_timebase_info_data_t) -> Bool {
        guard currentClock > previousClock, timebase.denom > 0 else { return false }
        let nanoseconds = Double(currentClock - previousClock) * Double(timebase.numer) / Double(timebase.denom)
        return nanoseconds > maximumSeconds * 1_000_000_000
    }

    /// True when `currentClock` is less than `SampleInterval.minimum` after `previousClock`: the counters of so short
    /// a window give wild percentages, so the baseline is kept and the last percentage repeated, as the system
    /// CPU sampler does. A clock that went back is not too soon; `cpuPercentage` rejects it and the baseline restarts.
    static func isTooSoon(previousClock: UInt64, currentClock: UInt64, timebase: mach_timebase_info_data_t) -> Bool {
        guard currentClock >= previousClock, timebase.denom > 0 else { return false }
        let nanoseconds = Double(currentClock - previousClock) * Double(timebase.numer) / Double(timebase.denom)
        return nanoseconds < SampleInterval.minimum * 1_000_000_000
    }

    // Task CPU counters and mach_absolute_time both use native Mach ticks.
    // Taking their ratio avoids treating Apple Silicon ticks as nanoseconds.
    static func cpuPercentage(
        previousCounter: UInt64, currentCounter: UInt64,
        previousClock: UInt64, currentClock: UInt64
    ) -> Double? {
        guard currentClock > previousClock, currentCounter >= previousCounter else { return nil }
        let value = Double(currentCounter - previousCounter)
            / Double(currentClock - previousClock) * 100
        return value.isFinite ? value : nil
    }

    package static func listPIDs() throws -> [Int32] {
        let estimated = proc_listallpids(nil, 0)
        guard estimated > 0 else { throw ProcessMonitorError.enumerationFailed(errno) }
        var capacity = max(1024, Int(estimated) + 256)
        for _ in 0..<4 {
            var buffer = [Int32](repeating: 0, count: capacity)
            let count = buffer.withUnsafeMutableBytes {
                proc_listallpids($0.baseAddress, Int32($0.count))
            }
            guard count >= 0 else { throw ProcessMonitorError.enumerationFailed(errno) }
            if Int(count) < capacity {
                return Array(Set(buffer.prefix(Int(count)).filter { $0 > 0 })).sorted()
            }
            capacity *= 2
        }
        throw ProcessMonitorError.enumerationFailed(EOVERFLOW)
    }

    /// Whether the process `identity` names still runs: its PID is live, not a zombie, and started at the same time.
    public static func isRunning(_ identity: ProcessIdentity) -> Bool {
        guard let info = readBSD(pid: identity.pid), info.pbi_status != UInt32(SZOMB) else { return false }
        return info.pbi_start_tvsec == identity.startSeconds && info.pbi_start_tvusec == identity.startMicroseconds
    }

    /// A process's start time, to tell whether its PID changed hands; nil when it is gone.
    public static func startTime(of pid: Int32) -> (seconds: UInt64, microseconds: UInt64)? {
        readBSD(pid: pid).map { ($0.pbi_start_tvsec, $0.pbi_start_tvusec) }
    }

    /// Whether the process is stopped by a signal (SIGSTOP or a job-control stop); false when it is gone.
    public static func isStopped(pid: Int32) -> Bool {
        readBSD(pid: pid)?.pbi_status == UInt32(SSTOP)
    }

    package static func readBSD(pid: Int32) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size ? info : nil
    }

    struct ProcessUsage {
        /// `ri_phys_footprint`
        let footprintBytes: UInt64
        /// CPU time of the children the process has waited for, and of theirs, in Mach ticks.
        let reapedTicks: UInt64
    }

    static func physicalFootprint(pid: Int32) -> UInt64? { usage(pid: pid)?.footprintBytes }

    /// Readable for the same processes as their task info (the user's own).
    static func usage(pid: Int32) -> ProcessUsage? {
        var usage = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &usage) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        guard result == 0 else { return nil }
        return ProcessUsage(footprintBytes: usage.ri_phys_footprint, reapedTicks: usage.ri_child_user_time &+ usage.ri_child_system_time)
    }

    package static func executablePath(pid: Int32) -> String {
        // PROC_PIDPATHINFO_MAXSIZE is (4 * MAXPATHLEN), a C macro Swift cannot import.
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let size = UInt32(buffer.count)
        guard proc_pidpath(pid, &buffer, size) > 0 else { return "" }
        return buffer.withUnsafeBytes { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
    }

    private static func identity(pid: Int32, info: proc_bsdinfo, executablePath: String) -> ProcessIdentity {
        ProcessIdentity(
            pid: pid, startSeconds: info.pbi_start_tvsec,
            startMicroseconds: info.pbi_start_tvusec,
            effectiveUserID: info.pbi_uid, realUserID: info.pbi_ruid,
            executablePath: executablePath
        )
    }

    /// The kernel keeps at most 31 bytes of a name (`pbi_name` is 2 × MAXCOMLEN), so
    /// "com.apple.Virtualization.VirtualMachine" arrives as "com.apple.Virtualization.Virtua". A clipped name is
    /// replaced by the executable's file name when that begins with it.
    static func displayName(kernelName: String, executablePath: String, pid: Int32, capacity: Int = kernelNameCapacity) -> String {
        // `isDirectory: false` keeps the URL from asking the file system, which this would otherwise do for every
        // process on every sample.
        let fileName = executablePath.isEmpty ? "" : URL(fileURLWithPath: executablePath, isDirectory: false).lastPathComponent
        if kernelName.isEmpty { return fileName.isEmpty ? "PID \(pid)" : fileName }
        let clipped = kernelName.utf8.count >= capacity
        return clipped && fileName.count > kernelName.count && fileName.hasPrefix(kernelName) ? fileName : kernelName
    }

    /// Bytes `pbi_name` can hold before its terminating zero.
    static let kernelNameCapacity = 2 * Int(MAXCOMLEN) - 1
    /// Bytes the process table's `p_comm` keeps.
    static let processTableNameCapacity = Int(MAXCOMLEN)

    private static func name(info: proc_bsdinfo) -> String {
        var copy = info
        let preferred = withUnsafeBytes(of: &copy.pbi_name) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
        return preferred.isEmpty ? withUnsafeBytes(of: &copy.pbi_comm) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        } : preferred
    }

    private static func stateName(_ state: UInt32) -> String {
        switch state {
        case UInt32(SIDL): return "starting"
        case UInt32(SRUN): return "running"
        case UInt32(SSLEEP): return "sleeping"
        case UInt32(SSTOP): return "stopped"
        case UInt32(SZOMB): return "zombie"
        default: return "unknown"
        }
    }

    private func userName(uid: UInt32) -> String {
        if let name = userNames[uid] { return name }
        var record = passwd()
        var result: UnsafeMutablePointer<passwd>?
        var buffer = [CChar](repeating: 0, count: 16_384)
        let count = buffer.count
        let status = getpwuid_r(uid, &record, &buffer, count, &result)
        let name = status == 0 && result != nil
            ? String(cString: record.pw_name) : String(uid)
        userNames[uid] = name
        return name
    }
}

extension ProcessSnapshot {
    /// The same sample with the other users' processes listed instead of counted as unreadable.
    func listing(otherUsers: [ProcessEntry]) -> ProcessSnapshot {
        var snapshot = self
        snapshot.unreadableProcessCount = max(0, unreadableProcessCount - otherUsers.count)
        snapshot.otherUserProcesses = otherUsers
        return snapshot
    }
}

/// The part of the whole-Mac CPU total that the process list does not account for: `kernel_task`, which nothing but the
/// kernel can measure, and short-lived processes whose parent cannot be read. Shown as one row so the list adds up
/// to the header instead of leaving people to wonder where the rest went.
public enum ProcessCPUResidual {
    /// - Parameters:
    ///   - systemTotal: the header's whole-Mac CPU, 0-100.
    ///   - processes: the list; each `cpuPercent` is per core.
    /// - Returns: the residual in whole-Mac percent, never negative (rounding and window offsets can make the rows exceed
    ///   the total by a little), or nil when there is nothing to compare.
    public static func wholeMacPercent(systemTotal: Double?, processes: [ProcessEntry], logicalCPUCount: Int) -> Double? {
        guard let systemTotal else { return nil }
        // A process without a baseline reports 0 without being idle; with no usable sample the list says nothing.
        let sampled = processes.filter(\.cpuSampleAvailable)
        guard !sampled.isEmpty else { return nil }
        return max(0, systemTotal - sampled.reduce(0) { $0 + $1.cpuPercent } / Double(max(1, logicalCPUCount)))
    }
}
