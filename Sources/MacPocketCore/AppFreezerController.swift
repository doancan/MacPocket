import Darwin
import Foundation

/// A regular app that is running, as the freezer loop needs it.
public struct FreezerRunningApp: Equatable, Sendable {
    public let pid: pid_t
    public let bundleID: String
    public let isFrontmost: Bool
    /// The app's bundle folder with symlinks resolved, as process paths report it; nil when unknown.
    public let bundlePath: String?

    public init(pid: pid_t, bundleID: String, isFrontmost: Bool, bundlePath: String? = nil) {
        self.pid = pid
        self.bundleID = bundleID
        self.isFrontmost = isFrontmost
        self.bundlePath = bundlePath
    }
}

/// The running regular apps (NSWorkspace in the app).
@MainActor
public protocol RunningAppsReading: AnyObject {
    func runningApps() -> [FreezerRunningApp]
}

/// Delivers a signal to one process, only while its PID still belongs to the process that was recorded.
public protocol ProcessSignaling {
    func send(_ signal: Int32, to process: ProcessStamp)
}

public struct DarwinProcessSignaler: ProcessSignaling, Sendable {
    private let currentStamp: @Sendable (pid_t) -> ProcessStamp?

    public init() {
        self.init(currentStamp: DarwinProcessLineageReader.stamp(of:))
    }

    init(currentStamp: @escaping @Sendable (pid_t) -> ProcessStamp?) {
        self.currentStamp = currentStamp
    }

    public func send(_ signal: Int32, to process: ProcessStamp) {
        // kill(-1, …) would reach every process of the user and kill(0, …) our own group.
        guard process.pid > 1, process.pid != getpid() else { return }
        // A process that exited may have handed its PID to a new one: that one is not ours to stop or resume.
        // The check and the signal are microseconds apart, far less than a PID takes to come round again.
        guard currentStamp(process.pid) == process else { return }
        kill(process.pid, signal)
    }
}

/// What the loop needs to know about the Mac right now.
public struct FreezeConditions: Equatable, Sendable {
    public let onBattery: Bool
    /// Processes playing or recording sound. Nil when they could not be read; then nothing new is frozen, since
    /// freezing an app mid-call or mid-song is worse than leaving it running.
    public let audioClientPIDs: Set<pid_t>?

    public init(onBattery: Bool, audioClientPIDs: Set<pid_t>?) {
        self.onBattery = onBattery
        self.audioClientPIDs = audioClientPIDs
    }
}

/// The outcome of “Şimdi dondur”.
public enum FreezeNowResult: Equatable, Sendable {
    case frozen
    /// In front, protected, already frozen or no longer running.
    case notFreezable
    case playingAudio
    /// The audio state could not be read, so the app was left running.
    case audioUnknown
}

/// Why an app that is due to freeze is still running.
public enum FreezeHold: Equatable, Sendable {
    /// It (or one of its helpers) has sound input or output running.
    case audioInUse
    /// The audio state could not be read.
    case audioUnknown
}

/// A frozen app and the helper processes stopped with it.
public struct FrozenApp: Equatable, Sendable {
    public let bundleID: String
    public let origin: FreezeOrigin
    public let app: ProcessStamp
    /// Helpers stopped at freeze time; they are resumed even if they no longer report the app as responsible.
    public fileprivate(set) var helpers: [ProcessStamp]
}

/// The freeze loop: when to stop and resume which processes, and the record that lets the next launch resume what
/// a crashed run left stopped. NSWorkspace and `kill` are injected and the process table is passed in (the caller
/// reads it off the main thread), so the loop is testable without stopping anything.
@MainActor
public final class AppFreezerController {
    /// Frozen apps as "pid:bundleID" lines, the record 1.3.0 wrote (it stopped only the app). Read at recovery.
    nonisolated public static let legacyRecordKey = "MacPocket.freezer.frozen"
    /// Frozen apps with their helpers, each with its start time, so recovery can resume the helpers of an app that
    /// is gone and never signals a PID that now belongs to another process.
    nonisolated public static let recordKey = "MacPocket.freezer.frozenProcesses"

