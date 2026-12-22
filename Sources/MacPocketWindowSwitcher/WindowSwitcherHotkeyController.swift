import AppKit
import Combine
import MacPocketCore
import MacPocketShared
import os
import SwiftUI

/// Opt-in, reversible Carbon hotkey registrations; no passive key logging. Up to nine shortcuts, each with
/// its own filters. While the panel is key, a local monitor handles navigation, search and window actions.
@MainActor
package final class WindowSwitcherHotkeyController: NSObject, ObservableObject {
    @Published package var registrationMessage = String(localized: "Global kısayol kapalı.")
    @Published package private(set) var shortcuts: [SwitcherShortcut] = []
    @Published package var layout = SwitcherLayout.compute(count: 1, style: .thumbnails, available: CGSize(width: 1440, height: 900), autoSize: true)
    @Published package var activeShortcut: SwitcherShortcut?
    @Published package var activePresentation: SwitcherPresentation?
    @Published package var activeNavigation: SwitcherNavigationOptions?
    package var activeCursorPolicy: SwitcherCursorPolicy?
    @Published package private(set) var actionBindings = SwitcherActionBinding.defaults
    @Published package private(set) var shortcutEditingError: String?
    @Published package private(set) var actionEditingError: String?
    @Published package private(set) var suspendedForApplication: String?

    package let model: WindowSwitcherModel
    let foregroundApplication: @MainActor () -> NSRunningApplication?
    let currentModifierFlags: @MainActor () -> NSEvent.ModifierFlags
    let presenter: SwitcherPanelPresenter
    let pointerLocation: @MainActor () -> NSPoint
    let activateApplication: @MainActor (NSRunningApplication) -> Void
    let host: WindowSwitcherHost
    /// Long enough to read a two-line reason.
    static let focusFailureDuration: Duration = .seconds(4)
    /// Tells the person at once that the chosen window could not be brought to the front.
    func showFocusFailure(_ message: String) { host.notify(message, "exclamationmark.triangle", Self.focusFailureDuration) }
    let registrar: SwitcherHotkeyRegistrar
    private let shortcutSettings: UserDefaults
    /// Read as a session opens: appearance, navigation, cursor, live thumbnails and hover selection.
    let sessionSettings: UserDefaults
    @Published package private(set) var recordingShortcut = false
    /// Another MacPocket recorder is listening: the keys are given back as for the switcher's own recorder, without
    /// locking the switcher's settings.
    private(set) var suspendedForShortcutRecording = false
    var subscriptions = Set<AnyCancellable>()
    var monitor: Any?

    var previousApplication: NSRunningApplication?
    /// Applications this session hid; cancelling must not bring them back.
    var hiddenDuringSession = Set<pid_t>()
    var sessionState = SwitcherSessionState()
    package var sessionID: UUID? { sessionState.sessionID }
    var preparing: Bool { sessionState.isPreparing }
    var heldModifiers: NSEvent.ModifierFlags = []
    var sessionScreen: NSScreen?
    var openedAtMouse = NSPoint.zero
    /// Where the pointer was when the keyboard, the list or the last hover set the selection; hover selects only
    /// after the pointer leaves it.
    var hoverAnchor = NSPoint.zero
    var openingTask: Task<Void, Never>?
    var thumbnailTask: Task<Void, Never>?
    var badgeTask: Task<Void,Never>?
    var previewTask: Task<Void, Never>?
    var invocations = SwitcherInvocationDeduplicator()
    /// What the scope key types on the layout in use when the session opened.
    var scopeKey = "`"
    var scrollStepper = SwitcherScrollStepper()
    /// Each visible card's frame in the panel, for finding the card under a middle click.
    var cardFrames: [String: CGRect] = [:]
    var cardViewport: CGRect?
    let catalogWarmer: SwitcherCatalogWarmer
    let suspension: SwitcherSuspensionMonitor
    var gestureMonitor: any SwitcherGestureMonitoring { host.gestureMonitor }
    let gestureSettings: UserDefaults
    package let gestureFeedback: @MainActor () -> Void
    var configuredGestureOptions: SwitcherGestureOptions?
    var gestureOwner: (id: UUID,session: UUID,haptics: Bool)?
    var blockedGestureID: UUID?
    var gestureFeedbackSelection: String?
    var showTask: Task<Void, Never>?
    var focusTask: Task<Void, Never>?
    var focusID: UUID?
    var thumbnailsWanted = false
    var modifierTimer: Timer?
    /// Instruments intervals from a new session's summon (after the hotkey reaches the main actor) to the panel
    /// being ordered in, and to the chosen window's focus finishing. Each ends exactly once, also when the session
    /// closes without that step (a quick tap never shows the panel; Esc never focuses).
    var openingSignpost: OSSignpostIntervalState?
    var switchSignpost: OSSignpostIntervalState?
#if DEBUG
    var syntheticAuditInput = false
    package var onCarbonInvocationForAudit: ((UInt32,UUID?) -> Void)?
    package var onModifierReleaseCommitForAudit: ((UUID) -> Void)?
    var auditNativeKeysLost = false
    var auditReduceTransparency: Bool?
#endif
    var transparencyOverride: Bool? {
#if DEBUG
        return auditReduceTransparency
#else
        return nil
#endif
    }
    var watchesExternalClicks: Bool {
#if DEBUG
        if syntheticAuditInput { return false }
#endif
        return true
    }

    static let globalEnabledKey = "switcher.globalEnabled"
    /// Pointer movement, in points, that hover treats as resting.
    static let hoverJitter: CGFloat = 3

    package init(model: WindowSwitcherModel, host: WindowSwitcherHost,
                 foregroundApplication: @escaping @MainActor () -> NSRunningApplication? = { NSWorkspace.shared.frontmostApplication },
                 modifierFlags: @escaping @MainActor () -> NSEvent.ModifierFlags = { NSEvent.modifierFlags },
                 exceptionApplication: (@MainActor () -> SwitcherForegroundApplication?)? = nil,
                 gestureSettings: UserDefaults = .standard,
                 gestureFeedback: @escaping @MainActor () -> Void = { NSHapticFeedbackManager.defaultPerformer.perform(.alignment,performanceTime: .now) },
                 registration: SwitcherHotkeyRegistration = .system,
                 shortcutSettings: UserDefaults = .standard,
                 sessionSettings: UserDefaults = .standard,
                 fullscreenReader: @escaping @Sendable (SwitcherForegroundApplication) async -> Bool? = { await SwitcherForegroundWindowReader.shared.isFullscreen($0) },
                 makePanel: @escaping @MainActor () -> NSPanel = { SwitcherPanelPresenter.makeCardPanel() },
                 pointerLocation: @escaping @MainActor () -> NSPoint = { NSEvent.mouseLocation },
                 activateApplication: @escaping @MainActor (NSRunningApplication) -> Void = { $0.activate(options: []) }) {
        self.model = model
        self.catalogWarmer = SwitcherCatalogWarmer(refresh: { [model] in await model.refresh() })
        self.presenter = SwitcherPanelPresenter(makePanel: makePanel)
        self.pointerLocation = pointerLocation
        self.activateApplication = activateApplication
        self.host = host
        self.registrar = SwitcherHotkeyRegistrar(registration: registration, notify: host.notify, reportShortcuts: host.reportShortcuts)
        self.shortcutSettings = shortcutSettings
        self.sessionSettings = sessionSettings
        self.gestureSettings = gestureSettings
        self.gestureFeedback = gestureFeedback
        self.foregroundApplication = foregroundApplication
        self.currentModifierFlags = modifierFlags
        self.suspension = SwitcherSuspensionMonitor(foregroundApplication: exceptionApplication ?? {
            guard let app = foregroundApplication(), !app.isTerminated else { return nil }
            return SwitcherForegroundApplication(app)
        }, fullscreenReader: fullscreenReader)
        super.init()
    }

    private(set) var moduleRunning = false
#if DEBUG
    /// Runtime diagnostics start parts of the module without `start()`.
    func markModuleRunningForDiagnostics() { moduleRunning = true }
#endif

    package func start() {
        guard !moduleRunning, PocketModule.windowSwitcher.isAvailable() else { return }
        moduleRunning = true
        model.startObserving()
        let defaults = shortcutSettings
        if !defaults.bool(forKey: "switcher.cardOverlayConfigured") {
            defaults.set(true, forKey: Self.globalEnabledKey)
            defaults.set(true, forKey: "switcher.cardOverlayConfigured")
        }
        reloadShortcuts(from: defaults)
        if defaults.data(forKey: SwitcherShortcutStore.key) == nil { SwitcherShortcutStore.save(shortcuts, defaults) }

        NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)
            .sink { [weak self] _ in Task { @MainActor [weak self] in self?.dismiss() } }
            .store(in: &subscriptions)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .sink { [weak self] notification in
                let bundleID = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
                Task { @MainActor [weak self] in self?.applicationActivated(bundleID) }
            }
            .store(in: &subscriptions)
        observeEnvironmentChanges()
        observeSettings()
        observeModelChanges()

        installCarbonHandler()
        installLocalMonitor()
        // Sends the current value at once, so a module started during a recording starts with its keys given back.
        host.shortcutRecording
            .sink { [weak self] recording in MainActor.assumeIsolated { self?.setSuspendedForShortcutRecording(recording) } }
            .store(in: &subscriptions)
        configure()
        schedulePrewarm()
    }

    /// What `configure` reads: shortcuts, key bindings and the global switch, the trackpad gesture, and the
    /// exception rules (through the model). Each may live in its own defaults.
    private func observeSettings() {
        let observer = DefaultsKeyObserver.shared
        let configure: @MainActor () -> Void = { [weak self] in self?.configure() }
        observer.observe(SwitcherShortcutStore.storageKeys + [SwitcherActionBindings.key, Self.globalEnabledKey], in: shortcutSettings,
                         changed: configure).store(in: &subscriptions)
        observer.observe(SwitcherGestureOptions.storageKeys + [Self.globalEnabledKey], in: gestureSettings, changed: configure)
            .store(in: &subscriptions)
        observer.observe(SwitcherExceptionStore.storageKeys, in: model.defaults, changed: configure).store(in: &subscriptions)
    }

    func observeModelChanges() {
        // Card count changes (search, refresh) resize the panel around its center.
        observeModel({ [model] in (model.windows, model.sessionSearch, model.sessionScope) }) { controller, _, _ in controller.listChanged() }
        observeModel({ [model] in model.exceptionRules }) { controller, previous, _ in
            if previous != nil { controller.listChanged() }
        }
        observeModel({ [model] in model.selection }) { controller, previous, current in
            if previous.map({ $0 != current }) ?? true { controller.selectionChanged() }
        }
    }

    /// Runs `apply` on the main actor after each change of `value`, starting with its current value.
    /// `previous` is nil for that first delivery. The task ends with `subscriptions`.
    private func observeModel<Value: Sendable>(_ value: @escaping @MainActor @Sendable () -> Value,
                                               apply: @escaping @MainActor (WindowSwitcherHotkeyController, Value?, Value) -> Void) {
        let task = Task { @MainActor [weak self] in
            var previous: Value?
            for await current in Observations(value) {
                guard let self else { return }
                apply(self, previous, current)
                previous = current
            }
        }
        subscriptions.insert(AnyCancellable { task.cancel() })
    }

    func observeEnvironmentChanges() {
        NotificationCenter.default.publisher(for: WindowLifecycleObservation.didChangeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.environmentChanged(screensChanged: false) } }
            .store(in: &subscriptions)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.activeSpaceDidChangeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.environmentChanged(screensChanged: false) } }
            .store(in: &subscriptions)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.environmentChanged(screensChanged: true) } }
            .store(in: &subscriptions)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.environmentChanged(screensChanged: false) } }
            .store(in: &subscriptions)
    }

    /// An open session rescans at once. Preparation begins immediately, so releasing Option during the
    /// debounce cannot choose from the old Space. A burst of environment notifications owes one fresh scan.
    /// A closed switcher rescans once the environment has settled for a few seconds (ADR 0032).
    func environmentChanged(screensChanged: Bool) {
        guard moduleRunning else { return }
        configure()
        catalogWarmer.environmentChanged()
        model.invalidateSnapshot()
        guard let id = sessionID else {
            if registrar.hasRegisteredKeys { catalogWarmer.scheduleAfterEnvironmentChange(isIdle: isIdleForPrewarm) }
            return
        }
        sessionState.rescan(retaining: model.selection)
        openingTask?.cancel()
        if screensChanged {
            let currentID = model.sessionDisplayID
            sessionScreen = NSScreen.screens.first { Self.displayID($0) == currentID } ?? screenForSession()
            model.sessionDisplayID = sessionScreen.flatMap(Self.displayID)
            openedAtMouse = pointerLocation()
            relayout(force: true)
        }
        // Do not leave a full-size image at coordinates belonging to a removed display/old Space.
        previewTask?.cancel()
        previewTask = nil
        presenter.hidePreview()
        openingTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled, let self, sessionID == id else { return }
            await model.refresh()
            guard !Task.isCancelled, sessionID == id else { return }
            completePreparation(sessionID: id)
        }
    }

    /// `quitting` waits, bounded, for ⌘Tab to be back with macOS before returning; turning the module off does not.
    package func stopForModule(quitting: Bool = false) {
        cancelFocus()
        moduleRunning = false
        suspension.cancel()
        suspendedForApplication = nil
        catalogWarmer.stop()
        recordingShortcut = false
        suspendedForShortcutRecording = false
        dismiss(animated: false)
#if DEBUG
        syntheticAuditInput = false
        auditNativeKeysLost = false
        auditReduceTransparency = nil
#endif
        subscriptions = []
        registrar.stop(waitingForCommandTab: quitting)
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if configuredGestureOptions != nil { gestureMonitor.stop() }
        configuredGestureOptions = nil
        blockedGestureID = nil
        gestureFeedbackSelection = nil
        model.stopObserving()
    }

    // MARK: Settings

    package var presentation: SwitcherPresentation { activePresentation ?? SwitcherPresentation.load(sessionSettings) }
    package var style: SwitcherStyle { presentation.effectiveStyle }
    package var autoSize: Bool { presentation.autoSize }
    package var sizeScale: Double { presentation.sizeScale }
    var previewSelectedEnabled: Bool { presentation.previewSelected }
    var colorScheme: ColorScheme? {
        switch presentation.theme { case .system: nil; case .light: .light; case .dark: .dark }
    }
    package var liveThumbnails: Bool { sessionSettings.object(forKey: "switcher.liveThumbnails") as? Bool ?? true }
    package var hoverSelects: Bool { sessionSettings.object(forKey: "switcher.hoverSelects") as? Bool ?? true }

    package func saveShortcuts(_ list: [SwitcherShortcut]) {
        let problems = SwitcherShortcutValidation.problems(list)
        guard problems.isEmpty else { shortcutEditingError = problems.joined(separator: " "); return }
        shortcutEditingError = nil
        SwitcherShortcutStore.save(list,shortcutSettings)
        reloadShortcuts(from: shortcutSettings)
        configure()
    }

    func reloadShortcuts(from defaults: UserDefaults) {
        shortcuts = SwitcherShortcutStore.load(defaults)
    }

    package func saveActionBindings(_ bindings: [SwitcherActionBinding]) {
        let problems = SwitcherActionBindings.problems(bindings)
        guard problems.isEmpty else { actionEditingError = problems.joined(separator: " "); return }
        actionEditingError = nil
        SwitcherActionBindings.save(bindings,shortcutSettings)
        actionBindings = SwitcherActionBindings.load(shortcutSettings)
    }

    /// The recorder needs raw key events, so registered hotkeys are released while it listens.
    @discardableResult package func setRecording(_ recording: Bool) -> Bool {
        // Grant a single recorder even before SwiftUI has redrawn disabled sibling buttons.
        if recording && recordingShortcut { return false }
        recordingShortcut = recording
        configure()
        return true
    }

    /// Gives the keys back while a recorder elsewhere in MacPocket listens, and takes them again when it ends.
    func setSuspendedForShortcutRecording(_ suspended: Bool) {
        guard suspendedForShortcutRecording != suspended else { return }
        suspendedForShortcutRecording = suspended
        configure()
    }

    package var sessionHint: String {
        let choose: String
        if gestureOwner != nil { choose = String(localized: "Parmakları kaldır: seç") }
        else if let shortcut = activeShortcut, !heldModifiers.isEmpty, !model.isSearching, shortcut.releaseBehavior != .hold {
            let symbols = shortcut.effectiveHoldModifiers.symbols
            choose = shortcut.releaseBehavior == .search ? String(localized: "\(symbols) bırak: ara") : String(localized: "\(symbols) bırak: seç")
        } else if let binding = actionBindings.first(where: { $0.action == .choose && $0.keyCode != nil }) {
            choose = String(localized: "\(binding.displayName) seç")
        } else { choose = String(localized: "Tıklayarak seç") }
        if activeNavigation?.vim == true, !model.isSearching {
            return String(localized: "Vim · ⇥ gezin · yaz: ara · \(choose) · esc")
        }
        if layout.panelSize.width < 900 { return String(localized: "⇥ gezin · \(choose) · yaz: ara · esc") }
        var parts = [String(localized: "⇥ ilerle"), String(localized: "⇧⇥ geri"), choose]
        if (activeNavigation ?? SwitcherNavigationOptions.load(sessionSettings)).numberHint(at: 0, count: model.filtered.count, isSearching: model.isSearching) != nil {
            parts.append(String(localized: "1–9 geç"))
        }
        if !model.isSearching {
            parts.append(String(localized: "\(scopeKey) uygulama"))
            parts.append(String(localized: "⇧\(scopeKey) konum"))
        }
        parts.append(String(localized: "yaz: ara"))
        for action in [SwitcherActiveAction.close, .minimizeRestore, .quit] {
            if let binding = actionBindings.first(where: { $0.action == action && $0.keyCode != nil }) {
                parts.append("\(binding.displayName) \(action.localizedTitle)")
            }
        }
        parts.append("esc")
        return parts.joined(separator: " · ")
    }

    // MARK: Registration

    func installCarbonHandler() {
        registrar.installHandler { [weak self] hotkey, timestamp in
            self?.receiveHotkey(hotkey, source: "carbon", timestamp: timestamp)
        }
    }

    package func configure() {
        guard moduleRunning else { return }
        model.reloadExceptions()
        updateShortcutExceptions()
#if DEBUG
        // Owned fixture audits exercise the policy without taking global keys or trackpad input.
        if syntheticAuditInput { return }
#endif
        let defaults = shortcutSettings
        let bindings = SwitcherActionBindings.load(defaults)
        if bindings != actionBindings { actionBindings = bindings }
        let stored = SwitcherShortcutStore.load(defaults)
        if stored != shortcuts { shortcuts = stored }
        let enabled = defaults.bool(forKey: Self.globalEnabledKey)
        let recording = recordingShortcut || suspendedForShortcutRecording
        let active = enabled && !recording && suspendedForApplication == nil
        let gestures = SwitcherGestureOptions.load(gestureSettings)
        configureGestureInput(active ? gestures : .init())
        let wantsNativeKeys = active && shortcuts.contains(where: Self.usesNativeCommandTab)
        registrar.watchNativeKeys(enabled: wantsNativeKeys) { [weak self] in self?.checkNativeKeys() }
        let signature = active ? shortcuts.map { "\($0.id):\($0.keyCode):\($0.modifiers.rawValue)" }.joined(separator: ",") : "off"
        if !enabled { registrationMessage = String(localized: "Global kısayol kapalı.") }
        else if recording { registrationMessage = String(localized: "Kısayol kaydediliyor…") }
        else if let app = suspendedForApplication { registrationMessage = String(localized: "\(app) öndeyken kısayollar devre dışı.") }
        guard registrar.beginUpdate(signature: signature) else { return }
        var attempted = false
        defer { registrar.reportShortcuts(shortcuts, attempted: attempted) }
        if !active,activeShortcut.map(Self.usesNativeCommandTab) == true { dismiss(animated: false) }
        registrar.unregisterAll()
        guard enabled else { registrationMessage = String(localized: "Global kısayol kapalı."); return }
        if recording { registrationMessage = String(localized: "Kısayol kaydediliyor…"); return }
        if let app = suspendedForApplication { registrationMessage = String(localized: "\(app) öndeyken kısayollar devre dışı."); return }
        guard registrar.hasHandler else { registrationMessage = String(localized: "macOS kısayol dinleyicisini başlatamadı."); return }
        let problems = SwitcherShortcutValidation.problems(shortcuts)
        guard problems.isEmpty else { registrationMessage = problems.joined(separator: " "); return }
        attempted = true
        registrationMessage = registrar.register(shortcuts, signature: signature) { [weak self] in self?.configure() }
    }

    private static func usesNativeCommandTab(_ shortcut: SwitcherShortcut) -> Bool {
        SwitcherHotkeyRegistrar.usesNativeCommandTab(shortcut)
    }

    func ownsNativeKeys(for shortcut: SwitcherShortcut) -> Bool {
        guard Self.usesNativeCommandTab(shortcut) else { return true }
#if DEBUG
        if syntheticAuditInput { return !auditNativeKeysLost }
#endif
        return registrar.nativeKeysActive
    }

    package var canRetryNativeKeys: Bool { registrar.canRetryNativeKeys }
    package func retryNativeKeys() {
        registrar.resetNativeFailure()
        configure()
    }

    func checkNativeKeys() {
        guard moduleRunning else { return }
        guard registrar.nativeKeysLost() else { return }
        if activeShortcut.map(Self.usesNativeCommandTab) == true { dismiss(animated: false) }
        registrar.recoverLostNativeKeys()
        configure()
    }

    private func applicationActivated(_ bundleID: String?) {
        configure()
        // Keep the catalog warm so the switcher opens with current windows instantly. MacPocket itself
        // becoming active needs no rescan (nobody is switching), and the scan walks every app via AX.
        let isSelf = bundleID == Bundle.main.bundleIdentifier
        if sessionID == nil, !isSelf, registrar.hasRegisteredKeys {
            catalogWarmer.scheduleAfterActivation(isIdle: isIdleForPrewarm)
        }
    }

    private var mayObserveConditionalExceptions: Bool {
#if DEBUG
        if syntheticAuditInput { return !recordingShortcut }
#endif
        return !recordingShortcut && shortcutSettings.bool(forKey: Self.globalEnabledKey)
    }

    /// Recomputed on startup, preference edits, application/Space changes and full-screen samples.
    private func updateShortcutExceptions() {
        let name = suspension.suspendingApplication(rules: model.exceptionRules, mayObserveFullscreen: mayObserveConditionalExceptions) { [weak self] in
            self?.configure()
        }
        if suspendedForApplication != name { suspendedForApplication = name }
    }

    func schedulePrewarm(delay: Duration = .zero) {
        catalogWarmer.schedule(delay: delay, isIdle: isIdleForPrewarm)
    }

    private var isIdleForPrewarm: @MainActor () -> Bool {
        { [weak self] in self.map { $0.moduleRunning && $0.sessionID == nil } ?? false }
    }
}
