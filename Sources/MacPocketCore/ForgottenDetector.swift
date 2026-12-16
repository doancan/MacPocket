import Foundation

/// Finds forgotten work in a stream of process snapshots. A value type with no I/O: the caller reads the table,
/// the simulators and the clock and passes them in, so every rule is testable with a fake clock.
///
/// - Work is judged per **group**: a booted simulator (its `launchd_sim` and every runtime daemon below it), or a
///   process tree cut below whatever a person works in (launchd, an app, a terminal's interactive shell, tmux).
///   Several members that are each below the limit can add up over it.
/// - **Sustained** means busy in at least `busyShare` of the samples across the whole window, so a short dip does
///   not restart it and a burst never counts. The CPU of a sample is the average since the previous snapshot
///   (CPU-time deltas, from `ProcessMonitor`); a member without a baseline counts as not busy.
/// - A gap between snapshots longer than two intervals (sleep, a suspended app) starts every window again: the
///   time nobody measured is never taken as busy time.
public struct ForgottenDetector: Sendable {
    public var settings: ForgottenGuardSettings
    /// The time between snapshots the caller promises.
    public let sampleInterval: TimeInterval
    /// Runs it was told to leave alone ("Keep running"). A snooze ends with its run.
    public private(set) var snoozed: Set<ForgottenGroupKey> = []
    /// Replaces the sustained window; development builds shorten it for live checks. Nil in normal use.
    public var sustainedDurationOverride: TimeInterval?
    /// Every group the last snapshot showed, found or not: a group missing here has ended.
    public var trackedKeys: Set<ForgottenGroupKey> { Set(histories.keys) }

    /// Share of a window's samples that must be at or above the threshold.
    static let busyShare = 0.8
    /// Automatic stops in a row, each soon after the previous one, after which the work is no longer stopped
    /// automatically. "Soon" scales with the window: a restarted run must stay busy for all of it again, then waits
    /// the grace, so a fixed half hour would never see three stops at the default 30 minutes.
    static let respawnLimit = 3

    private let bundleIdentifier: @Sendable (String) -> String?
    private var histories: [ForgottenGroupKey: History] = [:]
    private var lastIngest: Date?
    private var automaticStops: [String: StopStreak] = [:]

    private struct StopStreak {
        var count: Int
        var last: Date
    }

    private struct History {
        struct Sample { let at: Date; let cpu: Double? }
        let firstSampleAt: Date
        var samples: [Sample] = []
        var highSince: Date?
    }

    /// - Parameter bundleIdentifier: an app bundle's identifier from its folder path; only asked while a bundle
    ///   exemption exists or a finding is made.
    public init(settings: ForgottenGuardSettings, sampleInterval: TimeInterval,
                bundleIdentifier: @escaping @Sendable (String) -> String? = { _ in nil }) {
        self.settings = settings
        self.sampleInterval = sampleInterval
        self.bundleIdentifier = bundleIdentifier
    }

    /// Takes one snapshot and returns what is forgotten now, busiest first.
    public mutating func ingest(_ snapshot: ProcessSnapshot, simulators: [BootedSimulator], context: ForgottenContext,
                                at now: Date) -> [ForgottenFinding] {
        guard settings.enabled else {
            histories = [:]
            snoozed = []
            lastIngest = nil
            return []
        }
        if let last = lastIngest, now <= last || now.timeIntervalSince(last) > 2 * sampleInterval { histories = [:] }
        lastIngest = now
        // A loop, once noticed, stays known while the app runs; a streak that did not come back in time ends.
        let comeBack = comeBackLimit
        automaticStops = automaticStops.filter {
            $0.value.count >= Self.respawnLimit || now.timeIntervalSince($0.value.last) <= comeBack
        }

        let groups = ForgottenGrouping(snapshot: snapshot, simulators: simulators, context: context).groups()
        let live = Set(groups.map(\.key))
        histories = histories.filter { live.contains($0.key) }
        snoozed.formIntersection(live)

        // Samples are kept for the longer window, so plugging in or out judges at once with what was seen.
        let longest = sustainedDurationOverride ?? settings.sustainedDuration(onBattery: false)
        let window = sustainedDurationOverride ?? settings.sustainedDuration(onBattery: context.onBattery)
        var findings: [ForgottenFinding] = []
        for group in groups {
            var history = histories[group.key] ?? History(firstSampleAt: now)
            history.samples.append(History.Sample(at: now, cpu: group.cpu))
            history.samples.removeAll { $0.at <= now - longest }
            let sustained = isSustained(history, window: window, now: now)
            history.highSince = sustained ? (history.highSince ?? now - window) : nil
            histories[group.key] = history

            // Someone typed in the work's terminal within the window: attended. Only the report is held back; the
            // measurement goes on, so the work is reported once nobody has typed for a whole window, with the busy
            // stretch it really had. The attention window is the busy window, so this is when a reset would report too.
            if let input = group.terminalLastInput, input > now - window { continue }
            guard sustained, let highSince = history.highSince, !settings.isPaused(at: now), !snoozed.contains(group.key),
                  settings.policy(for: group.category) != .off, !isExempt(group) else { continue }
            let average = history.samples.filter { $0.at > now - window }.compactMap(\.cpu)
            findings.append(finding(for: group, cpu: average.reduce(0, +) / Double(max(1, average.count)),
                                    highSince: highSince, now: now))
        }
        return findings.sorted { $0.cpuPercent == $1.cpuPercent ? $0.title < $1.title : $0.cpuPercent > $1.cpuPercent }
    }

