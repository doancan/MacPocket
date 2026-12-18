import Darwin
import Foundation

/// What MacPocket itself costs: its memory footprint (the figure Activity Monitor's Memory column and Task
/// Manager show) and its processor use averaged since launch.
public struct OwnProcessUsage: Equatable, Sendable {
    public let footprintBytes: UInt64
    /// User and system processor time since launch, in seconds of one core.
    public let cpuSeconds: Double
    /// Wall-clock seconds since launch.
    public let runningSeconds: Double

    public init(footprintBytes: UInt64, cpuSeconds: Double, runningSeconds: Double) {
        self.footprintBytes = footprintBytes
        self.cpuSeconds = cpuSeconds
        self.runningSeconds = runningSeconds
    }

    /// Percent of one core, as Activity Monitor counts it; nil in the first seconds, when it means nothing.
    public var averageCPUPercent: Double? {
        guard runningSeconds >= Self.minimumRunningSeconds else { return nil }
        return cpuSeconds / runningSeconds * 100
    }

    static let minimumRunningSeconds: Double = 10

    /// This process now; nil if the kernel would not say.
    public static func current(now: Date = Date()) -> OwnProcessUsage? {
        let pid = getpid()
        guard let footprint = ProcessMonitor.physicalFootprint(pid: pid),
              let start = ProcessMonitor.startTime(of: pid) else { return nil }
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else { return nil }
        let seconds = { (time: timeval) in Double(time.tv_sec) + Double(time.tv_usec) / 1_000_000 }
        let started = Double(start.seconds) + Double(start.microseconds) / 1_000_000
        return OwnProcessUsage(footprintBytes: footprint, cpuSeconds: seconds(usage.ru_utime) + seconds(usage.ru_stime),
                               runningSeconds: max(0, now.timeIntervalSince1970 - started))
    }
}
