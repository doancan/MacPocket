import SwiftUI
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore

/// Writes images of Güç Merkezi's overview with a made-up schedule: a repeating wake and one scheduled shutdown.
/// Opt-in (`MACPOCKET_RENDER_DIR`).
@MainActor
final class PowerOverviewRenderTests: XCTestCase {
    func testScheduleCardRendersInLightAndDark() async throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let now = Date()
        let schedule = PowerScheduleSnapshot(
            powerOn: RepeatingPowerEvent(kind: .wakeOrPowerOn, minutes: 8 * 60, days: .weekdays),
            powerOff: RepeatingPowerEvent(kind: .sleep, minutes: 23 * 60, days: .everyDay),
            scheduled: [ScheduledPowerEvent(kind: .shutdown, date: now.addingTimeInterval(26 * 3_600), owner: "MacPocket")])
        let center = PowerCenterModel(readers: .init(assertions: { PMAssertionParser.parse("") }, thermal: { PMThermalParser.parse("") },
                                                     schedule: { schedule }))
        await center.loadSchedule()
        let model = PocketModel(sleepController: RecordingSleepController(), startMonitoring: false)
        try PageRenderHarness.render(ScrollView { PowerOverviewPanel(center: center, model: model).padding() }, name: "power-overview",
                                     into: directory,
                                     variants: [.init(name: "light", width: 1_000, height: 1_300, dark: false),
                                                .init(name: "dark", width: 1_000, height: 1_300, dark: true)])
    }
}
