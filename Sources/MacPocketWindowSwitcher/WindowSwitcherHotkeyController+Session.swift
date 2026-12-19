import AppKit
import MacPocketCore
import MacPocketUI
import os

/// One session from summon to choice or cancel: opening, stepping, the scan it waits for, choosing and closing.
extension WindowSwitcherHotkeyController {
    private func preparationSelection() -> String? {
        sessionState.pendingSelection(in: model.filtered, columns: layout.columns)
    }

    func completePreparation(sessionID id: UUID) {
        relayout()
        model.selection = preparationSelection()
        let commitWhenReady = sessionState.finishPreparation()
        provideGestureFeedback()
        catalogWarmer.markPrepared()
        if commitWhenReady { activateSelection(); return }
        handleModifierState(currentModifierFlags())
        guard sessionID == id else { return }
        if presenter.isVisible { startThumbnails() } else { thumbnailsWanted = true }
        updatePreview()
    }

    package var commandPanelVisible: Bool { presenter.isVisible }

    package func hideFromCommand() { cancelFocus();dismiss(animated: false) }

    func showFromCommand(profile: Int) -> Bool {
        guard moduleRunning,!recordingShortcut,shortcuts.indices.contains(profile-1) else { return false }
        let target = shortcuts[profile-1]
        // Repeated show is idempotent: it must not cycle the selection like another Tab press.
        if sessionID != nil,activeShortcut == target,activePresentation == target.presentation.resolve(over: SwitcherPresentation.load(sessionSettings)) { return true }
        show(shortcut: target)
        return sessionID != nil
    }

    /// Opens the switcher from the settings preview button.
    package func show(shortcut: SwitcherShortcut? = nil) {
        let target = shortcut ?? shortcuts.first ?? .defaultOptionTab
        if sessionID != nil, activeShortcut != target || activePresentation != target.presentation.resolve(over: SwitcherPresentation.load(sessionSettings)) {
            dismiss(animated: false)
        }
        summon(shortcut: target, backwards: false, holdsModifiers: false)
    }

    package func step(backwards: Bool, by count: Int = 1) {
        if let id = sessionID, !presenter.isVisible { showTask?.cancel(); presentPanel(sessionID: id) }
        hoverAnchor = pointerLocation()
        if sessionState.queue(.linear(backwards ? -count : count)) {
            model.selection = preparationSelection()
        } else { model.cycle(backwards: backwards, by: count) }
    }

    func stepRow(backwards: Bool) {
        if let id = sessionID, !presenter.isVisible { showTask?.cancel(); presentPanel(sessionID: id) }
        hoverAnchor = pointerLocation()
        if sessionState.queue(.row(backwards: backwards)) {
            model.selection = preparationSelection()
        } else { model.moveRow(backwards: backwards,columns: layout.columns) }
    }

    /// A number key chooses the card at that position in the list on screen. While a scan is pending the position
    /// is queued like any other move, so the fresh list does not replace the choice. A key past the last card does
    /// nothing.
    func pick(position: Int) {
        guard sessionID != nil, model.filtered.indices.contains(position) else { return }
        hoverAnchor = pointerLocation()
        if sessionState.queue(.position(position)) {
            model.selection = preparationSelection()
        } else { model.selection = model.filtered[position].id }
        requestCommit()
    }

