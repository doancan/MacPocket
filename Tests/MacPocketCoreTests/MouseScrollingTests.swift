import XCTest
@testable import MacPocketCore
import MacPocketTestSupport

final class MouseScrollTransformTests: XCTestCase {
    private var settings: MouseScrollSettings {
        var settings = MouseScrollSettings()
        settings.enabled = true
        return settings
    }

    func testTrackpadAndDisabledPassThrough() {
        XCTAssertEqual(MouseScrollTransform.plan(vertical: 5, horizontal: 0, isContinuous: true, settings: settings), .pass)
        XCTAssertEqual(MouseScrollTransform.plan(vertical: 5, horizontal: 0, isContinuous: false, settings: MouseScrollSettings()), .pass)
        XCTAssertEqual(MouseScrollTransform.plan(vertical: 0, horizontal: 0, isContinuous: false, settings: settings), .pass)
    }

    func testLinearMakesEveryNotchTheSameDistance() {
        XCTAssertEqual(MouseScrollTransform.plan(vertical: 1, horizontal: 0, isContinuous: false, settings: settings), .lines(vertical: 3, horizontal: 0))
        XCTAssertEqual(MouseScrollTransform.plan(vertical: 9, horizontal: 0, isContinuous: false, settings: settings), .lines(vertical: 3, horizontal: 0),
                       "a fast spin no longer accelerates")
        var accelerated = settings
        accelerated.linear = false
        XCTAssertEqual(MouseScrollTransform.plan(vertical: 9, horizontal: 0, isContinuous: false, settings: accelerated), .lines(vertical: 9, horizontal: 0))
    }

    func testReversesOnlyTheHorizontalAxis() {
        var reversed = settings
        XCTAssertEqual(MouseScrollTransform.plan(vertical: 2, horizontal: -1, isContinuous: false, settings: reversed),
                       .lines(vertical: 3, horizontal: -3))
        reversed.reverseHorizontal = true
        XCTAssertEqual(MouseScrollTransform.plan(vertical: 2, horizontal: -1, isContinuous: false, settings: reversed),
                       .lines(vertical: 3, horizontal: 3), "the vertical direction is the mouse's scroll direction")
    }

    func testSpeedAndAtLeastOneLine() {
        var slow = settings
        slow.linesPerNotch = 1
        slow.verticalSpeed = 0.5
        XCTAssertEqual(MouseScrollTransform.plan(vertical: -1, horizontal: 0, isContinuous: false, settings: slow), .lines(vertical: -1, horizontal: 0))
    }

    func testSmoothGlidesInPoints() {
        var smooth = settings
        smooth.smooth = true
        smooth.verticalSpeed = 2
        XCTAssertEqual(MouseScrollTransform.plan(vertical: 1, horizontal: 0, isContinuous: false, settings: smooth), .glide(vertical: 60, horizontal: 0))
    }
}

final class MouseScrollModifierTests: XCTestCase {
    private var settings: MouseScrollSettings {
        var settings = MouseScrollSettings()
        settings.enabled = true
        return settings
    }

    func testEachAxisHasItsOwnSpeed() {
        var tuned = settings
        tuned.linesPerNotch = 2
        tuned.verticalSpeed = 2
        tuned.horizontalSpeed = 0.5
        XCTAssertEqual(MouseScrollTransform.plan(vertical: 1, horizontal: 1, isContinuous: false, settings: tuned), .lines(vertical: 4, horizontal: 1))
    }

    func testOptionMultipliesOnlyWhileHeldAndOnlyWhenChosen() {
        var fast = settings
        fast.optionMultiplier = 3
        XCTAssertEqual(MouseScrollTransform.plan(vertical: 1, horizontal: 0, isContinuous: false, settings: fast, modifiers: .option), .lines(vertical: 9, horizontal: 0))
        XCTAssertEqual(MouseScrollTransform.plan(vertical: 1, horizontal: 0, isContinuous: false, settings: fast, modifiers: []), .lines(vertical: 3, horizontal: 0))
        XCTAssertEqual(MouseScrollTransform.plan(vertical: 1, horizontal: 0, isContinuous: false, settings: settings, modifiers: .option), .lines(vertical: 3, horizontal: 0))
    }

    func testShiftTurnsAVerticalNotchIntoAHorizontalOne() {
        var shifted = settings
        shifted.shiftScrollsHorizontally = true
        shifted.horizontalSpeed = 2
        XCTAssertEqual(MouseScrollTransform.plan(vertical: 1, horizontal: 0, isContinuous: false, settings: shifted, modifiers: .shift), .lines(vertical: 0, horizontal: 6),
                       "the horizontal axis' speed applies once the notch is horizontal")
        XCTAssertEqual(MouseScrollTransform.plan(vertical: 0, horizontal: 1, isContinuous: false, settings: shifted, modifiers: .shift), .lines(vertical: 0, horizontal: 6),
                       "an event the system already made horizontal is not swapped back")
        XCTAssertEqual(MouseScrollTransform.plan(vertical: 1, horizontal: 0, isContinuous: false, settings: settings, modifiers: .shift), .lines(vertical: 3, horizontal: 0),
                       "off by default")
    }

