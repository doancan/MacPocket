import SwiftUI
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore
import MacPocketUI

/// Writes images of the fan card with the monitor's fan speeds, in both appearances. Opt-in
/// (`MACPOCKET_RENDER_DIR`).
@MainActor
final class FanControlRenderTests: XCTestCase {
    func testFanCardShowsTheSpeedsInLightAndDark() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let fans = [FanSnapshot(rpm: 2_310, minimumRPM: 1_200, maximumRPM: 5_800),
                    FanSnapshot(rpm: 2_405, minimumRPM: 1_200, maximumRPM: 5_800)]
        try PageRenderHarness.render(FanControlCard(sensorFans: fans, isWindowVisible: { false }).padding(),
                                     name: "fan-card", into: directory,
                                     variants: [.init(name: "light", width: 460, height: 260, dark: false),
                                                .init(name: "dark", width: 460, height: 260, dark: true)])
    }

    /// The manual controls: a fixed share with the speed it sets per fan, and a temperature preset.
    func testManualControlsShowTheTargetAndThePresetInLightAndDark() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let fans = [FanControlService.Fan(id: 0, rpm: 2_310, range: 1_200...5_800), FanControlService.Fan(id: 1, rpm: 2_405, range: 1_200...6_100)]
        let sensors = [FanSnapshot(rpm: 2_310, minimumRPM: 1_200, maximumRPM: 5_800), FanSnapshot(rpm: 2_405, minimumRPM: 1_200, maximumRPM: 6_100)]
        let profiles: [(String, FanProfile)] = [("fixed", .fixed(percent: 60)), ("quiet", FanCurvePreset.quiet.profile),
                                               ("custom", .curve([CurvePoint(celsius: 40, percent: 0), CurvePoint(celsius: 80, percent: 100)]))]
        for (name, profile) in profiles {
            try PageRenderHarness.render(FanManualControls(fans: fans, sensorFans: sensors, profile: .constant(profile)).padding().pocketCard().padding(),
                                         name: "fan-controls-\(name)", into: directory,
                                         variants: [.init(name: "light", width: 460, height: 300, dark: false),
                                                    .init(name: "dark", width: 460, height: 300, dark: true)])
        }
    }
}