    func summon(shortcut: SwitcherShortcut, backwards: Bool, holdsModifiers: Bool,skipsForeground: Bool = false) {
        guard moduleRunning else { return }
        if sessionID != nil {
            var current = activeShortcut
            // Gestures retain the HUD until fingers lift, but the keyboard must recover the
            // profile's original release behavior when taking over that same session.
            if gestureOwner != nil { current?.releaseBehavior = shortcut.releaseBehavior }
            if current == shortcut, activePresentation == shortcut.presentation.resolve(over: SwitcherPresentation.load(sessionSettings)) {
                if holdsModifiers {
                    if let owner = gestureOwner { blockedGestureID = owner.id }
                    gestureOwner = nil
                    gestureFeedbackSelection = nil
                    activeShortcut = shortcut
                    heldModifiers = Self.eventFlags(shortcut.effectiveHoldModifiers)
                    startModifierWatch(shortcut)
                }
                step(backwards: backwards)
                if holdsModifiers { handleModifierState(currentModifierFlags()) }
                return
            }
            dismiss()
        }
        cancelFocus()
        let signposter = WindowSwitcherSignposts.signposter
        openingSignpost = signposter.beginInterval("Summon to panel", id: signposter.makeSignpostID())
        switchSignpost = signposter.beginInterval("Summon to focus", id: signposter.makeSignpostID())
        previousApplication = foregroundApplication()
        let foregroundPID = previousApplication?.processIdentifier
        let id = UUID()
        // Foreground PID captured before the panel takes focus; nil when opened from settings.
        sessionState.begin(id, foregroundPID: holdsModifiers || skipsForeground ? foregroundPID : nil, backwards: backwards)
        adoptSessionOptions(shortcut)
        heldModifiers = holdsModifiers ? Self.eventFlags(shortcut.effectiveHoldModifiers) : []
        let screen = screenForSession()
        sessionScreen = screen
        openedAtMouse = pointerLocation()
        hoverAnchor = openedAtMouse
        model.captureSessionPointer(at: Self.coreGraphicsPoint(openedAtMouse))
        model.foregroundPID = foregroundPID
        model.resetSessionSearch()
        model.failure = nil
        model.sessionFilter = shortcut.filter
        model.sessionScope = SwitcherSessionScope()
        scopeKey = Self.scopeKeyName()
        model.sessionOrder = presentation.order
        model.sessionDisplayID = screen.flatMap(Self.displayID)
        model.clearThumbnails()
        // The cached list (kept warm in the background) appears immediately; a fresh snapshot follows.
        model.selection = preparationSelection()
        if holdsModifiers, !model.filtered.isEmpty {
            let delay = presentation.openingDelayMilliseconds
            showTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(delay))
                guard !Task.isCancelled, let self, sessionID == id else { return }
                presentPanel(sessionID: id)
            }
        } else { presentPanel(sessionID: id) }
        startModifierWatch(shortcut)
        openingTask = Task { [weak self] in
            guard let self else { return }
            await model.refresh()
            guard !Task.isCancelled, sessionID == id else { return }
            completePreparation(sessionID: id)
        }
    }

    /// The shortcut a session opens with, and the settings it keeps until it closes.
    func adoptSessionOptions(_ shortcut: SwitcherShortcut) {
        activeShortcut = shortcut
        activePresentation = shortcut.presentation.resolve(over: SwitcherPresentation.load(sessionSettings))
        activeNavigation = SwitcherNavigationOptions.load(sessionSettings)
        activeCursorPolicy = SwitcherCursorPolicy.load(sessionSettings)
    }

    func presentPanel(sessionID id: UUID) {
        presenter.prepare()
        relayout(force: true)
        let overlay = WindowSwitcherOverlayView(model: model, controller: self, choose: { [weak self] target in
            self?.model.selection = target
            self?.requestCommit()
        }, thumbnailSessionID: model.thumbnailSessionID, reduceTransparencyOverride: transparencyOverride)
        let duration = SwitcherMotionPlan(presentation: presentation, reduceMotion: PocketReduceMotion.isEnabled).opening
        presenter.show(panelRoot(overlay, session: id), theme: presentation.theme, openingDuration: duration) {
            // Ordered in, not yet composited; with an opening fade the first frame is still transparent.
            endOpeningSignpost("shown")
        }
        if watchesExternalClicks { presenter.watchOutsideClicks { [weak self] in self?.dismiss() } }
        startApplicationBadges()
        if thumbnailsWanted || !preparing { thumbnailsWanted = false; startThumbnails() }
        updatePreview()
    }

    /// Releasing the held modifiers chooses, even before the panel is visible or key (`flagsChanged` alone
    /// misses fast taps). `NSEvent.modifierFlags` needs no permission.
    private func startModifierWatch(_ shortcut: SwitcherShortcut) {
        modifierTimer?.invalidate()
        modifierTimer = nil
        guard !heldModifiers.isEmpty, shortcut.releaseBehavior != .hold else { return }
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.handleModifierState(self.currentModifierFlags())
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        modifierTimer = timer
    }

    func requestCommit() {
        guard sessionID != nil else { return }
        // A warm cache is usable only within the same Space/display environment. Changes while
        // closed also require a fresh scan before release can choose from a nonempty cached list.
        let cachedListUsable = !model.filtered.isEmpty && catalogWarmer.isPreparedForCurrentEnvironment
        if sessionState.requestCommit(cachedListUsable: cachedListUsable) == .now { activateSelection() }
    }

    private func activateSelection() {
        guard let target = model.selected?.id else { dismiss(); return }
        let cursorPolicy = activeCursorPolicy ?? .never
        let switchInterval = switchSignpost
        switchSignpost = nil
        dismiss()
        cancelFocus()
        let id = UUID()
        focusID = id
        focusTask = Task { [weak self] in
            defer { if let switchInterval { WindowSwitcherSignposts.signposter.endInterval("Summon to focus", switchInterval) } }
            guard !Task.isCancelled, let self, focusID == id else { return }
            defer { if focusID == id { focusTask = nil; focusID = nil } }
            await model.focus(id: target,cursorPolicy: cursorPolicy)
            guard !Task.isCancelled, focusID == id else { return }
            // The panel is gone by now, so the reason appears on its own; Settings keeps describing the shortcut.
            if let failure = model.failure { showFocusFailure(String(localized: "Pencereye geçilemedi. \(failure)")) }
        }
    }

    func cancelFocus() { focusTask?.cancel(); focusTask = nil; focusID = nil }

    private func endOpeningSignpost(_ outcome: String) {
        guard let interval = openingSignpost else { return }
        openingSignpost = nil
        WindowSwitcherSignposts.signposter.endInterval("Summon to panel", interval, "\(outcome, privacy: .public)")
    }

    private func endSessionSignposts() {
        endOpeningSignpost("closed before showing")
        guard let interval = switchSignpost else { return }
        switchSignpost = nil
        WindowSwitcherSignposts.signposter.endInterval("Summon to focus", interval, "closed without switching")
    }

    package func perform(_ action: WindowAction) {
        guard let target = model.selected, !model.actionBusy, let actionSession = sessionID else { return }
        // Recorded now: Esc can arrive while the action and the rescan after it are still running.
        if action == .hideApplication { hiddenDuringSession.insert(target.processID) }
        Task { [weak self] in
            guard let self else { return }
            await model.action(action, id: target.id)
            if action == .hideApplication, model.failure != nil, sessionID == actionSession {
                hiddenDuringSession.remove(target.processID)
            }
            // Keep the panel key: hiding or quitting an app may move focus elsewhere.
            guard sessionID == actionSession else { return }
            presenter.refocus()
            if !model.filtered.contains(where: { $0.id == model.selection }) { model.selection = model.filtered.first?.id }
        }
    }

    /// Narrows or widens the open list; VoiceOver hears what the list now holds.
    func changeScope(_ change: (inout SwitcherSessionScope) -> Void) {
        guard sessionID != nil else { return }
        var scope = model.sessionScope
        change(&scope)
        guard scope != model.sessionScope else { return }
        model.sessionScope = scope
        if NSWorkspace.shared.isVoiceOverEnabled {
            let announcement = scope.localizedDescription.map { String(localized: "Liste daraltıldı: \($0)") } ?? String(localized: "Tüm pencereler")
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                                 userInfo: [.announcement: announcement, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        }
    }

    /// The character the scope key (the same key as ⌘`) types on the current keyboard layout, for the hint row.
    package static func scopeKeyName() -> String {
        guard let event = CGEvent(keyboardEventSource: CGEventSource(stateID: .privateState), virtualKey: SwitcherKeys.grave, keyDown: true),
              let characters = NSEvent(cgEvent: event)?.charactersIgnoringModifiers,
              let character = characters.first, !character.isWhitespace, !character.isNewline else { return "`" }
        return String(character)
    }

    /// Mouse hover selects only after the pointer moves, so a card sliding under a resting pointer (at opening,
    /// while the list scrolls to the keyboard's selection or after the list changes) does not override the keyboard.
    func hover(_ id: String) {
        guard hoverSelects, sessionID != nil else { return }
        let location = pointerLocation()
        guard hypot(location.x - hoverAnchor.x, location.y - hoverAnchor.y) > Self.hoverJitter else { return }
        hoverAnchor = location
        model.selection = id
    }

    func act(_ action: WindowAction, on id: String) {
        model.selection = id
        perform(action)
    }

    func panelRoot(_ overlay: WindowSwitcherOverlayView, session: UUID) -> WindowSwitcherPanelRoot {
        WindowSwitcherPanelRoot(overlay: overlay, colorScheme: colorScheme, session: session)
    }

    func dismiss(restorePrevious: Bool = false, animated: Bool = true) {
        let fadesOut = animated && SwitcherMotionPlan(presentation: presentation, reduceMotion: PocketReduceMotion.isEnabled).closing > 0
        let previous = restorePrevious ? previousApplication.flatMap { hiddenDuringSession.contains($0.processIdentifier) ? nil : $0 } : nil
        hiddenDuringSession = []
        scrollStepper = SwitcherScrollStepper()
        cardFrames = [:]
        cardViewport = nil
        if let owner = gestureOwner { blockedGestureID = owner.id }
        gestureOwner = nil
        gestureFeedbackSelection = nil
        sessionState.end()
        endSessionSignposts()
        model.cancelActionReconciliation()
        openingTask?.cancel()
        openingTask = nil
        showTask?.cancel()
        showTask = nil
        modifierTimer?.invalidate()
        modifierTimer = nil
        thumbnailsWanted = false
        presenter.stopWatchingOutsideClicks()
        thumbnailTask?.cancel()
        thumbnailTask = nil
        badgeTask?.cancel()
        badgeTask = nil
        model.stopApplicationBadges()
        previewTask?.cancel()
        previewTask = nil
        activeShortcut = nil
        activePresentation = nil
        activeNavigation = nil
        activeCursorPolicy = nil
        model.sessionFilter = nil
        model.sessionScope = SwitcherSessionScope()
        model.sessionOrder = nil
        model.captureSessionPointer(at: nil)
        model.resetSessionSearch()
        model.clearThumbnails()
        presenter.hidePreview()
        presenter.hide(fadesOut: fadesOut)
        if let previous, !previous.isTerminated, !previous.isActive,
           previous.processIdentifier != ProcessInfo.processInfo.processIdentifier { activateApplication(previous) }
    }
}
