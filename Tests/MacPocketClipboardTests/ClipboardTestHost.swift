import MacPocketCore
@testable import MacPocketClipboard

extension ClipboardHost {
    /// A host whose shortcuts and panel do nothing, for tests that drive the service without them.
    static var idle: ClipboardHost {
        ClipboardHost(makePanelHotKey: { _ in IdleHotKey() },
                      makePasteStackHotKey: { _ in IdleHotKey() },
                      makePanel: { _ in IdlePanel() })
    }
}

@MainActor private final class IdleHotKey: ClipboardHotKeyRegistering {
    func register(_ combo: KeyCombo) -> Bool { false }
    func unregister() {}
}

@MainActor private final class IdlePanel: ClipboardPanelPresenting {
    func toggle() {}
    func close() {}
}
