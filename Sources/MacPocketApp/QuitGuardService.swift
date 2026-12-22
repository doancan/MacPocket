import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Combine
import MacPocketCore
import MacPocketUI
import SwiftUI
import MacPocketShared

/// Intercepts ⌘Q / ⌘W system-wide (an active CGEvent tap, which needs Accessibility access) and lets them
/// through only when held long enough or pressed twice, as `QuitGuard` decides. The tap runs on a thread of its own
/// (`QuitGuardTapHandler`), so typing anywhere on the Mac never waits for MacPocket's main thread.
@MainActor
final class QuitGuardService: ObservableObject {
    static let shared = QuitGuardService()
    #if DEBUG
    private let moduleProbe = ModuleServiceProbe("QuitGuardService")
    #endif
    @Published private(set) var moduleRunning = false

    @Published var settings: QuitGuardSettings {
        didSet {
            guard settings != oldValue else { return }
            settings.save(to: defaults)
            publishSnapshot()
            configure()
        }
    }
    @Published private(set) var tapActive = false
    @Published private(set) var trusted = AXIsProcessTrusted()

    var status: QuitGuardStatus {
        QuitGuardStatus(moduleRunning: moduleRunning, isActive: settings.isActive, trusted: trusted, tapInstalled: tapActive)
    }

    private var eventTap: TrackpadEventTap?
    private var handler: QuitGuardTapHandler?
    /// Key codes of ⌘Q and ⌘W on the current layout, published to the tap.
    private var keys = GuardedShortcutKeys.ansi {
        didSet { if keys != oldValue { publishSnapshot() } }
    }
    private var layoutObserver: NSObjectProtocol?
    private var activationObserver: NSObjectProtocol?
    private var frontmostObserver: NSObjectProtocol?
    private var permissionWatch: AnyCancellable?
    /// Set when macOS refuses to create the tap; cleared when permission changes or the person retries.
    private var creationFailed = false
    private var ticker: Timer?
    private let hud = QuitGuardHUD()
    private let defaults: UserDefaults
    private var settingsObserver: AnyCancellable?
    /// Marks the shortcut MacPocket sends after the guard is satisfied, so the tap lets it pass.
    nonisolated private static let marker: Int64 = 0x4D50_5147

