import Darwin
import Foundation

/// A process told apart from a later one that reuses its PID: the kernel's start time is part of the identity.
/// The freezer records these and signals a PID only while it still has the same start time.
public struct ProcessStamp: Codable, Hashable, Sendable {
    public let pid: pid_t
    public let startSeconds: UInt64
    public let startMicroseconds: UInt64

    public init(pid: pid_t, startSeconds: UInt64, startMicroseconds: UInt64) {
        self.pid = pid
        self.startSeconds = startSeconds
        self.startMicroseconds = startMicroseconds
    }
}

/// One process as the freezer needs to see it: who started it, which app macOS holds responsible for it, and
/// which executable it runs.
public struct ProcessLineage: Equatable, Sendable {
    public let stamp: ProcessStamp
    public let parentPID: pid_t
    /// The process macOS charges this one to (Activity Monitor's energy grouping); nil when unknown.
    public let responsiblePID: pid_t?
    /// Empty when it could not be read (another user's process); such a process is never a helper.
    public let executablePath: String
    public var pid: pid_t { stamp.pid }

    public init(stamp: ProcessStamp, parentPID: pid_t, responsiblePID: pid_t?, executablePath: String) {
        self.stamp = stamp
        self.parentPID = parentPID
        self.responsiblePID = responsiblePID
        self.executablePath = executablePath
    }
}

/// Reads the process table. `Sendable` because the full table is read off the main thread.
public protocol ProcessLineageReading: Sendable {
    func lineages() -> [ProcessLineage]
}

/// The processes that belong to an app's own runtime: what has to stop with it so that freezing it really stops
/// its work, and nothing else.
///
/// Parentage alone is not enough. Chrome's helpers are its children, but the WebKit processes of Safari, Mail and
/// every web view app are XPC services that launchd starts (parent PID 1), so a parent walk misses the processes
/// that render the pages. macOS records which app is *responsible* for each process, which finds those.
///
/// Neither is enough to stop *only* the app, though. Responsibility is inherited: everything a person runs in a
/// terminal or an IDE (shells, builds, servers, ssh, even another GUI app started with `npm start`) reports the
/// terminal as responsible, and descends from it. So a process counts as a helper only when both hold:
/// - **What it runs** belongs to the app: its executable lies inside the app's bundle (Chrome's and Electron's
///   helper apps, crash reporters), or inside an `.xpc` bundle (the XPC services launchd starts for the app,
///   such as WebKit's WebContent, GPU and Networking processes under /System/Library or /System/Cryptexes).
/// - **How it got there** belongs to the app: its parent is the app or another helper, or launchd started it
///   and the app is responsible for it (an XPC service). A chain that passes through anything else (a shell, `/usr/bin`
///   tools, an interpreter, another running app, MacPocket) is work someone started, and stays running.
public enum AppProcessFamily {
    /// The helper processes of `app` (the app itself is not included). `appBundlePath` is the app's resolved
    /// bundle folder; nil when unknown, then only XPC services count. `ownPID` (MacPocket) and `otherApps`, with
    /// everything below them, are never included: MacPocket must not stop itself, and another app has its own
    /// freeze state, so stopping it here would leave it stopped with nothing to resume it.
    public static func helpers(of app: pid_t, appBundlePath: String?, in table: [ProcessLineage], ownPID: pid_t,
                               otherApps: Set<pid_t>) -> [ProcessStamp] {
        guard app > 1 else { return [] }
        let rows = Dictionary(table.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        let blocked = otherApps.union([ownPID]).subtracting([app])
        let bundlePrefix = appBundlePath.map(Self.folderPrefix)
        var verdicts: [pid_t: Bool] = [:]

        func runsAppCode(_ row: ProcessLineage) -> Bool {
            guard !row.executablePath.isEmpty else { return false }
            if let bundlePrefix, row.executablePath.hasPrefix(bundlePrefix) { return true }
            return isXPCService(row.executablePath)
        }

        // Walks up the parents until the app (a helper), launchd (a helper only if the app is responsible for it:
        // an XPC service launchd started for the app) or anything else (not a helper). Every process on the way
        // gets the same verdict.
        func isHelper(_ pid: pid_t) -> Bool {
            var chain: [pid_t] = []
            var visited = Set<pid_t>()
            var current = pid
            var verdict = false
            while true {
                if let known = verdicts[current] { verdict = known; break }
                // A PID 0/1 row, a blocked process or a cycle (a reused PID) ends the walk without a helper.
                guard current > 1, !blocked.contains(current), visited.insert(current).inserted,
                      let row = rows[current], runsAppCode(row) else { break }
                chain.append(current)
                if row.parentPID == app { verdict = true; break }
                if row.parentPID == 1 { verdict = row.responsiblePID == app; break }
                current = row.parentPID
            }
            for link in chain { verdicts[link] = verdict }
            return verdict
        }

        return table.filter { $0.pid != app && isHelper($0.pid) }.map(\.stamp).sorted { $0.pid < $1.pid }
    }

    /// An executable inside an XPC service bundle (`….xpc/Contents/MacOS/…`, or flat in the bundle).
    /// Searched in place rather than split into components: it runs for every process, for every app, on every
    /// forgotten-process pass.
    static func isXPCService(_ path: String) -> Bool {
        path.range(of: ".xpc/", options: .literal) != nil
    }

    private static func folderPrefix(_ path: String) -> String {
        path.hasSuffix("/") ? path : path + "/"
    }
}

/// The process table from libproc.
///
/// The responsible PID comes from `responsibility_get_pid_responsible_for_pid`, which libsystem exports but no SDK
/// header declares, so it is looked up at run time. It is the attribution Activity Monitor and the energy
/// accounting use, and it covers launchd-started XPC services, which neither parentage nor process groups do.
/// If the symbol is ever missing, every process reports no responsible PID and only the helpers the app starts
/// itself are found; launchd-started ones keep running.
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

