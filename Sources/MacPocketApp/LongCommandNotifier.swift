import Combine
import Darwin
import Foundation
import MacPocketCore
import UserNotifications

/// The automatic side of "Notify When Finished": while the setting is on, looks every half minute for known long jobs
/// typed in a terminal (`LongCommands`) that have run for two minutes, and hands each to `ProcessFinishWatcher` once.
/// Off by default; it never asks for notification permission on its own (the setting does, when it is turned on).
/// MacPocket's own Homebrew runs have no terminal, so they never get a notice from here.
@MainActor
final class LongCommandNotifier {
    static let shared = LongCommandNotifier()
    static let enabledKey = "MacPocket.processes.notifyLongCommands"
    static let interval: Duration = .seconds(30)

    private let defaults: UserDefaults
    private let watcher: ProcessFinishWatcher
    private let authorized: () async -> Bool
    /// A sampler of its own, so its long interval doesn't disturb the CPU baselines of the process list.
    private let monitor = ProcessMonitor(maximumSampleGap: 120)
    private var loop: Task<Void, Never>?
    private var settingObservation: AnyCancellable?
    /// Jobs already handed over (or refused): one notice per run, even if the person turns that watch off.
    private var handled: Set<ProcessIdentity> = []
    /// Each candidate's job, read once per run; only the job's name is kept, never the arguments.
    private var jobs: [ProcessIdentity: String?] = [:]

    init(defaults: UserDefaults = .standard, watcher: ProcessFinishWatcher = .shared,
         authorized: @escaping () async -> Bool = LongCommandNotifier.notificationsAuthorized) {
        self.defaults = defaults
        self.watcher = watcher
        self.authorized = authorized
    }

    var isEnabled: Bool { defaults.bool(forKey: Self.enabledKey) }

    /// Follows the setting from launch on.
    func start() {
        apply()
        settingObservation = DefaultsKeyObserver.shared.observe([Self.enabledKey], in: defaults) { [weak self] in self?.apply() }
    }

    /// Starts or stops the loop to match the setting.
    func apply() {
        guard isEnabled else {
            loop?.cancel()
            loop = nil
            handled = []
            jobs = [:]
            return
        }
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.pass()
                try? await Task.sleep(for: Self.interval)
            }
        }
    }

    /// One look at the process list. Only the user's own candidates on a terminal have their arguments read.
    func pass(now: Date = Date()) async {
        guard await authorized() else { return }
        let monitor = monitor
        let known = jobs
        let userID = getuid()
        let found: (processes: [ProcessEntry], terminals: [Int32: UInt32], jobs: [ProcessIdentity: String?])? =
            await Task.detached(priority: .utility) {
                guard let snapshot = try? await monitor.snapshot() else { return nil }
                let candidates = snapshot.processes.filter {
                    $0.identity.effectiveUserID == userID && LongCommands.isCandidate(executablePath: $0.command)
                }
                let terminals = ForgottenTerminals.controllingTerminals(among: candidates, userID: userID)
                var jobs: [ProcessIdentity: String?] = [:]
                let reader = DarwinProcessArguments()
                for entry in candidates where terminals[entry.pid] != nil {
                    if let job = known[entry.identity] { jobs[entry.identity] = job; continue }
                    // Read again next pass when the arguments can't be read or the PID changed hands meanwhile.
                    guard let arguments = reader.arguments(of: entry.pid), ProcessMonitor.isRunning(entry.identity) else { continue }
                    jobs[entry.identity] = LongCommands.job(executablePath: entry.command, arguments: arguments)
                }
                return (candidates, terminals, jobs)
            }.value
        guard let found, !Task.isCancelled, isEnabled else { return }
        jobs = found.jobs
        let live = Set(found.processes.map(\.identity))
        handled = handled.intersection(live)
        var byPID: [Int32: String] = [:]
        for entry in found.processes { if let job = found.jobs[entry.identity] ?? nil { byPID[entry.pid] = job } }
        for (entry, job) in LongCommands.toWatch(among: found.processes, jobs: byPID, terminals: found.terminals,
                                                  userID: userID, now: now, handled: handled) {
            handled.insert(entry.identity)
            _ = await watcher.watch(entry, name: job)
        }
    }

    /// Whether notifications may be shown, without asking: the loop never puts up the permission prompt.
    static func notificationsAuthorized() async -> Bool {
        guard PocketAlertNotifier.isAvailable else { return false }
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        return status == .authorized || status == .provisional
    }
}
