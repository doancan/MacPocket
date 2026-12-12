import SwiftUI
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore

/// Writes images of the Stats Bar's Power and Network popovers from made-up readings, in both appearances at 1x, with the
/// popover's own reads replaced by fixed values. Opt-in (`MACPOCKET_RENDER_DIR`).
@MainActor
final class StatsBarDetailRenderTests: XCTestCase {
    private static let readers = MenuBarDetailReaders(
        batteryHealth: { BatteryHealthSummary(maximumCapacityPercent: 76, cycleCount: 812, designCycleCount: 1000) },
        wifiLink: {
            WiFiLink(interfaceName: "en0", powerOn: true, ssid: "Ev Ağı", bssid: nil, rssi: -52, noise: -94, transmitRate: 1_201,
                     channel: 36, band: .ghz5, widthMHz: 80, standard: "802.11ax", security: nil, countryCode: nil, hardwareAddress: nil)
        },
        publicIP: PublicIPService(fetch: { "203.0.113.7" }))

    func testPowerPopoverRenders() throws {
        try render(.power, height: 760)
    }

    func testNetworkPopoverRenders() throws {
        let store = MenuBarSettingsStore.shared
        let saved = store.preferences
        addTeardownBlock { @MainActor in store.preferences = saved }
        store.settings(.network).wrappedValue.showPublicIP = true
        try render(.network, height: 860)
        let directory = try PageRenderHarness.outputDirectory()
        let model = PocketModel(sleepController: RecordingSleepController(), startMonitoring: false)
        let provider = MenuBarImageProvider(model: model, preferences: store.preferences, history: .shared, aiUsage: .shared)
        for dark in [false, true] {
            let variant = PageRenderHarness.Variant(name: dark ? "dark" : "light", width: 620, height: 1_500, dark: dark, scale: 1)
            try PageRenderHarness.render(ScrollView {
                MenuBarModuleInspector(model: model, module: .network, provider: provider, surface: MenuBarSurface(dark: dark),
                                       store: store).padding()
            }, name: "stats-bar-network-inspector", into: directory, variants: [variant])
        }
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
