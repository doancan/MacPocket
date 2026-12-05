import SwiftUI
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore

/// Writes images of the Fare tabs and the Trackpad page, with their switches off and on. Opt-in
/// (`MACPOCKET_RENDER_DIR`). Nothing is started: no event tap, no contact stream, no pointer write.
@MainActor
final class InputToolsRenderTests: XCTestCase {
    func testMouseTabsAndTrackpadPageRender() throws {
        let directory = try PageRenderHarness.outputDirectory()
        PageRenderHarness.withPlainChrome(self)
        let buttons = MouseButtonService.shared, scroll = MouseScrollService.shared
        let pointer = MousePointerService.shared, trackpad = TrackpadGestureService.shared
        let saved = (buttons.settings, scroll.settings, pointer.settings, trackpad.settings)
        addTeardownBlock { @MainActor in
            buttons.settings = saved.0
            scroll.settings = saved.1
            pointer.settings = saved.2
            trackpad.settings = saved.3
        }
        let variants = [PageRenderHarness.Variant(name: "light", width: 900, height: 1_100, dark: false),
                        PageRenderHarness.Variant(name: "dark", width: 900, height: 1_100, dark: true)]
        for enabled in [false, true] {
            buttons.settings.enabled = enabled
            scroll.settings.enabled = enabled
            pointer.settings.enabled = enabled
            trackpad.settings.enabled = enabled
            let state = enabled ? "on" : "off"
            for tab in MouseTab.allCases {
                try PageRenderHarness.render(MouseView(tab: .constant(tab)), name: "mouse-\(tab.rawValue)-\(state)", into: directory, variants: variants)
            }
            try PageRenderHarness.render(TrackpadView(), name: "trackpad-\(state)", into: directory, variants: variants)
        }
        try renderWithModulesOff(into: directory, variants: variants)
    }

    /// The runtime is not started here, so availability is only read back from the preference.
    private func renderWithModulesOff(into directory: URL, variants: [PageRenderHarness.Variant]) throws {
        let runtime = PocketModuleRuntime.shared
        for module in [PocketModule.mouseScroll, .trackpad] {
            let saved = UserDefaults.standard.object(forKey: module.availabilityKey)
            addTeardownBlock { @MainActor in
                if let saved { UserDefaults.standard.set(saved, forKey: module.availabilityKey) } else { UserDefaults.standard.removeObject(forKey: module.availabilityKey) }
                runtime.setAvailable(module, module.isAvailable())
            }
            UserDefaults.standard.set(false, forKey: module.availabilityKey)
            runtime.setAvailable(module, false)
        }
        try PageRenderHarness.render(MouseView(tab: .constant(.pointer)), name: "mouse-pointer-module-off", into: directory, variants: variants)
        try PageRenderHarness.render(TrackpadView(), name: "trackpad-module-off", into: directory, variants: variants)
    }
}
