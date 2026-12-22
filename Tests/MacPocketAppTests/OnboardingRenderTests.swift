import SwiftUI
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore

/// Writes every wizard page at 1× in light and dark, with every module on and with the Essentials set, so the
/// permissions page can be compared. Opt-in (`MACPOCKET_RENDER_DIR`).
@MainActor
final class OnboardingRenderTests: XCTestCase {
    private let states: [OnboardingPermission: OnboardingPermissionState] = [
        .accessibility: .granted, .screenRecording: .notGranted, .fullDiskAccess: .notGranted,
        .inputMonitoring: .notGranted, .location: .denied, .notifications: .notGranted]

    private let shortcuts: [PocketShortcutRegistry.Entry] = [
        .init(owner: .init(id: "clipboard", title: "Pano geçmişini aç", destination: .page(.overview)),
              combo: KeyCombo(keyCode: 9, modifiers: [.command, .shift]), registered: true),
        .init(owner: .init(id: "screenshot.area", title: "Alanın ekran görüntüsü", destination: .page(.overview)),
              combo: KeyCombo(keyCode: 21, modifiers: [.command, .shift]), registered: true),
        .init(owner: .init(id: "layout.left", title: "Pencereyi sola yasla", destination: .page(.overview)),
              combo: KeyCombo(keyCode: 123, modifiers: [.control, .option]), registered: true)]

    func testEveryStepRenders() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let loginItem = LoginItemController()
        let sets = [("onboarding", Set(PocketModule.allCases)), ("onboarding-essentials", PocketModulePreset.essentials.modules)]
        for (prefix, modules) in sets {
            for step in OnboardingStep.allCases {
                for dark in [false, true] {
                    let model = OnboardingModel(rendering: step, states: states, modules: modules)
                    model.shortcutsForRendering = shortcuts
                    let variant = PageRenderHarness.Variant(name: dark ? "dark" : "light", width: 780, height: 640, dark: dark, scale: 1)
                    try PageRenderHarness.render(OnboardingView(loginItem: loginItem, model: model),
                                                 name: "\(prefix)-\(step.position)-\(step)", into: directory, variants: [variant])
                }
            }
        }
        // Edge states: no live shortcut, no permission needed, a hand-picked set that matches no preset.
        let edges: [(String, OnboardingStep, Set<PocketModule>, [PocketShortcutRegistry.Entry])] = [
            ("onboarding-edge-finish", .finish, Set(PocketModule.allCases), []),
            ("onboarding-edge-permissions", .permissions, [.weather], shortcuts),
            ("onboarding-edge-choices", .choices, PocketModulePreset.essentials.modules.union([.ssh]), shortcuts)]
        for (name, step, modules, entries) in edges {
            for dark in [false, true] {
                let model = OnboardingModel(rendering: step, states: states, modules: modules)
                model.shortcutsForRendering = entries
                let variant = PageRenderHarness.Variant(name: dark ? "dark" : "light", width: 780, height: 640, dark: dark, scale: 1)
                try PageRenderHarness.render(OnboardingView(loginItem: loginItem, model: model), name: name, into: directory, variants: [variant])
            }
        }
    }
}
