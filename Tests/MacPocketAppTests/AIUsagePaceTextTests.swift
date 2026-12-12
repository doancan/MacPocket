import Foundation
import UsageCore
import XCTest
@testable import MacPocketApp

final class AIUsagePaceTextTests: XCTestCase {
    private let measured = Date(timeIntervalSince1970: 1_800_000_000)

    private func session(used: Double, resetsIn: TimeInterval) -> UsageLimit {
        UsageLimit(id: "session", label: "Session", percentUsed: used, resetsAt: measured.addingTimeInterval(resetsIn), severity: .normal)
    }

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    func testRunningOutTodayNamesTheTimeOnA24HourClock() throws {
        let pace = try XCTUnwrap(AIUsagePaceText(limit: session(used: 40, resetsIn: 4 * 3_600), measuredAt: measured, now: measured,
                                                 locale: Locale(identifier: "en_US"), calendar: utc))
        XCTAssertTrue(pace.runsOut)
        XCTAssertTrue(pace.text.hasSuffix(" 09:30"), pace.text)
    }

    func testRunningOutOnAnotherDayAddsTheWeekday() throws {
        let weekly = UsageLimit(id: "weekly_all", label: "Weekly", percentUsed: 50,
                                resetsAt: measured.addingTimeInterval(6 * 86_400), severity: .normal)
        let pace = try XCTUnwrap(AIUsagePaceText(limit: weekly, measuredAt: measured, now: measured,
                                                 locale: Locale(identifier: "en_US"), calendar: utc))
        XCTAssertTrue(pace.text.hasSuffix(" Saturday 08:00"), pace.text)
    }

    func testAForecastWhoseMomentPassedIsNotShown() {
        XCTAssertNil(AIUsagePaceText(limit: session(used: 40, resetsIn: 4 * 3_600), measuredAt: measured,
                                     now: measured.addingTimeInterval(2 * 3_600)))
    }

    func testAReadingFromBeforeAPassedResetIsNotShown() {
        XCTAssertNil(AIUsagePaceText(limit: session(used: 10, resetsIn: 3 * 3_600), measuredAt: measured,
                                     now: measured.addingTimeInterval(4 * 3_600)))
    }

    func testNoReadingTimeMeansNoForecast() {
        XCTAssertNil(AIUsagePaceText(limit: session(used: 40, resetsIn: 4 * 3_600), measuredAt: nil, now: measured))
    }

    func testSlowUseLasts() throws {
        let pace = try XCTUnwrap(AIUsagePaceText(limit: session(used: 10, resetsIn: 3 * 3_600), measuredAt: measured, now: measured))
        XCTAssertFalse(pace.runsOut)
    }
}
