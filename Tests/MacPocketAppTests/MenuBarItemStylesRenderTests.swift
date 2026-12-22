import SwiftUI
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore

/// Writes images of the Stats Bar inspector with per-item parts, a custom symbol and label, the visibility rule and
/// the symbol picker, at 1× in light and dark. Opt-in (`MACPOCKET_RENDER_DIR`).
@MainActor
final class MenuBarItemStylesRenderTests: XCTestCase {
    func testInspectorAndSymbolPickerRender() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let store = MenuBarSettingsStore.shared
        let saved = store.preferences
        addTeardownBlock { @MainActor in store.preferences = saved }

        store.preferences.layout = .separate
        store.preferences.enabled.formUnion([.disk, .network])
        var disk = store.preferences.settings(for: .disk)
        disk.parts = MenuBarItemParts(icon: true, label: true, value: true)
        disk.customSymbol = "externaldrive.fill"
        disk.customLabel = "SSD"
        store.preferences.modules[.disk] = disk
        var network = store.preferences.settings(for: .network)
        network.value = .networkCombined
        network.visibility = .whenActive
        network.rateUnit = .bits
        network.parts = MenuBarItemParts(icon: true, label: false, value: true)
        network.iconPosition = .trailing
        network.density = .compact
        store.preferences.modules[.network] = network

        let model = PocketModel(sleepController: RecordingSleepController(), startMonitoring: false)
        let provider = MenuBarImageProvider(model: model, preferences: store.preferences, history: .shared, aiUsage: .shared)
        for dark in [false, true] {
            for module in [MenuBarModule.disk, .network] {
                let variant = PageRenderHarness.Variant(name: dark ? "dark" : "light", width: 620, height: 1_700, dark: dark, scale: 1)
                try PageRenderHarness.render(ScrollView {
                    MenuBarModuleInspector(model: model, module: module, provider: provider, surface: MenuBarSurface(dark: dark),
                                           store: store).padding()
                }, name: "item-inspector-\(module.rawValue)", into: directory, variants: [variant])
            }
            let picker = PageRenderHarness.Variant(name: dark ? "dark" : "light", width: 360, height: 420, dark: dark, scale: 1)
            try PageRenderHarness.render(SymbolPicker(selection: .constant("externaldrive.fill"), module: .disk,
                                                      moduleSymbol: MenuBarModule.disk.symbol, close: {}),
                                         name: "symbol-picker", into: directory, variants: [picker])
        }
    }
}