    /// "Keep running": no finding for this run until it ends.
    /// Drops the CPU windows of the processes being watched; the next pass starts every window over. Snoozes and
    /// the automatic-stop streaks are kept.
    public mutating func forgetSamples() {
        histories = [:]
        lastIngest = nil
    }

    public mutating func snooze(_ key: ForgottenGroupKey) { snoozed.insert(key) }

    /// Snoozes kept from an earlier launch; those whose run has ended fall away at the next snapshot.
    public mutating func restoreSnoozes(_ keys: Set<ForgottenGroupKey>) { snoozed.formUnion(keys) }

    /// Counts automatic stops, to notice work that something restarts each time.
    public mutating func recordStop(of finding: ForgottenFinding, automatic: Bool, at now: Date) {
        guard automatic else { return }
        let key = Self.respawnKey(finding.key, executablePath: finding.executablePath, preset: finding.preset)
        if var streak = automaticStops[key], now.timeIntervalSince(streak.last) <= comeBackLimit {
            streak.count += 1
            streak.last = now
            automaticStops[key] = streak
        } else {
            automaticStops[key] = StopStreak(count: 1, last: now)
        }
    }

    /// The longest a restarted run takes to be stopped again: the whole window, the grace, and a few intervals of
    /// timer slack.
    private var comeBackLimit: TimeInterval {
        (sustainedDurationOverride ?? settings.sustainedDuration(onBattery: false)) + Double(settings.autoGraceSeconds)
            + 3 * sampleInterval
    }

    private func isSustained(_ history: History, window: TimeInterval, now: Date) -> Bool {
        // A sample stands for the interval before it, and the timer may fire a little early.
        let covered = now.timeIntervalSince(history.firstSampleAt) + sampleInterval >= window - sampleInterval / 2
        guard covered else { return false }
        let samples = history.samples.filter { $0.at > now - window }
        guard !samples.isEmpty else { return false }
        let busy = samples.filter { ($0.cpu ?? 0) >= settings.cpuPercent }.count
        return Double(busy) >= Self.busyShare * Double(samples.count)
    }

    private func isExempt(_ group: ForgottenGroup) -> Bool {
        settings.exemptions.contains { exemption in
            switch exemption.target {
            case .executablePath(let path): group.root.command == path
            case .simulatorUDID(let udid): group.simulator?.udid == udid
            case .bundleID(let bundleID):
                group.simulator == nil && ForgottenGrouping.bundlePath(of: group.root.command).flatMap(bundleIdentifier) == bundleID
            case .preset(let preset): group.simulator == nil && group.preset == preset
            }
        }
    }

