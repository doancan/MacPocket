import XCTest
@testable import MacPocketCore
import MacPocketTestSupport

final class ScrollDeviceClassificationTests: XCTestCase {
    func testANotchedWheelIsAlwaysAMouse() {
        for origin in [PointerEventOrigin.mouse, .trackpad, .unknownDevice, .unreadable, .posted] {
            XCTAssertEqual(ScrollDirectionPolicy.device(isContinuous: false, origin: origin), .mouse, "\(origin)")
        }
    }

    func testTrackpadTwoFingerScrollingIsATrackpad() {
        XCTAssertEqual(ScrollDirectionPolicy.device(isContinuous: true, origin: .trackpad), .trackpad)
    }

    func testMagicMouseOneFingerScrollingIsAMouseThoughItIsContinuous() {
        XCTAssertEqual(ScrollDirectionPolicy.device(isContinuous: true, origin: .mouse), .mouse)
    }

    func testContinuousScrollingOfUnknownOriginIsLeftAlone() {
        XCTAssertNil(ScrollDirectionPolicy.device(isContinuous: true, origin: .unknownDevice))
        XCTAssertNil(ScrollDirectionPolicy.device(isContinuous: true, origin: .unreadable),
                     "without the sender a trackpad and a Magic Mouse cannot be told apart")
    }

    func testContinuousScrollingPostedByAnAppIsNeverChanged() {
        XCTAssertNil(ScrollDirectionPolicy.device(isContinuous: true, origin: .posted))
    }

    func testAWheelForwardedBySoftwareKeepsTheOldReversal() {
        // The old wheel reversal turned every notch but MacPocket's own; a migrated user keeps that.
        XCTAssertEqual(ScrollDirectionPolicy.device(isContinuous: false, origin: .posted), .mouse)
    }
}

final class ScrollDirectionFlipTests: XCTestCase {
    private func settings(trackpad: ScrollDirection?, mouse: ScrollDirection?) -> MouseScrollSettings {
        var settings = MouseScrollSettings()
        settings.trackpadDirection = trackpad
        settings.mouseDirection = mouse
        return settings
    }

    func testFollowingMacOSNeverFlips() {
        let follow = MouseScrollSettings()
        XCTAssertFalse(follow.choosesDirection)
        for natural in [true, false] {
            for device in [ScrollDevice.trackpad, .mouse] {
                XCTAssertFalse(ScrollDirectionPolicy.shouldFlip(device: device, eventIsNatural: natural, settings: follow))
            }
        }
    }

    func testNaturalTrackpadAndStandardMouseWithSystemNaturalOn() {
        let chosen = settings(trackpad: .natural, mouse: .standard)
        XCTAssertFalse(ScrollDirectionPolicy.shouldFlip(device: .trackpad, eventIsNatural: true, settings: chosen))
        XCTAssertTrue(ScrollDirectionPolicy.shouldFlip(device: .mouse, eventIsNatural: true, settings: chosen))
    }

    func testNaturalTrackpadAndStandardMouseWithSystemNaturalOff() {
        let chosen = settings(trackpad: .natural, mouse: .standard)
        XCTAssertTrue(ScrollDirectionPolicy.shouldFlip(device: .trackpad, eventIsNatural: false, settings: chosen))
        XCTAssertFalse(ScrollDirectionPolicy.shouldFlip(device: .mouse, eventIsNatural: false, settings: chosen))
    }

    func testEachDeviceIsIndependent() {
        let mouseOnly = settings(trackpad: nil, mouse: .natural)
        XCTAssertFalse(ScrollDirectionPolicy.shouldFlip(device: .trackpad, eventIsNatural: false, settings: mouseOnly))
        XCTAssertTrue(ScrollDirectionPolicy.shouldFlip(device: .mouse, eventIsNatural: false, settings: mouseOnly))
    }

    func testAnUnclassifiedEventIsNeverFlipped() {
        XCTAssertFalse(ScrollDirectionPolicy.shouldFlip(device: nil, eventIsNatural: true, settings: settings(trackpad: .standard, mouse: .standard)))
    }

    func testDirectionWorksWithoutTheWheelSettings() {
        let chosen = settings(trackpad: nil, mouse: .standard)
        XCTAssertFalse(chosen.enabled)
        XCTAssertTrue(chosen.choosesDirection)
        XCTAssertTrue(ScrollDirectionPolicy.shouldFlip(device: .mouse, eventIsNatural: true, settings: chosen))
    }