    /// `shared` in the app; tests pass their own preferences.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        settings = QuitGuardSettings.load(from: defaults)
        handler = QuitGuardTapHandler { [weak self] effects in
            // The event's fate is decided on the tap thread; what the person sees follows on the main actor.
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.apply(effects) } }
        }
        // Settings › Import and Reset write the preferences directly; this follows them, so the next edit does not
        // save the older copy over them. The service's own save reads back equal and changes nothing.
        settingsObserver = DefaultsKeyObserver.shared.observe([QuitGuardSettings.storageKey], in: defaults) { [weak self] in
            guard let self else { return }
            let stored = QuitGuardSettings.load(from: self.defaults)
            if self.settings != stored { self.settings = stored }
        }
    }

    private func publishSnapshot() {
        handler?.publish(.init(settings: settings, keys: keys, frontmost: NSWorkspace.shared.frontmostApplication?.bundleIdentifier))
    }

    func stopForModule() {
        moduleRunning = false
        stopObservingLayout()
        stopObservingFrontmost()
        stopObservingPermission()
        remove()
        tapActive = false
    }

    func start() {
        guard !moduleRunning, PocketModule.quitGuard.isAvailable() else { return }
        moduleRunning = true
        keys = SystemKeyboardLayout.guardedShortcutKeys()
        observeLayout()
        observeFrontmost()
        publishSnapshot()
        observePermission()
        // A restart is a fresh attempt: a tap that failed before the module was switched off is tried again.
        configure(retryFailedTap: true)
    }

    /// Accessibility is granted and revoked in System Settings while MacPocket is in the background, so the
    /// service rechecks on activation and, while a guard is wanted, with every `AccessibilityTrustMonitor` check.
    private func observePermission() {
        guard activationObserver == nil else { return }
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.configure(retryFailedTap: true) }
        }
    }

    private func stopObservingPermission() {
        if let activationObserver { NotificationCenter.default.removeObserver(activationObserver) }
        activationObserver = nil
        permissionWatch = nil
    }

    private func updatePermissionWatch(watching: Bool) {
        if watching, permissionWatch == nil {
            permissionWatch = AccessibilityTrustMonitor.shared.watch { [weak self] in self?.configure() }
        } else if !watching {
            permissionWatch = nil
        }
    }

    private func observeLayout() {
        guard layoutObserver == nil else { return }
        layoutObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.keys = SystemKeyboardLayout.guardedShortcutKeys() }
        }
    }

    /// The tap reads the frontmost app from the snapshot, never from NSWorkspace on its own thread.
    private func observeFrontmost() {
        guard frontmostObserver == nil else { return }
        frontmostObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.publishSnapshot() }
        }
    }

    private func stopObservingFrontmost() {
        if let frontmostObserver { NSWorkspace.shared.notificationCenter.removeObserver(frontmostObserver) }
        frontmostObserver = nil
    }

    private func stopObservingLayout() {
        if let layoutObserver { DistributedNotificationCenter.default().removeObserver(layoutObserver) }
        layoutObserver = nil
    }

    /// Installs or removes the tap to match the settings and permission, and rechecks permission so granting or
    /// revoking Accessibility takes effect without a relaunch. `retryFailedTap` forgets an earlier creation failure.
    func configure(retryFailedTap: Bool = false) {
        let wasTrusted = trusted
        let nowTrusted = AccessibilityTrustMonitor.shared.isTrusted()
        // Assigned only on change: this runs every second, and each @Published write redraws the page.
        if trusted != nowTrusted { trusted = nowTrusted }
        if retryFailedTap || trusted != wasTrusted { creationFailed = false }
        let wanted = moduleRunning && settings.isActive && trusted
        if wanted && eventTap == nil && !creationFailed { install() }
        if !wanted && eventTap != nil { remove() }
        if tapActive != (eventTap != nil) { tapActive = eventTap != nil }
        updatePermissionWatch(watching: moduleRunning && settings.isActive)
    }

    private func install() {
        guard let handler else { return }
        eventTap = TrackpadEventTap.start(handler: handler, events: QuitGuardTapHandler.events, name: "MacPocket.quitGuard")
        if eventTap == nil { creationFailed = true }
    }

    private func remove() {
        eventTap?.stop()
        eventTap = nil
        handler?.attach(nil)
        stopTicker()
        hud.hide()
    }

    /// Its own re-sent shortcut, and keystrokes MacPocket posts on purpose (Command Bar, mouse button and trackpad
    /// actions such as Sekmeyi kapat ⌘W), pass untouched. Compared one by one: this runs for every ⌘ key press.
    nonisolated static func passesUntouched(source: Int64) -> Bool {
        source == marker || source == PocketSyntheticKey.marker || source == SystemInputActions.marker
    }

    /// Carries out what the person sees; whether the original event went through was decided on the tap thread.
    private func apply(_ effects: [QuitGuard.Effect]) {
        for effect in effects {
            switch effect {
            case .pass: break
            case .swallow: startTicker()
            case let .hint(shortcut, mode, progress): hud.show(shortcut, mode: mode, progress: progress)
            case .hideHint: hud.hide()
            case let .fire(shortcut): send(shortcut)
            }
        }
    }

    private func startTicker() {
        guard ticker == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let handler = self.handler else { return }
                self.apply(handler.tick(isPressed: Self.isPressed))
                if !handler.isHolding && !self.hud.isVisible { self.stopTicker() }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    /// Whether `key` and ⌘ are down right now, read from the key state rather than from the events the tap saw.
    /// Either table counts: the hardware one, and the session one that also holds keys other apps post (remote
    /// desktop).
    private static func isPressed(_ key: CGKeyCode) -> Bool {
        [CGEventSourceStateID.hidSystemState, .combinedSessionState].contains { state in
            CGEventSource.flagsState(state).contains(.maskCommand) && CGEventSource.keyState(state, key: key)
        }
    }

    private func stopTicker() {
        ticker?.invalidate()
        ticker = nil
    }

    private func send(_ shortcut: GuardedShortcut) {
        let source = CGEventSource(stateID: .combinedSessionState)
        for keyDown in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: keys.keyCode(for: shortcut), keyDown: keyDown) else { continue }
            event.flags = .maskCommand
            event.setIntegerValueField(.eventSourceUserData, value: Self.marker)
            event.post(tap: .cgSessionEventTap)
        }
    }
}

