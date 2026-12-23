import MacPocketCore
import MacPocketUI

/// What keeps the CPU busy, in the few words an alert or the health text has room for.
package struct CPUCause: Equatable {
    /// The main user: "swift-frontend ×10", "zsh + tsc, esbuild".
    package let subject: String
    /// The main users with their share of the whole Mac: "tsc (%42), WindowServer (%9)".
    package let summary: String

    /// The first one named used at least this part of the CPU in use; with less, no single program is the cause.
    private static let clearShareOfUse = 0.2
    /// Anyone named after it has this part, and nobody is named for less than this much of the Mac.
    private static let shownShareOfUse = 0.1
    private static let minimumMacPercent = 5.0
    private static let maximumUsers = 2
    /// Processes of one name are counted from a twentieth of a core on: "postgres ×69" would count the idle ones.
    private static let countedPercent = 5.0

    /// Nil when nothing was measured or nobody has a clear share.
    /// - Parameter snapshot: from `ProcessMonitor.snapshotAccountingForCPU`.
    package init?(_ snapshot: ProcessSnapshot, systemCPUPercent: Double?, logicalCPUCount: Int) {
        guard let systemCPUPercent, snapshot.unattributedCPUPercent != nil else { return nil }
        let rows = ProcessGrouping.rows(own: snapshot.processes, otherUsers: snapshot.otherUserProcesses, appPIDs: [], groupsByApp: true).rows
        let ranked = Self.foldingSameNames(rows.filter(\.cpuSampleAvailable)).map { row in
            (row: row, percent: row.cpuPercent / Double(max(1, logicalCPUCount)))
        }.sorted { $0.percent > $1.percent || ($0.percent == $1.percent && $0.row.name < $1.row.name) }
        guard let first = ranked.first, first.percent >= systemCPUPercent * Self.clearShareOfUse else { return nil }
        let users = ranked.prefix(Self.maximumUsers).filter {
            $0.percent >= Self.minimumMacPercent && $0.percent >= systemCPUPercent * Self.shownShareOfUse
        }
        guard !users.isEmpty else { return nil }
        subject = Self.title(first.row, names: ShortLivedCPUText.shownNames)
        // Next to a second user, one name each keeps the commas readable.
        let names = users.count == 1 ? ShortLivedCPUText.shownNames : 1
        summary = users.map { "\(Self.title($0.row, names: names)) (\(pocketPercent($0.percent)))" }.joined(separator: ", ")
    }

    private static func title(_ row: ProcessEntry, names: Int) -> String {
        [row.name, ShortLivedCPUText.note(row, names: names)].compactMap { $0 }.joined(separator: " ")
    }

    /// Ten compilers with a tenth of the CPU each are one cause.
    private static func foldingSameNames(_ rows: [ProcessEntry]) -> [ProcessEntry] {
        Dictionary(grouping: rows, by: \.name).values.map { same in
            let same = same.sorted { $0.cpuPercent > $1.cpuPercent || ($0.cpuPercent == $1.cpuPercent && $0.pid < $1.pid) }
            guard same.count > 1 else { return same[0] }
            let shortLived = same.compactMap(\.shortLivedCPUPercent)
            var names: [String] = []
            for name in same.flatMap({ $0.shortLivedNames ?? [] }) where name != same[0].name && !names.contains(name) { names.append(name) }
            let count = same.count { $0.cpuPercent >= countedPercent }
            return same[0].standingForGroup(name: count > 1 ? "\(same[0].name) ×\(count)" : same[0].name, cpuPercent: same.reduce(0) { $0 + $1.cpuPercent },
                                            residentBytes: same[0].residentBytes, footprintBytes: nil, threadCount: nil,
                                            cpuSampleAvailable: true, memorySampleAvailable: false,
                                            shortLivedCPUPercent: shortLived.isEmpty ? nil : shortLived.reduce(0, +), shortLivedNames: names)
        }
    }
}
