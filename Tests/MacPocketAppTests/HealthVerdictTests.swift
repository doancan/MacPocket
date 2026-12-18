@testable import MacPocketApp
@testable import MacPocketCore
import XCTest

final class HealthVerdictTests: XCTestCase {
    private func issue(_ kind: HealthIssue.Kind, _ severity: HealthIssue.Severity) -> HealthIssue {
        HealthIssue(kind: kind, severity: severity)
    }

    func testTheVerdictFollowsTheMostSeriousIssue() {
        XCTAssertEqual(HealthReport(issues: []).verdict, String(localized: "Sağlıklı"))
        // A single warning used to cost 12 of 100 points and still read "Healthy" next to the issue it listed.
        XCTAssertEqual(HealthReport(issues: [issue(.thermal, .warning)]).verdict, String(localized: "Dikkat"))
        XCTAssertEqual(HealthReport(issues: [issue(.thermal, .warning), issue(.diskLow, .critical)]).verdict, String(localized: "Sorunlu"))
    }

    func testTheReportListsTheMostSeriousFirst() {
        let report = HealthReport(issues: [issue(.thermal, .warning), issue(.diskLow, .critical)])
        XCTAssertEqual(report.issues.map(\.kind), [.diskLow, .thermal])
        XCTAssertEqual(report.worstSeverity, .critical)
    }
}
