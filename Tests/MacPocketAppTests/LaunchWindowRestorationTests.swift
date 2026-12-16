import Foundation
import Testing
@testable import MacPocketApp

@MainActor
struct LaunchWindowRestorationTests {
    private func defaults(showWindowAtLaunch: Bool?) throws -> UserDefaults {
        let name = "LaunchWindowRestorationTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        if let showWindowAtLaunch { defaults.set(showWindowAtLaunch, forKey: PocketPreferenceKey.showWindowAtLaunch) }
        return defaults
    }

    @Test func savedWindowStateIsIgnoredWhenTheWindowStaysHiddenAtLaunch() throws {
        #expect(PocketLaunch.ignoresSavedWindowState(in: try defaults(showWindowAtLaunch: false)),
                "A restart must not bring back a window the setting keeps closed")
    }

    @Test func savedWindowStateIsRestoredWhenTheWindowOpensAtLaunch() throws {
        #expect(!PocketLaunch.ignoresSavedWindowState(in: try defaults(showWindowAtLaunch: true)))
        #expect(!PocketLaunch.ignoresSavedWindowState(in: try defaults(showWindowAtLaunch: nil)), "The setting is on by default")
    }
}
