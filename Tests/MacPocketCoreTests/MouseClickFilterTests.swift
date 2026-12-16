import XCTest
@testable import MacPocketCore
import MacPocketTestSupport

final class MouseClickFilterTests: XCTestCase {
    private let left = 0, right = 1, middle = 2
    private var on: MouseClickFilterSettings {
        var settings = MouseClickFilterSettings()
        settings.enabled = true
        return settings
    }

    private func ms(_ value: Double) -> Double { value / 1000 }

    /// A click: press at `at`, release `held` later. Returns both decisions.
    private func click(_ filter: inout MouseClickFilter, button: Int = 0, at: Double, held: Double = 0.05, state: Int64 = 1,
                       settings: MouseClickFilterSettings) -> [MouseClickFilter.Decision] {
        [filter.decide(button: button, phase: .down, at: at, clickState: state, settings: settings),
         filter.decide(button: button, phase: .up, at: at + held, clickState: state, settings: settings)]
    }

    func testABounceRightAfterTheReleaseIsDroppedWithItsRelease() {
        var filter = MouseClickFilter()
        XCTAssertEqual(click(&filter, at: 0, settings: on), [.pass(clickState: nil), .pass(clickState: nil)])
        // Released at 0.05; the switch bounces 20 ms later.
        XCTAssertEqual(click(&filter, at: 0.07, held: 0.005, state: 2, settings: on), [.drop, .drop], "no half click")
        XCTAssertEqual(filter.filteredCount, 1)
    }

    func testTheWindowEdgeIsInclusiveAndOneMillisecondLaterPasses() {
        var filter = MouseClickFilter()
        _ = click(&filter, at: 0, held: 0.1, settings: on)
        XCTAssertEqual(filter.decide(button: left, phase: .down, at: 0.1 + ms(70), clickState: 2, settings: on), .drop)
        _ = filter.decide(button: left, phase: .up, at: 0.2, clickState: 2, settings: on)

        var later = MouseClickFilter()
        _ = click(&later, at: 0, held: 0.1, settings: on)
        XCTAssertEqual(later.decide(button: left, phase: .down, at: 0.1 + ms(71), clickState: 2, settings: on), .pass(clickState: nil))
    }

    func testFastTripleClicksSlowerThanTheWindowPass() {
        var filter = MouseClickFilter()
        var time = 0.0
        var decisions: [MouseClickFilter.Decision] = []
        for state in Int64(1)...3 {
            decisions += click(&filter, at: time, held: 0.04, state: state, settings: on)
            time += 0.04 + ms(80)
        }
        XCTAssertEqual(decisions, Array(repeating: .pass(clickState: nil), count: 6))
        XCTAssertEqual(filter.filteredCount, 0)
    }

    func testAHeldDragIsNotBroken() {
        var filter = MouseClickFilter()
        XCTAssertEqual(filter.decide(button: left, phase: .down, at: 0, clickState: 1, settings: on), .pass(clickState: nil))
        for step in 1...50 {
            XCTAssertEqual(filter.decide(button: left, phase: .drag, at: Double(step) * 0.01, clickState: 1, settings: on), .pass(clickState: nil))
        }
        XCTAssertEqual(filter.decide(button: left, phase: .up, at: 0.6, clickState: 1, settings: on), .pass(clickState: nil))
    }

    func testDragsWhileABounceIsHeldMoveThePointerWithoutTheButton() {
        var filter = MouseClickFilter()
        _ = click(&filter, at: 0, settings: on)
        XCTAssertEqual(filter.decide(button: left, phase: .down, at: 0.06, clickState: 2, settings: on), .drop)
        XCTAssertEqual(filter.decide(button: left, phase: .drag, at: 0.08, clickState: 2, settings: on), .passAsMove)
        XCTAssertEqual(filter.decide(button: left, phase: .up, at: 0.3, clickState: 2, settings: on), .drop)
        XCTAssertEqual(filter.decide(button: left, phase: .drag, at: 0.4, clickState: 1, settings: on), .pass(clickState: nil))
    }

    func testTheNextClickOfTheSeriesIsCountedWithoutTheBounce() {
        var filter = MouseClickFilter()
        _ = click(&filter, at: 0, settings: on)
        _ = click(&filter, at: 0.06, held: 0.005, state: 2, settings: on)
        // The person really double-clicks; macOS counted the bounce, so it says 3.
        XCTAssertEqual(click(&filter, at: 0.3, state: 3, settings: on), [.pass(clickState: 2), .pass(clickState: 2)])
        // A new series starts at 1 and is left alone.
        XCTAssertEqual(click(&filter, at: 2, state: 1, settings: on), [.pass(clickState: nil), .pass(clickState: nil)])
    }

    func testABounceMacOSDidNotCountLeavesTheCountAlone() {
        var filter = MouseClickFilter()
        _ = click(&filter, at: 0, settings: on)
        XCTAssertEqual(filter.decide(button: left, phase: .down, at: 0.06, clickState: 1, settings: on), .drop)
        _ = filter.decide(button: left, phase: .up, at: 0.065, clickState: 1, settings: on)
        XCTAssertEqual(click(&filter, at: 0.3, state: 2, settings: on), [.pass(clickState: nil), .pass(clickState: nil)],
                       "a real double click stays a double click")
    }

