import Foundation
import MacPocketCore

/// Whole-settings changes the person can take back with Undo: a reset, an import, the recommended set, removing
/// or copying a profile. Redo is registered by the undo itself. Each step restores a whole snapshot, so any other
/// change in between (a picker, a switch) ends the history: an undo never silently drops an edit made after it.
///
/// The window has one undo stack for every page, so a page ends its history when it goes away (`pageLeft`):
/// ⌘Z on another page must never change settings that are no longer on screen.
@MainActor final class SettingsSnapshotUndo<Owner: AnyObject, Settings: Equatable> {
    private let settings: ReferenceWritableKeyPath<Owner, Settings>
    /// The settings the last undoable step (or its undo or redo) left; anything else is an edit the history
    /// does not cover.
    private var applied: Settings?

    init(_ settings: ReferenceWritableKeyPath<Owner, Settings>) {
        self.settings = settings
    }

    /// False when `new` is what the owner already has: nothing changed and no step was added.
    @discardableResult
    func replace(_ owner: Owner, with new: Settings, actionName: String, undoManager: UndoManager?) -> Bool {
        let previous = owner[keyPath: settings]
        guard previous != new else { return false }
        apply(new, to: owner)
        register(owner, restoring: previous, actionName: actionName, undoManager: undoManager)
        return true
    }

    /// Called whenever the owner's settings change: an edit no step made clears the history for them.
    func settingsChanged(_ owner: Owner, undoManager: UndoManager?) {
        guard owner[keyPath: settings] != applied else { return }
        clear(owner, undoManager: undoManager)
    }

    /// Called when the page that edits these settings disappears; the steps of other pages stay.
    func pageLeft(_ owner: Owner, undoManager: UndoManager?) {
        clear(owner, undoManager: undoManager)
    }

    private func clear(_ owner: Owner, undoManager: UndoManager?) {
        applied = nil
        undoManager?.removeAllActions(withTarget: owner)
    }

    private func apply(_ new: Settings, to owner: Owner) {
        applied = new
        owner[keyPath: settings] = new
    }

    private func register(_ owner: Owner, restoring snapshot: Settings, actionName: String, undoManager: UndoManager?) {
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: owner) { [weak self, weak undoManager] owner in
            MainActor.assumeIsolated {
                guard let self else { return }
                let current = owner[keyPath: self.settings]
                self.apply(snapshot, to: owner)
                self.register(owner, restoring: current, actionName: actionName, undoManager: undoManager)
            }
        }
        undoManager.setActionName(actionName)
    }
}

/// One history per settings page.
@MainActor enum SettingsUndo {
    static let trackpad = SettingsSnapshotUndo(\TrackpadGestureService.settings)
    static let mouseButtons = SettingsSnapshotUndo(\MouseAppProfiles.forButtons)
    static let mouseScrolling = SettingsSnapshotUndo(\MouseAppProfiles.forScrolling)
}
