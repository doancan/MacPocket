import MacPocketCore
import MacPocketWindowSwitcher
import MacPocketUI

extension WindowSwitcherHost {
    /// The app services the switcher talks to: the toast, the shortcut list in Settings › Kısayollar and the
    /// trackpad stream.
    static var app: WindowSwitcherHost {
        WindowSwitcherHost(
            notify: { PocketToast.show($0, symbol: $1, duration: $2) },
            reportShortcuts: { reports in
                let entries = reports.map {
                    PocketShortcutRegistry.Entry(owner: .windowSwitcher(index: $0.index), combo: $0.combo, registered: $0.registered)
                }
                PocketShortcutRegistry.shared.replace(prefix: PocketShortcutOwner.windowSwitcherPrefix, with: entries)
            },
            gestureMonitor: TrackpadSwipeMonitor.shared,
            shortcutRecording: PocketShortcutRecording.shared.switcherSuspended)
    }
}

extension WindowSwitcherHotkeyController {
    /// The app's switcher.
    static let shared: WindowSwitcherHotkeyController = {
        #if DEBUG
        _ = ModuleServiceProbe("WindowSwitcherHotkeyController")
        #endif
        return WindowSwitcherHotkeyController(model: WindowSwitcherModel(resumeFrozen: AppFreezerService.resumeFrozen), host: .app)
    }()
}