    func testABounceChainIsDroppedWhole() {
        var filter = MouseClickFilter()
        _ = click(&filter, at: 0, settings: on)
        XCTAssertEqual(click(&filter, at: 0.055, held: 0.003, state: 2, settings: on), [.drop, .drop])
        XCTAssertEqual(click(&filter, at: 0.062, held: 0.003, state: 3, settings: on), [.drop, .drop])
        XCTAssertEqual(filter.filteredCount, 2)
    }

    func testOnlyChosenButtonsAreWatched() {
        var filter = MouseClickFilter()
        _ = click(&filter, button: right, at: 0, settings: on)
        XCTAssertEqual(filter.decide(button: right, phase: .down, at: 0.06, clickState: 2, settings: on), .pass(clickState: nil),
                       "right is not chosen by default")
        var withRight = on
        withRight.buttons.insert(.right)
        var other = MouseClickFilter()
        _ = click(&other, button: right, at: 0, settings: withRight)
        XCTAssertEqual(other.decide(button: right, phase: .down, at: 0.06, clickState: 2, settings: withRight), .drop)
    }

    func testButtonsAreTrackedApart() {
        var filter = MouseClickFilter()
        var both = on
        both.buttons = [.left, .middle]
        _ = click(&filter, button: left, at: 0, settings: both)
        XCTAssertEqual(filter.decide(button: middle, phase: .down, at: 0.06, clickState: 1, settings: both), .pass(clickState: nil),
                       "another button right after a release is a different click")
    }

    func testOffPassesEverythingButFinishesASwallowedPress() {
        var filter = MouseClickFilter()
        _ = click(&filter, at: 0, settings: on)
        XCTAssertEqual(filter.decide(button: left, phase: .down, at: 0.06, clickState: 2, settings: on), .drop)
        let off = MouseClickFilterSettings()
        XCTAssertEqual(filter.decide(button: left, phase: .up, at: 0.07, clickState: 2, settings: off), .drop,
                       "turning it off mid-press still drops the release of the dropped press")
        XCTAssertEqual(click(&filter, at: 0.09, settings: off), [.pass(clickState: nil), .pass(clickState: nil)])
    }

    func testAPressWhoseReleaseWentUnseenStartsClean() {
        var filter = MouseClickFilter()
        _ = click(&filter, at: 0, settings: on)
        XCTAssertEqual(filter.decide(button: left, phase: .down, at: 0.06, clickState: 2, settings: on), .drop)
        filter.reset()
        XCTAssertEqual(filter.decide(button: left, phase: .up, at: 0.07, clickState: 2, settings: on), .pass(clickState: nil))
        XCTAssertEqual(filter.filteredCount, 1, "the count survives a reset")
    }

    func testAClockThatGoesBackNeverDrops() {
        var filter = MouseClickFilter()
        _ = click(&filter, at: 10, settings: on)
        XCTAssertEqual(filter.decide(button: left, phase: .down, at: 5, clickState: 1, settings: on), .pass(clickState: nil))
    }

    func testTheButtonNumbersMapToChoices() {
        XCTAssertEqual(MouseFilteredButton(buttonNumber: 0), .left)
        XCTAssertEqual(MouseFilteredButton(buttonNumber: 1), .right)
        XCTAssertEqual(MouseFilteredButton(buttonNumber: 2), .middle)
        XCTAssertEqual(MouseFilteredButton(buttonNumber: 3), .other)
        XCTAssertEqual(MouseFilteredButton(buttonNumber: 31), .other)
    }
}

final class MouseClickFilterSettingsTests: XCTestCase {
    func testDefaultsAreOffWithTheLeftButtonAnd70Milliseconds() {
        let settings = MouseClickFilterSettings()
        XCTAssertFalse(settings.enabled)
        XCTAssertEqual(settings.windowMilliseconds, 70)
        XCTAssertEqual(settings.buttons, [.left])
        XCTAssertFalse(settings.watches(0))
    }

    func testSavedSettingsComeBackAndTheWindowIsClamped() {
        let defaults = temporaryDefaults()
        var settings = MouseClickFilterSettings()
        settings.enabled = true
        settings.windowMilliseconds = 120
        settings.buttons = [.right, .other]
        settings.save(to: defaults)
        XCTAssertEqual(MouseClickFilterSettings.load(from: defaults), settings)

        settings.windowMilliseconds = 5_000
        settings.save(to: defaults)
        XCTAssertEqual(MouseClickFilterSettings.load(from: defaults).windowMilliseconds, 200)
        settings.windowMilliseconds = 1
        settings.save(to: defaults)
        XCTAssertEqual(MouseClickFilterSettings.load(from: defaults).windowMilliseconds, 30)
    }

    func testAnUnreadableValueDoesNotTurnTheFilterOff() {
        let defaults = temporaryDefaults()
        defaults.set(Data(#"{"enabled":true,"windowMilliseconds":"fast","buttons":["left","thumb"]}"#.utf8), forKey: MouseClickFilterSettings.storageKey)
        let loaded = MouseClickFilterSettings.load(from: defaults)
        XCTAssertTrue(loaded.enabled)
        XCTAssertEqual(loaded.windowMilliseconds, 70)
        XCTAssertEqual(loaded.buttons, [.left])
    }
}
