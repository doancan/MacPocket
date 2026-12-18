import Synchronization
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore

@MainActor final class PowerCenterPollingTests: XCTestCase {
    private func waitUntil(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<1000 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return false
    }

    func testHiddenWindowSkipsTheReadings() async {
        let center = PowerCenterModel()
        var asked = 0
        let task = Task { await center.run(isVisible: { asked += 1; return false }) }
        // The visibility check and the skipped body run in one main-actor step, so the first check is enough.
        let checked = await waitUntil { asked >= 1 }
        XCTAssertTrue(checked)
        task.cancel()
        await task.value
        XCTAssertNil(center.overview, "a minimized window must not keep reading the battery registry")
    }

    func testVisibleWindowReadsTheOverview() async {
        let center = PowerCenterModel()
        let task = Task { await center.run(isVisible: { true }) }
        let read = await waitUntil { center.overview != nil }
        task.cancel()
        await task.value
        XCTAssertTrue(read)
    }

    func testThermalLimitsAreReadOnlyForTheOverviewTab() async {
        let thermalReads = Mutex(0)
        let center = PowerCenterModel(readers: .init(assertions: { PMAssertionParser.parse("") },
                                                     thermal: { thermalReads.withLock { $0 += 1 }; return PMThermalParser.parse("") }))
        for tab in [PowerTab.settings, .history, .blockers, .energy] {
            center.tab = tab
            await center.refreshAssertionsAndThermal()
        }
        XCTAssertEqual(thermalReads.withLock { $0 }, 0, "only the overview tab shows the thermal limits")
        XCTAssertNotNil(center.assertions, "the header badge needs the assertions on every tab")
        center.tab = .overview
        await center.refreshAssertionsAndThermal()
        XCTAssertEqual(thermalReads.withLock { $0 }, 1)
    }

    /// The card reads the schedule Güç Zamanlaması edits (IOKit), so the system's invisible timers stay hidden and the
    /// two screens list the same events.
    func testTheScheduleCardReadsTheSameScheduleAsPowerSchedule() async {
        let now = Date()
        let snapshot = PowerScheduleSnapshot(
            repeating: ["RepeatingPowerOn": ["eventtype": "wakepoweron", "time": 480, "weekdays": 31]],
            scheduled: [["eventtype": "wake", "time": now.addingTimeInterval(3_600), "scheduledby": "MacPocket"],
                        ["eventtype": "wake", "time": now.addingTimeInterval(60), "UserVisible": false,
                         "scheduledby": "com.apple.alarm.user-invisible-com.apple.osanalytics"]],
            now: now)
        let center = PowerCenterModel(readers: .init(assertions: { PMAssertionParser.parse("") }, thermal: { PMThermalParser.parse("") },
                                                     schedule: { snapshot }))
        await center.loadSchedule()
        XCTAssertEqual(center.schedule?.powerOn, RepeatingPowerEvent(kind: .wakeOrPowerOn, minutes: 480, days: .weekdays))
        XCTAssertEqual(center.schedule?.scheduled.map(\.owner), ["MacPocket"], "the analytics timer is not the user's")
    }
}
