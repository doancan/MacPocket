import AppKit
import MacPocketProcesses

extension ForgottenGuardService {
    /// The app's guard: a notification click shows its findings in the main window.
    static let shared: ForgottenGuardService = {
        #if DEBUG
        _ = ModuleServiceProbe("ForgottenGuardService")
        #endif
        return ForgottenGuardService(notifier: ForgottenUserNotifier(), showInMainWindow: {
            let model = PocketApplicationState.shared.model
            model.open(.performance(.processes))
            model.openMainWindow?()
            NSApp.activate(ignoringOtherApps: true)
        })
    }()
}
