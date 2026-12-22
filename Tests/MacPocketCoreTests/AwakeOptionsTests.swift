import XCTest
import MacPocketTestSupport
@testable import MacPocketCore

final class AwakeOptionsTests: XCTestCase {
    func testBatteryGuardStopsOnlyWhileDischargingAtOrBelowTheFloor() {
        XCTAssertTrue(AwakeBatteryGuard.shouldStop(chargePercent: 20, discharging: true, floor: 20))
        XCTAssertTrue(AwakeBatteryGuard.shouldStop(chargePercent: 5, discharging: true, floor: 10))
        XCTAssertFalse(AwakeBatteryGuard.shouldStop(chargePercent: 21, discharging: true, floor: 20))
        XCTAssertFalse(AwakeBatteryGuard.shouldStop(chargePercent: 5, discharging: false, floor: 20), "charging or on AC")
        XCTAssertFalse(AwakeBatteryGuard.shouldStop(chargePercent: 5, discharging: true, floor: 0), "off")
        XCTAssertFalse(AwakeBatteryGuard.shouldStop(chargePercent: nil, discharging: true, floor: 20), "no battery")
    }

    func testBatteryFloorIgnoresUnknownStoredValues() {
        let defaults = temporaryDefaults()
        defaults.set(37, forKey: AwakeBatteryGuard.key)
        XCTAssertEqual(AwakeBatteryGuard.floor(from: defaults), 0)
        defaults.set(20, forKey: AwakeBatteryGuard.key)
        XCTAssertEqual(AwakeBatteryGuard.floor(from: defaults), 20)
    }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Istanbul")!
        return calendar
    }

    private func date(_ hour: Int, _ minute: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: hour, minute: minute))!
    }

    func testUntilLaterTodayAndTomorrow() {
        XCTAssertEqual(AwakeUntil.seconds(untilMinuteOfDay: 18 * 60 + 30, now: date(17, 0), calendar: calendar), 90 * 60)
        XCTAssertEqual(AwakeUntil.seconds(untilMinuteOfDay: 9 * 60, now: date(17, 0), calendar: calendar), 16 * 3600, "already passed: tomorrow")
        XCTAssertEqual(AwakeUntil.seconds(untilMinuteOfDay: 17 * 60, now: date(17, 0), calendar: calendar), 24 * 3600, "now is not a session")
        XCTAssertLessThanOrEqual(AwakeUntil.seconds(untilMinuteOfDay: 0, now: date(23, 59), calendar: calendar), 24 * 3600)
    }

    func testTimeFieldShowsTheStoredClockTimeOnADaylightSavingDay() {
        var berlin = Calendar(identifier: .gregorian)
        berlin.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let springForward = berlin.date(from: DateComponents(year: 2027, month: 3, day: 28, hour: 12))!
        let shown = AwakeUntil.date(forMinuteOfDay: 18 * 60, now: springForward, calendar: berlin)
        XCTAssertEqual(berlin.component(.hour, from: shown), 18)
        XCTAssertEqual(berlin.component(.minute, from: shown), 0)
        XCTAssertEqual(berlin.component(.day, from: shown), 28)
    }
}
