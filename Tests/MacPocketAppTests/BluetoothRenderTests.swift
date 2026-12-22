import SwiftUI
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore

/// Writes images of the Stats Bar's Bluetooth inspector and the Bluetooth panel with made-up accessories:
/// AirPods with sides and case, a low trackpad, a charging mouse, an unreadable Logitech device, a hidden
/// keyboard, a hidden one that is away and two paired accessories to connect. Opt-in (`MACPOCKET_RENDER_DIR`).
@MainActor
final class BluetoothRenderTests: XCTestCase {
    func testBluetoothInspectorAndPanelRender() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let service = BluetoothBatteryService.shared
        let store = MenuBarSettingsStore.shared
        let savedSettings = service.settings, savedPreferences = store.preferences
        addTeardownBlock { @MainActor in
            service.settings = savedSettings
            store.preferences = savedPreferences
            service.showForRendering([], logitechNeedsPermission: false, updatedAt: nil)
        }
        let devices = [
            BluetoothBatteryDevice(address: "A1", name: "Doğan’ın AirPods Pro", kind: .headphones, levels: .init(left: 82, right: 31, batteryCase: 12)),
            BluetoothBatteryDevice(address: "T1", name: "Magic Trackpad", kind: .trackpad, levels: .init(main: 14)),
            BluetoothBatteryDevice(address: "M1", name: "MX Master 3S", kind: .mouse, levels: .init(main: 57), charging: true),
            BluetoothBatteryDevice(address: "logitech:MX Keys", name: "MX Keys", kind: .keyboard, levels: .init()),
            BluetoothBatteryDevice(address: "K1", name: "Magic Keyboard", kind: .keyboard, levels: .init(main: 9)),
        ]
        let paired = [BluetoothPairedDevice(address: "P1", name: "Mutfak Hoparlörü", kind: .headphones),
                      BluetoothPairedDevice(address: "P2", name: "Oyun Kumandası", kind: .other)]
        service.showForRendering(devices, paired: paired, logitechNeedsPermission: true, updatedAt: Date(timeIntervalSince1970: 1_765_000_000))
        var settings = BluetoothBatterySettings()
        settings.setHidden(true, BluetoothDeviceReference(devices[4]))
        settings.setHidden(true, BluetoothDeviceReference(id: "OLD", name: "Eski Fare", kind: .mouse))
        service.settings = settings
        store.preferences.enabled.insert(.bluetooth)
        var bluetooth = store.preferences.settings(for: .bluetooth)
        bluetooth.deviceID = "GONE"
        bluetooth.deviceName = "Ofis Klavyesi"
        store.settings(.bluetooth).wrappedValue = bluetooth

        let model = PocketModel(sleepController: RecordingSleepController(), startMonitoring: false)
        let provider = MenuBarImageProvider(model: model, preferences: store.preferences, history: .shared, aiUsage: .shared)
        for dark in [false, true] {
            let inspector = PageRenderHarness.Variant(name: dark ? "studio-dark" : "studio", width: 620, height: 2_300, dark: dark)
            try PageRenderHarness.render(ScrollView {
                MenuBarModuleInspector(model: model, module: .bluetooth, provider: provider, surface: MenuBarSurface(dark: dark),
                                       store: store).padding()
            }, name: "bluetooth-inspector", into: directory, variants: [inspector])
            let panel = PageRenderHarness.Variant(name: dark ? "panel-dark" : "panel", width: 368, height: 640, dark: dark)
            try PageRenderHarness.render(PocketMenuBarView(model: model, history: MenuBarHistory.shared, content: .module(.bluetooth)),
                                         name: "bluetooth", into: directory, variants: [panel])
        }
        // Bluetooth turned off: both empty lists say so and offer Bluetooth settings.
        service.showForRendering([], logitechNeedsPermission: false, updatedAt: nil, turnedOff: true)
        for dark in [false, true] {
            try PageRenderHarness.render(ScrollView {
                MenuBarModuleInspector(model: model, module: .bluetooth, provider: provider, surface: MenuBarSurface(dark: dark),
                                       store: store).padding()
            }, name: "bluetooth-turned-off-inspector", into: directory,
               variants: [.init(name: dark ? "dark" : "light", width: 620, height: 900, dark: dark)])
            try PageRenderHarness.render(PocketMenuBarView(model: model, history: MenuBarHistory.shared, content: .module(.bluetooth)),
                                         name: "bluetooth-turned-off-panel", into: directory,
                                         variants: [.init(name: dark ? "dark" : "light", width: 368, height: 320, dark: dark)])
        }
        try PageRenderHarness.render(BluetoothModuleOffCard(model: model).padding(), name: "bluetooth-off", into: directory,
                                     variants: [.init(name: "card", width: 560, height: 200, dark: false)])
        // The menu bar item of a charging accessory in every style, with and without the bolt.
        let items = VStack(alignment: .leading, spacing: 6) {
            ForEach(MenuBarModule.bluetooth.styleOptions, id: \.self) { style in
                HStack(spacing: 16) {
                    ForEach([true, false], id: \.self) { bolt in
                        let image = Self.item(devices[2], style: style, showCharging: bolt)
                        Image(nsImage: image).renderingMode(.template).foregroundStyle(.primary)
                    }
                }
            }
        }
        try PageRenderHarness.render(items.padding().scaleEffect(2, anchor: .topLeading), name: "bluetooth-items", into: directory,
                                     variants: [.init(name: "light", width: 360, height: 420, dark: false),
                                                .init(name: "dark", width: 360, height: 420, dark: true)])
    }

    private static func item(_ device: BluetoothBatteryDevice, style: MenuBarDisplayStyle, showCharging: Bool) -> NSImage {
        var settings = MenuBarModuleSettings.defaults(for: .bluetooth)
        settings.style = style
        settings.colorMode = .monochrome
        settings.showCharging = showCharging
        let reading = MenuBarFormatter.bluetoothReading([device], showCharging: showCharging)
        return MenuBarRenderer.module(.bluetooth, settings: settings, reading: reading, snapshot: nil, history: .shared)
    }
}
