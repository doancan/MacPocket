import XCTest
@testable import MacPocketCore

final class MusicAutoLaunchRulesTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 1_000_000)
    private var launch: Date { start.addingTimeInterval(600) }

    private func verdict(bundle: String? = MusicAutoLaunchRules.bundleIdentifier, launchedAt: Date?, observedAfter: TimeInterval = 2,
                         inputAgo: TimeInterval) -> MusicAutoLaunchRules.Verdict {
        let observed = (launchedAt ?? launch).addingTimeInterval(observedAfter)
        return MusicAutoLaunchRules.verdict(bundleIdentifier: bundle, launchedAt: launchedAt, observedAt: observed,
                                            secondsSinceUserInput: inputAgo, watchingSince: start)
    }

    func testLaunchWithoutAnyClickOrKeyIsUnrequested() {
        // The play key or headphones: the last click was minutes ago.
        XCTAssertEqual(verdict(launchedAt: launch, inputAgo: 300), .unrequested)
    }

    func testClickJustBeforeTheLaunchMeansThePersonAskedForIt() {
        // Dock click 0.4 s before the process started, reported 2 s later.
        XCTAssertEqual(verdict(launchedAt: launch, observedAfter: 2, inputAgo: 2.4), .requested)
        XCTAssertEqual(verdict(launchedAt: launch, observedAfter: 2, inputAgo: 2 + MusicAutoLaunchRules.requestWindow), .requested)
    }

    func testInputAfterTheLaunchAlsoKeepsMusic() {
        XCTAssertEqual(verdict(launchedAt: launch, observedAfter: 3, inputAgo: 1), .requested)
    }

    func testInputJustOutsideTheWindowDoesNotCount() {
        XCTAssertEqual(verdict(launchedAt: launch, observedAfter: 2, inputAgo: 2 + MusicAutoLaunchRules.requestWindow + 0.5), .unrequested)
    }

    func testOtherAppsAreIgnored() {
        XCTAssertEqual(verdict(bundle: "com.spotify.client", launchedAt: launch, inputAgo: 300), .notMusic)
        XCTAssertEqual(verdict(bundle: nil, launchedAt: launch, inputAgo: 300), .notMusic)
    }

    func testDoubtLeavesMusicOpen() {
        XCTAssertEqual(verdict(launchedAt: nil, inputAgo: 300), .unknown)
        XCTAssertEqual(verdict(launchedAt: launch, observedAfter: MusicAutoLaunchRules.maximumReportDelay + 1, inputAgo: 300), .unknown)
        XCTAssertEqual(verdict(launchedAt: launch, inputAgo: .infinity), .unknown)
        XCTAssertEqual(verdict(launchedAt: launch, inputAgo: -1), .unknown)
    }

    func testLaunchesRightAfterMacPocketStartsAreLeftAlone() {
        let early = start.addingTimeInterval(MusicAutoLaunchRules.startupQuietPeriod - 1)
        XCTAssertEqual(verdict(launchedAt: early, inputAgo: 300), .duringStartup)
        // A Music already running when MacPocket starts has an even earlier launch.
        XCTAssertEqual(verdict(launchedAt: start.addingTimeInterval(-60), observedAfter: 1, inputAgo: 300), .duringStartup)
    }
}
