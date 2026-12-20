import XCTest
@testable import MacPocketApp
import MacPocketUI

final class ClockTimeFormatTests: XCTestCase {
    private var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
    private func date(_ hour: Int, _ minute: Int) -> Date {
        utc.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: hour, minute: minute))!
    }

    func testMorningHourKeepsItsLeadingZero() {
        XCTAssertEqual(pocketClockTime(date(7, 5), calendar: utc, timeZone: utc.timeZone), "07:05")
    }

    func testAfternoonIsTwentyFourHour() {
        XCTAssertEqual(pocketClockTime(date(17, 5), calendar: utc, timeZone: utc.timeZone), "17:05")
    }

    func testMidnightIsZeroZero() {
        XCTAssertEqual(pocketClockTime(date(0, 0), calendar: utc, timeZone: utc.timeZone), "00:00")
    }
}
