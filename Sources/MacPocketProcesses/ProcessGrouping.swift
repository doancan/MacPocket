import MacPocketCore
import MacPocketUI

/// The Görev Yöneticisi list with the processes of one application folded into a single row.
struct ProcessGroups: Equatable {
    /// One row per application with two or more processes, and one per remaining process.
    var rows: [ProcessEntry] = []
    /// The processes behind a group row, keyed by the lead process's PID. Absent for a single process.
    var members: [Int32: [ProcessEntry]] = [:]
}

/// Groups processes by the application bundle their executable lives in (the outermost `.app` in its path), so
/// the twenty helpers of a browser read as one row. It uses the executable path every entry already carries,
/// so it needs no sampling of its own.
enum ProcessGrouping {
    /// The Task Manager's rows before a filter. Other users' processes are never folded: they are not the person's
    /// application, whichever bundle they live in.
    static func rows(own: [ProcessEntry], otherUsers: [ProcessEntry], appPIDs: Set<Int32>, groupsByApp: Bool) -> ProcessGroups {
        var groups = groupsByApp ? group(own, preferredLeads: appPIDs) : ProcessGroups(rows: own)
        groups.rows += otherUsers
        return groups
    }

    static func group(_ entries: [ProcessEntry], preferredLeads: Set<Int32> = []) -> ProcessGroups {
        var byBundle: [String: [ProcessEntry]] = [:]
        var singles: [ProcessEntry] = []
        for entry in entries {
            if let bundle = bundlePath(of: entry.command) { byBundle[bundle, default: []].append(entry) } else { singles.append(entry) }
        }
        var groups = ProcessGroups(rows: singles)
        // In a fixed order: rows that tie on the sort would otherwise swap places from one sample to the next.
        for bundle in byBundle.keys.sorted() {
            let members = byBundle[bundle] ?? []
            guard members.count > 1, let lead = lead(of: members, bundle: bundle, preferredLeads: preferredLeads) else {
                groups.rows.append(contentsOf: members)
                continue
            }
            let shortLived = members.filter { $0.shortLivedCPUPercent != nil }
                .sorted { ($0.shortLivedCPUPercent ?? 0) > ($1.shortLivedCPUPercent ?? 0) }
            var names: [String] = []
            for name in shortLived.flatMap({ $0.shortLivedNames ?? [] }) where !names.contains(name) { names.append(name) }
            let row = lead.standingForGroup(
                name: "\(bundleName(bundle)) ×\(members.count)",
                cpuPercent: members.reduce(0) { $0 + $1.cpuPercent },
                residentBytes: Self.total(members.map(\.residentBytes)),
                footprintBytes: members.contains { $0.footprintBytes != nil } ? Self.total(members.map(\.memoryBytes)) : nil,
                threadCount: members.reduce(nil) { total, member in
                    member.threadCount.map { (total ?? 0).addingReportingOverflow($0).partialValue } ?? total
                },
                cpuSampleAvailable: members.contains(where: \.cpuSampleAvailable),
                memorySampleAvailable: members.contains(where: \.memorySampleAvailable),
                shortLivedCPUPercent: shortLived.isEmpty ? nil : shortLived.reduce(0) { $0 + ($1.shortLivedCPUPercent ?? 0) },
                shortLivedNames: shortLived.isEmpty ? nil : Array(names.prefix(shownShortLivedNames)))
            groups.rows.append(row)
            groups.members[lead.pid] = members.sorted { $0.cpuPercent > $1.cpuPercent || ($0.cpuPercent == $1.cpuPercent && $0.pid < $1.pid) }
        }
        return groups
    }

    /// `/Applications/Google Chrome.app` for `/Applications/Google Chrome.app/Contents/Frameworks/…/Helper`.
    /// A sum that stops at the largest value instead of overflowing.
    private static func total(_ values: [UInt64]) -> UInt64 {
        values.reduce(0) { $0.addingReportingOverflow($1).overflow ? .max : $0 + $1 }
    }

    private static let shownShortLivedNames = 3

    static func bundlePath(of executable: String) -> String? {
        guard let range = executable.range(of: ".app/") else { return nil }
        return String(executable[..<range.lowerBound]) + ".app"
    }

    static func bundleName(_ bundle: String) -> String {
        let last = bundle.split(separator: "/").last.map(String.init) ?? bundle
        return String(last.dropLast(".app".count))
    }

    /// The application's own process: a running regular application, else the executable in `Contents/MacOS` of the
    /// bundle itself. Nil when neither runs (only tools shipped inside the bundle, such as Xcode's `git`): the group
    /// row would stand for one of those tools, and quitting it would not quit the others.
    private static func lead(of members: [ProcessEntry], bundle: String, preferredLeads: Set<Int32>) -> ProcessEntry? {
        if let app = members.filter({ preferredLeads.contains($0.pid) }).min(by: { $0.pid < $1.pid }) { return app }
        let main = bundle + "/Contents/MacOS/"
        return members.filter({ $0.command.hasPrefix(main) }).min(by: { $0.pid < $1.pid })
    }
}

/// The figures on the strip above the Görev Yöneticisi table.
struct ProcessSummary: Equatable {
    var processCount = 0
    var threadCount = 0
    var topCPU: ProcessEntry?
    var topMemory: ProcessEntry?