    /// The app macOS holds responsible for `pid` (itself for an app), or nil when unknown.
    public static func responsiblePID(of pid: pid_t) -> pid_t? {
        responsibleFor.map { $0(pid) }.flatMap { $0 > 0 ? $0 : nil }
    }

    public func lineages() -> [ProcessLineage] {
        // Without a table the family is empty and only the app itself stops.
        guard let pids = try? ProcessMonitor.listPIDs() else { return [] }
        return pids.compactMap { pid in
            guard let info = ProcessMonitor.readBSD(pid: pid) else { return nil }
            let responsible = Self.responsiblePID(of: pid)
            return ProcessLineage(stamp: Self.stamp(pid: pid, info: info), parentPID: pid_t(bitPattern: info.pbi_ppid),
                                  responsiblePID: responsible, executablePath: ProcessMonitor.executablePath(pid: pid))
        }
    }

    /// The stamp of one running process, or nil when it is gone. One `proc_pidinfo` call, cheap on any thread;
    /// another user's process (a root daemon) refuses that call, so its start time comes from `sysctl`, which any
    /// process can read.
    public static func stamp(of pid: pid_t) -> ProcessStamp? {
        if let info = ProcessMonitor.readBSD(pid: pid) { return stamp(pid: pid, info: info) }
        guard pid > 0 else { return nil }
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&name, u_int(name.count), &info, &size, nil, 0) == 0, size == MemoryLayout<kinfo_proc>.stride,
              info.kp_proc.p_pid == pid else { return nil }
        let start = info.kp_proc.p_un.__p_starttime
        return ProcessStamp(pid: pid, startSeconds: UInt64(clamping: start.tv_sec), startMicroseconds: UInt64(clamping: start.tv_usec))
    }

    private static func stamp(pid: pid_t, info: proc_bsdinfo) -> ProcessStamp {
        ProcessStamp(pid: pid, startSeconds: info.pbi_start_tvsec, startMicroseconds: info.pbi_start_tvusec)
    }
}
