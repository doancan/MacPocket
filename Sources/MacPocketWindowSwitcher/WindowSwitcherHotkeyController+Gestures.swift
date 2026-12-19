import AppKit
import MacPocketCore

/// Trackpad swipes: a gesture opens, steps and chooses within the session it opened.
extension WindowSwitcherHotkeyController {
    var gestureInputAllowed: Bool {
        moduleRunning && !recordingShortcut && suspendedForApplication == nil
            && gestureSettings.bool(forKey: Self.globalEnabledKey)
    }

    func configureGestureInput(_ options: SwitcherGestureOptions) {
        guard options != configuredGestureOptions else { return }
        if gestureOwner != nil { dismiss(animated: false) }
        configuredGestureOptions = options
        if options.enabled {
            gestureMonitor.configure(options: options) { [weak self] in self?.receiveGesture($0) }
        } else { gestureMonitor.stop() }
    }

    /// A gesture owns only the panel it opened. Lift/cancel cannot commit an unrelated keyboard
    /// session, and Escape suppresses subsequent frames of that same held gesture.
    private func receiveGesture(_ event: SwitcherGestureEvent) {
        switch event {
        case .step(let id,let axis,let backwards,let count):
            guard gestureInputAllowed,let options = configuredGestureOptions,options.enabled,
                  options.axis == axis,(1...32).contains(count),blockedGestureID != id else { return }
            var remaining = count
            if gestureOwner == nil {
                guard sessionID == nil else { blockedGestureID = id;return }
                var shortcut = shortcuts.first ?? .defaultOptionTab
                shortcut.releaseBehavior = .hold
                summon(shortcut: shortcut,backwards: backwards,holdsModifiers: false,skipsForeground: true)
                guard let sessionID else { blockedGestureID = id;return }
                gestureOwner = (id,sessionID,options.haptics)
                gestureFeedbackSelection = nil
                remaining -= 1
            }
            guard gestureOwner?.id == id,gestureOwner?.session == sessionID else { return }
            if remaining > 0 {
                if axis == .horizontal { step(backwards: backwards,by: remaining) }
                else { for _ in 0..<remaining { stepRow(backwards: backwards) } }
            }
            provideGestureFeedback()
        case .ended(let id):
            if blockedGestureID == id { blockedGestureID = nil }
            guard gestureOwner?.id == id,gestureOwner?.session == sessionID else { return }
            gestureOwner = nil
            gestureFeedbackSelection = nil
            guard gestureInputAllowed else { dismiss(animated: false);return }
            // Typing/search intentionally retains the HUD on keyboard modifier release too.
            // Lifting fingers must not commit a partially entered query.
            guard !model.isSearching else { return }
            requestCommit()
        case .cancelled(let id):
            if blockedGestureID == id { blockedGestureID = nil }
            guard gestureOwner?.id == id,gestureOwner?.session == sessionID else { return }
            gestureOwner = nil
            gestureFeedbackSelection = nil
            dismiss(animated: false)
        }
    }

    func provideGestureFeedback() {
        guard let owner = gestureOwner,owner.session == sessionID,owner.haptics,!preparing,
              let selection = model.selected?.id,selection != gestureFeedbackSelection else { return }
        gestureFeedbackSelection = selection
        gestureFeedback()
    }
}
