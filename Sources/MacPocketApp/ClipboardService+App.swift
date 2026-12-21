import Foundation
import MacPocketClipboard
import MacPocketUI

extension PocketGlobalHotKey: ClipboardHotKeyRegistering {}
extension ClipboardPanelController: ClipboardPanelPresenting {}

extension ClipboardHost {
    /// The app services the clipboard history talks to: the two global shortcuts and the history panel.
    static var app: ClipboardHost {
        ClipboardHost(
            makePanelHotKey: { PocketGlobalHotKey(owner: .clipboard, action: $0) },
            makePasteStackHotKey: { PocketGlobalHotKey(owner: .pasteStack, action: $0) },
            makePanel: { ClipboardPanelController(service: $0) })
    }
}

extension ClipboardService {
    /// The app's clipboard history.
    static let shared: ClipboardService = {
        #if DEBUG
        _ = ModuleServiceProbe("ClipboardService")
        return ClipboardService(host: .app, archive: ModuleRuntimeAudit.dataURL("clipboard").map { ClipboardArchive(directory: $0) })
        #else
        return ClipboardService(host: .app)
        #endif
    }()

    /// With the history on, the cleared content stays in it; with the history off it is gone for good, so the
    /// person is asked first (unless they chose not to be asked again).
    static func clearNeedsConfirmation(historyEnabled: Bool, defaults: UserDefaults = .standard) -> Bool {
        !historyEnabled && !PocketConfirmation.clearClipboard.isSkipped(in: defaults)
    }
}
