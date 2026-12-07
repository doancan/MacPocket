import XCTest
@testable import MacPocketCore
import MacPocketTestSupport

final class TrackpadFingerBoardTests: XCTestCase {
    func testTheMostFingersOnAFreshTrackpadCount() {
        var board = TrackpadFingerBoard()
        XCTAssertNil(board.fingers(at: 10), "nothing heard: unknown")
        board.record(device: 1, fingers: 3, at: 10)
        board.record(device: 2, fingers: 1, at: 10.05)
        XCTAssertEqual(board.fingers(at: 10.06), 3)
        XCTAssertEqual(board.fingers(at: 10.1), 3, "exactly the maximum age is still fresh")
        XCTAssertEqual(board.fingers(at: 10.12), 1, "the first trackpad went quiet; only the second is fresh")
        XCTAssertNil(board.fingers(at: 10.3), "every report is stale: unknown, not zero")
    }

    func testAnUnreadableFrameForgetsThatTrackpad() {
        var board = TrackpadFingerBoard()
        board.record(device: 1, fingers: 3, at: 1)
        board.record(device: 1, fingers: nil, at: 1.01)
        XCTAssertNil(board.fingers(at: 1.02))
        board.record(device: 1, fingers: 0, at: 1.03)
        XCTAssertEqual(board.fingers(at: 1.04), 0, "lifted fingers are a known zero")
        board.record(device: 1, fingers: 3, at: .nan)
        XCTAssertNil(board.fingers(at: 1.05))
    }

    func testAReadingFromTheFutureOrAfterAResetIsIgnored() {
        var board = TrackpadFingerBoard()
        board.record(device: 1, fingers: 3, at: 5)
        XCTAssertNil(board.fingers(at: 4.99))
        board.reset()
        XCTAssertNil(board.fingers(at: 5))
    }
}

final class TrackpadClickPolicyTests: XCTestCase {
    func testOnlyExactlyThreeKnownFingersConvert() {
        let middle = MouseButtonBinding(.middleClick)
        for fingers in [nil, 0, 1, 2, 4, 5] as [Int?] {
            XCTAssertNil(TrackpadClickPolicy.conversion(fingers: fingers, secureInput: false, binding: middle, available: true), "\(String(describing: fingers))")
        }
        XCTAssertEqual(TrackpadClickPolicy.conversion(fingers: 3, secureInput: false, binding: middle, available: true), .middleClick)
    }

    func testTheActionDecidesTheConversion() {
        XCTAssertEqual(TrackpadClickPolicy.conversion(fingers: 3, secureInput: false, binding: .init(.optionClick), available: true), .optionClick)
        XCTAssertEqual(TrackpadClickPolicy.conversion(fingers: 3, secureInput: false, binding: .init(.missionControl), available: true),
                       .perform(.init(.missionControl)))
        let copy = MouseButtonBinding(.shortcut, shortcut: .init(keyCode: 8, modifiers: .command))
        XCTAssertEqual(TrackpadClickPolicy.conversion(fingers: 3, secureInput: false, binding: copy, available: true), .perform(copy))
    }

    func testAnythingUncertainPassesThrough() {
        XCTAssertNil(TrackpadClickPolicy.conversion(fingers: 3, secureInput: true, binding: .init(.middleClick), available: true), "secure input")
        XCTAssertNil(TrackpadClickPolicy.conversion(fingers: 3, secureInput: false, binding: .init(.native), available: true), "off, or an excluded app")
        XCTAssertNil(TrackpadClickPolicy.conversion(fingers: 3, secureInput: false, binding: .init(.shortcut), available: true), "no shortcut recorded")
        XCTAssertNil(TrackpadClickPolicy.conversion(fingers: 3, secureInput: false, binding: .init(.clipboard), available: false), "the action cannot run")
    }
}

final class TrackpadClickPairingTests: XCTestCase {
    private func run(_ pairing: inout TrackpadClickPairing, _ phase: TrackpadClickPairing.Phase, synthetic: Bool = false,
                     _ decision: TrackpadClickConversion?) -> TrackpadClickPairing.Output {
        pairing.handle(phase, synthetic: synthetic) { decision }
    }

    func testAMiddleClickStaysMiddleFromDownThroughDragsToUp() {
        var pairing = TrackpadClickPairing()
        XCTAssertEqual(run(&pairing, .down, .middleClick), .middleButton)
        XCTAssertFalse(pairing.isIdle)
        XCTAssertEqual(run(&pairing, .drag, nil), .middleButton)
        XCTAssertEqual(run(&pairing, .drag, nil), .middleButton)
        XCTAssertEqual(run(&pairing, .up, nil), .middleButton)
        XCTAssertTrue(pairing.isIdle)
        XCTAssertEqual(run(&pairing, .up, .middleClick), .pass, "a second up has nothing to pair with")
    }

