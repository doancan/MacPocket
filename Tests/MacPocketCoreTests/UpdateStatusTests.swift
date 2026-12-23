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

    /// The release found earlier was not installed and a newer one came out: checking again shows the newer one.
    func testACheckAfterANewerReleaseReplacesTheVersionFoundEarlier() {
        let found = status(.found(version: "1.5.0"), .sessionFinished)
        let rechecked = status(.checkStarted, .found(version: "1.5.2"), .sessionFinished, from: found)
        XCTAssertEqual(rechecked.phase, .available(version: "1.5.2"))
        XCTAssertFalse(rechecked.checking)
    }

    func testACheckKeepsTheFoundUpdateShownWhileItRuns() {
        let checking = status(.found(version: "1.5.0"), .checkStarted)
        XCTAssertTrue(checking.checking)
        XCTAssertEqual(checking.phase, .available(version: "1.5.0"))
        XCTAssertFalse(status(.checkStarted, .cycleFinished(.offline)).checking, "a failed check ends too")
    }

    func testAPulledReleaseNoLongerShowsAsAvailable() {
        XCTAssertEqual(status(.found(version: "1.5.0"), .checkStarted, .checked).phase, .idle)
    }

    func testUpdateDownloadsPreparesAndRestarts() {
        var result = status(.found(version: "1.5.2"), .downloadStarted)
        XCTAssertEqual(result.phase, .downloading(version: "1.5.2", progress: nil))
        result = status(.downloadProgress(0.42), from: result)
        XCTAssertEqual(result.phase, .downloading(version: "1.5.2", progress: 0.42))
        result = status(.preparing, from: result)
        XCTAssertEqual(result.phase, .preparing(version: "1.5.2"))
        result = status(.readyToInstall, .restartRequested, from: result)
        XCTAssertEqual(result.phase, .installing(version: "1.5.2"))
    }

    func testProgressIsClampedAndIgnoredOutsideADownload() {
        XCTAssertEqual(status(.found(version: "1.5.2"), .downloadStarted, .downloadProgress(1.7)).phase,
                       .downloading(version: "1.5.2", progress: 1))
        XCTAssertEqual(status(.found(version: "1.5.2"), .downloadProgress(0.5)).phase, .available(version: "1.5.2"))
    }

    func testAFindDoesNotInterruptAnUpdateOnItsWay() {
        XCTAssertEqual(status(.found(version: "1.5.0"), .downloadStarted, .found(version: "1.5.2")).phase,
                       .downloading(version: "1.5.0", progress: nil))
        XCTAssertEqual(status(.found(version: "1.5.0"), .downloadStarted, .readyToInstall, .found(version: "1.5.2")).phase,
                       .ready(version: "1.5.0"))
    }

    func testAStoppedDownloadLeavesTheUpdateAvailable() {
        XCTAssertEqual(status(.found(version: "1.5.2"), .downloadStarted, .sessionFinished).phase, .available(version: "1.5.2"))
        XCTAssertEqual(status(.found(version: "1.5.2"), .downloadStarted, .preparing, .sessionFinished).phase,
                       .available(version: "1.5.2"))
    }

    /// Sparkle ends the session only when it won't relaunch (an error, a cancelled administrator prompt): the
    /// restart has nothing left to install, so Update is offered again.
    func testAnEndedSessionLeavesNothingToRestartInto() {
        XCTAssertEqual(status(.found(version: "1.5.2"), .downloadStarted, .readyToInstall, .sessionFinished).phase,
                       .available(version: "1.5.2"))
        XCTAssertEqual(status(.found(version: "1.5.2"), .downloadStarted, .readyToInstall, .restartRequested, .sessionFinished).phase,
                       .available(version: "1.5.2"))
        XCTAssertEqual(status(.sessionFinished).phase, .idle)
    }

    func testRestartingKeepsTheVersionAndACancelledQuitGoesBackToReady() {
        let restarting = status(.found(version: "1.4.0"), .downloadStarted, .readyToInstall, .restartRequested)
        XCTAssertEqual(restarting.phase, .installing(version: "1.4.0"))
        XCTAssertEqual(status(.terminationCancelled, from: restarting).phase, .ready(version: "1.4.0"))
    }

    func testARestartRequestWithoutAReadyUpdateChangesNothing() {
        XCTAssertEqual(status(.restartRequested).phase, .idle)
        XCTAssertEqual(status(.found(version: "1.4.0"), .restartRequested).phase, .available(version: "1.4.0"))
        XCTAssertEqual(status(.terminationCancelled).phase, .idle)
        XCTAssertEqual(status(.readyToInstall).phase, .idle)
    }

    func testSparklesOwnRelaunchShowsRestarting() {
        XCTAssertEqual(status(.found(version: "1.4.0"), .relaunching).phase, .installing(version: "1.4.0"))
        XCTAssertEqual(status(.relaunching).phase, .idle, "no version to name")
    }

    func testAConnectionProblemKeepsAFoundUpdate() {
        let result = status(.found(version: "1.4.0"), .checkStarted, .failed(.offline))
        XCTAssertEqual(result.phase, .available(version: "1.4.0"))
        XCTAssertEqual(result.problem, .offline)
    }

    func testDownloadVerificationAndInstallFailuresLeaveTheUpdateToTryAgain() {
        XCTAssertEqual(status(.found(version: "1.4.0"), .downloadStarted, .failed(.downloadFailed(version: "1.4.0"))).phase,
                       .available(version: "1.4.0"))
        XCTAssertEqual(status(.found(version: "1.4.0"), .downloadStarted, .preparing, .failed(.notVerified)).phase,
                       .available(version: "1.4.0"))
        XCTAssertEqual(status(.failed(.installFailed)).phase, .idle)
    }

    func testASuccessfulCheckClearsTheProblem() {
        XCTAssertNil(status(.aborted(.offline), .cycleFinished(nil), .checked).problem)
        XCTAssertNil(status(.failed(.checkFailed), .found(version: "1.4.0")).problem)
        XCTAssertNil(status(.found(version: "1.4.0"), .failed(.downloadFailed(version: "1.4.0")), .downloadStarted).problem)
    }

    func testOnlyAnUpdateOnItsWayIsUnderway() {
        XCTAssertTrue(UpdatePhase.downloading(version: "1", progress: nil).isUnderway)
        XCTAssertTrue(UpdatePhase.preparing(version: "1").isUnderway)
        XCTAssertTrue(UpdatePhase.installing(version: "1").isUnderway)
        XCTAssertFalse(UpdatePhase.available(version: "1").isUnderway)
        XCTAssertFalse(UpdatePhase.ready(version: "1").isUnderway)
        XCTAssertFalse(UpdatePhase.idle.isUnderway)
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

    func testTheQuitReasonTellsTheSystemFromThePerson() {
        XCTAssertEqual(QuitRequest(quitReason: nil), .person, "⌘Q, the menu and an update restart carry no reason")
        for reason: FourCharCode in [0x6C6F_676F /* logo */, 0x726C_676F /* rlgo */, 0x7265_7374 /* rest */,
                                     0x7368_7574 /* shut */, 0x7272_7374 /* rrst */, 0x7273_646E /* rsdn */, 0x7175_6961 /* quia */] {
            XCTAssertEqual(QuitRequest(quitReason: reason), .system, String(format: "%08X", reason))
        }
        XCTAssertEqual(QuitRequest(quitReason: 0x7365_6C66), .person, "an unknown reason is treated as the person's quit")
    }

    func testAPersonsQuitAsksAboutTheFirstOperation() {
        XCTAssertEqual(TerminationBlockers.plan(running: [], request: .person), .proceed)
        XCTAssertEqual(TerminationBlockers.plan(running: [.homebrew, .benchmark], request: .person), .ask(.benchmark))
        XCTAssertEqual(TerminationBlockers.plan(running: [.developerStorageMove], request: .person), .ask(.developerStorageMove))
    }

    func testALogoutStopsWhatCanStopAndWaitsBoundedForTheRest() {
        XCTAssertEqual(TerminationBlockers.plan(running: [], request: .system), .proceed)
        XCTAssertEqual(TerminationBlockers.plan(running: [.benchmark, .homebrew], request: .system),
                       .finishThenQuit(stopping: [.benchmark], within: TerminationBlockers.systemQuitWait))
        XCTAssertEqual(TerminationBlockers.plan(running: [.screenRecording], request: .system),
                       .finishThenQuit(stopping: [.screenRecording], within: TerminationBlockers.systemQuitWait))
        XCTAssertEqual(TerminationBlockers.plan(running: [.archiveExtraction], request: .system),
                       .finishThenQuit(stopping: [.archiveExtraction], within: TerminationBlockers.systemQuitWait))
        XCTAssertEqual(TerminationBlockers.plan(running: [.uninstall, .diskCleanup, .developerStorageMove], request: .system),
                       .finishThenQuit(stopping: [], within: TerminationBlockers.systemQuitWait))
    }

    func testALogoutIsNeverRefused() {
        let all = BusyActivity.allCases
        for mask in 1..<(1 << all.count) {
            let running = Set(all.indices.filter { mask & (1 << $0) != 0 }.map { all[$0] })
            guard case .finishThenQuit(_, let within) = TerminationBlockers.plan(running: running, request: .system) else {
                return XCTFail("\(running) refuses or asks during a logout")
            }
            XCTAssertLessThanOrEqual(within, .seconds(10), "loginwindow must not give up on MacPocket first")
        }
    }

    @MainActor
    func testWaitingForOperationsEndsWhenTheyDoOrAtTheLimit() async {
        var checks = 0
        let ended = await TerminationBlockers.wait(atMost: .seconds(5), checkingEvery: .milliseconds(1)) {
            checks += 1
            return checks == 3
        }
        XCTAssertTrue(ended)
        XCTAssertEqual(checks, 3)
        let start = ContinuousClock.now
        let gaveUp = await TerminationBlockers.wait(atMost: .milliseconds(50), checkingEvery: .milliseconds(5)) { false }
        XCTAssertFalse(gaveUp)
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(2))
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
