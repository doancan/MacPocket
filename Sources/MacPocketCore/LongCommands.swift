import Foundation

/// Known long jobs started in a terminal (builds, tests, package installs, image builds) that are worth a notice when
/// they finish. Recognized by the executable and the words typed after it; servers, daemons and anything else are left
/// out, so a dev server or a Gradle daemon never "finishes" into a notification.
public enum LongCommands {
    /// How long a job runs before it is watched: shorter ones finish while the person still looks.
    public static let minimumRuntime: TimeInterval = 120

    /// Executables that can run one of the jobs; only their arguments are ever read, a handful per pass.
    public static func isCandidate(executablePath path: String) -> Bool {
        candidates.contains(fileName(path))
    }

    private static let candidates: Set<String> = ["xcodebuild", "swift", "swift-build", "swift-test", "cargo", "node", "bun", "pnpm",
                                                  "npm", "yarn", "ruby", "docker", "java"]
    private static let installWords: Set<String> = ["install", "i", "ci", "add", "update", "upgrade"]

    /// The job as the person would name it ("swift build", "pnpm install"), or nil for anything else.
    public static func job(executablePath path: String, arguments: [String]) -> String? {
        let words = Array(arguments.dropFirst())
        switch fileName(path) {
        case "xcodebuild": return "xcodebuild"
        case "swift": return words.first.flatMap { ["build", "test"].contains($0) ? "swift " + $0 : nil }
        case "swift-build": return "swift build"
        case "swift-test": return "swift test"
        case "cargo": return words.first.flatMap { ["build", "test", "install"].contains($0) ? "cargo " + $0 : nil }
        case "node": return packageManagerJob(tool: words.first.map(scriptTool), words: Array(words.dropFirst()))
        case let tool where ["bun", "pnpm", "npm", "yarn"].contains(tool): return packageManagerJob(tool: tool, words: words)
        case "ruby":
            // Homebrew is `ruby … brew.rb <command>`.
            guard let index = words.firstIndex(where: { $0.hasSuffix("/brew.rb") }), words.indices.contains(index + 1),
                  ["install", "upgrade", "reinstall", "update"].contains(words[index + 1]) else { return nil }
            return "brew " + words[index + 1]
        case "docker":
            let build = words.first == "build" || (words.first == "buildx" && words.dropFirst().first == "build")
                || (words.first == "compose" && words.contains("build"))
            return build ? "docker build" : nil
        case "java":
            // The client the person runs, never the daemon it starts.
            return words.contains { gradleClients.contains($0) } ? "gradle" : nil
        default: return nil
        }
    }

    private static let gradleClients: Set<String> = ["org.gradle.wrapper.GradleWrapperMain", "org.gradle.launcher.GradleMain"]

    /// `npm`, `pnpm`, `yarn` from the script node runs (`…/npm-cli.js`, `…/pnpm.cjs`, `…/bin/yarn`).
    private static func scriptTool(_ script: String) -> String {
        var name = fileName(script)
        for suffix in [".js", ".cjs", ".mjs"] where name.hasSuffix(suffix) { name = String(name.dropLast(suffix.count)) }
        return name.hasSuffix("-cli") ? String(name.dropLast(4)) : name
    }

    private static func packageManagerJob(tool: String?, words: [String]) -> String? {
        guard let tool, ["bun", "pnpm", "npm", "yarn"].contains(tool) else { return nil }
        guard let command = words.first(where: { !$0.hasPrefix("-") }) else { return tool == "yarn" ? "yarn" : nil }
        return installWords.contains(command) ? tool + " " + command : nil
    }

    private static func fileName(_ path: String) -> String {
        path.split(separator: "/").last.map(String.init) ?? path
    }

    /// The jobs to watch now: the user's own, on a terminal, running for at least `minimumRuntime`, not handled before,
    /// and not started by another job (`swift build` runs `swift-build`: one notice per job, for what was typed).
    public static func toWatch(among processes: [ProcessEntry], jobs: [Int32: String], terminals: [Int32: UInt32],
                               userID: UInt32, now: Date, handled: Set<ProcessIdentity>) -> [(entry: ProcessEntry, job: String)] {
        processes.compactMap { entry in
            guard let job = jobs[entry.pid], terminals[entry.pid] != nil, entry.identity.effectiveUserID == userID,
                  jobs[entry.parentPID] == nil, !handled.contains(entry.identity) else { return nil }
            let started = Date(timeIntervalSince1970: Double(entry.identity.startSeconds))
            return now.timeIntervalSince(started) >= minimumRuntime ? (entry, job) : nil
        }
    }
}
