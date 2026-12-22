import AppKit
@preconcurrency import ApplicationServices
import Combine
import MacPocketCore
import OSLog

/// Kapatma Koruması › Kapatma davranışı: quits a chosen app when its last window is closed. Watches only the chosen
/// apps that are running, through one Accessibility observer each (window created, window destroyed); everything is
/// released when the module stops. After a window closes it waits `LastWindowQuitRules.closeGrace`, counts again
/// and asks the rules; the app is asked to quit (`terminate()`), so it can still offer to save.
@MainActor
final class LastWindowQuitService: ObservableObject {
    static let shared = LastWindowQuitService()
    private static let logger = Logger(subsystem: "com.doancan.MacPocket", category: "LastWindowQuit")
    /// Windows an app has beyond this many are not observed one by one; the app-level notifications still arrive.
    private static let observedWindowLimit = 200

    @Published var settings: LastWindowQuitSettings {
        didSet {
            guard settings != oldValue else { return }
            settings.save(to: defaults)
            configure()
        }
    }
    @Published private(set) var moduleRunning = false
    @Published private(set) var trusted = AccessibilityTrustMonitor.shared.isTrusted()

    var needsPermission: Bool { moduleRunning && settings.isActive && !trusted }

    private struct Watch {
        let observer: AXObserver
        let launchedAt: Date?
        /// The standard windows at the last count; what "before the close" means for the next one.
        var standardWindows = 0
        var observedWindows = 0
        var check: Task<Void, Never>?
        var closing = false
    }

    private var watches: [Int32: Watch] = [:]
    private var workspaceObservers: [NSObjectProtocol] = []
    private var permissionWatch: AnyCancellable?
    private let defaults: UserDefaults
    private var settingsObserver: AnyCancellable?

