import AppKit
import Combine
import Darwin
import MacPocketCore
import SwiftUI

/// Connects the freeze loop (`AppFreezerController`) to NSWorkspace: activation, deactivation and exit
/// notifications, a 15 s check, and thawing everything before logout, shutdown, quit and a termination signal.
@MainActor
final class AppFreezerService: ObservableObject {
    static let shared = AppFreezerService()
    #if DEBUG
    private let moduleProbe = ModuleServiceProbe("AppFreezerService")
    #endif
    @Published private(set) var moduleRunning = false

    @Published var settings: AppFreezerSettings {
        didSet {
            guard settings != oldValue else { return }
            settings.save(to: defaults)
            controller.apply(settings, now: Date())
            evaluate()
        }
    }
    /// Frozen apps by process ID.
    @Published private(set) var frozen: [pid_t: FrozenApp] = [:]
    /// The app “Şimdi dondur” is checking (the process table and audio are read first), so it can't be pressed twice.
    @Published private(set) var pendingFreeze: pid_t?
    /// Why the last “Şimdi dondur” or rule change did not do what was asked.
    @Published private(set) var notice: String?
    /// Apps due to freeze that are still running because of sound.
    @Published private(set) var holds: [pid_t: FreezeHold] = [:]

    private let controller: AppFreezerController
    /// Resumes the frozen apps if MacPocket ends without thawing them (crash, forced quit, SIGKILL).
    private let guardian = AppFreezerGuardianLink()
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    /// The process table being read for a freeze, off the main thread; one at a time.
    private var scan: Task<Void, Never>?
    private var freezeTask: Task<Void, Never>?
    private var terminationWatch: TerminationSignalWatch?
    /// Signals that end MacPocket without the normal quit (`kill`, `launchctl`, Ctrl-C or a closed terminal for
    /// a development run). Without a handler the frozen apps would stay stopped until the next launch.
    private static let terminationSignals = [SIGTERM, SIGINT, SIGHUP]
    /// Set when logout, restart or shutdown begins: nothing is frozen until then, so every app can answer
    /// loginwindow's quit request. macOS says nothing when the person cancels, hence a time limit.
    private var sessionEndingUntil: Date?
    private static let sessionEndGrace: TimeInterval = 10 * 60
    private let defaults: UserDefaults
    private var settingsObserver: AnyCancellable?

