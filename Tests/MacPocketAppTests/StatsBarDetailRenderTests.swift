import SwiftUI
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore

/// Writes images of the Stats Bar's Power popover from made-up readings, in both appearances at 1x, with the
/// popover's own reads replaced by fixed values. Opt-in (`MACPOCKET_RENDER_DIR`).
@MainActor
final class StatsBarDetailRenderTests: XCTestCase {
    private static let readers = MenuBarDetailReaders(
        batteryHealth: { BatteryHealthSummary(maximumCapacityPercent: 76, cycleCount: 812, designCycleCount: 1000) })

    func testPowerPopoverRenders() throws {
        try render(.power, height: 760)
    }

    private func render(_ module: MenuBarModule, height: CGFloat, prepare: (PocketModel) -> Void = { _ in }) throws {
        let directory = try PageRenderHarness.outputDirectory()
        PageRenderHarness.withPlainChrome(self)
        let model = PocketModel(sleepController: RecordingSleepController(), startMonitoring: false)
        model.system = SiteScreenshotTests.snapshot(step: 3)
        prepare(model)
        for dark in [false, true] {
            let variant = PageRenderHarness.Variant(name: dark ? "dark" : "light", width: PocketMenuBarView.width, height: height,
                                                    dark: dark, scale: 1)
            try PageRenderHarness.render(PocketMenuBarView(model: model, history: MenuBarHistory.shared, content: .module(module))
                                            .environment(\.menuBarDetailReaders, Self.readers),
                                         name: "stats-bar-\(module.rawValue)", into: directory, variants: [variant])
        }
    }
}
