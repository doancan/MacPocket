import MacPocketCore

/// A global shortcut the clipboard history registers its combo on.
@MainActor package protocol ClipboardHotKeyRegistering: AnyObject {
    @discardableResult func register(_ combo: KeyCombo) -> Bool
    func unregister()
}

/// The history panel the shortcut opens. The app passes in `ClipboardPanelController`; tests pass a panel that opens nothing.
@MainActor package protocol ClipboardPanelPresenting: AnyObject {
    func toggle()
    func close()
}

/// The app services the clipboard history talks to. This module cannot import the app target, so the app passes
/// them in when it creates the service (`ClipboardService.shared` in MacPocketApp).
@MainActor
package struct ClipboardHost {
    /// A global shortcut that opens the history panel.
    package var makePanelHotKey: @MainActor (_ action: @escaping @MainActor () -> Void) -> any ClipboardHotKeyRegistering
    /// A global shortcut that starts the paste stack or pastes its next item.
    package var makePasteStackHotKey: @MainActor (_ action: @escaping @MainActor () -> Void) -> any ClipboardHotKeyRegistering
    /// The history panel for the service.
    package var makePanel: @MainActor (_ service: ClipboardService) -> any ClipboardPanelPresenting

    package init(makePanelHotKey: @escaping @MainActor (_ action: @escaping @MainActor () -> Void) -> any ClipboardHotKeyRegistering,
                 makePasteStackHotKey: @escaping @MainActor (_ action: @escaping @MainActor () -> Void) -> any ClipboardHotKeyRegistering,
                 makePanel: @escaping @MainActor (_ service: ClipboardService) -> any ClipboardPanelPresenting) {
        self.makePanelHotKey = makePanelHotKey
        self.makePasteStackHotKey = makePasteStackHotKey
        self.makePanel = makePanel
    }
}
