import Foundation
import UsageCore
import XCTest
@testable import MacPocketApp

final class AIUsagePaceTextTests: XCTestCase {
    private let measured = Date(timeIntervalSince1970: 1_800_000_000)

    private func session(used: Double, resetsIn: TimeInterval) -> UsageLimit {
        UsageLimit(id: "session", label: "Session", percentUsed: used, resetsAt: measured.addingTimeInterval(resetsIn), severity: .normal)
    }

    func testRunningOutNamesTheMoment() throws {
        let pace = try XCTUnwrap(AIUsagePaceText(limit: session(used: 40, resetsIn: 4 * 3_600), measuredAt: measured, now: measured))
        XCTAssertTrue(pace.runsOut)
        XCTAssertTrue(pace.text.contains(measured.addingTimeInterval(1.5 * 3_600).formatted(date: .omitted, time: .shortened)), pace.text)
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
