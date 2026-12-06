import Darwin
import Foundation

/// A regular app that is running, as the freezer loop needs it.
public struct FreezerRunningApp: Equatable, Sendable {
    public let pid: pid_t
    public let bundleID: String
    public let isFrontmost: Bool

    public init(pid: pid_t, bundleID: String, isFrontmost: Bool) {
        self.pid = pid
        self.bundleID = bundleID
        self.isFrontmost = isFrontmost
    }
}

/// The running regular apps (NSWorkspace in the app).
@MainActor
public protocol RunningAppsReading: AnyObject {
    func runningApps() -> [FreezerRunningApp]
}

/// Delivers a signal to one process.
public protocol ProcessSignaling {
    func send(_ signal: Int32, to pid: pid_t)
}

public struct DarwinProcessSignaler: ProcessSignaling {
    public init() {}

    public func send(_ signal: Int32, to pid: pid_t) {
        // kill(-1, …) would reach every process of the user and kill(0, …) our own group.
        guard pid > 1, pid != getpid() else { return }
        kill(pid, signal)
    }
}

/// A frozen app and the helper processes stopped with it.
public struct FrozenApp: Equatable, Sendable {
    public let bundleID: String
    public let origin: FreezeOrigin
    /// Helpers stopped at freeze time; they are resumed even if they no longer report the app as responsible.
    public fileprivate(set) var helpers: [pid_t]
}

/// The freeze loop: when to stop and resume which processes, and the record that lets the next launch resume what
/// a crashed run left stopped. NSWorkspace, the process table and `kill` are injected, so the loop is testable
/// without stopping anything.
@MainActor
public final class AppFreezerController {
    /// Frozen apps by process ID, stored as "pid:bundleID" lines (the format 1.3.0 wrote, so its record recovers).
    nonisolated public static let recordKey = "MacPocket.freezer.frozen"

    public private(set) var settings: AppFreezerSettings
    public private(set) var frozen: [pid_t: FrozenApp] = [:]
    /// When each app was last seen leaving the front, or first seen in the background. Counting starts from
    /// MacPocket's own observation: an app's launch date says nothing about how long it has been in the back.
    private var backgroundSince: [pid_t: Date] = [:]

    private let apps: any RunningAppsReading
    private let processes: any ProcessLineageReading
    private let signals: any ProcessSignaling
    private let store: UserDefaults
    private let ownPID: pid_t

    public init(settings: AppFreezerSettings, apps: any RunningAppsReading, processes: any ProcessLineageReading,
                signals: any ProcessSignaling, store: UserDefaults, ownPID: pid_t = getpid()) {
        self.settings = settings
        self.apps = apps
        self.processes = processes
        self.signals = signals
        self.store = store
        self.ownPID = ownPID
    }

    /// Takes new settings; the next `evaluate` acts on them. Turning the feature off releases every frozen app at
    /// once, manual freezes included: the switch is the person's way to say "stop freezing".
    public func apply(_ newSettings: AppFreezerSettings, now: Date) {
        let turnedOff = settings.enabled && !newSettings.enabled
        settings = newSettings
        if turnedOff { thawAll(now: now) }
    }

    public func evaluate(now: Date) {
        // Nothing to freeze and nothing frozen: skip scanning every running app.
        guard settings.hasWork || !frozen.isEmpty else { return }
        let running = apps.runningApps().filter { $0.pid > 1 && $0.pid != ownPID }
        let runningPIDs = Set(running.map(\.pid))
        // An exit MacPocket did not hear about.
        for pid in frozen.keys where !runningPIDs.contains(pid) { appTerminated(pid) }
        backgroundSince = backgroundSince.filter { runningPIDs.contains($0.key) }
        for app in running {
            if app.isFrontmost { backgroundSince[app.pid] = now }
            let since = backgroundSince[app.pid] ?? now
            backgroundSince[app.pid] = since
            let state = AppFreezer.AppState(bundleID: app.bundleID, isFrontmost: app.isFrontmost, backgroundSince: since,
                                            frozen: frozen[app.pid]?.origin)
            switch AppFreezer.decide(state, settings: settings, now: now) {
            case .freeze?: freeze(app, origin: .automatic)
            case .thaw?: thaw(app.pid, now: now)
            case nil: break
            }
        }
    }

    /// Freezes a background app at the person's request. It stays frozen, rule or not, until they bring it
    /// forward, thaw it or turn the feature off. Returns false when the app can't be frozen.
    @discardableResult
    public func freezeNow(_ pid: pid_t, now: Date) -> Bool {
        guard pid > 1, pid != ownPID, frozen[pid] == nil,
              let app = apps.runningApps().first(where: { $0.pid == pid }),
              !app.isFrontmost, AppFreezer.canFreeze(app.bundleID) else { return false }
        freeze(app, origin: .manual)
        return true
    }

