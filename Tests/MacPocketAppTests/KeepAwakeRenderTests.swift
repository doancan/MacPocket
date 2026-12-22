import SwiftUI
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore

/// Writes images of the Power page's Keep Awake card and the menu bar's Keep Awake panel, idle and running,
/// so the two surfaces can be compared side by side. Opt-in (`MACPOCKET_RENDER_DIR`).
@MainActor
final class KeepAwakeRenderTests: XCTestCase {
    func testKeepAwakeSurfacesRenderIdleAndRunning() async throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        for key in [PocketModel.awakeDisplayKey, PocketModel.awakeLastDurationKey] {
            let saved = UserDefaults.standard.object(forKey: key)
            addTeardownBlock {
                if let saved { UserDefaults.standard.set(saved, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
            }
        }
        let model = PocketModel(sleepController: RecordingSleepController(), startMonitoring: false)
        let card = PageRenderHarness.Variant(name: "card", width: 460, height: 760, dark: false)
        let panel = PageRenderHarness.Variant(name: "panel", width: 360, height: 420, dark: true)
        for state in ["idle", "running"] {
            if state == "running" { _ = await model.startAwake(duration: 3600, display: false) }
            try PageRenderHarness.render(PowerKeepAwakeCard(model: model).padding(), name: "awake-\(state)", into: directory,
                                         variants: [card])
            try PageRenderHarness.render(PocketMenuBarView(model: model, history: MenuBarHistory.shared, content: .module(.awake)),
                                         name: "awake-\(state)", into: directory, variants: [panel])
        }
        await model.setAwakeDisplay(true)
        try PageRenderHarness.render(PocketMenuBarView(model: model, history: MenuBarHistory.shared, content: .module(.awake)),
                                     name: "awake-running-display", into: directory, variants: [panel])
    }
}

/// Writes images of the Keep Awake card and panel with the display turning off after idle minutes, in both
/// appearances. Opt-in (`MACPOCKET_RENDER_DIR`).
@MainActor
final class IdleDisplayOffRenderTests: XCTestCase {
    func testDisplayChoiceRendersInLightAndDark() async throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        for key in [PocketModel.awakeDisplayKey, IdleDisplayOffSettings.key] {
            let saved = UserDefaults.standard.object(forKey: key)
            addTeardownBlock {
                if let saved { UserDefaults.standard.set(saved, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
            }
        }
        var idleOff = IdleDisplayOffSettings()
        idleOff.enabled = true
        idleOff.save(to: .standard)
        UserDefaults.standard.set(false, forKey: PocketModel.awakeDisplayKey)
        let model = PocketModel(sleepController: RecordingSleepController(), startMonitoring: false)
        try PageRenderHarness.render(PowerKeepAwakeCard(model: model).padding(), name: "awake-display-idle-off", into: directory,
                                     variants: [.init(name: "light", width: 460, height: 900, dark: false),
                                                .init(name: "dark", width: 460, height: 900, dark: true)])
        try PageRenderHarness.render(PocketMenuBarView(model: model, history: MenuBarHistory.shared, content: .module(.awake)),
                                     name: "awake-display-idle-off-panel", into: directory,
                                     variants: [.init(name: "light", width: 360, height: 420, dark: false),
                                                .init(name: "dark", width: 360, height: 420, dark: true)])
    }
}

/// Writes images of the grouped panel with each tab style, and of the Stats Bar's panel card. Opt-in
/// (`MACPOCKET_RENDER_DIR`).
@MainActor
final class MenuBarPanelRenderTests: XCTestCase {
    func testPanelRendersEveryTabStyle() async throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let store = MenuBarSettingsStore.shared
        let saved = store.preferences
        addTeardownBlock { @MainActor in store.preferences = saved }
        store.preferences.enabled = [.cpu, .memory, .disk, .network, .power, .awake]
        store.preferences.panelHeight = .compact
        let model = PocketModel(sleepController: RecordingSleepController(), startMonitoring: false)
        let panel = PageRenderHarness.Variant(name: "panel", width: 368, height: 560, dark: true)
        for style in MenuBarPanelTabStyle.allCases {
            store.preferences.panelTabStyle = style
            try PageRenderHarness.render(PocketMenuBarView(model: model, history: MenuBarHistory.shared, content: .grouped),
                                         name: "grouped-\(style.rawValue)", into: directory, variants: [panel])
        }
        let inspector = PageRenderHarness.Variant(name: "studio", width: 560, height: 1100, dark: false)
        try PageRenderHarness.render(ScrollView {
            MenuBarGeneralInspector(model: model, provider: MenuBarImageProvider(model: model, preferences: store.preferences,
                                                                                 history: .shared, aiUsage: .shared),
                                    surface: MenuBarSurface(dark: false), store: store).padding()
        }, name: "general-inspector", into: directory, variants: [inspector])
    }
}
