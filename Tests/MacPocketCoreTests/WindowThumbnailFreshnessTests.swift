import XCTest
@testable import MacPocketCore

final class WindowThumbnailFreshnessTests: XCTestCase {
    private let card = CGSize(width: 480, height: 300)
    private let sessionStart = Date(timeIntervalSinceReferenceDate: 1_000)

    private func window(id: UInt32 = 7, width: CGFloat = 800, height: CGFloat = 600) -> SwitchableWindow {
        .init(id: "w\(id)", processID: 1, application: "Fixture", title: "Document", applicationURL: nil,
              minimized: false, hidden: false, fullScreen: false, frontmost: false, windowAccessible: false,
              canClose: false, canMinimize: false, canFullScreen: false, launchedAt: nil, lastFocusedAt: nil,
              windowID: id, frame: CGRect(x: 10, y: 20, width: width, height: height))
    }

    private func record(_ window: SwitchableWindow, pixels: CGSize? = nil, secondsBeforeSession: TimeInterval) -> WindowThumbnailRecord {
        WindowThumbnailRecord(capturedAt: sessionStart.addingTimeInterval(-secondsBeforeSession),
                              key: WindowThumbnailKey(window: window, maxPixels: pixels ?? card))
    }

    private func needs(_ record: WindowThumbnailRecord?, _ window: SwitchableWindow, pixels: CGSize? = nil,
                       live: Bool, secondsIntoSession: TimeInterval) -> Bool {
        WindowThumbnailFreshness.needsCapture(record, for: WindowThumbnailKey(window: window, maxPixels: pixels ?? card), live: live,
                                              sessionStartedAt: sessionStart, now: sessionStart.addingTimeInterval(secondsIntoSession))
    }

    func testAWindowWithoutAnImageNeedsACapture() {
        XCTAssertTrue(needs(nil, window(), live: true, secondsIntoSession: 0))
        XCTAssertTrue(needs(nil, window(), live: false, secondsIntoSession: 0))
        XCTAssertFalse(WindowThumbnailFreshness.isCurrent(nil, for: WindowThumbnailKey(window: window(), maxPixels: card)))
    }

    func testALiveCardReusesAnUnchangedImageWhenTheSwitcherOpens() {
        let old = record(window(), secondsBeforeSession: 600)
        XCTAssertTrue(WindowThumbnailFreshness.isCurrent(old, for: WindowThumbnailKey(window: window(), maxPixels: card)))
        XCTAssertFalse(needs(old, window(), live: true, secondsIntoSession: 0))
        XCTAssertFalse(needs(old, window(), live: true, secondsIntoSession: 0.9))
        XCTAssertTrue(needs(old, window(), live: true, secondsIntoSession: WindowThumbnailFreshness.liveInterval))
    }

    func testALiveCardRefreshesItsOwnImageAfterTheInterval() {
        let fresh = WindowThumbnailRecord(capturedAt: sessionStart.addingTimeInterval(2), key: WindowThumbnailKey(window: window(), maxPixels: card))
        XCTAssertFalse(needs(fresh, window(), live: true, secondsIntoSession: 2.5))
        XCTAssertTrue(needs(fresh, window(), live: true, secondsIntoSession: 3))
    }

    func testAResizedOrReplacedWindowIsCapturedAgainAtOnce() {
        let old = record(window(), secondsBeforeSession: 600)
        for changed in [window(width: 801), window(height: 500), window(id: 8)] {
            XCTAssertFalse(WindowThumbnailFreshness.isCurrent(old, for: WindowThumbnailKey(window: changed, maxPixels: card)))
            XCTAssertTrue(needs(old, changed, live: true, secondsIntoSession: 0))
            XCTAssertTrue(needs(old, changed, live: false, secondsIntoSession: 0))
        }
    }

    func testALargerCardNeedsAMoreDetailedImageButASmallerOneDoesNot() {
        let old = record(window(), secondsBeforeSession: 600)
        XCTAssertTrue(needs(old, window(), pixels: CGSize(width: 960, height: 600), live: true, secondsIntoSession: 0))
        XCTAssertFalse(needs(old, window(), pixels: CGSize(width: 240, height: 150), live: true, secondsIntoSession: 0))
    }

    func testASnapshotCardRefreshesAnEarlierSessionsImageOnce() {
        let old = record(window(), secondsBeforeSession: 600)
        XCTAssertTrue(WindowThumbnailFreshness.isCurrent(old, for: WindowThumbnailKey(window: window(), maxPixels: card)))
        XCTAssertTrue(needs(old, window(), live: false, secondsIntoSession: 0))
        let refreshed = WindowThumbnailRecord(capturedAt: sessionStart.addingTimeInterval(0.2), key: old.key)
        XCTAssertFalse(needs(refreshed, window(), live: false, secondsIntoSession: 60))
    }
}
