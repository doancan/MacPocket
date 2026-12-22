import Combine
import Foundation
import MacPocketCore

/// A source of trackpad swipes for the switcher's gesture.
@MainActor
package protocol SwitcherGestureMonitoring: AnyObject {
    var isAvailable: Bool { get }
    var isRunning: Bool { get }
    func configure(options: SwitcherGestureOptions,receive: @escaping @MainActor (SwitcherGestureEvent) -> Void)
    func stop()
}

/// A switcher shortcut as Settings › Kısayollar lists it.
package struct SwitcherShortcutReport: Equatable, Sendable {
    package let index: Int
    package let combo: KeyCombo
    /// False when macOS refused the registration: the shortcut does nothing.
    package let registered: Bool

    package init(index: Int, combo: KeyCombo, registered: Bool) {
        self.index = index
        self.combo = combo
        self.registered = registered
    }
}

/// The app services the Window Switcher talks to. This module cannot import the app target, so the app passes
/// them in when it creates the controller (`WindowSwitcherHotkeyController.shared` in MacPocketApp).
@MainActor
package struct WindowSwitcherHost {
    /// Shows a short notice over the screen.
    package var notify: @MainActor (_ message: String, _ symbol: String, _ duration: Duration) -> Void
    /// Replaces the switcher's entries in Settings › Kısayollar; an empty list removes them.
    package var reportShortcuts: @MainActor (_ shortcuts: [SwitcherShortcutReport]) -> Void
    /// The trackpad contact stream the swipe gesture listens to.
    package var gestureMonitor: any SwitcherGestureMonitoring
    /// True while a shortcut is recorded anywhere in MacPocket: the switcher gives its keys back meanwhile. Sends the
    /// current value first.
    package var shortcutRecording: AnyPublisher<Bool, Never>

    package init(notify: @escaping @MainActor (_ message: String, _ symbol: String, _ duration: Duration) -> Void,
                 reportShortcuts: @escaping @MainActor (_ shortcuts: [SwitcherShortcutReport]) -> Void,
                 gestureMonitor: any SwitcherGestureMonitoring, shortcutRecording: AnyPublisher<Bool, Never>) {
        self.notify = notify
        self.reportShortcuts = reportShortcuts
        self.gestureMonitor = gestureMonitor
        self.shortcutRecording = shortcutRecording
    }
}