    private func finding(for group: ForgottenGroup, cpu: Double, highSince: Date, now: Date) -> ForgottenFinding {
        let root = group.root
        let started = Date(timeIntervalSince1970: Double(root.identity.startSeconds) + Double(root.identity.startMicroseconds) / 1_000_000)
        var actions: Set<ForgottenAction> = [.exempt, .snooze, .openProcesses]
        let title: String
        let exemption: ForgottenExemption.Target
        if group.category == .simulator {
            if let simulator = group.simulator {
                actions.insert(.shutdownSimulator(udid: simulator.udid))
                exemption = .simulatorUDID(simulator.udid)
                title = simulator.platformName.map { String(localized: "\($0) Simülatörü — \(simulator.name)") }
                    ?? String(localized: "Simülatör — \(simulator.name)")
            } else {
                exemption = .executablePath(root.command)
                title = String(localized: "Simülatör")
            }
        } else {
            actions.insert(.stop)
            let bundle = ForgottenGrouping.bundlePath(of: root.command)
            if let preset = group.preset, preset.isRecognizedByArguments {
                exemption = .preset(preset)
            } else {
                exemption = bundle.flatMap(bundleIdentifier).map { .bundleID($0) } ?? .executablePath(root.command)
            }
            title = group.preset?.title ?? bundle.map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent }
                ?? (root.command.isEmpty ? root.name : URL(fileURLWithPath: root.command).lastPathComponent)
        }
        let stops = automaticStops[Self.respawnKey(group.key, executablePath: root.command, preset: group.preset)]?.count ?? 0
        var finding = ForgottenFinding(
            key: group.key, category: group.category, title: title, executablePath: root.command, preset: group.preset,
            containsVirtualMachine: group.containsVirtualMachine, heldWork: group.heldWork, memberCount: group.members.count,
            residentBytes: group.residentBytes, cpuPercent: cpu, runningFor: max(0, now.timeIntervalSince(started)),
            highSince: highSince, supervisor: group.supervisor, restartsItself: stops >= Self.respawnLimit,
            allowedActions: actions, members: group.members.map(\.identity), simulator: group.simulator,
            exemptionTarget: exemption)
        finding.supervisorHost = group.supervisorHost
        finding.runsInTerminal = group.runsInTerminal
        finding.terminalIdleFor = group.terminalLastInput.map { max(0, now.timeIntervalSince($0)) }
        // Only a title the root's executable name gave is replaced: a preset or an app names the work people know.
        if group.category != .simulator, group.preset == nil, ForgottenGrouping.bundlePath(of: root.command) == nil,
           let busiest = Self.busiestName(of: group.members),
           busiest != ForgottenGrouping.fileName(root.command) {
            finding.busiestName = String(busiest)
        }
        return finding
    }

    /// The executable name with the most CPU in this sample, summed over its processes: forty compilers at 10% each
    /// outweigh their driver at 50%. Nil when nothing used any.
    private static func busiestName(of members: [ProcessEntry]) -> Substring? {
        var totals: [Substring: Double] = [:]
        for member in members where member.cpuSampleAvailable && !member.command.isEmpty {
            totals[ForgottenGrouping.fileName(member.command), default: 0] += member.cpuPercent
        }
        return totals.filter { $0.value > 0 }.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
    }

    /// The same work across restarts: a simulator device, a preset only the arguments show, or an executable.
    private static func respawnKey(_ key: ForgottenGroupKey, executablePath: String, preset: ForgottenPreset?) -> String {
        if let udid = key.simulatorUDID { return "simulator:" + udid }
        if let preset, preset.isRecognizedByArguments { return "preset:" + preset.rawValue }
        return "path:" + executablePath
    }
}

/// A group as one snapshot shows it.
struct ForgottenGroup {
    let key: ForgottenGroupKey
    let root: ProcessEntry
    /// Root first.
    let members: [ProcessEntry]
    let category: ForgottenCategory
    let simulator: BootedSimulator?
    let supervisor: String?
    /// Sum of the members that have a sample; nil when none has one yet.
    let cpu: Double?
    /// The root's preset: the title must describe everything Stop ends, so a member never renames the tree.
    var preset: ForgottenPreset? = nil
    /// Any member is a container VM, wherever it sits in the tree.
    var containsVirtualMachine = false
    /// The first member, root first, that holds work in memory, wherever it sits in the tree.
    var heldWork: ForgottenPreset? = nil
    /// Sum of the members whose memory could be read; nil when none could.
    var residentBytes: UInt64? = nil
    /// The app a non-app supervisor runs in.
    var supervisorHost: String? = nil
    /// A member or the nearest ancestor with one has a controlling terminal.
    var runsInTerminal = false
    /// The latest input on those terminals whose time could be read.
    var terminalLastInput: Date? = nil
}

