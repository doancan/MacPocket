import XCTest
@testable import MacPocketCore

final class WindowThumbnailFreshnessTests: XCTestCase {
    private let sessionStart = Date(timeIntervalSinceReferenceDate: 1_000)

    private func window(id: UInt32 = 7, width: CGFloat = 800, height: CGFloat = 600) -> SwitchableWindow {
        .init(id: "w\(id)", processID: 1, application: "Fixture", title: "Document", applicationURL: nil,
              minimized: false, hidden: false, fullScreen: false, frontmost: false, windowAccessible: false,
              canClose: false, canMinimize: false, canFullScreen: false, launchedAt: nil, lastFocusedAt: nil,
              windowID: id, frame: CGRect(x: 10, y: 20, width: width, height: height))
    }

    private func record(_ window: SwitchableWindow, secondsBeforeSession: TimeInterval) -> WindowThumbnailRecord {
        WindowThumbnailRecord(capturedAt: sessionStart.addingTimeInterval(-secondsBeforeSession), key: WindowThumbnailKey(window: window))
    }

    private func needs(_ record: WindowThumbnailRecord?, _ window: SwitchableWindow, live: Bool, secondsIntoSession: TimeInterval) -> Bool {
        WindowThumbnailFreshness.needsCapture(record, for: WindowThumbnailKey(window: window), live: live,
                                              sessionStartedAt: sessionStart, now: sessionStart.addingTimeInterval(secondsIntoSession))
    }

    func testAWindowWithoutAnImageNeedsACapture() {
        XCTAssertTrue(needs(nil, window(), live: true, secondsIntoSession: 0))
        XCTAssertTrue(needs(nil, window(), live: false, secondsIntoSession: 0))
        XCTAssertFalse(WindowThumbnailFreshness.isCurrent(nil, for: WindowThumbnailKey(window: window())))
    }

    func testALiveCardReusesAnUnchangedImageWhenTheSwitcherOpens() {
        let old = record(window(), secondsBeforeSession: 600)
        XCTAssertTrue(WindowThumbnailFreshness.isCurrent(old, for: WindowThumbnailKey(window: window())))
        XCTAssertFalse(needs(old, window(), live: true, secondsIntoSession: 0))
        XCTAssertFalse(needs(old, window(), live: true, secondsIntoSession: 0.9))
        XCTAssertTrue(needs(old, window(), live: true, secondsIntoSession: WindowThumbnailFreshness.liveInterval))
    }

    func testALiveCardRefreshesItsOwnImageAfterTheInterval() {
        let fresh = WindowThumbnailRecord(capturedAt: sessionStart.addingTimeInterval(2), key: WindowThumbnailKey(window: window()))
        XCTAssertFalse(needs(fresh, window(), live: true, secondsIntoSession: 2.5))
        XCTAssertTrue(needs(fresh, window(), live: true, secondsIntoSession: 3))
    }

    func testAResizedOrReplacedWindowIsCapturedAgainAtOnce() {
        let old = record(window(), secondsBeforeSession: 600)
        for changed in [window(width: 801), window(height: 500), window(id: 8)] {
            XCTAssertFalse(WindowThumbnailFreshness.isCurrent(old, for: WindowThumbnailKey(window: changed)))
            XCTAssertTrue(needs(old, changed, live: true, secondsIntoSession: 0))
            XCTAssertTrue(needs(old, changed, live: false, secondsIntoSession: 0))
        }
    }

    func testASnapshotCardRefreshesAnEarlierSessionsImageOnce() {
        let old = record(window(), secondsBeforeSession: 600)
        XCTAssertTrue(WindowThumbnailFreshness.isCurrent(old, for: WindowThumbnailKey(window: window())))
        XCTAssertTrue(needs(old, window(), live: false, secondsIntoSession: 0))
        let refreshed = WindowThumbnailRecord(capturedAt: sessionStart.addingTimeInterval(0.2), key: old.key)
        XCTAssertFalse(needs(refreshed, window(), live: false, secondsIntoSession: 60))
    }
}

final class WindowThumbnailBackoffTests: XCTestCase {
    private let start = ContinuousClock.now

    private func key(width: CGFloat = 800) -> WindowThumbnailKey {
        WindowThumbnailKey(window: .init(id: "w1", processID: 1, application: "Fixture", title: "Document", applicationURL: nil,
                                         minimized: false, hidden: false, fullScreen: false, frontmost: false, windowAccessible: false,
                                         canClose: false, canMinimize: false, canFullScreen: false, launchedAt: nil, lastFocusedAt: nil,
                                         windowID: 1, frame: CGRect(x: 0, y: 0, width: width, height: 600)))
    }

    func testEachFailureDoublesTheWaitUpToTheCap() {
        var backoff: WindowThumbnailBackoff?
        var delays: [Duration] = []
        for _ in 0..<8 {
            backoff = .failed(backoff, key: key(), at: start)
            delays.append(backoff!.retryAt - start)
        }
        XCTAssertEqual(delays, [1, 2, 4, 8, 16, 30, 30, 30].map { Duration.seconds($0) })
        XCTAssertEqual(backoff?.failures, 8)
    }

    func testAnAttemptWaitsUntilTheDelayIsOver() {
        let backoff = WindowThumbnailBackoff.failed(.failed(nil, key: key(), at: start), key: key(), at: start)
        XCTAssertFalse(backoff.allowsAttempt(for: key(), at: start))
        XCTAssertFalse(backoff.allowsAttempt(for: key(), at: start + .milliseconds(1_999)))
        XCTAssertTrue(backoff.allowsAttempt(for: key(), at: start + .seconds(2)))
    }

    func testAChangedWindowIsTriedAgainAtOnceAndStartsOver() {
        let backoff = WindowThumbnailBackoff.failed(.failed(.failed(nil, key: key(), at: start), key: key(), at: start), key: key(), at: start)
        XCTAssertTrue(backoff.allowsAttempt(for: key(width: 900), at: start))
        let changed = WindowThumbnailBackoff.failed(backoff, key: key(width: 900), at: start)
        XCTAssertEqual(changed.failures, 1)
        XCTAssertEqual(changed.retryAt - start, WindowThumbnailBackoff.initialDelay)
    }
}
