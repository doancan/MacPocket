import AppKit

extension ForgottenGuardService {
    /// The app's guard: a notification click shows its findings in the main window.
    static let shared = ForgottenGuardService(showInMainWindow: { target in
        let model = PocketApplicationState.shared.model
        model.open(target)
        model.openMainWindow?()
        NSApp.activate(ignoringOtherApps: true)
    })
}