    /// Totals come from every process; the busiest ones from the rows on screen, so a group counts as one.
    static func make(all: [ProcessEntry], rows: [ProcessEntry]) -> ProcessSummary {
        ProcessSummary(
            processCount: all.count,
            threadCount: all.reduce(0) { $0 + Int($1.threadCount ?? 0) },
            topCPU: rows.filter(\.cpuSampleAvailable).max { $0.cpuPercent < $1.cpuPercent },
            topMemory: rows.filter(\.memorySampleAvailable).max { $0.memoryBytes < $1.memoryBytes })
    }
}

/// How much each process's resident memory changed since the list was first shown: the developer's question
/// "what is growing?". It compares the resident sizes the list already reads, so it costs nothing extra. It is
/// growth, not a leak: resident size also drops when pages are compressed or swapped out.
enum ProcessGrowth {
    /// Remembers the first memory size seen for every process and forgets processes that are gone. Keyed by
    /// identity, so a reused PID starts again.
    static func update(_ baselines: inout [ProcessIdentity: UInt64], with processes: [ProcessEntry]) {
        // The list is empty while the tab is not shown (processes are sampled only for a visible list): keep what was
        // learned, so coming back does not start every process again from zero.
        guard !processes.isEmpty else { return }
        var present = Set<ProcessIdentity>()
        for process in processes {
            present.insert(process.identity)
            if process.memorySampleAvailable, baselines[process.identity] == nil { baselines[process.identity] = process.memoryBytes }
        }
        baselines = baselines.filter { present.contains($0.key) }
    }

    /// The change of one process, or nil without a baseline or a memory reading.
    static func delta(of process: ProcessEntry, baselines: [ProcessIdentity: UInt64]) -> Int64? {
        guard process.memorySampleAvailable, let baseline = baselines[process.identity] else { return nil }
        let (difference, overflow) = Int64(clamping: process.memoryBytes).subtractingReportingOverflow(Int64(clamping: baseline))
        return overflow ? nil : difference
    }

    /// The change per row, keyed by the row's PID. A group row adds up the changes of its members.
    static func deltas(rows: [ProcessEntry], members: [Int32: [ProcessEntry]], baselines: [ProcessIdentity: UInt64]) -> [Int32: Int64] {
        var result: [Int32: Int64] = [:]
        for row in rows {
            let processes = members[row.pid] ?? [row]
            let changes = processes.compactMap { delta(of: $0, baselines: baselines) }
            guard !changes.isEmpty else { continue }
            result[row.pid] = changes.reduce(0) { $0.addingReportingOverflow($1).partialValue }
        }
        return result
    }

    @MainActor static func text(_ delta: Int64) -> String {
        switch delta {
        case 1...: "+" + pocketBytes(UInt64(delta))
        case 0: "0"
        default: "−" + pocketBytes(delta.magnitude)
        }
    }
}

/// The order of the Görev Yöneticisi rows. A plain closure over primitive keys: `sorted(using:)` with key-path
/// comparators went through Foundation's generic sort descriptors, which was the biggest cost of a refresh with a
/// thousand rows. Ties always break on the PID, so equal rows keep their places between samples.
enum ProcessOrdering {
    static func sorted(_ rows: [ProcessEntry], key: String, ascending: Bool, growth: [Int32: Int64] = [:]) -> [ProcessEntry] {
        func ordered<Value: Comparable>(_ left: Value, _ right: Value) -> Bool? {
            left == right ? nil : (ascending ? left < right : left > right)
        }
        return rows.sorted { left, right in
            let primary: Bool?
            switch key {
            case "name":
                let comparison = left.name.localizedStandardCompare(right.name)
                primary = comparison == .orderedSame ? nil : (ascending ? comparison == .orderedAscending : comparison == .orderedDescending)
            case "pid": primary = ordered(left.pid, right.pid)
            case "user": primary = ordered(left.user, right.user)
            case "memory":
                // Rows without a reading (other accounts' processes) sort last, whichever way the column is ordered.
                if left.memorySampleAvailable != right.memorySampleAvailable { return left.memorySampleAvailable }
                primary = ordered(left.memoryBytes, right.memoryBytes)
            case "growth":
                // Rows without a reading sort last, whichever way the column is ordered.
                switch (growth[left.pid], growth[right.pid]) {
                case let (a?, b?): primary = ordered(a, b)
                case (_?, nil): return true
                case (nil, _?): return false
                default: primary = nil
                }
            default:
                if left.cpuSampleAvailable != right.cpuSampleAvailable { return left.cpuSampleAvailable }
                primary = ordered(left.cpuPercent, right.cpuPercent)
            }
            return primary ?? (left.pid < right.pid)
        }
    }
}

/// Keeps a sorted list to its first rows, so a thousand-row table is not rebuilt every sample. The row the person has
/// selected stays in the list even when it falls outside the first rows.
enum ProcessRowLimit {
    static func apply(_ rows: [ProcessEntry], limit: Int?, keeping selected: ProcessIdentity?) -> [ProcessEntry] {
        guard let limit, rows.count > limit else { return rows }
        var kept = Array(rows.prefix(max(0, limit)))
        if let selected, !kept.contains(where: { $0.identity == selected }), let row = rows.first(where: { $0.identity == selected }) {
            kept.append(row)
        }
        return kept
    }
}
