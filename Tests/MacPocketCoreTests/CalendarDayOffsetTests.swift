import XCTest
@testable import MacPocketCore

final class CalendarDayOffsetTests: XCTestCase {
    private func zone(_ identifier: String) throws -> TimeZone { try XCTUnwrap(TimeZone(identifier: identifier)) }

    /// 2026-12-18 at `hour`:`minute` in Istanbul (UTC+3).
    private func istanbul(hour: Int, minute: Int = 0) throws -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try zone("Europe/Istanbul")
        return try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: hour, minute: minute)))
    }

    func testTokyoIsAlreadyTomorrowOnAnIstanbulEvening() throws {
        // 20:00 in Istanbul is 02:00 on 19 December in Tokyo.
        XCTAssertEqual(CalendarDayOffset.days(at: try istanbul(hour: 20), in: try zone("Asia/Tokyo"), relativeTo: try zone("Europe/Istanbul")), 1)
    }

    func testTokyoIsTheSameDayOnAnIstanbulMorning() throws {
        // 10:00 in Istanbul is 16:00 in Tokyo.
        XCTAssertEqual(CalendarDayOffset.days(at: try istanbul(hour: 10), in: try zone("Asia/Tokyo"), relativeTo: try zone("Europe/Istanbul")), 0)
    }

    func testNewYorkIsStillYesterdayJustAfterIstanbulMidnight() throws {
        // 00:30 on 18 December in Istanbul is 16:30 on 17 December in New York.
        XCTAssertEqual(CalendarDayOffset.days(at: try istanbul(hour: 0, minute: 30), in: try zone("America/New_York"),
                                              relativeTo: try zone("Europe/Istanbul")), -1)
    }

    func testNewYorkIsTheSameDayOnAnIstanbulAfternoon() throws {
        XCTAssertEqual(CalendarDayOffset.days(at: try istanbul(hour: 15), in: try zone("America/New_York"),
                                              relativeTo: try zone("Europe/Istanbul")), 0)
    }

    func testZonesTwentyFiveHoursApartAcrossTheDateLine() throws {
        // At 13:00 UTC it is 03:00 the next day in Kiritimati (UTC+14) and 02:00 the same day in Pago Pago (UTC−11).
        let date = Date(timeIntervalSince1970: 1_797_598_800) // 2026-12-18T13:00:00Z
        XCTAssertEqual(CalendarDayOffset.days(at: date, in: try zone("Pacific/Kiritimati"), relativeTo: try zone("Pacific/Pago_Pago")), 1)
        XCTAssertEqual(CalendarDayOffset.days(at: date, in: try zone("Pacific/Pago_Pago"), relativeTo: try zone("Pacific/Kiritimati")), -1)
    }
}