// MARK: - HUD

/// A small glass pill under the menu bar: "Hold ⌘Q to quit" with progress, or "Press ⌘W again".
@MainActor
final class QuitGuardHUD {
    private var panel: NSPanel?
    private let state = QuitGuardHUDState()

    var isVisible: Bool { panel?.isVisible ?? false }

    func show(_ shortcut: GuardedShortcut, mode: QuitGuardMode, progress: Double?) {
        state.shortcut = shortcut
        state.mode = mode
        state.progress = progress ?? 0
        let panel = self.panel ?? makePanel()
        self.panel = panel
        // MacPocket is never the active app here, so `NSScreen.main` is the primary display; the pointer's screen is
        // where the person is looking.
        let pointer = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(pointer, $0.frame, false) }) ?? NSScreen.main else { return }
        let size = NSSize(width: 340, height: 64)
        panel.setFrame(NSRect(x: screen.visibleFrame.midX - size.width / 2, y: screen.visibleFrame.maxY - size.height - 24,
                              width: size.width, height: size.height), display: false)
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    func hide() { panel?.orderOut(nil) }

    private func makePanel() -> NSPanel {
        let panel = OverlayPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.contentView = NSHostingView(rootView: QuitGuardHUDView(state: state))
        return panel
    }
}

@MainActor
private final class QuitGuardHUDState: ObservableObject {
    @Published var shortcut = GuardedShortcut.quit
    @Published var mode = QuitGuardMode.hold
    @Published var progress = 0.0
}

private struct QuitGuardHUDView: View {
    @ObservedObject var state: QuitGuardHUDState

    var body: some View {
        HStack(spacing: PocketSpacing.m) {
            ZStack {
                if state.mode == .hold {
                    Circle().stroke(Color.primary.opacity(0.15), lineWidth: 3)
                    Circle().trim(from: 0, to: state.progress)
                        .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                Text(verbatim: state.shortcut.symbol).font(.system(size: 11, weight: .bold, design: .rounded))
            }
            .frame(width: 34, height: 34)
            Text(message).font(.callout.weight(.semibold)).foregroundStyle(.primary)
        }
        .padding(.horizontal, PocketSpacing.l)
        .frame(height: 52)
        .modifier(QuitGuardHUDSurface())
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var message: String {
        switch (state.shortcut, state.mode) {
        case (.quit, .hold): String(localized: "Çıkmak için ⌘Q’yu basılı tut")
        case (.quit, _): String(localized: "Çıkmak için ⌘Q’ya tekrar bas")
        case (.closeWindow, .hold): String(localized: "Kapatmak için ⌘W’yi basılı tut")
        case (.closeWindow, _): String(localized: "Kapatmak için ⌘W’ye tekrar bas")
        }
    }
}

/// Functional layer floating over any app: Liquid Glass.
private struct QuitGuardHUDSurface: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        content.adaptiveGlass(.regular, in: .capsule)
    }
}

#if DEBUG
extension QuitGuardService {
    var moduleDiagnosticResources: [String: Int] {
        ["tap": eventTap == nil ? 0 : 1, "frontmostObserver": frontmostObserver == nil ? 0 : 1, "timer": ticker?.isValid == true ? 1 : 0, "layoutObserver": layoutObserver == nil ? 0 : 1]
    }
}
#endif
