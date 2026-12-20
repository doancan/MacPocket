import AppKit
@testable import MacPocketMenuBarOrganizer

extension MenuBarOrganizerHost {
    /// A host whose services do nothing, for tests that do not look at them; tests replace the hotkey they press.
    static var idle: MenuBarOrganizerHost {
        MenuBarOrganizerHost(makeHotKey: { _ in FakeHotKey() },
                             makeItemsList: { _, _ in NSViewController() },
                             makeControlTip: { _, _ in NSViewController() },
                             openOrganizerPage: {})
    }
}
