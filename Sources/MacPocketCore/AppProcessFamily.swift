import Darwin
import Foundation

/// One process as the freezer needs to see it: who started it and which app macOS holds responsible for it.
public struct ProcessLineage: Equatable, Sendable {
    public let pid: pid_t
    public let parentPID: pid_t
    /// The process macOS charges this one to (Activity Monitor's energy grouping); nil when unknown.
    public let responsiblePID: pid_t?

    public init(pid: pid_t, parentPID: pid_t, responsiblePID: pid_t?) {
        self.pid = pid
        self.parentPID = parentPID
        self.responsiblePID = responsiblePID
    }
}

/// Reads the live process table.
public protocol ProcessLineageReading {
    func lineages() -> [ProcessLineage]
}

/// The processes that belong to an app: what has to stop with it so that freezing it really stops its work.
///
/// Parentage alone is not enough. Chrome's helpers are its children, but the WebKit processes of Safari, Mail and
/// every web view app are XPC services that launchd starts (parent PID 1), so a parent walk misses the processes
/// that render the pages. macOS records which app is *responsible* for each process (it charges their energy to
/// that app), and that is the grouping used here, together with the app's descendants.
public enum AppProcessFamily {
    /// The helper processes of `app` (the app itself is not included), without `ownPID`, its descendants and
    /// `otherApps`: MacPocket must never stop itself or the tools it runs, even when it was started from the app
    /// being frozen (a terminal is responsible for everything run in it), and another app in the list has its
    /// own freeze state, so stopping it here would leave it stopped with nothing to resume it.
    public static func helpers(of app: pid_t, in table: [ProcessLineage], ownPID: pid_t,
                               otherApps: Set<pid_t>) -> [pid_t] {
        guard app > 1 else { return [] }
        let children = Dictionary(grouping: table, by: \.parentPID).mapValues { $0.map(\.pid) }
        let excluded = descendants(of: ownPID, children: children, notEntering: [])
            .union(otherApps).union([ownPID, app])
        let responsible = table.filter { $0.responsiblePID == app }.map(\.pid)
        // The walk does not enter excluded processes, so another app's own children stay with that app.
        let family = descendants(of: app, children: children, notEntering: excluded).union(responsible)
        return family.filter { $0 > 1 && !excluded.contains($0) }.sorted()
    }

    private static func descendants(of root: pid_t, children: [pid_t: [pid_t]], notEntering excluded: Set<pid_t>) -> Set<pid_t> {
        var found = Set<pid_t>()
        var pending = children[root] ?? []
        while let next = pending.popLast() {
            // A PID 0/1 row or a cycle (a reused PID) must not pull in the whole table.
            guard next > 1, !excluded.contains(next), found.insert(next).inserted else { continue }
            pending.append(contentsOf: children[next] ?? [])
        }
        return found
    }
}

/// The process table from libproc.
///
/// The responsible PID comes from `responsibility_get_pid_responsible_for_pid`, which libsystem exports but no SDK
/// header declares, so it is looked up at run time. It is the attribution Activity Monitor and the energy
/// accounting use, and it covers launchd-started XPC services, which neither parentage nor process groups do.
/// Coalition IDs would group the same way, but reading them needs `proc_pidinfo` flavors that are equally
/// undeclared. If the symbol is ever missing, every process reports no responsible PID and the family falls back
/// to the app's descendants: helpers it starts itself still stop, launchd-started ones keep running.
public struct DarwinProcessLineageReader: ProcessLineageReading {
    private typealias ResponsibleFunction = @convention(c) (pid_t) -> pid_t
    private static let responsibleFor: ResponsibleFunction? = {
        // -2 is `RTLD_DEFAULT`, which Swift does not import: search every image loaded into the process.
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") else {
            return nil
        }
        return unsafeBitCast(symbol, to: ResponsibleFunction.self)
    }()

    public init() {}

    public func lineages() -> [ProcessLineage] {
        // Without a table the family is empty and only the app itself stops, which is what happened before.
        guard let pids = try? ProcessMonitor.listPIDs() else { return [] }
        return pids.compactMap { pid in
            guard let info = ProcessMonitor.readBSD(pid: pid) else { return nil }
            let responsible = Self.responsibleFor.map { $0(pid) }.flatMap { $0 > 0 ? $0 : nil }
            return ProcessLineage(pid: pid, parentPID: pid_t(bitPattern: info.pbi_ppid), responsiblePID: responsible)
        }
    }
}
