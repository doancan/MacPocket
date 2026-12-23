import AppKit
import MacPocketUI
import MacPocketWindowSwitcher
import SwiftUI
import MacPocketAIUsage
import MacPocketCore
import MacPocketSSH

/// The app's entry point, called by the MacPocket executable (Sources/MacPocketMain).
@MainActor
package func runMacPocket() {
    MacPocketApplication.main()
}

@MainActor
struct MacPocketApplication: App {
    @NSApplicationDelegateAdaptor(PocketAppDelegate.self) var delegate
    @StateObject private var state = PocketApplicationState.shared

    init() {
        // First: started by sudo as the password helper, the executable answers and exits.
        HomebrewAskpassEntry.runIfRequested()
        SwitcherNativeKeyEntry.runIfRequested()
        AppFreezerGuardianLink.runIfRequested()
        #if DEBUG
        // StateObject's wrapped-value thunk has not run: inspect existing TCC grants without
        // loading application state, changing preferences, opening windows, or starting modules.
        ProductExpansionRuntimeAudit.runNativeIfRequested()
        CableImpactRuntimeAudit.configureIfRequested()
        UninstallRuntimeAudit.configureIfRequested()
        WeatherBasketRuntimeAudit.configureIfRequested()
        StatusPopoverRuntimeAudit.configureIfRequested()
        SystemDataRuntimeAudit.configureIfRequested()
        WindowSwitcherPermissionProbe.runIfRequested()
        WindowExternalRuntimeAudit.runIfRequested()
        WindowLifecycleAuditProducer.runIfRequested()
        #endif
        SwitcherCLIEntry.runIfRequested()
        // Must run before the ordinary app resolves localized strings. CLI clients do not migrate defaults.
        PocketDefaults.applyLanguageDefault()
        PocketLaunch.ignoreSavedWindowsIfHidden()
    }

    var body: some Scene {
        Window("MacPocket", id: "main") {
            PocketRootView(model: state.model)
                .pocketAppearanceRoot()
        }
        // Wide enough for Overview's four-column layout (content width >= 1180 pt plus the sidebar).
        .defaultSize(width: 1480, height: 820)
        // SwiftUI would open a window for every file Finder hands over. Without external events it also leaves the
        // window out of an ordinary launch unless it is asked to present it.
        .handlesExternalEvents(matching: [])
        .defaultLaunchBehavior(.presented)
        .windowToolbarStyle(.unified)
        .commands {
            PocketCommands(model: state.model)
            PocketSSHCommands()
        }

        Window("MacPocket’a Hoş Geldin", id: "onboarding") {
            OnboardingView(loginItem: state.loginItem)
                .pocketAppearanceRoot(rebuildsOnTokenChange: false)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .handlesExternalEvents(matching: [])
        .defaultPosition(.center)
        .restorationBehavior(.disabled)

        Window("Yenilikler", id: "whats-new") {
            WhatsNewWindow(model: state.model)
                .pocketAppearanceRoot()
        }
        .defaultSize(width: 560, height: 640)
        .handlesExternalEvents(matching: [])
        .defaultPosition(.center)
        .restorationBehavior(.disabled)

        Window("AI Kullanımı", id: "ai-usage") {
            AIUsageWindowContent()
                .pocketAppearanceRoot()
                .frame(minWidth: 620, idealWidth: 680, minHeight: 560, idealHeight: 720)
        }
        .defaultSize(width: 680, height: 720)
        .handlesExternalEvents(matching: [])
        // Restoring it at launch would create the AI usage services even with their module off.
        .restorationBehavior(.disabled)

        Settings {
            PocketSettingsView(model: state.model, loginItem: state.loginItem)
                .pocketAppearanceRoot(rebuildsOnTokenChange: false)
        }

    }
}

extension PocketApplicationState {
    /// One per process; the app delegate reaches the model through it.
    static let shared = PocketApplicationState()
}
