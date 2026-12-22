import CoreGraphics
import XCTest
@testable import MacPocketApp

@MainActor
final class RecordedWindowWatchTests: XCTestCase {
    func testClosingTheRecordedWindowEndsTheWatchOnce() async {
        var answers = [true, true, false]
        var checked: [CGWindowID] = []
        let watch = RecordedWindowWatch(exists: { window in
            checked.append(window)
            return answers.isEmpty ? false : answers.removeFirst()
        }, pause: {})
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            watch.start(42) { continuation.resume() }
        }
        XCTAssertEqual(checked, [42, 42, 42])
        XCTAssertFalse(watch.watchedWindowIsGone, "a finished watch no longer names a window")
    }

    func testAWatchedWindowThatIsGoneIsReportedUntilTheWatchStops() {
        let (steps, _) = AsyncStream<Void>.makeStream()
        let watch = RecordedWindowWatch(exists: { _ in false }, pause: { for await _ in steps { return } })
        XCTAssertFalse(watch.watchedWindowIsGone)
        watch.start(7) { XCTFail("a stopped watch never reports the window") }
        XCTAssertTrue(watch.watchedWindowIsGone)
        watch.stop()
        XCTAssertFalse(watch.watchedWindowIsGone)
    }
}