    func testMissingSystemSettingMeansNatural() {
        XCTAssertTrue(SystemScrollDirection.isNatural(storedValue: nil))
        XCTAssertTrue(SystemScrollDirection.isNatural(storedValue: "garbage"))
        XCTAssertTrue(SystemScrollDirection.isNatural(storedValue: true))
        XCTAssertFalse(SystemScrollDirection.isNatural(storedValue: false))
        XCTAssertFalse(SystemScrollDirection.isNatural(storedValue: NSNumber(value: 0)))
    }
}

final class ScrollGestureLatchTests: XCTestCase {
    private func phases(_ scroll: Int64, _ momentum: Int64 = 0) -> ScrollEventPhases { ScrollEventPhases(scroll: scroll, momentum: momentum) }

    /// Runs a sequence of events, answering `decide` with the next value of `answers` each time it is asked.
    private func run(_ events: [ScrollEventPhases], answers: [Bool], latch: inout ScrollGestureLatch) -> (decisions: [Bool], asked: Int) {
        var asked = 0
        let decisions = events.map { event in
            latch.decision(for: event) {
                defer { asked += 1 }
                return answers[min(asked, answers.count - 1)]
            }
        }
        return (decisions, asked)
    }

    func testMomentumAfterLiftKeepsTheDecisionOfTheTouch() {
        var latch = ScrollGestureLatch()
        let gesture = [phases(128), phases(1), phases(2), phases(2), phases(4), phases(0, 1), phases(0, 2), phases(0, 2), phases(0, 3)]
        // The answer changes after the start, as if a setting or the front app changed during the glide.
        let result = run(gesture, answers: [true, true, false], latch: &latch)
        XCTAssertEqual(result.decisions, Array(repeating: true, count: gesture.count), "one direction for the touch and its glide")
        XCTAssertEqual(result.asked, 2, "asked on may-begin and began only")
    }

    func testANewTouchDecidesAfresh() {
        var latch = ScrollGestureLatch()
        _ = run([phases(1), phases(2), phases(4), phases(0, 1), phases(0, 3)], answers: [true], latch: &latch)
        let second = run([phases(1), phases(2), phases(4)], answers: [false], latch: &latch)
        XCTAssertEqual(second.decisions, [false, false, false])
    }

    func testATouchThatInterruptsAGlideDecidesAfresh() {
        var latch = ScrollGestureLatch()
        _ = run([phases(1), phases(4), phases(0, 1), phases(0, 2)], answers: [true], latch: &latch)
        // Fingers land again before the glide ended: macOS ends it and starts a new touch.
        let next = run([phases(128), phases(1), phases(2)], answers: [false], latch: &latch)
        XCTAssertEqual(next.decisions, [false, false, false])
    }

    func testAGestureAlreadyUnderWayWhenTheTapStartedIsDecidedOnce() {
        var latch = ScrollGestureLatch()
        let result = run([phases(2), phases(2), phases(4), phases(0, 1), phases(0, 3)], answers: [true, false], latch: &latch)
        XCTAssertEqual(result.decisions, [true, true, true, true, true])
        XCTAssertEqual(result.asked, 1)
    }

    func testWheelNotchesAreDecidedOneByOneAndLeaveAGlideAlone() {
        var latch = ScrollGestureLatch()
        _ = run([phases(1), phases(4), phases(0, 1)], answers: [true], latch: &latch)
        let wheel = run([phases(0), phases(0)], answers: [false, true], latch: &latch)
        XCTAssertEqual(wheel.decisions, [false, true])
        XCTAssertEqual(wheel.asked, 2)
        let glide = run([phases(0, 2), phases(0, 3)], answers: [false], latch: &latch)
        XCTAssertEqual(glide.decisions, [true, true], "the trackpad's glide keeps its own decision")
        XCTAssertEqual(glide.asked, 0)
    }

    func testResetForgetsTheGesture() {
        var latch = ScrollGestureLatch()
        _ = run([phases(1)], answers: [true], latch: &latch)
        latch.reset()
        XCTAssertEqual(run([phases(0, 2)], answers: [false], latch: &latch).decisions, [false])
    }
}

