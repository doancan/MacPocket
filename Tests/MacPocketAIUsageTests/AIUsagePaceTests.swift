import Foundation
import UsageCore
import XCTest
@testable import MacPocketAIUsage

final class AIUsagePaceTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let hour: TimeInterval = 3_600

    private func limit(_ id: String, used: Double, resetsIn: TimeInterval?) -> UsageLimit {
        UsageLimit(id: id, label: id, percentUsed: used, resetsAt: resetsIn.map { now.addingTimeInterval($0) }, severity: .normal)
    }

    private func assertRunsOut(_ pace: AIUsagePace?, after interval: TimeInterval, line: UInt = #line) {
        guard case .runsOut(let date) = pace else { return XCTFail("expected the limit to run out", line: line) }
        XCTAssertEqual(date.timeIntervalSince(now), interval, accuracy: 1, line: line)
    }

    func testWindowLengthComesFromTheLimitKind() {
        XCTAssertEqual(AIUsagePace.windowLength(of: "session"), 5 * hour)
        XCTAssertEqual(AIUsagePace.windowLength(of: "weekly_all"), 7 * 24 * hour)
        XCTAssertEqual(AIUsagePace.windowLength(of: "weekly_scoped#Opus"), 7 * 24 * hour)
        XCTAssertNil(AIUsagePace.windowLength(of: "monthly"))
        XCTAssertNil(AIUsagePace.windowLength(of: "credits"))
    }

    func testAntigravityGroupsHaveTheirWindowLengths() {
        XCTAssertEqual(AIUsagePace.windowLength(of: "antigravity_5h#3p-5h"), 5 * hour)
        XCTAssertEqual(AIUsagePace.windowLength(of: "antigravity_weekly#3p-weekly"), 7 * 24 * hour)
        XCTAssertNotNil(AIUsagePace.forecast(limit("antigravity_5h#3p-5h", used: 40, resetsIn: 2 * hour), now: now))
        XCTAssertTrue(AIUsagePace.isSessionWindow("antigravity_5h#3p-5h"))
        XCTAssertTrue(AIUsagePace.isSessionWindow("session"))
        XCTAssertFalse(AIUsagePace.isSessionWindow("antigravity_weekly#3p-weekly"))
    }

    func testAnUnknownLimitIsTitledByTheProvidersOwnLabel() {
        let unknown = UsageLimit(id: "foo_bar", label: "Foo Bar", percentUsed: 10, resetsAt: nil, severity: .normal)
        XCTAssertEqual(AIUsageText.limitTitle(unknown), "Foo Bar")
        let unlabelled = UsageLimit(id: "foo_bar", label: "", percentUsed: 10, resetsAt: nil, severity: .normal)
        XCTAssertFalse(AIUsageText.limitTitle(unlabelled).isEmpty)
    }

    func testSlowUseLastsUntilTheReset() {
        // Two of five hours gone with 20% used: 50% at the reset.
        guard case .lasts(let projected) = AIUsagePace.forecast(limit("session", used: 20, resetsIn: 3 * hour), now: now) else {
            return XCTFail("expected the limit to last")
        }
        XCTAssertEqual(projected, 50, accuracy: 0.001)
    }

    func testFastUseRunsOutBeforeTheReset() {
        // One of five hours gone with 40% used: the other 60% go in 1.5 hours, before the reset in 4.
        assertRunsOut(AIUsagePace.forecast(limit("session", used: 40, resetsIn: 4 * hour), now: now), after: 1.5 * hour)
    }

    func testExactlyReachingTheLimitAtTheResetCountsAsRunningOut() {
        assertRunsOut(AIUsagePace.forecast(limit("weekly_all", used: 50, resetsIn: 3.5 * 24 * hour), now: now), after: 3.5 * 24 * hour)
    }

    func testNothingUsedLasts() {
        XCTAssertEqual(AIUsagePace.forecast(limit("session", used: 0, resetsIn: 2 * hour), now: now), .lasts(projectedPercent: 0))
    }

    func testNoForecastWithoutEnoughToGoOn() {
        XCTAssertNil(AIUsagePace.forecast(limit("monthly", used: 30, resetsIn: 10 * 24 * hour), now: now), "unknown window")
        XCTAssertNil(AIUsagePace.forecast(limit("session", used: 30, resetsIn: nil), now: now), "no reset time")
        XCTAssertNil(AIUsagePace.forecast(limit("session", used: 30, resetsIn: -60), now: now), "reset already passed")
        XCTAssertNil(AIUsagePace.forecast(limit("session", used: 100, resetsIn: hour), now: now), "already used up")
        XCTAssertNil(AIUsagePace.forecast(limit("session", used: 5, resetsIn: 5 * hour - 60), now: now), "window just opened")
        XCTAssertNil(AIUsagePace.forecast(limit("session", used: 5, resetsIn: 6 * hour), now: now), "reset beyond the window")
        XCTAssertNil(AIUsagePace.forecast(limit("session", used: .nan, resetsIn: hour), now: now), "invalid reading")
    }
}