    private struct RecordEntry: Codable {
        let bundleID: String
        let app: ProcessStamp
        let helpers: [ProcessStamp]
    }

    public private(set) var settings: AppFreezerSettings
    public private(set) var frozen: [pid_t: FrozenApp] = [:]
    /// When each app was last seen leaving the front, or first seen in the background. Counting starts from
    /// MacPocket's own observation: an app's launch date says nothing about how long it has been in the back.
    private var backgroundSince: [pid_t: Date] = [:]
    /// Due apps left running because of sound, and when to look again. An app can hold its output open for days
    /// (a simulator, a muted game), so checking it every 15 s would read the process table and the audio state
    /// forever; the wait doubles from one minute up to `maximumHoldDelay` and restarts when the app stops being due.
    private var holdStates: [pid_t: (hold: FreezeHold, retryAt: Date, attempts: Int)] = [:]
    nonisolated static let firstHoldDelay: TimeInterval = 60
    nonisolated static let maximumHoldDelay: TimeInterval = 15 * 60

    /// Why each due app is still running, for the page.
    public var holds: [pid_t: FreezeHold] { holdStates.mapValues(\.hold) }

    /// Told every stopped process, in the order to resume them, each time the record changes and before any new
    /// stop: the guardian process (`AppFreezerGuardian`) resumes them if MacPocket ends without thawing.
    public var recordChanged: (([ProcessStamp]) -> Void)?

    private let apps: any RunningAppsReading
    private let signals: any ProcessSignaling
    private let store: UserDefaults
    private let ownPID: pid_t

