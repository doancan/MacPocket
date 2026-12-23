import AppKit
import MacPocketTestSupport
import XCTest
@testable import MacPocketCore
@testable import MacPocketScreenshot

/// Where the focus goes when a capture ends, and the countdown of a delayed capture.
@MainActor
final class ScreenshotCaptureFlowTests: XCTestCase {
    private final class IdleHotKey: ScreenshotHotKeyRegistering {
        func register(_ combo: KeyCombo) -> Bool { true }
        func unregister() {}
    }

    private func makeService(returnFocus: @escaping @MainActor (ScreenshotFocusReturn) -> Void) -> ScreenshotService {
        let host = ScreenshotHost(notify: { _, _ in }, makeHotKey: { _, _ in IdleHotKey() },
                                  historyURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let service = ScreenshotService(host: host, defaults: temporaryDefaults(), returnFocus: returnFocus)
        service.start()
        return service
    }

    // MARK: Focus after a capture

    func testTheFocusIsNotTakenBackOnceThePersonMovedToAnotherApp() {
        var focus = ScreenshotFocusReturn(previousApp: 4_242, wasHidden: false, ownApp: 100)
        focus.ownAppIsActive = false
        XCTAssertNil(focus.appToActivate, "MacPocket is no longer in front, so there is nothing to give back")
    }

    func testAHiddenMacPocketIsHiddenAgainEvenWhenNothingIsActivated() {
        var focus = ScreenshotFocusReturn(previousApp: 4_242, wasHidden: true, ownApp: 100)
        focus.ownAppIsActive = false
        XCTAssertTrue(focus.hidesAgain)
    }

    func testAFinishedCaptureGivesTheFocusBackOnce() async {
        var returned: [ScreenshotFocusReturn] = []
        let service = makeService { returned.append($0) }

        XCTAssertTrue(service.beginCapture {})
        await service.waitForCaptureToEnd()

        XCTAssertEqual(returned.count, 1)
        XCTAssertFalse(service.busy)
        service.stopForModule()
    }

    func testACaptureCancelledInTheOverlayGivesTheFocusBackToo() async {
        var returned: [ScreenshotFocusReturn] = []
        let service = makeService { returned.append($0) }

        XCTAssertTrue(service.beginCapture { try? await Task.sleep(for: .seconds(60)) })
        service.cancelCapture()
        await service.waitForCaptureToEnd()

        XCTAssertEqual(returned.count, 1)
        XCTAssertFalse(service.busy)
        service.stopForModule()
    }

    func testAFocusReturnIsNotRepeatedForACaptureThatNeverStarted() {
        var returned: [ScreenshotFocusReturn] = []
        let service = makeService { returned.append($0) }
        service.stopForModule()

        XCTAssertFalse(service.beginCapture {})
        XCTAssertTrue(returned.isEmpty)
    }

    // MARK: Countdown

    func testTheCountdownReportsEachSecondAndCompletes() async {
        var ticks: [Int] = []
        var pauses: [Duration] = []

        let completed = await ScreenshotCountdown.run(seconds: 3, tick: { ticks.append($0) }, sleep: { pauses.append($0) })

        XCTAssertTrue(completed)
        XCTAssertEqual(ticks, [3, 2, 1])
        XCTAssertEqual(pauses, Array(repeating: .seconds(1), count: 3))
    }

    func testACancelledCountdownStopsAndDoesNotComplete() async {
        var ticks: [Int] = []
        var pauses = 0

        let completed = await ScreenshotCountdown.run(seconds: 5, tick: { ticks.append($0) }, sleep: { _ in
            pauses += 1
            if pauses == 2 { throw CancellationError() }
        })

        XCTAssertFalse(completed)
        XCTAssertEqual(ticks, [5, 4])
    }

    func testAnExplicitDelayWinsOverTheSettingAndOffMeansNone() {
        XCTAssertEqual(ScreenshotService.effectiveDelay(requested: .seconds3, setting: .seconds10), 3)
        XCTAssertEqual(ScreenshotService.effectiveDelay(requested: nil, setting: .seconds5), 5)
        XCTAssertNil(ScreenshotService.effectiveDelay(requested: nil, setting: .off))
        XCTAssertNil(ScreenshotService.effectiveDelay(requested: .off, setting: .seconds10), "a one-off immediate capture")
    }
}
