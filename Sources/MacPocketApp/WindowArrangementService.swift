import AppKit
import ApplicationServices
import MacPocketCore
import MacPocketUI

/// Remembers where windows are for each display setup and puts them back when the same displays return.
///
/// When macOS reports a display change it has already moved the windows, so an arrangement is only ever read
/// while a setup is steady: every `snapshotInterval`, before sleep, and on request. After a change the snapshots
/// pause until the displays have settled and the windows are back.
@MainActor
final class WindowArrangementService: ObservableObject {
    static let shared = WindowArrangementService()

    @Published private(set) var store: WindowArrangementStore
    @Published private(set) var currentSetup: String
    @Published private(set) var busy = false
    @Published private(set) var lastResult: String?

    private let defaults: UserDefaults
    private let system: WindowArrangementSystem
    private let sleep: @Sendable (Duration) async throws -> Void
    private var automatic = false
    private var excluded: Set<String> = []
    private var snapshotTimer: Timer?
    private var settling: Task<Void, Never>?
    /// The background work of the restore in progress; turning the module off stops it between windows.
    private var restoring: Task<Int?, Never>?
    private var observers: [NSObjectProtocol] = []
    /// Bumped by every display change: a window read that started before it must not be saved under either setup.
    private var generation: UInt64 = 0
    /// The setup before the current burst of display changes, and whether the burst includes a wake from sleep.
    private var setupBeforeChange: String?
    private var wokeFromSleep = false
    /// A restore of this burst has moved windows: another change needs one too, even when the displays end up as they
    /// were before the burst.
    private var restoreUnsettled = false

    private static let snapshotInterval: TimeInterval = 30
    /// macOS sends several changes while a display connects; the windows are moved once they stop.
    private static let settleDelay: Duration = .seconds(3)
    /// How often a pending restore checks whether a running Save has finished.
    private static let busyPollDelay: Duration = .seconds(1)
    /// Time for apps to finish moving their windows before the next snapshot.
    private static let resumeDelay: Duration = .seconds(5)

    init(defaults: UserDefaults = .standard, system: WindowArrangementSystem = .live,
         sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.defaults = defaults
        self.system = system
        self.sleep = sleep
        store = WindowArrangementStore.load(from: defaults)
        currentSetup = WindowArrangementSetup.key(system.displays())
    }

    var saved: WindowArrangement? { store.arrangement(for: currentSetup) }

    /// Follows the module and the setting; with `automatic` off only Save and Restore work.
    func update(running: Bool, settings: WindowLayoutSettings) {
        excluded = Set(settings.arrangementExcludedBundleIDs)
        // A restore pressed on the page runs with automatic restoring off too, so it is stopped here.
        if !running { restoring?.cancel() }
        let wanted = running && settings.restoresArrangement
        guard wanted != automatic else { return }
        automatic = wanted
        wanted ? startWatching() : stopWatching()
    }

