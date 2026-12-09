import Darwin
import Foundation

/// Finds build tools that are running inside a folder. Deleting or rewriting a build folder under a running
/// compiler breaks that build, so removal and compression refuse until the tool is done.
public enum BuildActivity {
    public static let toolNames: Set<String> = [
        "cargo", "rustc", "rustdoc", "clippy-driver", "cc", "clang", "clang++", "ld", "lld", "swift-build", "swift-frontend", "swiftc",
        "xcodebuild", "gradle", "java", "node", "npm", "pnpm", "yarn", "bun", "deno", "make", "cmake", "ninja", "go", "tsc", "dotnet", "mvn",
    ]

    /// The names of known build tools whose working directory is `root` or inside it, without duplicates,
    /// sorted. With `toolNames` nil, every process counts (a shell, an editor's language server, a dev server).
    public static func runningTools(under root: String, toolNames: Set<String>? = BuildActivity.toolNames) -> [String] {
        listedTools(under: root, toolNames: toolNames) ?? []
    }

    /// The same, but nil when the process list itself cannot be read. Paths are compared through links and
    /// without regard to case, as the startup disk does: a folder spelled `dev` is the `Dev` a process reports.
    /// On a disk that does respect case this can only find more, never less.
    public static func listedTools(under root: String, toolNames: Set<String>?) -> [String]? {
        let base = (existingCanonicalPath(URL(fileURLWithPath: root)) ?? root).lowercased()
        let rootPrefix = base.hasSuffix("/") ? base : base + "/"
        var found = Set<String>()
        let listed = forEachProcess { pid, name in
            if let toolNames, !toolNames.contains(name) { return }
            guard let cwd = workingDirectory(of: pid)?.lowercased() else { return }
            if cwd == base || cwd.hasPrefix(rootPrefix) { found.insert(name) }
        }
        return listed ? found.sorted() : nil
    }

    /// Which of `names` belong to a running process, wherever it works. Moving a tool's data waits until the
    /// tool is not running at all.
    public static func runningProcessNames(among names: Set<String>) -> Set<String> {
        var found = Set<String>()
        forEachProcess { _, name in
            if names.contains(name) { found.insert(name) }
        }
        return found
    }

    /// A process's current working directory, or nil when it is gone or belongs to someone else.
    public static func workingDirectory(of pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, Int32(MemoryLayout<proc_vnodepathinfo>.size)) > 0 else { return nil }
        let path = withUnsafePointer(to: &info.pvi_cdir.vip_path) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
        }
        return path.isEmpty ? nil : path
    }

    /// Visits every process but this one; false when the process list cannot be read.
    @discardableResult
    private static func forEachProcess(_ visit: (pid_t, String) -> Void) -> Bool {
        let size = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
        guard size > 0 else { return false }
        var pids = [pid_t](repeating: 0, count: Int(size) / MemoryLayout<pid_t>.size + 16)
        let filled = proc_listpids(UInt32(PROC_ALL_PIDS), 0, &pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard filled > 0 else { return false }
        let own = getpid()
        for pid in pids.prefix(Int(filled) / MemoryLayout<pid_t>.size) where pid > 0 && pid != own {
            var nameBuffer = [CChar](repeating: 0, count: 256)
            guard proc_name(pid, &nameBuffer, UInt32(nameBuffer.count)) > 0 else { continue }
            visit(pid, String(decoding: nameBuffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self))
        }
        return true
    }
}
