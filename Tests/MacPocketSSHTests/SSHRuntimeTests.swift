import Foundation
import Testing
@testable import MacPocketSSH

@MainActor
struct SSHRuntimeTests {
    @Test func quickConnectPanelIsBuiltOnFirstUseOnly() throws {
        // Starting registers the Quick Connect shortcut system-wide; a disabled shortcut keeps the test from
        // taking the key away from whatever is in front while it runs.
        let shortcutKey = "KeyboardShortcuts_MacPocket.SSH.quickConnect"
        let savedShortcut = UserDefaults.standard.object(forKey: shortcutKey)
        UserDefaults.standard.set("false", forKey: shortcutKey)
        defer { UserDefaults.standard.set(savedShortcut, forKey: shortcutKey) }
        let tmp = try TempDir()
        let runtime = SSHRuntime(model: makeTestModel(tmp, config: "Host a\n"), navigationDefaults: tmp.defaults)
        runtime.start(openWorkspace: {})
        defer { runtime.stop() }
        #expect(!runtime.hasQuickConnectPanel, "Starting must not build the panel")
        let first = try #require(runtime.quickConnectPanel())
        #expect(runtime.quickConnectPanel() === first, "Later uses reuse the same panel")
        runtime.stop()
        #expect(!runtime.hasQuickConnectPanel)
        #expect(runtime.quickConnectPanel() == nil, "A stopped runtime does not build a panel")
    }
}
