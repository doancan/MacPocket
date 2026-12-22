import AppKit
import MacPocketCore

#if DEBUG
extension WindowSwitcherHotkeyController {
    package func beginPhysicalInputAudit() {
        guard !moduleRunning else { return }
        markModuleRunningForDiagnostics()
        observeModelChanges()
        observeEnvironmentChanges()
        installCarbonHandler()
        installLocalMonitor()
        configure()
    }
    package func beginRegistrationAudit() {
        guard !moduleRunning else { return }
        markModuleRunningForDiagnostics()
        installCarbonHandler()
        configure()
    }
    func refreshRegistrationForAudit() { configure() }
    /// Returns once the ⌘Tab guardian's queued starts and stops have finished.
    package func nativeKeysSettledForAudit() async { await registrar.nativeKeysSettled() }
    func checkNativeKeysForAudit() { checkNativeKeys() }
    package func loseNativeKeysForAudit() { guard syntheticAuditInput else { return };auditNativeKeysLost = true }
    package var moduleDiagnosticResources: [String: Int] { registrar.diagnosticResources.merging(["monitor": monitor == nil ? 0 : 1, "subscriptions": subscriptions.count, "prewarmTask": catalogWarmer.isWarming ? 1 : 0, "focusTask": focusTask == nil ? 0 : 1, "conditionalExceptionTask": suspension.isSampling ? 1 : 0, "gestureMonitor": configuredGestureOptions?.enabled == true && gestureMonitor.isRunning ? 1 : 0, "badgeTask": badgeTask == nil ? 0 : 1]) { current, _ in current } }
    package func beginGestureAudit() {
        syntheticAuditInput = true
        auditReduceTransparency = true
        markModuleRunningForDiagnostics()
        if subscriptions.isEmpty { observeModelChanges();observeEnvironmentChanges() }
        if monitor == nil { installLocalMonitor() }
        reloadShortcuts(from: gestureSettings)
        configureGestureInput(gestureInputAllowed ? SwitcherGestureOptions.load(gestureSettings) : .init())
    }
    package func updateGestureSettingsForAudit() {
        configureGestureInput(gestureInputAllowed ? SwitcherGestureOptions.load(gestureSettings) : .init())
    }
    package var gestureOwnedForAudit: Bool { gestureOwner != nil }
    package func updateExceptionsForAudit() {
        syntheticAuditInput = true
        markModuleRunningForDiagnostics()
        if subscriptions.isEmpty { observeEnvironmentChanges() }
        configure()
    }
    func schedulePrewarmForAudit(delay: Duration) { markModuleRunningForDiagnostics(); schedulePrewarm(delay: delay) }

    /// Isolated visual fixture: ordinary overlay and event monitor, no global hotkey registration,
    /// no catalog refresh, and no handles that could mutate other applications' windows.
    package func beginVisualAudit(reduceTransparency: Bool, shortcut: SwitcherShortcut = .defaultOptionTab) -> NSPanel? {
        syntheticAuditInput = true
        auditReduceTransparency = reduceTransparency
        cancelFocus()
        markModuleRunningForDiagnostics()
        if subscriptions.isEmpty { observeModelChanges(); observeEnvironmentChanges() }
        if monitor == nil { installLocalMonitor() }
        let id = UUID()
        sessionState.beginReady(id)
        adoptSessionOptions(shortcut)
        previousApplication = foregroundApplication()
        sessionScreen = screenForSession()
        model.sessionDisplayID = sessionScreen.flatMap(Self.displayID)
        openedAtMouse = pointerLocation()
        model.captureSessionPointer(at: Self.coreGraphicsPoint(openedAtMouse))
        model.sessionFilter = shortcut.filter
        model.sessionOrder = presentation.order
        presentPanel(sessionID: id)
        presenter.installRoot(panelRoot(WindowSwitcherOverlayView(model: model, controller: self, choose: { _ in },
                                                                  thumbnailSessionID: model.thumbnailSessionID,
                                                                  reduceTransparencyOverride: reduceTransparency), session: UUID()))
        return presenter.panel
    }

    package var auditPanel: NSPanel? { presenter.panel }
    package func beginHeldAudit(shortcut: SwitcherShortcut) {
        syntheticAuditInput = true
        auditReduceTransparency = true
        markModuleRunningForDiagnostics()
        if subscriptions.isEmpty { observeModelChanges(); observeEnvironmentChanges() }
        if monitor == nil { installLocalMonitor() }
        summon(shortcut: shortcut, backwards: false, holdsModifiers: true)
    }
    package func dismissForAudit() { dismiss() }
    package func commitForAudit() { requestCommit() }
    /// The panel's key handling without the key-window check of the local monitor.
    @discardableResult func keyDownForAudit(_ event: NSEvent) -> Bool { handleKey(event) }
    package var previewVisibleForAudit: Bool { presenter.isPreviewVisible }
    package var closingFadeRequestedForAudit: Bool { presenter.requestedClosingFade }
    package var preparingForAudit: Bool { preparing }
    package func releaseModifiersForAudit() {
        guard let activeShortcut else { return }
        heldModifiers = Self.eventFlags(activeShortcut.effectiveHoldModifiers)
        handleModifierState([])
    }
}
#endif
