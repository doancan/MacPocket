import Darwin
import Foundation

/// Cumulative bytes a process has read from and written to storage (`proc_pid_rusage` `ri_diskio_*`).
public struct ProcessDiskCounters: Equatable, Sendable {
    public let pid: Int32
    /// Process start time (mach absolute) tells a reused PID apart.
    public let startAbsoluteTime: UInt64
    public let bytesRead: UInt64
    public let bytesWritten: UInt64

    public init(pid: Int32, startAbsoluteTime: UInt64, bytesRead: UInt64, bytesWritten: UInt64) {
        self.pid = pid
        self.startAbsoluteTime = startAbsoluteTime
        self.bytesRead = bytesRead
        self.bytesWritten = bytesWritten
    }
}

public struct ProcessDiskRate: Equatable, Sendable {
    public let readBytesPerSecond: Double
    public let writeBytesPerSecond: Double
    public var totalBytesPerSecond: Double { readBytesPerSecond + writeBytesPerSecond }

    public init(readBytesPerSecond: Double, writeBytesPerSecond: Double) {
        self.readBytesPerSecond = readBytesPerSecond
        self.writeBytesPerSecond = writeBytesPerSecond
    }
}

/// One interval's disk rates by PID. Only processes the user may inspect are measured: the system's own
/// (root-owned) processes refuse the read, so they never appear.
public struct ProcessDiskActivity: Equatable, Sendable {
    /// False after the first sample, which only primes the counters.
    public let measured: Bool
    /// Processes that read or wrote during the interval.
    public let rates: [Int32: ProcessDiskRate]

    public init(measured: Bool, rates: [Int32: ProcessDiskRate]) {
        self.measured = measured
        self.rates = rates
    }
}

public enum ProcessDiskMath {
    /// The rates between two samples of the same process; nil for a reused PID, a non-positive interval or
    /// counters that went backwards.
    public static func rate(previous: ProcessDiskCounters, current: ProcessDiskCounters, interval: TimeInterval) -> ProcessDiskRate? {
        guard interval > 0, previous.pid == current.pid, previous.startAbsoluteTime == current.startAbsoluteTime,
              current.bytesRead >= previous.bytesRead, current.bytesWritten >= previous.bytesWritten else { return nil }
        return ProcessDiskRate(readBytesPerSecond: Double(current.bytesRead - previous.bytesRead) / interval,
                               writeBytesPerSecond: Double(current.bytesWritten - previous.bytesWritten) / interval)
    }

    /// The rates of every process sampled both times that read or wrote anything in between.
    public static func activity(previous: [Int32: ProcessDiskCounters], current: [Int32: ProcessDiskCounters],
                                interval: TimeInterval) -> [Int32: ProcessDiskRate] {
        current.reduce(into: [:]) { rates, entry in
            guard let old = previous[entry.key], let rate = rate(previous: old, current: entry.value, interval: interval),
                  rate.totalBytesPerSecond > 0 else { return }
            rates[entry.key] = rate
        }
    }
}

/// Samples per-process disk counters. Keep one per visible list and drop it when the list closes, so nothing
/// is read while no one looks.
public actor ProcessDiskActivitySampler {
    private var previous: [Int32: ProcessDiskCounters] = [:]
    private var previousAt: UInt64 = 0
    private let timebase: mach_timebase_info_data_t

    public init() {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        timebase = info
    }

    /// The first call primes the counters and reports nothing measured; later calls report the interval since.
    public func sample() -> ProcessDiskActivity {
        let now = mach_absolute_time()
        var fresh: [Int32: ProcessDiskCounters] = [:]
        for pid in (try? ProcessMonitor.listPIDs()) ?? [] where pid > 0 {
            if let counters = Self.counters(pid: pid) { fresh[pid] = counters }
        }
        defer { previous = fresh; previousAt = now }
        guard previousAt != 0 else { return ProcessDiskActivity(measured: false, rates: [:]) }
        let interval = Double(ProcessEnergyMath.nanoseconds(fromAbsolute: now &- previousAt, numer: timebase.numer,
                                                            denom: timebase.denom)) / 1_000_000_000
        return ProcessDiskActivity(measured: true, rates: ProcessDiskMath.activity(previous: previous, current: fresh, interval: interval))
    }

    private static func counters(pid: Int32) -> ProcessDiskCounters? {
        var info = rusage_info_v2()
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V2, $0)
            }
        }
        guard result == 0 else { return nil }
        return ProcessDiskCounters(pid: pid, startAbsoluteTime: info.ri_proc_start_abstime,
                                   bytesRead: info.ri_diskio_bytesread, bytesWritten: info.ri_diskio_byteswritten)
    }
}