    /// `shared` in the app; tests pass their own preferences.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        settings = LastWindowQuitSettings.load(from: defaults)
        // Settings › Import and Reset write the preferences directly; this follows them, so the next edit does not
        // save the older copy over them. The service's own save reads back equal and changes nothing.
        settingsObserver = DefaultsKeyObserver.shared.observe([LastWindowQuitSettings.storageKey], in: defaults) { [weak self] in
            guard let self else { return }
            let stored = LastWindowQuitSettings.load(from: self.defaults)
            if self.settings != stored { self.settings = stored }
        }
    }

    func start() {
        guard !moduleRunning else { return }
        moduleRunning = true
        configure()
    }

    func stopForModule() {
        guard moduleRunning else { return }
        moduleRunning = false
        configure()
    }

    /// Matches the observers to the settings, the permission and the running apps.
    func configure() {
        let nowTrusted = AccessibilityTrustMonitor.shared.isTrusted()
        if trusted != nowTrusted { trusted = nowTrusted }
        let wanted = moduleRunning && settings.isActive
        if wanted, permissionWatch == nil {
            permissionWatch = AccessibilityTrustMonitor.shared.watch { [weak self] in self?.permissionChecked() }
        } else if !wanted {
            permissionWatch = nil
        }
        guard wanted, trusted else {
            stopObservingWorkspace()
            for pid in Array(watches.keys) { detach(pid) }
            return
        }
        observeWorkspace()
        let running = NSWorkspace.shared.runningApplications
        let chosen = Set(running.filter(isChosen).map(\.processIdentifier))
        for pid in Array(watches.keys) where !chosen.contains(pid) { detach(pid) }
        for app in running where chosen.contains(app.processIdentifier) { attach(app) }
    }

    private func permissionChecked() {
        guard AccessibilityTrustMonitor.shared.isTrusted() != trusted else { return }
        configure()
    }

    private func isChosen(_ app: NSRunningApplication) -> Bool {
        app.activationPolicy == .regular && !app.isTerminated && settings.applies(to: app.bundleIdentifier)
    }

    // MARK: Workspace

    private func observeWorkspace() {
        guard workspaceObservers.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didActivateApplicationNotification] {
            // Accessibility may not answer at launch yet; activation tries again.
            workspaceObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                MainActor.assumeIsolated {
                    guard let self, self.isChosen(app) else { return }
                    self.attach(app)
                }
            })
        }
        workspaceObservers.append(center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            let pid = app.processIdentifier
            MainActor.assumeIsolated { self?.detach(pid) }
        })
    }

    private func stopObservingWorkspace() {
        for observer in workspaceObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        workspaceObservers = []
    }

    // MARK: Accessibility observers

    private func attach(_ app: NSRunningApplication) {
        let pid = app.processIdentifier
        guard pid != getpid() else { return }
        if watches[pid] != nil {
            // Accessibility lists only this Space's windows: windows met on another Space get their observer now.
            observeListedWindows(pid)
            return
        }
        var created: AXObserver?
        guard AXObserverCreate(pid, { _, element, notification, context in
            guard let context else { return }
            // The source is installed on the main run loop only.
            MainActor.assumeIsolated {
                Unmanaged<LastWindowQuitService>.fromOpaque(context).takeUnretainedValue().received(notification as String, element: element)
            }
        }, &created) == .success, let observer = created else { return }
        let context = Unmanaged.passUnretained(self).toOpaque()
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, 0.3)
        guard AXObserverAddNotification(observer, element, kAXWindowCreatedNotification as CFString, context) == .success else { return }
        // Some apps also report their windows' destruction to the application element.
        _ = AXObserverAddNotification(observer, element, kAXUIElementDestroyedNotification as CFString, context)
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        watches[pid] = Watch(observer: observer, launchedAt: ApplicationWindowCensus.launchDate(processID: pid, applicationDate: app.launchDate))
        observeListedWindows(pid)
        schedule(pid, closing: false, after: .zero)
    }

    /// Adds the destroyed observer to each listed window that lacks one; one already observed is refused by
    /// Accessibility and not counted again.
    private func observeListedWindows(_ pid: Int32) {
        guard var watch = watches[pid] else { return }
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, 0.3)
        var windows: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &windows) == .success,
              let windows = windows as? [AXUIElement] else { return }
        for window in windows where watch.observedWindows < Self.observedWindowLimit && observeDestruction(of: window, observer: watch.observer) {
            watch.observedWindows += 1
        }
        watches[pid] = watch
    }

    private func observeDestruction(of window: AXUIElement, observer: AXObserver) -> Bool {
        AXObserverAddNotification(observer, window, kAXUIElementDestroyedNotification as CFString, Unmanaged.passUnretained(self).toOpaque()) == .success
    }

    private func detach(_ pid: Int32) {
        guard let watch = watches.removeValue(forKey: pid) else { return }
        watch.check?.cancel()
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(watch.observer), .commonModes)
    }

    private func received(_ notification: String, element: AXUIElement) {
        var pid: Int32 = 0
        guard AXUIElementGetPid(element, &pid) == .success, var watch = watches[pid] else { return }
        if notification == kAXWindowCreatedNotification as String {
            if watch.observedWindows < Self.observedWindowLimit, observeDestruction(of: element, observer: watch.observer) {
                watch.observedWindows += 1
                watches[pid] = watch
            }
            schedule(pid, closing: false)
        } else if notification == kAXUIElementDestroyedNotification as String {
            // Keeps room under the limit for the windows that come next. A window reported twice (to itself and to
            // the application element) only frees a slot early.
            if watch.observedWindows > 0 {
                watch.observedWindows -= 1
                watches[pid] = watch
            }
            schedule(pid, closing: true)
        }
    }

    /// Counts the windows after a pause; a later event restarts the pause, and a close in between is remembered.
    private func schedule(_ pid: Int32, closing: Bool, after delay: Duration = .seconds(LastWindowQuitRules.closeGrace)) {
        guard var watch = watches[pid] else { return }
        watch.check?.cancel()
        watch.closing = watch.closing || closing
        watch.check = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            let count = await ApplicationWindowCensus.count(processID: pid)
            guard !Task.isCancelled else { return }
            self?.counted(pid, count: count)
        }
        watches[pid] = watch
    }

    private func counted(_ pid: Int32, count: ApplicationWindowCount?) {
        guard var watch = watches[pid] else { return }
        let previous = watch.standardWindows
        let closing = watch.closing
        watch.closing = false
        watch.check = nil
        if let count { watch.standardWindows = count.standardTotal }
        watches[pid] = watch
        guard closing else { return }
        let app = NSRunningApplication(processIdentifier: pid)
        let launchedAt = app.flatMap { ApplicationWindowCensus.launchDate(processID: pid, applicationDate: $0.launchDate) }
        // A reused process ID is another app: its history starts over.
        guard launchedAt == watch.launchedAt else { detach(pid); return }
        let verdict = LastWindowQuitRules.verdict(settings: settings, bundleIdentifier: app?.bundleIdentifier,
                                                  isRegularApp: app?.activationPolicy == .regular, isTerminated: app?.isTerminated ?? true,
                                                  launchedAt: launchedAt, now: Date(), previousStandardWindows: previous, windows: count)
        guard verdict == .quit, let app else { return }
        Self.logger.info("Quitting an app whose last window closed")
        app.terminate()
    }

    #if DEBUG
    var moduleDiagnosticResources: [String: Int] {
        ["axObservers": watches.count, "workspaceObservers": workspaceObservers.count, "permissionWatch": permissionWatch == nil ? 0 : 1]
    }
    #endif
}