/// Splits one snapshot into groups. Every walk up the parent chain is memoized and bounded, so a table with a
/// cycle (a reused PID) or thousands of processes stays linear.
struct ForgottenGrouping {
    private let byPID: [Int32: ProcessEntry]
    private let simulators: [Int32: BootedSimulator]
    private let context: ForgottenContext
    private let processes: [ProcessEntry]

    static let maximumDepth = 128

    /// Apple's own code. Simulator runtimes live elsewhere and are judged as simulators.
    static let systemPrefixes = ["/System/", "/usr/libexec/", "/usr/sbin/", "/sbin/", "/Library/Apple/"]
    static let ownExecutables: Set<Substring> = ["MacPocket", "MacPocketHelper", "MacPocketWidget", "MacPocketNetworkFilter",
                                              "macpocket-probe"]
    static let shells: Set<Substring> = ["sh", "bash", "zsh", "fish", "dash", "tcsh", "csh", "ksh", "nu", "pwsh"]
    /// Places a person works in without a regular app: their descendants are supervised.
    static let supervisors: Set<Substring> = ["tmux", "screen", "zellij", "dtach", "abduco", "wezterm-mux-server", "sshd",
                                           "sshd-session", "mosh-server", "etserver", "xctest", "swiftpm-testing-helper"]
    /// Coding agent sessions someone works in from a terminal. Like a shell, the build or test run one starts can be
    /// forgotten; the session never is (stopping the tree once ended a Claude Code session and closed its tab).
    static let agentSessions: Set<Substring> = ["claude", "codex", "opencode", "cursor-agent", "crush", "goose", "antigravity"]

    /// The place a person works in that `path` is (a multiplexer, ssh, a test runner, a coding agent session), by the
    /// name the finding shows; nil for anything else.
    static func workplaceName(of path: String) -> Substring? {
        let name = fileName(path)
        if supervisors.contains(name) || agentSessions.contains(name) { return name }
        // Claude Code's native installer names its executable after the version.
        if path.contains("/.local/share/claude/versions/") { return "claude" }
        return nil
    }
    static let buildTools: Set<Substring> = [
        "swift-frontend", "swift-build", "swift-driver", "swiftc", "xcodebuild", "XCBBuildService", "SWBBuildService",
        "clang", "clang++", "cc1", "cc1plus", "ld", "ld64", "ld-prime", "cargo", "rustc", "make", "gmake", "ninja", "cmake",
        "bazel", "gradle", "go", "tsc",
    ]
    static let interpreters: Set<Substring> = ["node", "bun", "deno", "ruby", "php", "php-fpm", "java"]

