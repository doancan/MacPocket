import SwiftUI
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore

/// Writes images of the fan card with the monitor's fan speeds, in both appearances. Opt-in
/// (`MACPOCKET_RENDER_DIR`).
@MainActor
final class FanControlRenderTests: XCTestCase {
    func testFanCardShowsTheSpeedsInLightAndDark() throws {
        let directory = try PageRenderHarness.outputDirectory()
        PageRenderHarness.withPlainChrome(self)
        let fans = [FanSnapshot(rpm: 2_310, minimumRPM: 1_200, maximumRPM: 5_800),
                    FanSnapshot(rpm: 2_405, minimumRPM: 1_200, maximumRPM: 5_800)]
        try PageRenderHarness.render(FanControlCard(sensorFans: fans, isWindowVisible: { false }).padding(),
                                     name: "fan-card", into: directory,
                                     variants: [.init(name: "light", width: 460, height: 260, dark: false),
                                                .init(name: "dark", width: 460, height: 260, dark: true)])
    }
}
