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
    private var automatic = false
    private var excluded: Set<String> = []
    private var snapshotTimer: Timer?
    private var settling: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    /// Bumped by every display change: a window read that started before it must not be saved under either setup.
    private var generation: UInt64 = 0
    /// The setup before the current burst of display changes, and whether the burst includes a wake from sleep.
    private var setupBeforeChange: String?
    private var wokeFromSleep = false

    private static let snapshotInterval: TimeInterval = 30
    /// macOS sends several changes while a display connects; the windows are moved once they stop.
    private static let settleDelay: Duration = .seconds(3)
    /// How often a pending restore checks whether a running Save has finished.
    private static let busyPollDelay: Duration = .seconds(1)
    /// Time for apps to finish moving their windows before the next snapshot.
    private static let resumeDelay: Duration = .seconds(5)

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        store = WindowArrangementStore.load(from: defaults)
        currentSetup = WindowArrangementSetup.key(Self.displays())
    }

    var saved: WindowArrangement? { store.arrangement(for: currentSetup) }

    /// Follows the module and the setting; with `automatic` off only Save and Restore work.
    func update(running: Bool, settings: WindowLayoutSettings) {
        excluded = Set(settings.arrangementExcludedBundleIDs)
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
        guard AXIsProcessTrusted(), !busy else { return }
        refreshSetup()
        let count = await snapshot(generation: generation) ?? 0
        lastResult = String(localized: "Kaydedildi: \(Self.windows(count)).")
    }

    private func snapshotIfSteady() {
        guard automatic, settling == nil, !busy, AXIsProcessTrusted() else { return }
        let started = generation
        Task { await snapshot(generation: started) }
    }

    /// Reads every window and saves it under the current setup; nil when the displays changed meanwhile.
    @discardableResult
    private func snapshot(generation started: UInt64) async -> Int? {
        busy = true
        defer { busy = false }
        let setup = currentSetup
        let apps = Self.applications()
        let excluded = excluded
        let windows = await Task.detached(priority: .utility) { Self.readWindows(apps) }.value
            .filter { !excluded.contains($0.bundleID) }
        guard WindowArrangementTiming.keepsRead(startedIn: started, finishedIn: generation, setupAtStart: setup,
                                                setupNow: WindowArrangementSetup.key(Self.displays()), windowCount: windows.count) else {
            return started == generation ? 0 : nil
        }
        store.save(WindowArrangement(setup: setup, windows: windows, savedAt: Date()))
        store.save(to: defaults)
        return windows.count
    }

    // MARK: Restoring

    /// Restore in Window Layout.
    func restoreNow() async {
        guard AXIsProcessTrusted(), !busy else { return }
        refreshSetup()
        guard let saved else { return }
        let moved = await restore(saved)
        lastResult = String(localized: "Yerine kondu: \(Self.windows(moved)).")
    }

    private func displaysChanged(wokeFromSleep woke: Bool) {
        generation &+= 1
        if settling == nil { setupBeforeChange = currentSetup }
        wokeFromSleep = wokeFromSleep || woke
        settling?.cancel()
        settling = Task { [weak self] in
            try? await Task.sleep(for: Self.settleDelay)
            guard !Task.isCancelled, let self else { return }
            let before = self.setupBeforeChange ?? self.currentSetup
            self.refreshSetup()
            // The restore stays pending while a Save runs (it owns the busy flag); `settling` stays set so the
            // periodic snapshot cannot overwrite this setup's arrangement with macOS's moved windows.
            var decision = self.decisionAfterSettling(before: before)
            while decision == .waitForIdle {
                try? await Task.sleep(for: Self.busyPollDelay)
                guard !Task.isCancelled else { return }
                decision = self.decisionAfterSettling(before: before)
            }
            if decision == .restoreThenResume, let saved = self.saved, AXIsProcessTrusted() {
                let moved = await self.restore(saved)
                if moved > 0 { self.lastResult = String(localized: "Ekranlar değişti; yerine kondu: \(Self.windows(moved)).") }
                try? await Task.sleep(for: Self.resumeDelay)
            }
            guard !Task.isCancelled else { return }
            self.setupBeforeChange = nil
            self.wokeFromSleep = false
            self.settling = nil
        }
    }

    private func decisionAfterSettling(before: String) -> WindowArrangementTiming.AfterSettling {
        WindowArrangementTiming.afterSettling(hasSavedArrangement: saved != nil, setupBefore: before, setupNow: currentSetup,
                                              wokeFromSleep: wokeFromSleep, busy: busy)
    }

    private func restore(_ arrangement: WindowArrangement) async -> Int {
        busy = true
        defer { busy = false }
        let apps = Self.applications().filter { !excluded.contains($0.bundleID) }
        let displays = Self.displayFramesInAccessibilityCoordinates()
        let excluded = excluded
        return await Task.detached(priority: .userInitiated) {
            Self.apply(arrangement.windows, to: apps, displays: displays, excluded: excluded)
        }.value
    }

    /// "3 pencere" with the language's plural.
    static func windows(_ count: Int) -> String { String(localized: "\(count) pencere") }

    // MARK: Reading the system

    private func refreshSetup() {
        currentSetup = WindowArrangementSetup.key(Self.displays())
    }

    private struct RunningApp: Sendable {
        let processID: pid_t
        let bundleID: String
    }

    /// Apps with a Dock icon and windows of their own; MacPocket itself is left out.
    private static func applications() -> [RunningApp] {
        NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.activationPolicy == .regular, app.processIdentifier != getpid(), let bundleID = app.bundleIdentifier else { return nil }
            return RunningApp(processID: app.processIdentifier, bundleID: bundleID)
        }
    }

    private nonisolated static func readWindows(_ apps: [RunningApp]) -> [ArrangedWindow] {
        apps.flatMap { app in
            FocusedWindow.windows(of: app.processID).compactMap { window in
                window.frame.map { ArrangedWindow(bundleID: app.bundleID, title: window.title, frame: $0) }
            }
        }
    }

    private nonisolated static func apply(_ saved: [ArrangedWindow], to apps: [RunningApp], displays: [CGRect], excluded: Set<String>) -> Int {
        var elements: [FocusedWindow] = []
        var current: [ArrangedWindow] = []
        for app in apps {
            for window in FocusedWindow.windows(of: app.processID) {
                guard let frame = window.frame else { continue }
                elements.append(window)
                current.append(ArrangedWindow(bundleID: app.bundleID, title: window.title, frame: frame))
            }
        }
        let moves = WindowArrangementPlan.moves(saved: saved, current: current, displays: displays, excluded: excluded)
        return moves.filter { elements[$0.index].setFrame($0.frame) }.count
    }

    private static func displays() -> [ArrangementDisplay] {
        NSScreen.screens.compactMap { screen in
            guard let id = screen.displayID, let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue(),
                  let text = CFUUIDCreateString(nil, uuid) as String? else { return nil }
            return ArrangementDisplay(id: text, frame: screen.frame)
        }
    }

    private static func displayFramesInAccessibilityCoordinates() -> [CGRect] {
        guard let primaryHeight = NSScreen.screens.first?.frame.maxY else { return [] }
        return NSScreen.screens.map { WindowLayoutGeometry.flip($0.frame, primaryHeight: primaryHeight) }
    }
}

#if DEBUG
extension WindowArrangementService {
    var moduleDiagnosticResources: [String: Int] {
        ["snapshotTimer": snapshotTimer?.isValid == true ? 1 : 0, "observers": observers.count, "settling": settling == nil ? 0 : 1]
    }
}
#endif