    private func startWatching() {
        refreshSetup()
        let timer = Timer(timeInterval: Self.snapshotInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.snapshotIfSteady() }
        }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        snapshotTimer = timer
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil,
                                                                queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.displaysChanged(wokeFromSleep: false) }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil,
                                                                           queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.displaysChanged(wokeFromSleep: true) }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil,
                                                                           queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.snapshotIfSteady() }
        })
        snapshotIfSteady()
    }

    private func stopWatching() {
        snapshotTimer?.invalidate()
        snapshotTimer = nil
        settling?.cancel()
        settling = nil
        setupBeforeChange = nil
        wokeFromSleep = false
        restoreUnsettled = false
        observers.forEach {
            NotificationCenter.default.removeObserver($0)
            NSWorkspace.shared.notificationCenter.removeObserver($0)
        }
        observers = []
        generation &+= 1
    }

    // MARK: Saving

    /// Save in Window Layout: works with automatic restoring off too.
    func saveNow() async {
        guard system.accessibilityTrusted(), !busy else { return }
        refreshSetup()
        guard let count = await snapshot(generation: generation) else {
            refreshSetup()
            lastResult = String(localized: "Ekranlar değişti, kaydedilmedi. Yeniden dene.")
            return
        }
        lastResult = String(localized: "Kaydedildi: \(Self.windows(count)).")
    }

    private func snapshotIfSteady() {
        guard automatic, settling == nil, !busy, system.accessibilityTrusted() else { return }
        let started = generation
        Task { await snapshot(generation: started) }
    }

    /// Reads every window and saves it under the current setup; nil when the displays changed meanwhile.
    @discardableResult
    private func snapshot(generation started: UInt64) async -> Int? {
        busy = true
        defer { busy = false }
        let setup = currentSetup
        let apps = system.applications()
        let excluded = excluded
        let read = system.windows
        let windows = await Task.detached(priority: .utility) { apps.flatMap { read($0).map(\.window) } }.value
            .filter { !excluded.contains($0.bundleID) }
        let setupNow = WindowArrangementSetup.key(system.displays())
        guard WindowArrangementTiming.keepsRead(startedIn: started, finishedIn: generation, setupAtStart: setup,
                                                setupNow: setupNow, windowCount: windows.count) else {
            return started == generation && setup == setupNow ? 0 : nil
        }
        store.save(WindowArrangement(setup: setup, windows: windows, savedAt: Date()))
        store.save(to: defaults)
        return windows.count
    }

    // MARK: Restoring

    /// Restore in Window Layout.
    func restoreNow() async {
        guard system.accessibilityTrusted(), !busy else { return }
        refreshSetup()
        guard let saved, let moved = await restore(saved) else { return }
        lastResult = String(localized: "Yerine kondu: \(Self.windows(moved)).")
    }

    func displaysChanged(wokeFromSleep woke: Bool) {
        generation &+= 1
        if settling == nil { setupBeforeChange = currentSetup }
        wokeFromSleep = wokeFromSleep || woke
        settling?.cancel()
        settling = Task { [weak self, sleep] in
            try? await sleep(Self.settleDelay)
            guard !Task.isCancelled, let self else { return }
            let before = self.setupBeforeChange ?? self.currentSetup
            self.refreshSetup()
            // The restore stays pending while a Save runs (it owns the busy flag); `settling` stays set so the
            // periodic snapshot cannot overwrite this setup's arrangement with macOS's moved windows.
            var decision = self.decisionAfterSettling(before: before)
            while decision == .waitForIdle {
                try? await sleep(Self.busyPollDelay)
                guard !Task.isCancelled else { return }
                decision = self.decisionAfterSettling(before: before)
            }
            if decision == .restoreThenResume, let saved = self.saved, self.system.accessibilityTrusted() {
                self.restoreUnsettled = true
                if let moved = await self.restore(saved), moved > 0 { self.lastResult = String(localized: "Ekranlar değişti; yerine kondu: \(Self.windows(moved)).") }
                try? await sleep(Self.resumeDelay)
            }
            guard !Task.isCancelled else { return }
            self.setupBeforeChange = nil
            self.wokeFromSleep = false
            self.restoreUnsettled = false
            self.settling = nil
        }
    }

    private func decisionAfterSettling(before: String) -> WindowArrangementTiming.AfterSettling {
        WindowArrangementTiming.afterSettling(hasSavedArrangement: saved != nil, setupBefore: before, setupNow: currentSetup,
                                              wokeFromSleep: wokeFromSleep || restoreUnsettled, busy: busy)
    }

    /// The number of windows moved; nil when the restore was stopped before it finished.
    private func restore(_ arrangement: WindowArrangement) async -> Int? {
        busy = true
        defer { busy = false }
        let apps = system.applications().filter { !excluded.contains($0.bundleID) }
        let displays = Self.accessibilityFrames(of: system.displays())
        let excluded = excluded
        let read = system.windows
        let work = Task.detached(priority: .userInitiated) {
            Self.apply(arrangement.windows, to: apps, displays: displays, excluded: excluded, read: read)
        }
        restoring = work
        // Waits for the work even when stopped, so `busy` stays set until no window can move anymore.
        let moved = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
        if restoring == work { restoring = nil }
        return moved
    }

    /// "3 pencere" with the language's plural.
    static func windows(_ count: Int) -> String { String(localized: "\(count) pencere") }

    // MARK: Reading the system

    private func refreshSetup() {
        currentSetup = WindowArrangementSetup.key(system.displays())
    }

    /// Checks between apps and between windows whether the restore was stopped; nil when it was.
    private nonisolated static func apply(_ saved: [ArrangedWindow], to apps: [WindowArrangementApp], displays: [CGRect], excluded: Set<String>,
                                          read: (WindowArrangementApp) -> [ArrangementWindowHandle]) -> Int? {
        var handles: [ArrangementWindowHandle] = []
        for app in apps {
            guard !Task.isCancelled else { return nil }
            handles += read(app)
        }
        let moves = WindowArrangementPlan.moves(saved: saved, current: handles.map(\.window), displays: displays, excluded: excluded)
        var moved = 0
        for move in moves {
            guard !Task.isCancelled else { return nil }
            if handles[move.index].move(move.frame) { moved += 1 }
        }
        return Task.isCancelled ? nil : moved
    }

    /// The primary display comes first, as `NSScreen.screens` lists it.
    private static func accessibilityFrames(of displays: [ArrangementDisplay]) -> [CGRect] {
        guard let primaryHeight = displays.first?.frame.maxY else { return [] }
        return displays.map { WindowLayoutGeometry.flip($0.frame, primaryHeight: primaryHeight) }
    }
}

