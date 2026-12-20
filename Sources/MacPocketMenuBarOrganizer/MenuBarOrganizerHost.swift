import AppKit

/// The app services the Menu Bar Organizer talks to. This module cannot import the app target, so the app passes
/// them in when it creates the service (`MenuBarOrganizerService.shared` in MacPocketApp).
@MainActor
package struct MenuBarOrganizerHost {
    /// A global shortcut that runs the action; the organizer registers its combo on it.
    package var makeHotKey: @MainActor (_ action: @escaping @MainActor () -> Void) -> any MenuBarHotKeyRegistering
    /// The list behind the control's right click. `openOrganizer` closes the popover and opens the organizer page.
    package var makeItemsList: @MainActor (_ service: MenuBarOrganizerService, _ openOrganizer: @escaping () -> Void) -> NSViewController
    /// The one-time hint shown the first time the control appears.
    package var makeControlTip: @MainActor (_ dismiss: @escaping () -> Void, _ openSettings: @escaping () -> Void) -> NSViewController
    /// Opens the organizer's page in the main window.
    package var openOrganizerPage: @MainActor () -> Void

    package init(makeHotKey: @escaping @MainActor (_ action: @escaping @MainActor () -> Void) -> any MenuBarHotKeyRegistering,
                 makeItemsList: @escaping @MainActor (_ service: MenuBarOrganizerService, _ openOrganizer: @escaping () -> Void) -> NSViewController,
                 makeControlTip: @escaping @MainActor (_ dismiss: @escaping () -> Void, _ openSettings: @escaping () -> Void) -> NSViewController,
                 openOrganizerPage: @escaping @MainActor () -> Void) {
        self.makeHotKey = makeHotKey
        self.makeItemsList = makeItemsList
        self.makeControlTip = makeControlTip
        self.openOrganizerPage = openOrganizerPage
    }
}
