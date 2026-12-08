import SwiftUI
import XCTest
@testable import MacPocketApp
import MacPocketCore

/// Answers simctl from fixtures for page images; nothing runs on this Mac.
private struct FixtureSimctl: SimctlRunning {
    static let devices = """
    {"devices":{
      "com.apple.CoreSimulator.SimRuntime.iOS-27-2":[
        {"udid":"11111111-2222-3333-4444-555555555555","name":"iPhone 18 Pro","dataPath":"/sim/a/data","dataPathSize":3319951360,
         "isAvailable":true,"state":"Booted","lastUsedAt":"2026-12-08T09:00:00Z","deviceTypeIdentifier":"com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro"},
        {"udid":"11111111-2222-3333-4444-555555555556","name":"iPad Air 11-inch (M3)","dataPath":"/sim/b/data","dataPathSize":1200000000,
         "isAvailable":true,"state":"Shutdown","lastUsedAt":"2026-11-20T09:00:00Z","deviceTypeIdentifier":"com.apple.CoreSimulator.SimDeviceType.iPad-Air-11-inch-M3"},
        {"udid":"11111111-2222-3333-4444-555555555557","name":"iPhone 17e","dataPath":"/sim/c/data","dataPathSize":18337792,
         "isAvailable":true,"state":"Shutdown","deviceTypeIdentifier":"com.apple.CoreSimulator.SimDeviceType.iPhone-17e"}],
      "com.apple.CoreSimulator.SimRuntime.watchOS-12-0":[
        {"udid":"11111111-2222-3333-4444-555555555558","name":"Apple Watch Series 11 (46mm)","dataPath":"/sim/d/data","dataPathSize":800000000,
         "isAvailable":true,"state":"Shutdown","lastUsedAt":"2026-10-01T09:00:00Z","deviceTypeIdentifier":"com.apple.CoreSimulator.SimDeviceType.Apple-Watch-Series-11-46mm"}],
      "com.apple.CoreSimulator.SimRuntime.iOS-18-0":[
        {"udid":"11111111-2222-3333-4444-555555555559","name":"iPhone 16","dataPath":"/sim/e/data","isAvailable":false,"state":"Shutdown",
         "deviceTypeIdentifier":"com.apple.CoreSimulator.SimDeviceType.iPhone-16"}]
    }}
    """

    func run(_ arguments: [String], timeout: TimeInterval) async throws(SimulatorControlError) -> String {
        switch arguments.first {
        case "list": arguments.contains("devices") ? Self.devices
            : #"{"runtimes":[{"identifier":"com.apple.CoreSimulator.SimRuntime.iOS-27-2","name":"iOS 27.2"}]}"#
        case "listapps": #"{ "com.example.Demo" = { ApplicationType = User; CFBundleName = Demo; }; }"#
        default: ""
        }
    }
}

/// Images of Geliştirici › Simülatörler with fixture devices, light and dark. Opt-in (`MACPOCKET_RENDER_DIR`).
@MainActor
final class DeveloperRenderTests: XCTestCase {
    func testSimulatorsTabRenders() async throws {
        let directory = try PageRenderHarness.outputDirectory()
        PageRenderHarness.withPlainChrome(self)
        let model = SimulatorPanelModel(controller: SimulatorController(runner: FixtureSimctl(), lastUsedFallback: { _ in nil }),
                                        defaults: UserDefaults(suiteName: "DeveloperRenderTests") ?? .standard)
        await model.load()
        XCTAssertEqual(model.inventory.devices.count, 5)
        let selection = Binding.constant(DeveloperTab.simulators)
        try PageRenderHarness.render(VStack(alignment: .leading, spacing: PocketSpacing.l) {
            PocketPageHeading(title: "Geliştirici", subtitle: DeveloperTab.simulators.subtitle, icon: PocketPage.developer.icon) {
                DeveloperSimulatorsActions(model: model)
            }
            .pocketPageSections(DeveloperTab.allCases.map { GlassTab(id: $0, title: $0.localizedTitle, symbol: $0.symbol) },
                                selection: selection, label: "Bölüm")
            DeveloperSimulatorsView(model: model)
        }
        .environment(\.pocketTint, PocketPage.developer.tint)
        .buttonStyle(.pocketSecondary)
        .pocketPage(), name: "developer-simulators", into: directory)
    }
}