    /// `shared` in the app; tests pass their own preferences, which also hold the freeze record.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let settings = AppFreezerSettings.load(from: defaults)
        self.settings = settings
        controller = AppFreezerController(settings: settings, apps: WorkspaceRunningApps(), signals: DarwinProcessSignaler(),
                                          store: defaults)
        controller.recordChanged = { [guardian] stamps in guardian.update(stamps) }
        // Settings › Import and Reset write the preferences directly; this follows them, so the next edit does not
        // save the older copy over them. The service's own save reads back equal and changes nothing.
        settingsObserver = DefaultsKeyObserver.shared.observe([AppFreezerSettings.storageKey], in: defaults) { [weak self] in
            guard let self else { return }
            let stored = AppFreezerSettings.load(from: self.defaults)
            if self.settings != stored { self.settings = stored }
        }
    }

    func stopForModule() {
        moduleRunning = false
        timer?.invalidate()
        timer = nil
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        observers = []
        cancelPendingFreezes()
        thawAll()
        removeTerminationHandlers()
        // After the thaw, which restarts each app's delay: the module is off, so those times would go stale.
        controller.forgetObservations()
    }

    func start() {
        guard !moduleRunning, PocketModule.freezer.isAvailable() else { return }
        moduleRunning = true
        installTerminationHandlers()
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            MainActor.assumeIsolated {
                // Resume before the app tries to draw, so it never shows a spinning cursor.
                if let pid { self?.thaw(pid) }
                self?.evaluate()
            }
        })
        observers.append(center.addObserver(forName: NSWorkspace.didDeactivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            MainActor.assumeIsolated { if let pid { self?.controller.appDeactivated(pid, now: Date()) } }
        })
        observers.append(center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            MainActor.assumeIsolated {
                guard let self, let pid else { return }
                self.controller.appTerminated(pid)
                self.publish()
            }
        })
        // A stopped app cannot answer loginwindow's quit request, which would hold up logout, restart and
        // shutdown, and MacPocket's own termination may come too late.
        observers.append(center.addObserver(forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.sessionEndingUntil = Date().addingTimeInterval(Self.sessionEndGrace)
                self?.cancelPendingFreezes()
                self?.thawAll()
            }
        })
        let timer = Timer(timeInterval: 15, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.evaluate() } }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        evaluate()
    }

    /// Resumes everything (quit, logout, or the feature turned off).
    func thawAll() {
        controller.thawAll(now: Date())
        publish()
    }

    /// Runs the loop. Thawing needs nothing more; freezing needs the process table (to find the app's helpers)
    /// and the audio state (from CoreAudio), which are read off the main thread and only when an app is due.
    func evaluate() {
        guard mayFreeze else { return }
        let onBattery = Self.onBattery()
        controller.evaluate(now: Date(), conditions: FreezeConditions(onBattery: onBattery, audioClientPIDs: nil), processes: nil)
        publish()
        guard scan == nil, controller.hasFreezeDue(now: Date(), onBattery: onBattery) else { return }
        scan = Task { [weak self] in
            let snapshot = await Self.readSnapshot()
            guard let self, !Task.isCancelled else { return }
            self.scan = nil
            // Logout may have begun or the module stopped while the snapshot was read.
            guard self.mayFreeze else { return }
            self.controller.evaluate(now: Date(), conditions: FreezeConditions(onBattery: Self.onBattery(), audioClientPIDs: snapshot.audio),
                                     processes: snapshot.table)
            self.publish()
        }
    }

    /// Freezes a background app until the person brings it forward or thaws it, unless it is playing or recording
    /// sound. Needs the module running: its observers are what thaw the app when it comes forward.
    func freezeNow(_ pid: pid_t, name: String) {
        guard mayFreeze, pendingFreeze == nil else { return }
        pendingFreeze = pid
        notice = nil
        freezeTask = Task { [weak self] in
            let snapshot = await Self.readSnapshot()
            // A cancelled task was already cleared by `cancelPendingFreezes`; a newer freeze may own these fields.
            guard let self, !Task.isCancelled else { return }
            self.pendingFreeze = nil
            self.freezeTask = nil
            guard self.mayFreeze else { return }
            switch self.controller.freezeNow(pid, now: Date(), audioClientPIDs: snapshot.audio, processes: snapshot.table) {
            case .frozen:
                break
            case .notFreezable:
                // The button is off for the app in front and protected apps, so it came forward or quit meanwhile.
                self.notice = String(localized: "\(name) dondurulamadı: bu arada öne geçti ya da kapandı.")
            case .playingAudio:
                self.notice = String(localized: "\(name) ses çaldığı ya da kaydettiği için dondurulmadı.")
            case .audioUnknown:
                self.notice = String(localized: "\(name) dondurulmadı: ses çalıp çalmadığı okunamadı.")
            }
            self.publish()
        }
    }

    func show(notice: String) { self.notice = notice }

    func dismissNotice() { notice = nil }

    private static func onBattery() -> Bool { PowerInspector.isOnBatteryPower() }

    func thaw(_ pid: pid_t) {
        controller.thaw(pid, now: Date())
        publish()
    }

    /// Resumes a suspended app before the Window Switcher focuses one of its windows.
    static func resumeFrozen(_ pid: pid_t) { shared.thaw(pid) }

    private var isSessionEnding: Bool { sessionEndingUntil.map { Date() < $0 } ?? false }
    /// Checked again after every wait: logout or the module's stop can arrive while the table is read.
    private var mayFreeze: Bool { moduleRunning && !isSessionEnding }

    private func cancelPendingFreezes() {
        scan?.cancel()
        scan = nil
        freezeTask?.cancel()
        freezeTask = nil
        pendingFreeze = nil
    }

    /// The process table (hundreds of `proc_pidinfo` calls) and which processes have sound running (nil when
    /// unreadable), read together off the main thread.
    private static func readSnapshot() async -> (table: [ProcessLineage], audio: Set<pid_t>?) {
        await Task.detached(priority: .userInitiated) {
            (DarwinProcessLineageReader().lineages(), AudioActivity.activeClientPIDs())
        }.value
    }

    private func publish() {
        if frozen != controller.frozen { frozen = controller.frozen }
        let currentHolds = controller.holds
        if holds != currentHolds { holds = currentHolds }
    }

    /// Thaws, then ends MacPocket the way the signal would have, so `kill` still means quit.
    private func installTerminationHandlers() {
        guard terminationWatch == nil else { return }
        terminationWatch = TerminationSignalWatch(signals: Self.terminationSignals) { [weak self] number in
            self?.thawAll()
            TerminationSignalWatch.endProcess(with: number)
        }
    }

    private func removeTerminationHandlers() {
        terminationWatch?.cancel()
        terminationWatch = nil
    }

    /// After a crash or a forced quit, resumes the apps and helpers the previous run left frozen.
    static func recoverAfterCrash() {
        AppFreezerController.recoverAfterCrash(store: .standard, apps: WorkspaceRunningApps(), signals: DarwinProcessSignaler())
    }
}

/// The regular apps NSWorkspace reports, as the freeze loop sees them.
@MainActor
private final class WorkspaceRunningApps: RunningAppsReading {
    func runningApps() -> [FreezerRunningApp] {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        return NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.activationPolicy == .regular, !app.isTerminated, let bundleID = app.bundleIdentifier else { return nil }
            // Process paths are resolved (/Applications/Safari.app may be a link into a cryptex), so the bundle is too.
            return FreezerRunningApp(pid: app.processIdentifier, bundleID: bundleID, isFrontmost: app.processIdentifier == front,
                                     bundlePath: app.bundleURL?.resolvingSymlinksInPath().path)
        }
    }
}

#if DEBUG
extension AppFreezerService {
    var moduleDiagnosticResources: [String: Int] { ["observers": observers.count, "timer": timer?.isValid == true ? 1 : 0, "frozen": frozen.count,
                                                          "signalHandlers": terminationWatch?.isActive == true ? 1 : 0] }
}
#endif
