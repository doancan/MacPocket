import Foundation
import MacPocketCore

/// Who uses the CPU, the same answer everywhere: the Task Manager's rows, the menu bar's list and the health text all
/// fold an application's processes together, count macOS's own processes, and so name the same culprit.
package struct ProcessCPUUsers: Equatable {
    /// The busiest rows.
    package let top: [ProcessEntry]
    /// Processes in none of the `top` rows, and their CPU together, per core.
    package let otherCount: Int
    package let otherCPUPercent: Double

    package static let groupsByAppKey = "manager.groupByApp"

    package init(own: [ProcessEntry], otherUsers: [ProcessEntry], appPIDs: Set<Int32>, groupsByApp: Bool, limit: Int) {
        let groups = ProcessGrouping.rows(own: own, otherUsers: otherUsers, appPIDs: appPIDs, groupsByApp: groupsByApp)
        let measured = groups.rows.filter(\.cpuSampleAvailable)
        top = Array(ProcessOrdering.sorted(measured, key: "cpu", ascending: false).prefix(limit))
        let shown = top.reduce(0) { $0 + (groups.members[$1.pid]?.count ?? 1) }
        otherCount = own.count + otherUsers.count - shown
        otherCPUPercent = max(0, measured.reduce(0) { $0 + $1.cpuPercent } - top.reduce(0) { $0 + $1.cpuPercent })
    }

    /// The name of the busiest row, as the Task Manager shows it; nil while nothing was measured.
    package static func busiestName(own: [ProcessEntry], otherUsers: [ProcessEntry], defaults: UserDefaults = .standard) -> String? {
        let groupsByApp = defaults.object(forKey: groupsByAppKey) as? Bool ?? true
        return ProcessCPUUsers(own: own, otherUsers: otherUsers, appPIDs: [], groupsByApp: groupsByApp, limit: 1).top
            .first { $0.cpuPercent > 0 }?.name
    }
}

/// How a row says that its CPU includes programs that came and went.
package enum ShortLivedCPUText {
    /// Below a twentieth of a core it is not worth a word.
    private static let minimumPercent = 5.0
    /// Names a row has room for; its help has all of them.
    private static let shownNames = 2

    package static func matters(_ entry: ProcessEntry) -> Bool { (entry.shortLivedCPUPercent ?? 0) >= minimumPercent }

    /// Follows the process's name: the programs seen before they ended ("+ tsc, esbuild"), or that there were some.
    /// Nil when short-lived programs do not matter for the row.
    package static func note(_ entry: ProcessEntry) -> String? {
        guard matters(entry) else { return nil }
        // "bash + bash" says nothing new.
        let others = (entry.shortLivedNames ?? []).filter { $0 != entry.name }
        return others.isEmpty ? String(localized: "+ kısa süreli süreçler") : "+ " + others.prefix(shownNames).joined(separator: ", ")
    }

    /// Everything known about where the row's CPU use comes from, for its tooltip and VoiceOver.
    /// - Parameter origin: `ProcessOrigin.path(to:)`.
    package static func help(_ entry: ProcessEntry, origin: String?) -> String? {
        var lines: [String] = []
        if matters(entry) {
            lines.append(names(entry).map { String(localized: "CPU, bu sürecin başlattığı ve hemen biten programları da sayar: \($0)") }
                         ?? String(localized: "CPU, bu sürecin başlattığı ve hemen biten programları da sayar."))
        }
        if let origin { lines.append(String(localized: "Başlatan: \(origin)")) }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    /// For the question before a row's process is ended. The row blames programs the signal does not reach.
    package static func terminationNote(_ entry: ProcessEntry) -> String? {
        matters(entry) ? String(localized: "Yalnızca bu süreç sonlandırılır; başlattığı programlar çalışmayı sürdürebilir.") : nil
    }

    static func names(_ entry: ProcessEntry) -> String? {
        entry.shortLivedNames.flatMap { $0.isEmpty ? nil : $0.joined(separator: ", ") }
    }
}
