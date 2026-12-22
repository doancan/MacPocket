import SwiftUI
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore

/// Writes images of Güç Merkezi's sleep blockers with MacPocket's own Keep Awake and a `caffeinate`, in both
/// appearances. Opt-in (`MACPOCKET_RENDER_DIR`).
@MainActor
final class PowerBlockersRenderTests: XCTestCase {
    func testBlockersRenderWithTheStopButton() async throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let own = getpid()
        let text = """
        Listed by owning process:
           pid \(own)(MacPocket): [0x0000000100000001] 00:01:00 PreventUserIdleSystemSleep named: "MacPocket Awake 5A0E system"
           pid \(own)(MacPocket): [0x0000000100000002] 00:01:00 PreventUserIdleDisplaySleep named: "MacPocket Awake 5A0E display"
           pid 1591(caffeinate): [0x0000159200018d9e] 00:03:46 PreventUserIdleSystemSleep named: "caffeinate command-line tool"
        """
        let center = PowerCenterModel(readers: .init(assertions: { PMAssertionParser.parse(text) }, thermal: { PMThermalParser.parse("") }))
        center.tab = .blockers
        await center.refreshAssertionsAndThermal()
        let model = PocketModel(sleepController: RecordingSleepController(), startMonitoring: false)
        _ = await model.startAwake(duration: 3_600, display: true)
        try PageRenderHarness.render(PowerBlockersPanel(center: center, model: model).padding(), name: "power-blockers", into: directory,
                                     variants: [.init(name: "light", width: 1_000, height: 700, dark: false),
                                                .init(name: "dark", width: 1_000, height: 700, dark: true)])
    }
}