    public init(settings: AppFreezerSettings, apps: any RunningAppsReading, signals: any ProcessSignaling,
                store: UserDefaults, ownPID: pid_t = getpid()) {
        self.settings = settings
        self.apps = apps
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

    /// Thaws what must thaw and freezes ruled apps past their delay. `processes` is the process table read just
    /// before; nil when it was not read, and then nothing new is frozen: the app's helpers are not known.
    public func evaluate(now: Date, conditions: FreezeConditions, processes: [ProcessLineage]?) {
        // Nothing to freeze and nothing frozen: skip scanning every running app.
        guard settings.hasWork || !frozen.isEmpty else { return }
        let running = apps.runningApps().filter { $0.pid > 1 && $0.pid != ownPID }
        let runningPIDs = Set(running.map(\.pid))
        // An exit MacPocket did not hear about.
        for pid in frozen.keys where !runningPIDs.contains(pid) { appTerminated(pid) }
        backgroundSince = backgroundSince.filter { runningPIDs.contains($0.key) }
        holdStates = holdStates.filter { runningPIDs.contains($0.key) }
        for app in running {
            if app.isFrontmost { backgroundSince[app.pid] = now }
            let since = backgroundSince[app.pid] ?? now
            backgroundSince[app.pid] = since
            switch decision(for: app, since: since, now: now, onBattery: conditions.onBattery) {
            case .freeze?:
                // Without the table nothing is decided: the helpers, which may be the ones playing, are unknown.
                guard let processes, !isHeld(app.pid, now: now) else { continue }
                guard let audio = conditions.audioClientPIDs else {
                    hold(app.pid, .audioUnknown, now: now)
                    continue
                }
                guard !isPlayingAudio(app, audio: audio, processes: processes, running: runningPIDs) else {
                    hold(app.pid, .audioInUse, now: now)
                    continue
                }
                holdStates[app.pid] = nil
                freeze(app, origin: .automatic, processes: processes, running: runningPIDs)
            case .thaw?:
                holdStates[app.pid] = nil
                thaw(app.pid, now: now)
            case nil:
                // Not due any more (in front, rule removed, plugged in): the next time it is due starts afresh.
                if frozen[app.pid] == nil { holdStates[app.pid] = nil }
            }
        }
    }

    /// True when `evaluate` would freeze an app now, so the caller knows to read the process table and the audio
    /// state first instead of on every check. Changes nothing. An app held back by sound is not due again until
    /// its wait is over.
    public func hasFreezeDue(now: Date, onBattery: Bool) -> Bool {
        guard settings.hasWork else { return false }
        return apps.runningApps().contains { app in
            guard app.pid > 1, app.pid != ownPID, !isHeld(app.pid, now: now), let since = backgroundSince[app.pid] else { return false }
            return decision(for: app, since: since, now: now, onBattery: onBattery) == .freeze
        }
    }

    /// Freezes a background app at the person's request. It stays frozen, rule or not, until they bring it
    /// forward, thaw it or turn the feature off.
    @discardableResult
    public func freezeNow(_ pid: pid_t, now: Date, audioClientPIDs: Set<pid_t>?, processes: [ProcessLineage]) -> FreezeNowResult {
        guard pid > 1, pid != ownPID, frozen[pid] == nil else { return .notFreezable }
        let running = apps.runningApps()
        guard let app = running.first(where: { $0.pid == pid }), !app.isFrontmost, AppFreezer.canFreeze(app.bundleID) else {
            return .notFreezable
        }
        let runningPIDs = Set(running.map(\.pid))
        guard let audio = audioClientPIDs else { return .audioUnknown }
        guard !isPlayingAudio(app, audio: audio, processes: processes, running: runningPIDs) else { return .playingAudio }
        return freeze(app, origin: .manual, processes: processes, running: runningPIDs) ? .frozen : .notFreezable
    }

    public func thaw(_ pid: pid_t, now: Date) {
        guard let app = frozen.removeValue(forKey: pid) else { return }
        resume(app)
        persist()
        backgroundSince[pid] = now
    }

    /// Resumes everything (quit, logout, the module or the feature turned off). Each app's delay starts again, so
    /// one resumed before logout is not frozen again seconds later while the session is still closing.
    public func thawAll(now: Date) {
        let all = frozen
        frozen = [:]
        for (pid, app) in all {
            resume(app)
            backgroundSince[pid] = now
        }
        persist()
    }

    public func appDeactivated(_ pid: pid_t, now: Date) {
        backgroundSince[pid] = now
    }

    /// Forgets an app that exited. A stopped app only exits when it is killed, and the helpers launchd started for
    /// it would stay stopped with nothing left to resume them, so the helpers recorded at freeze time are resumed.
    public func appTerminated(_ pid: pid_t) {
        backgroundSince[pid] = nil
        holdStates[pid] = nil
        guard let app = frozen.removeValue(forKey: pid) else { return }
        for helper in app.helpers { signals.send(SIGCONT, to: helper) }
        persist()
    }

    /// Forgets the background times (the module stopped; it starts counting afresh when it starts again).
    public func forgetObservations() {
        backgroundSince = [:]
        holdStates = [:]
    }

    private func decision(for app: FreezerRunningApp, since: Date, now: Date, onBattery: Bool) -> AppFreezer.Decision? {
        let state = AppFreezer.AppState(bundleID: app.bundleID, isFrontmost: app.isFrontmost, backgroundSince: since,
                                        frozen: frozen[app.pid]?.origin)
        return AppFreezer.decide(state, settings: settings, now: now, onBattery: onBattery)
    }

    private func isHeld(_ pid: pid_t, now: Date) -> Bool {
        holdStates[pid].map { now < $0.retryAt } ?? false
    }

    private func hold(_ pid: pid_t, _ hold: FreezeHold, now: Date) {
        let attempts = (holdStates[pid]?.attempts ?? 0) + 1
        let delay = min(Self.firstHoldDelay * pow(2, Double(min(attempts - 1, 10))), Self.maximumHoldDelay)
        holdStates[pid] = (hold, now + delay, attempts)
    }

    /// Sound often comes from a helper (a web page plays in Safari's WebContent process), so the whole family counts.
    private func isPlayingAudio(_ app: FreezerRunningApp, audio: Set<pid_t>, processes: [ProcessLineage],
                                running: Set<pid_t>) -> Bool {
        guard !audio.isEmpty else { return false }
        return audio.contains(app.pid) || AppProcessFamily.helpers(
            of: app.pid, appBundlePath: app.bundlePath, in: processes, ownPID: ownPID, otherApps: running.subtracting([app.pid])
        ).contains { audio.contains($0.pid) }
    }

    /// Stops the app, then its helpers. Each step is recorded before its signal, so a crash at any point leaves a
    /// record from which the next launch resumes everything that was stopped. The helpers come from the table read
    /// just before: one the app starts in the milliseconds since is not stopped and simply keeps running.
    @discardableResult
    private func freeze(_ app: FreezerRunningApp, origin: FreezeOrigin, processes: [ProcessLineage],
                        running: Set<pid_t>) -> Bool {
        // No row means the app started after the table was read; the next check freezes it.
        guard frozen[app.pid] == nil, let stamp = processes.first(where: { $0.pid == app.pid })?.stamp else { return false }
        frozen[app.pid] = FrozenApp(bundleID: app.bundleID, origin: origin, app: stamp, helpers: [])
        persist()
        signals.send(SIGSTOP, to: stamp)
        let helpers = AppProcessFamily.helpers(of: app.pid, appBundlePath: app.bundlePath, in: processes, ownPID: ownPID,
                                               otherApps: running.subtracting([app.pid]))
        frozen[app.pid]?.helpers = helpers
        persist()
        for helper in helpers { signals.send(SIGSTOP, to: helper) }
        return true
    }

    private func resume(_ app: FrozenApp) {
        Self.resume(app: app.app, helpers: app.helpers, signals: signals)
    }

    private func persist() {
        let entries = frozen.values.sorted { $0.app.pid < $1.app.pid }
            .map { RecordEntry(bundleID: $0.bundleID, app: $0.app, helpers: $0.helpers) }
        // Helpers before their app, the order `resume` uses.
        recordChanged?(entries.flatMap { $0.helpers + [$0.app] })
        guard !entries.isEmpty else {
            store.removeObject(forKey: Self.recordKey)
            return
        }
        do {
            store.set(try JSONEncoder().encode(entries), forKey: Self.recordKey)
        } catch {
            // Plain integers and strings always encode; the previous record stays, which only resumes more.
            assertionFailure("Freezer record not encodable: \(error)")
        }
    }

    /// Resumes what a previous run left stopped (it crashed or was killed): every recorded helper and app whose
    /// PID still has the recorded start time, also when the app itself has exited since. A 1.3.0 record names only
    /// apps (that version stopped nothing else); each is resumed if its PID still belongs to the same app.
    public static func recoverAfterCrash(store: UserDefaults, apps: any RunningAppsReading, signals: any ProcessSignaling,
                                         ownPID: pid_t = getpid(),
                                         currentStamp: (pid_t) -> ProcessStamp? = DarwinProcessLineageReader.stamp(of:)) {
        let entries = store.data(forKey: recordKey).flatMap { try? JSONDecoder().decode([RecordEntry].self, from: $0) } ?? []
        for entry in entries {
            resume(app: entry.app, helpers: entry.helpers, signals: signals, skipping: ownPID)
        }
        let legacy = store.stringArray(forKey: legacyRecordKey) ?? []
        let running = legacy.isEmpty ? [] : apps.runningApps()
        for line in legacy {
            let parts = line.split(separator: ":", maxSplits: 1).map(String.init)
            guard parts.count == 2, let pid = pid_t(parts[0]), pid > 1, pid != ownPID,
                  running.contains(where: { $0.pid == pid && $0.bundleID == parts[1] }),
                  let stamp = currentStamp(pid) else { continue }
            signals.send(SIGCONT, to: stamp)
        }
        // Only after resuming: a crash during recovery leaves the record for the launch after.
        store.removeObject(forKey: recordKey)
        store.removeObject(forKey: legacyRecordKey)
    }

    /// Helpers first: an app that wakes up before its helpers can take a still-stopped WebContent process for a
    /// hung one and reload or close the page.
    private static func resume(app: ProcessStamp, helpers: [ProcessStamp], signals: any ProcessSignaling,
                               skipping ownPID: pid_t? = nil) {
        for helper in helpers where helper.pid != ownPID { signals.send(SIGCONT, to: helper) }
        if app.pid != ownPID { signals.send(SIGCONT, to: app) }
    }
}
