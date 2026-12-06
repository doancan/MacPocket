import Foundation
import XCTest
@testable import MacPocketCore

final class UpdateStatusTests: XCTestCase {
    private func status(_ events: UpdateEvent..., from start: UpdateStatus = UpdateStatus()) -> UpdateStatus {
        events.reduce(start) { $0.applying($1) }
    }

    func testAScheduledFindShowsTheUpdateAsAvailable() {
        XCTAssertEqual(status(.found(version: "1.4.0")).phase, .available(version: "1.4.0"))
    }

    func testABackgroundDownloadMakesTheUpdateReady() {
        XCTAssertEqual(status(.found(version: "1.4.0"), .downloaded(version: "1.4.0")).phase, .ready(version: "1.4.0"))
        XCTAssertEqual(status(.downloaded(version: "1.4.0")).phase, .ready(version: "1.4.0"))
    }

    func testAttentionAndAFinishedSessionClearOnlyAnAvailableUpdate() {
        XCTAssertEqual(status(.found(version: "1.4.0"), .attended).phase, .idle)
        XCTAssertEqual(status(.found(version: "1.4.0"), .sessionFinished).phase, .idle)
        // Sparkle can end the driver session right after handing over the install-on-quit block.
        XCTAssertEqual(status(.downloaded(version: "1.4.0"), .sessionFinished, .attended).phase, .ready(version: "1.4.0"))
        XCTAssertEqual(status(.downloaded(version: "1.4.0"), .restartRequested, .sessionFinished).phase, .installing(version: "1.4.0"))
    }

    func testRestartingKeepsTheVersionAndACancelledQuitGoesBackToReady() {
        let restarting = status(.downloaded(version: "1.4.0"), .restartRequested)
        XCTAssertEqual(restarting.phase, .installing(version: "1.4.0"))
        XCTAssertEqual(status(.terminationCancelled, from: restarting).phase, .ready(version: "1.4.0"))
    }

    func testARestartRequestWithoutAReadyUpdateChangesNothing() {
        XCTAssertEqual(status(.restartRequested).phase, .idle)
        XCTAssertEqual(status(.found(version: "1.4.0"), .restartRequested).phase, .available(version: "1.4.0"))
        XCTAssertEqual(status(.terminationCancelled).phase, .idle)
    }

    func testANewerFindDoesNotHideAReadyUpdate() {
        XCTAssertEqual(status(.downloaded(version: "1.4.0"), .found(version: "1.5.0")).phase, .ready(version: "1.4.0"))
    }

    func testSparklesOwnRelaunchShowsRestarting() {
        XCTAssertEqual(status(.found(version: "1.4.0"), .relaunching).phase, .installing(version: "1.4.0"))
        XCTAssertEqual(status(.downloaded(version: "1.4.0"), .relaunching).phase, .installing(version: "1.4.0"))
        XCTAssertEqual(status(.relaunching).phase, .idle, "no version to name")
    }

    func testAConnectionProblemKeepsAReadyUpdate() {
        let result = status(.downloaded(version: "1.4.0"), .failed(.offline))
        XCTAssertEqual(result.phase, .ready(version: "1.4.0"))
        XCTAssertEqual(result.problem, .offline)
    }

    func testDownloadVerificationAndInstallFailuresDropTheCue() {
        XCTAssertEqual(status(.found(version: "1.4.0"), .failed(.downloadFailed(version: "1.4.0"))).phase, .idle)
        XCTAssertEqual(status(.downloaded(version: "1.4.0"), .failed(.notVerified)).phase, .idle)
        XCTAssertEqual(status(.downloaded(version: "1.4.0"), .restartRequested, .failed(.installFailed)).phase, .idle)
    }

    func testASuccessfulCheckClearsTheProblem() {
        XCTAssertNil(status(.aborted(.offline), .cycleFinished(nil), .checked).problem)
        XCTAssertNil(status(.failed(.checkFailed), .found(version: "1.4.0")).problem)
        XCTAssertNil(status(.failed(.checkFailed), .downloaded(version: "1.4.0")).problem)
    }

