import Combine
import MacPocketCore
@testable import MacPocketWindowSwitcher

/// A trackpad source that never delivers a swipe.
@MainActor
final class IdleGestureMonitor: SwitcherGestureMonitoring {
    var isAvailable: Bool { false }
    var isRunning: Bool { false }
    func configure(options: SwitcherGestureOptions, receive: @escaping @MainActor (SwitcherGestureEvent) -> Void) {}
    func stop() {}
}

/// What the switcher sent to the app: notices it asked to show and the shortcut lists it reported.
@MainActor
final class RecordingSwitcherHost {
    private(set) var notices: [(message: String, symbol: String)] = []
    private(set) var shortcutReports: [[SwitcherShortcutReport]] = []

    var host: WindowSwitcherHost {
        WindowSwitcherHost(notify: { [unowned self] message, symbol, _ in notices.append((message, symbol)) },
                           reportShortcuts: { [unowned self] in shortcutReports.append($0) },
                           gestureMonitor: IdleGestureMonitor(), shortcutRecording: Just(false).eraseToAnyPublisher())
    }
}

extension WindowSwitcherHost {
    /// A host whose services do nothing, for tests that do not look at them.
    static var idle: WindowSwitcherHost {
        WindowSwitcherHost(notify: { _, _, _ in }, reportShortcuts: { _ in }, gestureMonitor: IdleGestureMonitor(),
                           shortcutRecording: Just(false).eraseToAnyPublisher())
    }
}