/// A running app whose windows are arranged.
struct WindowArrangementApp: Sendable {
    let processID: pid_t
    let bundleID: String
}

/// A window where a read found it, and how to move it.
struct ArrangementWindowHandle {
    let window: ArrangedWindow
    let move: (CGRect) -> Bool
}

/// What the arrangement reads and moves outside itself, so tests never read or move the person's windows.
struct WindowArrangementSystem: Sendable {
    var accessibilityTrusted: @MainActor @Sendable () -> Bool
    /// Connected displays, the primary first, in AppKit coordinates.
    var displays: @MainActor @Sendable () -> [ArrangementDisplay]
    var applications: @MainActor @Sendable () -> [WindowArrangementApp]
    /// One app's ordinary windows that have a frame, front to back. Called off the main actor.
    var windows: @Sendable (WindowArrangementApp) -> [ArrangementWindowHandle]

    static let live = Self(
        accessibilityTrusted: { AXIsProcessTrusted() },
        displays: {
            NSScreen.screens.compactMap { screen in
                guard let id = screen.displayID, let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue(),
                      let text = CFUUIDCreateString(nil, uuid) as String? else { return nil }
                return ArrangementDisplay(id: text, frame: screen.frame)
            }
        },
        // Apps with a Dock icon and windows of their own; MacPocket itself is left out.
        applications: {
            NSWorkspace.shared.runningApplications.compactMap { app in
                guard app.activationPolicy == .regular, app.processIdentifier != getpid(), let bundleID = app.bundleIdentifier else { return nil }
                return WindowArrangementApp(processID: app.processIdentifier, bundleID: bundleID)
            }
        },
        windows: { app in
            FocusedWindow.windows(of: app.processID).compactMap { window in
                window.frame.map { ArrangementWindowHandle(window: ArrangedWindow(bundleID: app.bundleID, title: window.title, frame: $0),
                                                           move: { window.setFrame($0) }) }
            }
        })
}

#if DEBUG
extension WindowArrangementService {
    func waitUntilSettled() async { await settling?.value }
    var moduleDiagnosticResources: [String: Int] {
        ["snapshotTimer": snapshotTimer?.isValid == true ? 1 : 0, "observers": observers.count, "settling": settling == nil ? 0 : 1]
    }
}
#endif