    func testModifiersNeverTouchContinuousScrolling() {
        var all = settings
        all.optionMultiplier = 5
        all.shiftScrollsHorizontally = true
        XCTAssertEqual(MouseScrollTransform.plan(vertical: 1, horizontal: 0, isContinuous: true, settings: all, modifiers: [.option, .shift]), .pass)
    }

    func testOptionMultiplierAppliesToGlidesAndStaysBounded() {
        var smooth = settings
        smooth.smooth = true
        smooth.optionMultiplier = 5
        XCTAssertEqual(MouseScrollTransform.plan(vertical: 1, horizontal: 0, isContinuous: false, settings: smooth, modifiers: .option), .glide(vertical: 150, horizontal: 0))
        smooth.linear = false
        smooth.verticalSpeed = 3
        XCTAssertEqual(MouseScrollTransform.plan(vertical: .max, horizontal: 0, isContinuous: false, settings: smooth, modifiers: .option), .glide(vertical: 100_000, horizontal: 0))
    }
}

final class SmoothScrollerTests: XCTestCase {
    func testDeliversExactlyTheDistanceWithEaseOut() {
        var scroller = SmoothScroller()
        scroller.add(vertical: 90, horizontal: -30, frames: 6)
        var steps: [Double] = []
        var horizontal = 0.0
        while !scroller.isIdle { let step = scroller.nextFrame(); steps.append(step.vertical); horizontal += step.horizontal }
        XCTAssertEqual(steps.count, 6)
        XCTAssertEqual(steps.reduce(0, +), 90, accuracy: 0.0001)
        XCTAssertEqual(horizontal, -30, accuracy: 0.0001)
        XCTAssertGreaterThan(steps[0], steps[4], "starts fast, slows down")
    }

    func testNewNotchesAddToWhatIsLeft() {
        var scroller = SmoothScroller()
        scroller.add(vertical: 30, horizontal: 0, frames: 5)
        let first = scroller.nextFrame().vertical
        scroller.add(vertical: 30, horizontal: 0, frames: 5)
        var total = first
        while !scroller.isIdle { total += scroller.nextFrame().vertical }
        XCTAssertEqual(total, 60, accuracy: 0.0001)
        XCTAssertEqual(scroller.nextFrame().vertical, 0)
    }

    func testSettingsClampOnLoad() {
        let defaults = temporaryDefaults()
        var settings = MouseScrollSettings()
        settings.linesPerNotch = 50
        settings.verticalSpeed = 9
        settings.horizontalSpeed = -2
        settings.optionMultiplier = 99
        settings.save(to: defaults)
        let loaded = MouseScrollSettings.load(from: defaults)
        XCTAssertEqual(loaded.linesPerNotch, 10)
        XCTAssertEqual(loaded.verticalSpeed, 3)
        XCTAssertEqual(loaded.horizontalSpeed, 0.5)
        XCTAssertEqual(loaded.optionMultiplier, 1, "an unknown multiplier falls back to off")
    }

    func testSettingsSavedBeforePerAxisSpeedKeepTheirSpeedOnBothAxes() {
        let defaults = temporaryDefaults()
        let legacy = #"{"enabled":true,"reverseVertical":true,"reverseHorizontal":false,"linear":true,"linesPerNotch":4,"smooth":false,"smoothDurationMilliseconds":200,"speed":2,"excludedBundleIDs":["com.example.game"]}"#
        defaults.set(Data(legacy.utf8), forKey: MouseScrollSettings.storageKey)
        let loaded = MouseScrollSettings.load(from: defaults, systemNatural: true)
        XCTAssertTrue(loaded.enabled)
        XCTAssertEqual(loaded.mouseDirection, .standard, "the reversed wheel keeps scrolling against macOS")
        XCTAssertEqual(loaded.linesPerNotch, 4)
        XCTAssertEqual(loaded.smoothDurationMilliseconds, 200)
        XCTAssertEqual(loaded.verticalSpeed, 2)
        XCTAssertEqual(loaded.horizontalSpeed, 2)
        XCTAssertEqual(loaded.optionMultiplier, 1)
        XCTAssertFalse(loaded.shiftScrollsHorizontally)
        XCTAssertEqual(loaded.excludedBundleIDs, ["com.example.game"])
    }
}
