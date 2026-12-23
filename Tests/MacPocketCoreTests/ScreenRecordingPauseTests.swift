import CoreMedia
import XCTest
@testable import MacPocketCore

final class RecordingPauseTimelineTests: XCTestCase {
    private func time(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 48_000) }
    private let frame = CMTime.invalid
    private let soundBuffer = CMTime(value: 1_024, timescale: 48_000) // about 21 ms

    func testWithoutPausesEverySampleKeepsItsTime() {
        let timeline = RecordingPauseTimeline()
        XCTAssertEqual(timeline.outputTime(start: time(100), duration: frame), time(100))
        XCTAssertEqual(timeline.outputTime(start: time(100.5), duration: soundBuffer), time(100.5))
        XCTAssertEqual(timeline.outputEnd(stoppedAt: time(103)), time(103))
    }

    func testSamplesWhilePausedAreLeftOutAndLaterOnesMoveBack() throws {
        var timeline = RecordingPauseTimeline()
        timeline.pause(at: time(101))
        timeline.resume(at: time(102))
        XCTAssertEqual(timeline.outputTime(start: time(100.9), duration: frame), time(100.9))
        XCTAssertNil(timeline.outputTime(start: time(101), duration: frame))
        XCTAssertNil(timeline.outputTime(start: time(101.5), duration: frame))
        XCTAssertEqual(timeline.outputTime(start: time(102), duration: frame), time(101))
        XCTAssertEqual(timeline.outputTime(start: time(102.5), duration: soundBuffer), time(101.5))
        // 3 s from the first sample to the stop, 1 s of it paused.
        XCTAssertEqual(timeline.outputEnd(stoppedAt: time(103)), time(102))
    }

    func testSoundThatRunsIntoAPauseIsDroppedSoItNeverOverlapsTheSoundAfterIt() throws {
        var timeline = RecordingPauseTimeline()
        timeline.pause(at: time(101))
        timeline.resume(at: time(102))
        let straddling = time(101) - CMTime(value: 512, timescale: 48_000)
        XCTAssertNil(timeline.outputTime(start: straddling, duration: soundBuffer))
        let endingAtThePause = time(101) - soundBuffer
        XCTAssertEqual(timeline.outputTime(start: endingAtThePause, duration: soundBuffer), endingAtThePause)
        let firstAfter = try XCTUnwrap(timeline.outputTime(start: time(102), duration: soundBuffer))
        XCTAssertGreaterThanOrEqual(firstAfter, endingAtThePause + soundBuffer)
    }

    func testSeveralPausesAddUp() {
        var timeline = RecordingPauseTimeline()
        timeline.pause(at: time(101))
        timeline.resume(at: time(102))
        timeline.pause(at: time(103))
        timeline.resume(at: time(105.5))
        XCTAssertEqual(timeline.outputTime(start: time(106), duration: frame), time(102.5))
        XCTAssertNil(timeline.outputTime(start: time(104), duration: soundBuffer))
        XCTAssertEqual(timeline.outputEnd(stoppedAt: time(107)), time(103.5))
    }

    func testAStopWhilePausedEndsWhereThePauseBegan() {
        var timeline = RecordingPauseTimeline()
        timeline.pause(at: time(101))
        timeline.resume(at: time(102))
        timeline.pause(at: time(104))
        XCTAssertTrue(timeline.isPaused)
        XCTAssertNil(timeline.outputTime(start: time(106), duration: frame))
        XCTAssertEqual(timeline.outputEnd(stoppedAt: time(110)), time(103))
    }

    func testRepeatedOrOutOfOrderCallsChangeNothing() {
        var timeline = RecordingPauseTimeline()
        timeline.resume(at: time(100))
        XCTAssertTrue(timeline.pauses.isEmpty)
        timeline.pause(at: time(101))
        timeline.pause(at: time(101.5))
        timeline.resume(at: time(102))
        timeline.resume(at: time(103))
        XCTAssertEqual(timeline.pauses.count, 1)
        XCTAssertEqual(timeline.outputEnd(stoppedAt: time(104)), time(103))
        // A pause before the last resume is refused; a resume at the pause's own moment leaves no pause.
        timeline.pause(at: time(101.8))
        XCTAssertFalse(timeline.isPaused)
        timeline.pause(at: time(105))
        timeline.resume(at: time(105))
        XCTAssertEqual(timeline.pauses.count, 1)
        XCTAssertFalse(timeline.isPaused)
    }
}

final class RecordingClockTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    func testElapsedTimeLeavesOutThePauses() {
        var clock = RecordingClock(startedAt: start)
        XCTAssertEqual(clock.elapsed(at: start.addingTimeInterval(10)), 10)
        clock.pause(at: start.addingTimeInterval(10))
        XCTAssertTrue(clock.isPaused)
        XCTAssertEqual(clock.elapsed(at: start.addingTimeInterval(25)), 10)
        clock.resume(at: start.addingTimeInterval(30))
        XCTAssertFalse(clock.isPaused)
        XCTAssertEqual(clock.elapsed(at: start.addingTimeInterval(35)), 15)
        // A running timer counts from here, so it shows 15 s five seconds after the resume.
        XCTAssertEqual(clock.timerStart, start.addingTimeInterval(20))
    }

    func testPausingTwiceKeepsTheFirstPause() {
        var clock = RecordingClock(startedAt: start)
        clock.pause(at: start.addingTimeInterval(5))
        clock.pause(at: start.addingTimeInterval(8))
        XCTAssertEqual(clock.pausedAt, start.addingTimeInterval(5))
        clock.resume(at: start.addingTimeInterval(9))
        clock.resume(at: start.addingTimeInterval(12))
        XCTAssertEqual(clock.pausedTotal, 4)
    }
}