    /// Sparkle's order for a background download that fails: failedToDownloadUpdate (with the update), then
    /// didAbortWithError and didFinishUpdateCycle with the same error, which no longer name the update.
    func testADownloadFailureKeepsItsVersionThroughTheRestOfTheCycle() {
        let failed = status(.failed(.downloadFailed(version: "1.4.0")), .aborted(.offline), .cycleFinished(.offline))
        XCTAssertEqual(failed.problem, .downloadFailed(version: "1.4.0"))
        XCTAssertNil(status(.cycleFinished(nil), from: failed).problem, "the next cycle starts clean")
        XCTAssertEqual(status(.cycleFinished(.offline), from: failed).problem, .offline)
    }

    func testACycleEndingWithoutAnEarlierFailureReportsItsOwnProblem() {
        XCTAssertEqual(status(.aborted(.checkFailed), .cycleFinished(.checkFailed)).problem, .checkFailed)
        XCTAssertNil(status(.aborted(nil), .cycleFinished(nil)).problem, "no update found")
    }

    // MARK: - Errors

    private func sparkle(_ code: Int, underlying: NSError? = nil) -> NSError {
        NSError(domain: UpdateProblem.sparkleErrorDomain, code: code,
                userInfo: underlying.map { [NSUnderlyingErrorKey: $0] } ?? [:])
    }

    func testNoUpdateAndACancelledAuthorizationAreNotProblems() {
        XCTAssertNil(UpdateProblem(error: sparkle(1001), version: nil))
        XCTAssertNil(UpdateProblem(error: sparkle(4007), version: "1.4.0"))
        XCTAssertNil(UpdateProblem(error: sparkle(4008), version: "1.4.0"))
    }

    func testAnOfflineErrorAnywhereInTheChainReadsAsOffline() {
        let offline = NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)
        XCTAssertEqual(UpdateProblem(error: sparkle(1002, underlying: offline), version: nil), .offline)
        XCTAssertEqual(UpdateProblem(error: sparkle(2001, underlying: sparkle(2001, underlying: offline)), version: "1.4.0"), .offline)
        XCTAssertEqual(UpdateProblem(error: NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut), version: nil), .offline)
    }

    func testSparkleErrorsMapToTheirCategory() {
        XCTAssertEqual(UpdateProblem(error: sparkle(1000), version: nil), .checkFailed)
        XCTAssertEqual(UpdateProblem(error: sparkle(2001), version: "1.4.0"), .downloadFailed(version: "1.4.0"))
        XCTAssertEqual(UpdateProblem(error: sparkle(2001), version: nil), .checkFailed)
        XCTAssertEqual(UpdateProblem(error: sparkle(3001), version: "1.4.0"), .notVerified)
        XCTAssertEqual(UpdateProblem(error: sparkle(3002), version: "1.4.0"), .notVerified)
        XCTAssertEqual(UpdateProblem(error: sparkle(3000), version: "1.4.0"), .notVerified, "an archive that won't unpack")
        XCTAssertEqual(UpdateProblem(error: sparkle(4005), version: "1.4.0"), .installFailed)
        XCTAssertEqual(UpdateProblem(error: NSError(domain: "Other", code: 1), version: nil), .checkFailed)
    }

    // MARK: - Busy

    func testTheFirstBlockerFollowsAFixedOrder() {
        XCTAssertNil(TerminationBlockers.first(of: []))
        XCTAssertEqual(TerminationBlockers.first(of: [.screenRecording, .benchmark]), .benchmark)
        XCTAssertEqual(TerminationBlockers.first(of: [.screenRecording, .diskCleanup]), .diskCleanup)
    }

    func testOverlappingOperationsKeepTheGuardUntilTheLastOneEnds() {
        var tracker = BusyActivityTracker()
        tracker.begin(.homebrew)
        tracker.begin(.diskCleanup)
        tracker.end(.diskCleanup)
        XCTAssertEqual(tracker.running, [.homebrew])
        tracker.begin(.homebrew)
        tracker.end(.homebrew)
        XCTAssertEqual(tracker.running, [.homebrew], "the same kind started twice needs two ends")
        tracker.end(.homebrew)
        XCTAssertEqual(tracker.running, [])
        tracker.end(.homebrew)
        XCTAssertEqual(tracker.running, [], "an extra end is ignored")
    }
}
