import AppKit
import XCTest
@testable import MacPocketApp

@MainActor
final class WallClockTimerTests: XCTestCase {
    /// Sixteen seconds into a minute.
    private var time = Date(timeIntervalSinceReferenceDate: 60 * 1_000 + 16)
    private var ticks = 0

    private func makeTimer() -> WallClockTimer {
        let timer = WallClockTimer(showsSeconds: false, now: { [weak self] in self?.time ?? Date() }) { [weak self] in self?.ticks += 1 }
        addTeardownBlock { @MainActor in timer.stop() }
        return timer
    }

    func testTheMinuteTurnsOnTimeAfterTheMacSlept() throws {
        let timer = makeTimer()
        XCTAssertEqual(try XCTUnwrap(timer.delay), 44, accuracy: 1)
        time.addTimeInterval(3_600 + 30) // Asleep; the run loop's timers stood still.
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
        XCTAssertEqual(ticks, 1, "the clock still shows the time before the sleep")
        XCTAssertEqual(try XCTUnwrap(timer.delay), 14, accuracy: 1)
    }

    func testAChangedSystemClockIsShownAtOnce() throws {
        let timer = makeTimer()
        time.addTimeInterval(-7_200 + 20)
        NotificationCenter.default.post(name: .NSSystemClockDidChange, object: nil)
        XCTAssertEqual(ticks, 1)
        XCTAssertEqual(try XCTUnwrap(timer.delay), 24, accuracy: 1)
    }

    func testAStoppedTimerFollowsNothing() {
        let timer = makeTimer()
        timer.stop()
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
        XCTAssertEqual(ticks, 0)
        XCTAssertNil(timer.delay)
    }
}
