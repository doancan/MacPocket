import AppKit
import MacPocketMenuBarOrganizer
import SwiftUI

extension PocketGlobalHotKey: MenuBarHotKeyRegistering {}

extension MenuBarOrganizerHost {
    /// The app services the organizer talks to: the global shortcut, the control's popovers and the organizer page.
    static var app: MenuBarOrganizerHost {
        MenuBarOrganizerHost(
            makeHotKey: { PocketGlobalHotKey(owner: .menuBarOrganizer, action: $0) },
            makeItemsList: { service, openOrganizer in
                let host = NSHostingController(rootView: MenuBarOrganizerPopover(service: service, openOrganizer: openOrganizer))
                host.sizingOptions = .preferredContentSize
                return host
            },
            makeControlTip: { dismiss, openSettings in
                NSHostingController(rootView: MenuBarOrganizerControlTip(dismiss: dismiss, openSettings: openSettings).onGlassSurface())
            },
            openOrganizerPage: {
                let model = PocketApplicationState.shared.model
                model.navigation.open(.menuBarOrganizer)
                model.openMainWindow?()
            })
    }
}

extension MenuBarOrganizerService {
    /// The app's organizer.
    static let shared = MenuBarOrganizerService(environment: .live(host: .app))
}
