import XCTest
@testable import MacPocketCore

/// The trial panel's "would do" line and its contact throttle.
final class TrackpadGesturePreviewTests: XCTestCase {
    private func settings() -> TrackpadGestureSettings {
        var settings = TrackpadGestureSettings()
        settings.enabled = true
        settings.set(.init(.nextTab), for: .rotateClockwise, application: nil)
        settings.set(.init(.copy), for: .rotateClockwise, application: "com.example.editor")
        settings.set(.init(.native), for: .rotateClockwise, application: "com.example.maps")
        settings.set(.init(.leftSidebar), for: .swipeLeft, application: nil)
        return settings
    }

    func testThePreviewFollowsProfilesOptOutsAndExclusions() {
        var settings = settings()
        let turn = TrackpadGestureEvent.rotation(clockwise: true, steps: 2)
        XCTAssertEqual(settings.preview(for: turn, application: "com.example.browser"),
                       .init(event: turn, gesture: .rotateClockwise, repeats: 2, outcome: .runs(.init(.nextTab))), "the global binding")
        XCTAssertEqual(settings.preview(for: turn, application: "com.example.editor").outcome, .runs(.init(.copy)), "a profile")
        XCTAssertEqual(settings.preview(for: turn, application: "com.example.maps").outcome, .nothing, "a profile's opt-out")
        XCTAssertEqual(settings.preview(for: .pinch(.close, fingers: 2), application: nil).outcome, .nothing, "unassigned")
        settings.excludedBundleIDs = ["com.example.editor"]
        XCTAssertEqual(settings.preview(for: turn, application: "com.example.editor").outcome, .excludedApp)
        XCTAssertNil(settings.command(for: turn, application: "com.example.editor"), "the service runs nothing there either")
        settings.enabled = false
        XCTAssertEqual(settings.preview(for: turn, application: "com.example.browser").outcome, .switchedOff)
        XCTAssertNil(settings.command(for: turn, application: "com.example.browser"))
    }

    func testThePreviewAgreesWithTheCommandTheServiceRuns() {
        let settings = settings()
        let events: [TrackpadGestureEvent] = [.tap(.threeFingerTap, half: .left), .tap(.fourFingerTap, half: .right),
                                              .rotation(clockwise: true, steps: 1), .rotation(clockwise: false, steps: 3),
                                              .pinch(.open, fingers: 3), .swipe(.left), .swipe(.right)]
        for application in [nil, "com.example.browser", "com.example.editor", "com.example.maps"] {
            for event in events {
                let preview = settings.preview(for: event, application: application)
                let command = settings.command(for: event, application: application)
                XCTAssertEqual(command.map { .runs($0.binding) } ?? .nothing, preview.outcome, "\(event) in \(application ?? "-")")
                XCTAssertEqual(preview.gesture, settings.gesture(for: event).gesture)
            }
        }
    }

    func testAReversedSwipeKeepsThePhysicalDirectionAndRunsTheOtherSlot() {
        var settings = settings()
        settings.invertSwipe = true
        let preview = settings.preview(for: .swipe(.right), application: nil)
        XCTAssertEqual(preview.event, .swipe(.right), "the panel names the motion the fingers made")
        XCTAssertEqual(preview.gesture, .swipeLeft)
        XCTAssertEqual(preview.outcome, .runs(.init(.leftSidebar)))
    }

    func testStepsOfOneTurnAddUp() {
        let settings = settings()
        let step = settings.preview(for: .rotation(clockwise: true, steps: 1), application: nil)
        let two = step.accumulating(step, after: 0.1)
        XCTAssertEqual(two.repeats, 2)
        XCTAssertEqual(two.accumulating(step, after: 0.2).repeats, 3)
        XCTAssertEqual(two.accumulating(step, after: TrackpadGesturePreview.rotationContinuation + 0.1).repeats, 1, "a pause starts a new turn")
        let back = settings.preview(for: .rotation(clockwise: false, steps: 1), application: nil)
        XCTAssertEqual(two.accumulating(back, after: 0.1).repeats, 1, "turning back starts a new turn")
        let pinch = settings.preview(for: .pinch(.close, fingers: 2), application: nil)
        XCTAssertEqual(pinch.accumulating(pinch, after: 0.1).repeats, 1, "only rotation steps add up")
    }

    // MARK: - Throttle

    private let finger = [SwitcherGestureContact(id: 1, x: 0.5, y: 0.5)]

    func testA120HertzStreamIsThinnedToThirtyFramesASecond() {
        var throttle = TrackpadContactThrottle()
        let admitted = (0..<120).filter { throttle.admit(contacts: finger, timestamp: 10 + Double($0) / 120) }
        XCTAssertEqual(admitted.count, 30)
        XCTAssertEqual(admitted.first, 0, "the first touch shows at once")
    }

    func testLiftingAlwaysPassesOnceAndEmptyFramesDoNotRepeat() {
        var throttle = TrackpadContactThrottle()
        XCTAssertFalse(throttle.admit(contacts: [], timestamp: 0), "nothing to clear yet")
        XCTAssertTrue(throttle.admit(contacts: finger, timestamp: 1))
        XCTAssertFalse(throttle.admit(contacts: finger, timestamp: 1.001))
        XCTAssertTrue(throttle.admit(contacts: [], timestamp: 1.002), "the lift passes inside the interval")
        XCTAssertFalse(throttle.admit(contacts: [], timestamp: 1.5))
        XCTAssertFalse(throttle.admit(contacts: finger, timestamp: 1.003), "the interval still applies to the next touch")
        XCTAssertTrue(throttle.admit(contacts: finger, timestamp: 1.04))
        XCTAssertTrue(throttle.admit(contacts: nil, timestamp: 1.041), "an unreadable frame clears the fingers")
        XCTAssertFalse(throttle.admit(contacts: nil, timestamp: 1.042))
    }

    func testABackwardsClockOrResetLetsTheNextFramePass() {
        var throttle = TrackpadContactThrottle()
        XCTAssertTrue(throttle.admit(contacts: finger, timestamp: 50))
        XCTAssertTrue(throttle.admit(contacts: finger, timestamp: 2), "a new device's clock")
        XCTAssertFalse(throttle.admit(contacts: finger, timestamp: 2.01))
        throttle.reset()
        XCTAssertTrue(throttle.admit(contacts: finger, timestamp: 2.02))
        XCTAssertTrue(throttle.admit(contacts: finger, timestamp: .nan), "an unreadable time passes and restarts the spacing")
        XCTAssertTrue(throttle.admit(contacts: finger, timestamp: 2.03))
    }
}