    func testTheUpFollowsTheDownWhateverChangedInBetween() {
        var pairing = TrackpadClickPairing()
        XCTAssertEqual(run(&pairing, .down, .middleClick), .middleButton)
        // Fingers lifted, the setting changed or the switch went off: the decision for drag and up is not asked again.
        var asked = false
        XCTAssertEqual(pairing.handle(.drag, synthetic: false) { asked = true; return nil }, .middleButton)
        XCTAssertEqual(pairing.handle(.up, synthetic: false) { asked = true; return .perform(.init(.copy)) }, .middleButton)
        XCTAssertFalse(asked)
    }

    func testOptionAndSwallowedClicksPairToo() {
        var pairing = TrackpadClickPairing()
        XCTAssertEqual(run(&pairing, .down, .optionClick), .option)
        XCTAssertEqual(run(&pairing, .drag, nil), .option)
        XCTAssertEqual(run(&pairing, .up, nil), .option)
        XCTAssertEqual(run(&pairing, .down, .perform(.init(.missionControl))), .perform(.init(.missionControl)), "runs once, at the press")
        XCTAssertEqual(run(&pairing, .drag, .perform(.init(.missionControl))), .swallow)
        XCTAssertEqual(run(&pairing, .up, .perform(.init(.missionControl))), .swallow, "the release never runs it again")
        XCTAssertTrue(pairing.isIdle)
    }

    func testAnUnconvertedClickPassesUntouched() {
        var pairing = TrackpadClickPairing()
        XCTAssertEqual(run(&pairing, .down, nil), .pass)
        XCTAssertEqual(run(&pairing, .drag, .middleClick), .pass, "a drag never starts a conversion")
        XCTAssertEqual(run(&pairing, .up, .middleClick), .pass)
        XCTAssertTrue(pairing.isIdle)
    }

    func testALostUpIsResetByTheNextDown() {
        var pairing = TrackpadClickPairing()
        XCTAssertEqual(run(&pairing, .down, .middleClick), .middleButton)
        XCTAssertEqual(run(&pairing, .down, nil), .pass, "a plain click after a lost release is a plain click")
        XCTAssertTrue(pairing.isIdle)
        XCTAssertEqual(run(&pairing, .up, nil), .pass)
        XCTAssertEqual(run(&pairing, .down, .middleClick), .middleButton)
        XCTAssertEqual(run(&pairing, .down, .optionClick), .option, "a new conversion replaces the lost one")
        XCTAssertEqual(run(&pairing, .up, nil), .option)
    }

    func testMacPocketsOwnEventsInTheMiddlePassWithoutDisturbingThePair() {
        var pairing = TrackpadClickPairing()
        XCTAssertEqual(run(&pairing, .down, .middleClick), .middleButton)
        var asked = false
        // An ⌥-click MacPocket posts for another gesture while the trackpad is still pressed.
        XCTAssertEqual(pairing.handle(.down, synthetic: true) { asked = true; return .optionClick }, .pass)
        XCTAssertEqual(run(&pairing, .drag, synthetic: true, nil), .pass)
        XCTAssertEqual(run(&pairing, .up, synthetic: true, nil), .pass)
        XCTAssertFalse(asked)
        XCTAssertFalse(pairing.isIdle, "the synthetic release did not end the physical press")
        XCTAssertEqual(run(&pairing, .up, nil), .middleButton)
        XCTAssertTrue(pairing.isIdle)
    }

    func testOnlyAMiddleConversionHoldsTheMiddleButton() {
        var pairing = TrackpadClickPairing()
        _ = run(&pairing, .down, .middleClick)
        XCTAssertTrue(pairing.holdsMiddleButton)
        _ = run(&pairing, .up, nil)
        XCTAssertFalse(pairing.holdsMiddleButton)
        _ = run(&pairing, .down, .optionClick)
        XCTAssertFalse(pairing.holdsMiddleButton)
        _ = run(&pairing, .down, .perform(.init(.copy)))
        XCTAssertFalse(pairing.holdsMiddleButton)
    }

    func testResetForgetsAPress() {
        var pairing = TrackpadClickPairing()
        _ = run(&pairing, .down, .middleClick)
        pairing.reset()
        XCTAssertTrue(pairing.isIdle)
        XCTAssertEqual(run(&pairing, .up, nil), .pass)
    }
}

final class TrackpadClickSettingsTests: XCTestCase {
    func testOlderBlobsLoadWithTheClickOff() {
        let defaults = temporaryDefaults()
        for stored in [#"{"enabled":true,"bindings":{"threeFingerTap":{"action":"middleClick"}}}"#,
                       #"{"enabled":true,"bindings":{"threeFingerTap":{"action":"middleClick"},"pinchClose":{"action":"closeTab"}},"profiles":{"com.example.a":{"swipeLeft":{"action":"rightSidebar"}}},"sideGesture":"swipe","invertSwipe":false,"pinchFingers":2,"rotationSensitivity":"medium","continuousRotation":true,"excludedBundleIDs":[]}"#] {
            defaults.set(Data(stored.utf8), forKey: TrackpadGestureSettings.storageKey)
            let loaded = TrackpadGestureSettings.load(from: defaults)
            XCTAssertTrue(loaded.enabled)
            XCTAssertFalse(loaded.isAssigned(.threeFingerClick))
            XCTAssertFalse(loaded.convertsClicks(systemThreeFingerDrag: false))
            XCTAssertEqual(loaded.binding(for: .threeFingerTap, application: nil).action, .middleClick)
        }
    }

