import Foundation
import MacPocketTestSupport
import Testing
@testable import MacPocketApp

@MainActor
struct LaunchWindowRestorationTests {
    private func ignoresSavedWindowState(showWindowAtLaunch: Bool?) throws -> Bool {
        let store = try TemporaryDefaults()
        defer { #expect(throws: Never.self) { try store.remove() } }
        if let showWindowAtLaunch { store.defaults.set(showWindowAtLaunch, forKey: PocketPreferenceKey.showWindowAtLaunch) }
        return PocketLaunch.ignoresSavedWindowState(in: store.defaults)
    }

    @Test func savedWindowStateIsIgnoredWhenTheWindowStaysHiddenAtLaunch() throws {
        #expect(try ignoresSavedWindowState(showWindowAtLaunch: false),
                "A restart must not bring back a window the setting keeps closed")
    }

    @Test func savedWindowStateIsRestoredWhenTheWindowOpensAtLaunch() throws {
        #expect(try !ignoresSavedWindowState(showWindowAtLaunch: true))
        #expect(try !ignoresSavedWindowState(showWindowAtLaunch: nil), "The setting is on by default")
    }
}