    init(snapshot: ProcessSnapshot, simulators: [BootedSimulator], context: ForgottenContext) {
        processes = snapshot.processes
        byPID = Dictionary(snapshot.processes.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        self.simulators = Dictionary(simulators.map { ($0.launchdPID, $0) }, uniquingKeysWith: { first, _ in first })
        self.context = context
    }

    func groups() -> [ForgottenGroup] {
        var simulatorRoots: [Int32: Int32?] = [:]
        var candidates: [Int32: Bool] = [:]
        var roots: [Int32: Int32] = [:]
        var simulatorMembers: [Int32: [ProcessEntry]] = [:]
        var treeMembers: [Int32: [ProcessEntry]] = [:]

        for entry in processes {
            if let simulatorRoot = simulatorRoot(of: entry.pid, memo: &simulatorRoots) {
                if isOwnedByUser(entry) && entry.pid != context.ownPID { simulatorMembers[simulatorRoot, default: []].append(entry) }
            } else if isCandidate(entry.pid, memo: &candidates) {
                treeMembers[root(of: entry.pid, candidates: &candidates, memo: &roots), default: []].append(entry)
            }
        }

        var result: [ForgottenGroup] = []
        for (rootPID, members) in simulatorMembers {
            guard let root = byPID[rootPID], isOwnedByUser(root) else { continue }
            let simulator = simulators[rootPID]
            let supervisor: String? = switch simulator?.deviceSet {
            case .standard?: context.simulatorAppName
            case .previews?, .testing?: context.xcodeName
            case nil: context.simulatorAppName ?? context.xcodeName
            }
            result.append(ForgottenGroup(key: ForgottenGroupKey(root: root.identity, simulatorUDID: simulator?.udid), root: root,
                                         members: Self.rootFirst(members, root: rootPID), category: .simulator,
                                         simulator: simulator, supervisor: supervisor, cpu: Self.cpu(of: members),
                                         residentBytes: Self.residentBytes(of: members)))
        }
        for (rootPID, members) in treeMembers {
            guard let root = byPID[rootPID] else { continue }
            let category = members.map { Self.category(of: $0.command) }.max { $0.priority < $1.priority } ?? .other
            let ordered = Self.rootFirst(members, root: rootPID)
            let presets = ordered.compactMap { preset(of: $0) }
            let (supervisor, host) = supervisor(above: root)
            let terminals = terminals(of: ordered, root: root)
            result.append(ForgottenGroup(key: ForgottenGroupKey(root: root.identity), root: root,
                                         members: ordered, category: category, simulator: nil,
                                         supervisor: supervisor, cpu: Self.cpu(of: members),
                                         preset: preset(of: root),
                                         containsVirtualMachine: presets.contains { $0.isVirtualMachine },
                                         heldWork: presets.first { $0.holdsWorkInMemory },
                                         residentBytes: Self.residentBytes(of: members), supervisorHost: host,
                                         runsInTerminal: !terminals.isEmpty,
                                         terminalLastInput: terminals.compactMap { context.terminalLastInput[$0] }.max()))
        }
        return result
    }

    /// The `launchd_sim` this process runs under (itself included), or nil.
    private func simulatorRoot(of pid: Int32, memo: inout [Int32: Int32?]) -> Int32? {
        var chain: [Int32] = []
        var current = pid
        var found: Int32?
        while chain.count < Self.maximumDepth {
            if let known = memo[current] { found = known; break }
            guard current > 1, let entry = byPID[current], !chain.contains(current) else { break }
            chain.append(current)
            if Self.isLaunchdSim(entry.command) { found = current; break }
            current = entry.parentPID
        }
        for link in chain { memo[link] = found }
        return found
    }

    /// A process that may be part of a group: the person's own, not Apple's, not an app they see, not MacPocket, not a
    /// place they work in. A shell counts only when the work started it (its parent is a non-shell candidate) and it
    /// does not lead a job on a terminal; an interactive shell is where the person types, and is never stopped.
    private func isCandidate(_ pid: Int32, memo: inout [Int32: Bool]) -> Bool {
        if let known = memo[pid] { return known }
        memo[pid] = false   // a cycle through this PID ends here
        guard let entry = byPID[pid], isEligible(entry) else { return false }
        let name = Self.fileName(entry.command)
        var verdict = Self.workplaceName(of: entry.command) == nil
        if verdict && Self.shells.contains(name) {
            let parentName = byPID[entry.parentPID].map { Self.fileName($0.command) } ?? ""
            verdict = !context.interactiveShellPIDs.contains(pid) && !Self.shells.contains(parentName)
                && isCandidate(entry.parentPID, memo: &memo)
        }
        memo[pid] = verdict
        return verdict
    }

    private func root(of pid: Int32, candidates: inout [Int32: Bool], memo: inout [Int32: Int32]) -> Int32 {
        var chain: [Int32] = []
        var current = pid
        var root = pid
        while chain.count < Self.maximumDepth {
            if let known = memo[current] { root = known; break }
            chain.append(current)
            root = current
            guard let parent = byPID[current]?.parentPID, parent != current, !chain.contains(parent),
                  isCandidate(parent, memo: &candidates) else { break }
            current = parent
        }
        for link in chain { memo[link] = root }
        return root
    }

    /// The nearest living ancestor a person works in (a regular app, or a terminal multiplexer, ssh, test runner or
    /// coding agent session) and, when that is not an app, the app further up that hosts it (the terminal app).
    private func supervisor(above root: ProcessEntry) -> (name: String?, host: String?) {
        var current = root.parentPID
        var visited: Set<Int32> = [root.pid]
        var workplace: String?
        while current > 1, visited.insert(current).inserted, visited.count < Self.maximumDepth, let entry = byPID[current] {
            if let app = context.appNames[current] { return workplace.map { ($0, app) } ?? (app, nil) }
            if workplace == nil, let name = Self.workplaceName(of: entry.command) { workplace = String(name) }
            current = entry.parentPID
        }
        return (workplace, nil)
    }

    /// The terminals the work runs on: its members' and the nearest ancestor's that has one (what an agent session
    /// starts has no terminal of its own, the session does). A tree reparented to launchd has none: its terminal is
    /// gone, and the device number its members remember may be a new tab's now.
    private func terminals(of members: [ProcessEntry], root: ProcessEntry) -> Set<UInt32> {
        guard root.parentPID > 1 else { return [] }
        var found = Set(members.compactMap { context.controllingTerminals[$0.pid] })
        var current = root.parentPID
        var visited: Set<Int32> = [root.pid]
        while current > 1, visited.insert(current).inserted, visited.count < Self.maximumDepth, let entry = byPID[current] {
            if let device = context.controllingTerminals[current] {
                found.insert(device)
                break
            }
            current = entry.parentPID
        }
        return found
    }

    private func isOwnedByUser(_ entry: ProcessEntry) -> Bool {
        entry.identity.effectiveUserID == context.currentUserID && entry.identity.realUserID == context.currentUserID
            && context.currentUserID != 0
    }

    private func isEligible(_ entry: ProcessEntry) -> Bool {
        let path = entry.command
        return entry.pid > 1 && entry.pid != context.ownPID && isOwnedByUser(entry) && !path.isEmpty
            && !Self.systemPrefixes.contains(where: path.hasPrefix)
            && !context.protectedPaths.contains(where: path.hasPrefix)
            && !ProcessMonitor.isSessionCritical(path)
            && !Self.ownExecutables.contains(Self.fileName(path))
            && !context.visibleAppPIDs.contains(entry.pid) && context.appNames[entry.pid] == nil
    }

    static func isLaunchdSim(_ path: String) -> Bool { fileName(path) == "launchd_sim" }

    /// What the arguments showed (read only for `java` and `python`), else what the path shows.
    private func preset(of entry: ProcessEntry) -> ForgottenPreset? {
        context.argumentPresets[entry.pid] ?? ForgottenPreset.recognize(executablePath: entry.command)
    }

    /// The last path component. `URL(fileURLWithPath:)` costs a file system check per call, which dominated a pass.
    static func fileName(_ path: String) -> Substring {
        path.lastIndex(of: "/").map { path[path.index(after: $0)...] } ?? path[...]
    }

    static func category(of path: String) -> ForgottenCategory {
        let name = fileName(path)
        if name == "chrome-headless-shell" || name == "headless_shell" || path.contains("/ms-playwright/")
            || path.contains("/puppeteer/") || name == "Google Chrome for Testing" {
            return .headlessBrowser
        }
        if buildTools.contains(name) { return .buildTool }
        if interpreters.contains(name) || name.hasPrefix("python") || name == "Python" { return .devServer }
        return .other
    }

    /// The innermost `.app` folder that holds this executable.
    static func bundlePath(of executable: String) -> String? {
        guard let range = executable.range(of: ".app/Contents/MacOS/", options: .backwards) else { return nil }
        return String(executable[..<range.lowerBound]) + ".app"
    }

    private static func rootFirst(_ members: [ProcessEntry], root: Int32) -> [ProcessEntry] {
        members.sorted { ($0.pid == root ? 0 : 1, $0.pid) < ($1.pid == root ? 0 : 1, $1.pid) }
    }

    private static func residentBytes(of members: [ProcessEntry]) -> UInt64? {
        let sampled = members.filter(\.memorySampleAvailable)
        return sampled.isEmpty ? nil : sampled.reduce(0) { $0 &+ $1.residentBytes }
    }

    private static func cpu(of members: [ProcessEntry]) -> Double? {
        let sampled = members.filter(\.cpuSampleAvailable)
        return sampled.isEmpty ? nil : sampled.reduce(0) { $0 + $1.cpuPercent }
    }
}

extension ForgottenCategory {
    /// Which member decides a mixed group: the most specific kind of work wins.
    fileprivate var priority: Int {
        switch self {
        case .other: 0
        case .devServer: 1
        case .buildTool: 2
        case .headlessBrowser: 3
        case .simulator: 4
        }
    }
}
