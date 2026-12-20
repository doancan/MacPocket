import Foundation
import MacPocketCore

/// A global shortcut the screenshot tool registers a capture mode's combo on.
@MainActor package protocol ScreenshotHotKeyRegistering: AnyObject {
    @discardableResult func register(_ combo: KeyCombo) -> Bool
    func unregister()
}

/// The app services the screenshot tool talks to. This module cannot import the app target, so the app passes
/// them in when it creates the service (`ScreenshotService.shared` in MacPocketApp).
@MainActor
package struct ScreenshotHost {
    /// Shows a short notice over the screen.
    package var notify: @MainActor (_ message: String, _ symbol: String) -> Void
    /// A global shortcut that captures in the given mode.
    package var makeHotKey: @MainActor (_ mode: ScreenshotMode, _ action: @escaping @MainActor () -> Void) -> any ScreenshotHotKeyRegistering
    /// The file that keeps the capture history.
    package var historyURL: URL

    package init(notify: @escaping @MainActor (_ message: String, _ symbol: String) -> Void,
                 makeHotKey: @escaping @MainActor (_ mode: ScreenshotMode, _ action: @escaping @MainActor () -> Void) -> any ScreenshotHotKeyRegistering,
                 historyURL: URL) {
        self.notify = notify
        self.makeHotKey = makeHotKey
        self.historyURL = historyURL
    }
}