    func testTheClickRoundTripsAndIsNotATap() throws {
        let defaults = temporaryDefaults()
        var settings = TrackpadGestureSettings()
        settings.enabled = true
        settings.bindings = [:]
        settings.set(.init(.middleClick), for: .threeFingerClick, application: nil)
        settings.save(to: defaults)
        let loaded = TrackpadGestureSettings.load(from: defaults)
        XCTAssertEqual(loaded, settings)
        XCTAssertTrue(loaded.convertsClicks(systemThreeFingerDrag: false))
        XCTAssertEqual(TrackpadGesture.threeFingerClick.group, .tap)
        XCTAssertFalse(TrackpadGesture.threeFingerClick.isTap)
        XCTAssertNil(loaded.arbiterConfiguration(), "the arbiter never recognizes the click")
        settings.enabled = false
        XCTAssertFalse(settings.convertsClicks(systemThreeFingerDrag: false), "the main switch turns it off")
    }

    func testProfilesAndExclusionsApplyToTheClick() {
        var settings = TrackpadGestureSettings()
        settings.enabled = true
        settings.bindings = [:]
        settings.set(.init(.missionControl), for: .threeFingerClick, application: "com.example.editor")
        XCTAssertTrue(settings.convertsClicks(systemThreeFingerDrag: false), "a profile alone turns the click on")
        XCTAssertEqual(settings.binding(for: .threeFingerClick, application: "com.example.other").action, .native)
        XCTAssertEqual(settings.binding(for: .threeFingerClick, application: "com.example.editor").action, .missionControl)
        settings.set(.init(.middleClick), for: .threeFingerClick, application: nil)
        settings.set(.init(.native), for: .threeFingerClick, application: "com.example.editor")
        XCTAssertEqual(settings.binding(for: .threeFingerClick, application: "com.example.editor").action, .native, "explicit opt-out")
        settings.excludedBundleIDs = ["com.example.game"]
        XCTAssertEqual(settings.binding(for: .threeFingerClick, application: "com.example.game").action, .native)
        XCTAssertNil(TrackpadClickPolicy.conversion(fingers: 3, secureInput: false,
                                                    binding: settings.binding(for: .threeFingerClick, application: "com.example.game"), available: true))
    }

    func testTheSystemThreeFingerDragTurnsTheClickOffWhateverIsAssigned() {
        var settings = TrackpadGestureSettings()
        settings.enabled = true
        settings.set(.init(.middleClick), for: .threeFingerClick, application: nil)
        settings.set(.init(.missionControl), for: .threeFingerClick, application: "com.example.editor")
        XCTAssertTrue(settings.convertsClicks(systemThreeFingerDrag: false))
        XCTAssertFalse(settings.convertsClicks(systemThreeFingerDrag: true), "a drag is indistinguishable from a press: fail open")
        XCTAssertEqual(settings.explicitBinding(for: .threeFingerClick, application: nil)?.action, .middleClick, "the choice is kept")
        XCTAssertTrue(TrackpadSystemGestures.threeFingerDragIsOn([[:], [TrackpadSystemGestures.threeFingerDragKey: 1]]), "either domain")
        XCTAssertFalse(TrackpadSystemGestures.threeFingerDragIsOn([[TrackpadSystemGestures.threeFingerDragKey: 0], [:]]))
        XCTAssertFalse(TrackpadSystemGestures.threeFingerDragIsOn([[TrackpadSystemGestures.threeFingerDragKey: "yes"]]), "unreadable counts as off")
        XCTAssertFalse(TrackpadSystemGestures.threeFingerDragIsOn([]))
    }

    func testSystemThreeFingerDragWarnsOnTheClickRow() {
        var settings = TrackpadGestureSettings()
        settings.bindings = [:]
        let drag: [[String: Any]] = [[:], [TrackpadSystemGestures.threeFingerDragKey: 1]]
        XCTAssertEqual(TrackpadSystemGestures.conflicts(with: settings, preferences: drag), [], "nothing assigned")
        settings.set(.init(.middleClick), for: .threeFingerClick, application: "com.example.editor")
        XCTAssertEqual(TrackpadSystemGestures.conflicts(with: settings, preferences: drag), [.systemThreeFingerDrag])
        XCTAssertEqual(TrackpadSystemGestures.conflicts(with: settings, preferences: [[TrackpadSystemGestures.threeFingerDragKey: 0]]), [])
        XCTAssertEqual(TrackpadGestureConflict.systemThreeFingerDrag.gesture, .threeFingerClick)
        XCTAssertEqual(TrackpadGestureConflict.systemThreeFingerDrag.group, .tap)
        XCTAssertTrue(TrackpadGestureConflict.systemThreeFingerDrag.isSystemSetting)
        settings.pinchFingers = 3
        settings.set(.init(.closeTab), for: .pinchClose, application: nil)
        XCTAssertEqual(TrackpadSystemGestures.conflicts(with: settings, preferences: drag), [.systemThreeFingerDrag, .systemThreeFingerMotion],
                       "the pinch keeps its own warning")
    }
}