    public func thaw(_ pid: pid_t, now: Date) {
        guard let app = frozen.removeValue(forKey: pid) else { return }
        persist()
        resume(pid, helpers: app.helpers)
        backgroundSince[pid] = now
    }

    /// Resumes everything (quit, logout, the module or the feature turned off). Each app's delay starts again, so
    /// one resumed before logout is not frozen again seconds later while the session is still closing.
    public func thawAll(now: Date) {
        let all = frozen
        frozen = [:]
        persist()
        for (pid, app) in all {
            resume(pid, helpers: app.helpers)
            backgroundSince[pid] = now
        }
    }

    public func appDeactivated(_ pid: pid_t, now: Date) {
        backgroundSince[pid] = now
    }

    /// Forgets an app that exited. A stopped app only exits when it is killed, and the helpers launchd started for
    /// it would stay stopped with nothing left to resume them, so the helpers recorded at freeze time are resumed.
    /// The app's own PID is not signalled: it may already belong to another process.
    public func appTerminated(_ pid: pid_t) {
        backgroundSince[pid] = nil
        guard let app = frozen.removeValue(forKey: pid) else { return }
        persist()
        for helper in app.helpers where helper > 1 && helper != ownPID { signals.send(SIGCONT, to: helper) }
    }

    /// Forgets the background times (the module stopped; it starts counting afresh when it starts again).
    public func forgetObservations() {
        backgroundSince = [:]
    }

    private func freeze(_ app: FreezerRunningApp, origin: FreezeOrigin) {
        guard frozen[app.pid] == nil else { return }
        // Record first: a crash right after the signal must still leave something the next launch can resume.
        frozen[app.pid] = FrozenApp(bundleID: app.bundleID, origin: origin, helpers: [])
        persist()
        // The app stops before its helpers are listed, so it cannot start a new one in between.
        signals.send(SIGSTOP, to: app.pid)
        let helpers = Self.helpers(of: app.pid, processes: processes, apps: apps, ownPID: ownPID)
        for helper in helpers { signals.send(SIGSTOP, to: helper) }
        frozen[app.pid]?.helpers = helpers
    }

    private func resume(_ pid: pid_t, helpers stopped: [pid_t]) {
        Self.resume(pid, helpers: stopped, processes: processes, apps: apps, signals: signals, ownPID: ownPID)
    }

    private func persist() {
        store.set(frozen.map { "\($0.key):\($0.value.bundleID)" }.sorted(), forKey: Self.recordKey)
    }

    /// Resumes the apps a previous run left frozen (it crashed or was killed), if each PID still belongs to the
    /// same app, together with every helper the app is responsible for now. The record keeps the 1.3.0 format and
    /// names only apps, so helpers of an app that was killed between the crash and this launch are not found.
    public static func recoverAfterCrash(store: UserDefaults, apps: any RunningAppsReading,
                                         processes: any ProcessLineageReading, signals: any ProcessSignaling,
                                         ownPID: pid_t = getpid()) {
        let record = store.stringArray(forKey: recordKey) ?? []
        store.removeObject(forKey: recordKey)
        guard !record.isEmpty else { return }
        let running = apps.runningApps()
        for line in record {
            let parts = line.split(separator: ":", maxSplits: 1).map(String.init)
            guard parts.count == 2, let pid = pid_t(parts[0]), pid > 1, pid != ownPID,
                  running.contains(where: { $0.pid == pid && $0.bundleID == parts[1] }) else { continue }
            resume(pid, helpers: [], processes: processes, apps: apps, signals: signals, ownPID: ownPID)
        }
    }

    private static func resume(_ pid: pid_t, helpers stopped: [pid_t], processes: any ProcessLineageReading,
                               apps: any RunningAppsReading, signals: any ProcessSignaling, ownPID: pid_t) {
        signals.send(SIGCONT, to: pid)
        let current = helpers(of: pid, processes: processes, apps: apps, ownPID: ownPID)
        for helper in Set(stopped).union(current).sorted() where helper > 1 && helper != ownPID {
            signals.send(SIGCONT, to: helper)
        }
    }

    private static func helpers(of pid: pid_t, processes: any ProcessLineageReading, apps: any RunningAppsReading,
                                ownPID: pid_t) -> [pid_t] {
        let otherApps = Set(apps.runningApps().map(\.pid)).subtracting([pid])
        return AppProcessFamily.helpers(of: pid, in: processes.lineages(), ownPID: ownPID, otherApps: otherApps)
    }
}
