@testable import MacPocketCore
import XCTest
@testable import MacPocketApp

/// The disk trend warning is about the rate of filling, not fullness: its title says when, so it never reads as a
/// contradiction of a bar that is not yet orange.
@MainActor
final class HealthIssueTextTests: XCTestCase {
    func testTheFillingSoonTitleNamesTheDays() {
        let title = HealthIssue(kind: .diskFillingSoon, severity: .warning, value: 12.4).title
        XCTAssertTrue(title.contains("12"), title)
        XCTAssertNotEqual(title, HealthIssue(kind: .diskLow, severity: .warning).title)
    }

    func testUnderADayStillReadsSensibly() {
        let title = HealthIssue(kind: .diskFillingSoon, severity: .critical, value: 0.3).title
        XCTAssertFalse(title.contains("0 gün"), title)
        XCTAssertEqual(HealthIssue(kind: .diskFillingSoon, severity: .critical, value: 1.2).title, title, "never \"~1 days\"")
    }

    func testWithoutAnEstimateTheTitleFallsBack() {
        XCTAssertFalse(HealthIssue(kind: .diskFillingSoon, severity: .warning).title.isEmpty)
    }
}