final class ScrollDirectionMigrationTests: XCTestCase {
    private func legacy(enabled: Bool, vertical: Bool, horizontal: Bool) -> Data {
        Data(#"{"enabled":\#(enabled),"reverseVertical":\#(vertical),"reverseHorizontal":\#(horizontal),"linear":true,"linesPerNotch":3}"#.utf8)
    }

    /// The sign a notch of +1 ends with on each axis, as the old version applied it, and as the new one does: the
    /// direction turns both axes of a mouse event first, then the wheel settings reverse the horizontal axis.
    private func wheelSigns(direction flip: Bool, reverseHorizontal: Bool, enabled: Bool) -> (vertical: Int, horizontal: Int) {
        let flipped = flip ? -1 : 1
        return (flipped, flipped * (enabled && reverseHorizontal ? -1 : 1))
    }

    func testEveryOldCombinationScrollsTheWheelExactlyAsBefore() {
        for systemNatural in [true, false] {
            for enabled in [true, false] {
                for vertical in [true, false] {
                    for horizontal in [true, false] {
                        let defaults = temporaryDefaults()
                        defaults.set(legacy(enabled: enabled, vertical: vertical, horizontal: horizontal), forKey: MouseScrollSettings.storageKey)
                        let loaded = MouseScrollSettings.load(from: defaults, systemNatural: systemNatural)
                        let before = (enabled && vertical ? -1 : 1, enabled && horizontal ? -1 : 1)
                        let flip = ScrollDirectionPolicy.shouldFlip(device: .mouse, eventIsNatural: systemNatural, settings: loaded)
                        let after = wheelSigns(direction: flip, reverseHorizontal: loaded.reverseHorizontal, enabled: loaded.enabled)
                        let label = "natural \(systemNatural) enabled \(enabled) vertical \(vertical) horizontal \(horizontal)"
                        XCTAssertEqual(after.vertical, before.0, label)
                        XCTAssertEqual(after.horizontal, before.1, label)
                        XCTAssertNil(loaded.trackpadDirection, label)
                    }
                }
            }
        }
    }

    func testAReversedWheelBecomesTheOppositeOfMacOS() {
        let defaults = temporaryDefaults()
        defaults.set(legacy(enabled: true, vertical: true, horizontal: true), forKey: MouseScrollSettings.storageKey)
        let loaded = MouseScrollSettings.load(from: defaults, systemNatural: true)
        XCTAssertEqual(loaded.mouseDirection, .standard)
        XCTAssertFalse(loaded.reverseHorizontal, "both axes are now turned by the direction")
    }

    func testAReversalBehindTheOffSwitchIsDropped() {
        let defaults = temporaryDefaults()
        defaults.set(legacy(enabled: false, vertical: true, horizontal: false), forKey: MouseScrollSettings.storageKey)
        let loaded = MouseScrollSettings.load(from: defaults, systemNatural: true)
        XCTAssertNil(loaded.mouseDirection, "it never applied, so nothing starts applying now")
        XCTAssertFalse(loaded.choosesDirection)
    }

    func testTheMigrationIsSavedOnceAndNotRepeated() throws {
        let defaults = temporaryDefaults()
        defaults.set(legacy(enabled: true, vertical: true, horizontal: false), forKey: MouseScrollSettings.storageKey)
        let first = MouseScrollSettings.load(from: defaults, systemNatural: true)
        let saved = try XCTUnwrap(defaults.data(forKey: MouseScrollSettings.storageKey))
        XCTAssertFalse(String(decoding: saved, as: UTF8.self).contains("reverseVertical"))
        // macOS's setting changing later does not move the user's mouse choice.
        let second = MouseScrollSettings.load(from: defaults, systemNatural: false)
        XCTAssertEqual(first, second)
        XCTAssertEqual(second.mouseDirection, .standard)
    }

    func testDirectionsSurviveSavingAndAnUnknownOneFollowsMacOS() {
        let defaults = temporaryDefaults()
        var settings = MouseScrollSettings()
        settings.trackpadDirection = .natural
        settings.mouseDirection = .standard
        settings.save(to: defaults)
        XCTAssertEqual(MouseScrollSettings.load(from: defaults), settings)

        defaults.set(Data(#"{"trackpadDirection":"sideways","mouseDirection":"natural","enabled":true}"#.utf8), forKey: MouseScrollSettings.storageKey)
        let loaded = MouseScrollSettings.load(from: defaults)
        XCTAssertNil(loaded.trackpadDirection)
        XCTAssertEqual(loaded.mouseDirection, .natural)
        XCTAssertTrue(loaded.enabled, "one unreadable value does not reset the rest")
    }
}
