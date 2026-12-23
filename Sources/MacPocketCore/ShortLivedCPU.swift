import Foundation

/// The CPU counters of one process at one sample.
struct ProcessCPURecord: Equatable, Sendable {
    let name: String
    let parentPID: Int32
    let startSeconds: UInt64
    let startMicroseconds: UInt64
    /// CPU time of the process itself since it started.
    let cpuSeconds: Double
    /// CPU time of the children it has waited for, each with what that child had waited for itself. The kernel tells it
    /// for the user's own processes; for another user's it is the sum of the children seen to exit.
    var reapedSeconds: Double
    let reapedIsMeasured: Bool
    /// Seconds on the clock that stops while the Mac sleeps.
    let sampledAt: Double

    func isSameProcess(as other: ProcessCPURecord) -> Bool {
        startSeconds == other.startSeconds && startMicroseconds == other.startMicroseconds
    }
}

/// CPU used by processes no sample shows because they started and exited between two of them (compilers, linters, test
/// runners). A process's child time grows by all a child ever used when it waits for it, not by what the child used
/// in the interval, so what earlier samples already counted is taken off, and the rest only says how to share out
/// the measured difference between the Mac's total and the listed processes.
enum ShortLivedCPU {
    struct Settlement: Equatable {
        /// CPU seconds of exited children per process that waited for them.
        var secondsByParent: [Int32: Double] = [:]
        /// Programs a sample saw before they exited, the latest and busiest first. They stay while the parent keeps
        /// starting programs: most of those are never seen, and the names would come and go.
        var namesByParent: [Int32: [String]] = [:]
        /// Exited children their parent has not accounted for yet; it may do so right after it was read.
        var owed: [Int32: Double] = [:]
        /// `current`, with the child time of unreadable processes brought up to date: the next sample's `previous`.
        var records: [Int32: ProcessCPURecord] = [:]
    }

    static let maximumNames = 3

    /// - Parameters:
    ///   - current: every process still in the process table, including one that exited and was not waited for yet.
    ///   - names: `namesByParent` of the previous sample.
    ///   - startedSince: the processes that started after the previous sample, whose counters all belong to the interval.
    ///   - capacitySeconds: the most CPU time the Mac has in the interval. A bigger amount is older work.
    static func settle(previous: [Int32: ProcessCPURecord], current: [Int32: ProcessCPURecord], startedSince: Set<Int32>,
                       owed: [Int32: Double], names: [Int32: [String]] = [:], capacitySeconds: Double) -> Settlement {
        var result = Settlement(records: current)
        let exited = previous.filter { pid, record in !(current[pid]?.isSameProcess(as: record) ?? false) }
        var counted: [Int32: Double] = [:]
        var exitedByParent: [Int32: [ProcessCPURecord]] = [:]
        for record in exited.values {
            // A whole family can exit at once: the time ends up with the nearest ancestor that is still there.
            var parent = record.parentPID
            var steps = 0
            while let ancestor = exited[parent], steps < exited.count {
                parent = ancestor.parentPID
                steps += 1
            }
            guard current[parent] != nil, exited[parent] == nil else { continue }
            counted[parent, default: 0] += record.cpuSeconds + record.reapedSeconds
            exitedByParent[parent, default: []].append(record)
        }
        for (pid, record) in current {
            let baseline = previous[pid].flatMap { $0.isSameProcess(as: record) ? $0 : nil }
            let new = counted[pid] ?? 0
            guard record.reapedIsMeasured else {
                result.records[pid]?.reapedSeconds = (baseline?.reapedSeconds ?? 0) + new
                continue
            }
            guard baseline != nil || startedSince.contains(pid) else { continue }
            let growth = max(0, record.reapedSeconds - (baseline?.reapedSeconds ?? 0))
            let due = new + (owed[pid] ?? 0)
            // Only this sample's debt is kept: one that has not arrived by the next went to another process (launchd).
            let open = min(new, due - min(due, growth))
            if open > 0 { result.owed[pid] = open }
            let seconds = growth - min(due, growth)
            guard seconds > 0, seconds <= capacitySeconds else { continue }
            result.secondsByParent[pid] = seconds
            var known = exitedByParent[pid].map(self.names(of:)) ?? []
            if baseline != nil { known += (names[pid] ?? []).filter { !known.contains($0) } }
            if !known.isEmpty { result.namesByParent[pid] = Array(known.prefix(maximumNames)) }
        }
        return result
    }

    private static func names(of records: [ProcessCPURecord]) -> [String] {
        let totals = Dictionary(records.map { ($0.name, $0.cpuSeconds) }, uniquingKeysWith: +)
        return totals.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.prefix(maximumNames).map(\.key)
    }

    /// `amounts` as they are while they fit in `gap`, else scaled down to fill exactly it.
    static func share(_ amounts: [Int32: Double], within gap: Double) -> [Int32: Double] {
        let total = amounts.values.reduce(0, +)
        guard total > 0, gap > 0 else { return [:] }
        return total <= gap ? amounts : amounts.mapValues { $0 * gap / total }
    }

    /// Percentage of one core between two samples. A process that started in between is measured over the whole
    /// interval, not its own short life: its rows then add up with the others, and a very young one cannot show a wild
    /// value. Nil when nothing is known about the interval.
    static func perCorePercent(of record: ProcessCPURecord, since previous: ProcessCPURecord?, startedSince: Bool,
                               intervalStart: Double) -> Double? {
        let from: (cpu: Double, at: Double)
        if let previous { from = (previous.cpuSeconds, previous.sampledAt) }
        else if startedSince { from = (0, intervalStart) }
        else { return nil }
        guard record.sampledAt > from.at, record.cpuSeconds >= from.cpu else { return nil }
        return (record.cpuSeconds - from.cpu) / (record.sampledAt - from.at) * 100
    }
}
