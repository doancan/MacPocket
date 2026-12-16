import Foundation
import Testing
@testable import MacPocketSSH

@MainActor
struct SSHRuntimeTests {
    @Test func quickConnectPanelIsBuiltOnFirstUseOnly() throws {
        let tmp = try TempDir()
        let runtime = SSHRuntime(model: makeTestModel(tmp, config: "Host a\n"), navigationDefaults: tmp.defaults)
        runtime.start(openWorkspace: {})
        #expect(!runtime.hasQuickConnectPanel, "Starting must not build the panel")
        let first = try #require(runtime.quickConnectPanel())
        #expect(runtime.quickConnectPanel() === first, "Later uses reuse the same panel")
        runtime.stop()
        #expect(!runtime.hasQuickConnectPanel)
        #expect(runtime.quickConnectPanel() == nil, "A stopped runtime does not build a panel")
    }
}
