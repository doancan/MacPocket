import XCTest
@testable import MacPocketCore

final class TrackpadSystemMotionEventTests: XCTestCase {
    func testOnlyZoomAndDockSwipesAreRead() {
        let zoom = TrackpadSystemMotionEvent(eventType: 29, hidType: 8, phase: 1, swipeMotion: 0, command: false)
        XCTAssertEqual(zoom, .init(motion: .zoom, phase: .began))
        let swipe = TrackpadSystemMotionEvent(eventType: 30, hidType: 23, phase: 2, swipeMotion: 1, command: true)
        XCTAssertEqual(swipe, .init(motion: .spacesSwipe, phase: .changed, horizontal: true, command: true))
        XCTAssertEqual(TrackpadSystemMotionEvent(eventType: 30, hidType: 23, phase: 1, swipeMotion: 2, command: false)?.horizontal, false,
                       "Mission Control's vertical swipe")
        // Rotation, navigation swipes, smart magnify, other HID types on either event type, other event types.
        for (type, hid) in [(29, 5), (29, 16), (29, 22), (29, 23), (30, 8), (30, 16), (31, 23), (22, 8)] as [(Int64, Int64)] {
            XCTAssertNil(TrackpadSystemMotionEvent(eventType: type, hidType: hid, phase: 1, swipeMotion: 1, command: false), "\(type)/\(hid)")
        }
    }

    func testPhasesFollowTheGesturePhaseBits() {
        func phase(_ raw: Int64) -> TrackpadSystemMotionEvent.Phase? {
            TrackpadSystemMotionEvent(eventType: 29, hidType: 8, phase: raw, swipeMotion: 0, command: false)?.phase
        }
        XCTAssertEqual(phase(128), .mayBegin)
        XCTAssertEqual(phase(1), .began)
        XCTAssertEqual(phase(2), .changed)
        XCTAssertEqual(phase(4), .ended)
        XCTAssertEqual(phase(8), .ended, "cancelled ends the sequence too")
        XCTAssertEqual(phase(0), .other)
        XCTAssertEqual(phase(3), .other)
    }
}

final class TrackpadSystemMotionGateTests: XCTestCase {
    private func zoom(_ phase: TrackpadSystemMotionEvent.Phase) -> TrackpadSystemMotionEvent { .init(motion: .zoom, phase: phase) }

    func testOneDecisionAtTheStartHoldsUntilTheEnd() {
        var gate = TrackpadSystemMotionGate()
        var decisions = 0
        var verdict = true
        func drop(_ event: TrackpadSystemMotionEvent) -> Bool { gate.shouldDrop(event, at: 0) { decisions += 1; return verdict } }
        XCTAssertTrue(drop(zoom(.began)))
        verdict = false
        XCTAssertTrue(drop(zoom(.changed)), "whatever changes, the sequence keeps its verdict")
        XCTAssertTrue(drop(zoom(.other)))
        XCTAssertFalse(gate.isIdle)
        XCTAssertTrue(drop(zoom(.ended)), "its end is dropped with it")
        XCTAssertTrue(gate.isIdle)
        XCTAssertEqual(decisions, 1)
        XCTAssertFalse(drop(zoom(.changed)), "no sequence: passes")
        XCTAssertEqual(decisions, 1, "only a start decides")
    }

    func testAPassedSequenceIsNeverCutShort() {
        var gate = TrackpadSystemMotionGate()
        var verdict = false
        func drop(_ event: TrackpadSystemMotionEvent) -> Bool { gate.shouldDrop(event, at: 0) { verdict } }
        XCTAssertFalse(drop(zoom(.began)))
        verdict = true
        XCTAssertFalse(drop(zoom(.changed)), "a receiver that saw the start gets the rest")
        XCTAssertFalse(drop(zoom(.ended)))
    }

    func testABeganAfterItsMayBeginKeepsThatVerdict() {
        var gate = TrackpadSystemMotionGate()
        var verdict = false
        func drop(_ event: TrackpadSystemMotionEvent) -> Bool { gate.shouldDrop(event, at: 0) { verdict } }
        XCTAssertFalse(drop(zoom(.mayBegin)))
        verdict = true
        XCTAssertFalse(drop(zoom(.began)), "the may-begin already reached the app; its sequence continues")
        XCTAssertFalse(drop(zoom(.ended)))
        XCTAssertTrue(drop(zoom(.mayBegin)))
        verdict = false
        XCTAssertTrue(drop(zoom(.began)))
        XCTAssertTrue(drop(zoom(.ended)))
    }

    func testASequenceWhoseEndNeverCameEndsAtTheNextStart() {
        var gate = TrackpadSystemMotionGate()
        var verdict = true
        func drop(_ event: TrackpadSystemMotionEvent) -> Bool { gate.shouldDrop(event, at: 0) { verdict } }
        XCTAssertTrue(drop(zoom(.began)))
        XCTAssertTrue(drop(zoom(.changed)))
        verdict = false
        XCTAssertFalse(drop(zoom(.began)), "a new began decides again")
        XCTAssertFalse(drop(zoom(.changed)))
    }

    func testAStaleMayBeginLetsTheNextBeganDecideAgain() {
        var gate = TrackpadSystemMotionGate()
        var verdict = true
        func drop(_ event: TrackpadSystemMotionEvent, at time: Double) -> Bool { gate.shouldDrop(event, at: time) { verdict } }
        XCTAssertTrue(drop(zoom(.mayBegin), at: 10))
        verdict = false
        XCTAssertTrue(drop(zoom(.began), at: 10 + TrackpadSystemMotionGate.mayBeginLifetime), "within the limit: the same sequence")
        XCTAssertTrue(drop(zoom(.ended), at: 10.2))
        XCTAssertTrue(gate.shouldDrop(zoom(.mayBegin), at: 20) { true })
        XCTAssertFalse(drop(zoom(.began), at: 20.15), "a may-begin that led nowhere for longer does not decide a new began")
        XCTAssertFalse(drop(zoom(.changed), at: 20.2))
        XCTAssertTrue(gate.shouldDrop(zoom(.mayBegin), at: 30) { true })
        XCTAssertFalse(drop(zoom(.began), at: 29), "a clock running backwards is not trusted either")
    }

    func testMotionsAreDecidedApartAndResetForgetsThem() {
        var gate = TrackpadSystemMotionGate()
        XCTAssertTrue(gate.shouldDrop(zoom(.began), at: 0) { true })
        XCTAssertFalse(gate.shouldDrop(.init(motion: .spacesSwipe, phase: .began), at: 0) { false })
        XCTAssertTrue(gate.shouldDrop(zoom(.changed), at: 0) { false })
        XCTAssertFalse(gate.shouldDrop(.init(motion: .spacesSwipe, phase: .ended), at: 0) { true })
        gate.reset()
        XCTAssertTrue(gate.isIdle)
        XCTAssertFalse(gate.shouldDrop(zoom(.ended), at: 0) { true }, "after a reset the rest of a sequence passes")
    }
}

final class TrackpadSystemMotionPolicyTests: XCTestCase {
    private let browser = "com.example.browser"

    private func context(zoom: Bool = true, swipe: Bool = true, application: String? = "com.example.browser",
                         pinchApplication: String? = nil, accepting: Bool = true) -> TrackpadSystemMotionPolicy.Context {
        var settings = TrackpadGestureSettings()
        settings.enabled = true
        settings.blockSystemZoom = zoom
        settings.blockSystemSpacesSwipe = swipe
        settings.set(.init(.closeTab), for: .pinchClose, application: pinchApplication)
        settings.set(.init(.reopenTab), for: .pinchOpen, application: pinchApplication)
        settings.set(.init(.leftSidebar), for: .swipeRight, application: nil)
        settings.set(.init(.rightSidebar), for: .swipeLeft, application: nil)
        return .init(settings: settings, application: application, availableActions: [.closeTab, .reopenTab, .leftSidebar, .rightSidebar],
                     accepting: accepting)
    }

    func testOnlyBothDirectionsAssignedHoldTheMotionBack() {
        var onlyClose = context()
        onlyClose.settings.set(.init(.native), for: .pinchOpen, application: nil)
        XCTAssertEqual(TrackpadSystemMotionPolicy.verdict(zoomStart, context: onlyClose, touches: touches(2, .pending)), .pass,
                       "pinching closed alone must not cost the person zooming in")
        let commandZoom = TrackpadSystemMotionEvent(motion: .zoom, phase: .began, command: true)
        XCTAssertEqual(TrackpadSystemMotionPolicy.verdict(commandZoom, context: onlyClose, touches: touches(2, .pending)), .pass,
                       "and ⌘ silences nothing there")
        var onlyLeft = context()
        onlyLeft.settings.set(nil, for: .swipeRight, application: nil)
        XCTAssertEqual(TrackpadSystemMotionPolicy.verdict(swipeStart, context: onlyLeft, touches: touches(4, .pending)), .pass)
        onlyLeft.settings.invertSwipe = true
        XCTAssertEqual(TrackpadSystemMotionPolicy.verdict(swipeStart, context: onlyLeft, touches: touches(4, .pending)), .pass,
                       "reversing the direction swaps the slots, still one direction")
        var oneUnavailable = context()
        oneUnavailable.availableActions.remove(.reopenTab)
        XCTAssertEqual(TrackpadSystemMotionPolicy.verdict(zoomStart, context: oneUnavailable, touches: touches(2, .pending)), .pass)
        var mixed = context()
        mixed.settings.set(nil, for: .swipeLeft, application: nil)
        mixed.settings.set(.init(.rightSidebar), for: .swipeLeft, application: "com.example.browser")
        XCTAssertEqual(TrackpadSystemMotionPolicy.verdict(swipeStart, context: mixed, touches: touches(4, .pending)), .holdBack,
                       "one direction global, the other in the app's profile: both act here")
        XCTAssertEqual(TrackpadSystemMotionPolicy.verdict(zoomStart, context: context(), touches: touches(2, .pending)), .holdBack)
    }

    private func touches(_ fingers: Int, _ claim: TrackpadSessionClaim?) -> [TrackpadTouchReading] { [.init(fingers: fingers, claim: claim)] }

    private let zoomStart = TrackpadSystemMotionEvent(motion: .zoom, phase: .began)
    private let swipeStart = TrackpadSystemMotionEvent(motion: .spacesSwipe, phase: .began)

    func testAPendingOrClaimedTouchOfTheAssignedMotionIsHeldBack() {
        XCTAssertTrue(TrackpadSystemMotionPolicy.blocks(zoomStart, context: context(), touches: touches(2, .pending)))
        XCTAssertTrue(TrackpadSystemMotionPolicy.blocks(zoomStart, context: context(), touches: touches(2, .pinch)))
        XCTAssertTrue(TrackpadSystemMotionPolicy.blocks(swipeStart, context: context(), touches: touches(4, .pending)))
        XCTAssertTrue(TrackpadSystemMotionPolicy.blocks(swipeStart, context: context(), touches: touches(4, .swipe)))
    }

    func testATouchReadAsSomethingElsePasses() {
        for claim in [TrackpadSessionClaim.rotation, .swipe, .other, nil] {
            XCTAssertFalse(TrackpadSystemMotionPolicy.blocks(zoomStart, context: context(), touches: touches(2, claim)), "\(String(describing: claim))")
        }
        XCTAssertFalse(TrackpadSystemMotionPolicy.blocks(swipeStart, context: context(), touches: touches(4, .pinch)))
    }

    func testOtherFingerCountsOrNoFreshTouchPass() {
        XCTAssertFalse(TrackpadSystemMotionPolicy.blocks(zoomStart, context: context(), touches: touches(3, .pending)))
        XCTAssertFalse(TrackpadSystemMotionPolicy.blocks(swipeStart, context: context(), touches: touches(3, .pending)),
                       "Spaces on three fingers is not the swipe MacPocket runs")
        XCTAssertFalse(TrackpadSystemMotionPolicy.blocks(zoomStart, context: context(), touches: []), "stale or no finger data: fail open")
    }

    func testCommandLetsTheSystemGestureThrough() {
        let commandZoom = TrackpadSystemMotionEvent(motion: .zoom, phase: .began, command: true)
        XCTAssertFalse(TrackpadSystemMotionPolicy.blocks(commandZoom, context: context(), touches: touches(2, .pending)))
        let commandSwipe = TrackpadSystemMotionEvent(motion: .spacesSwipe, phase: .began, command: true)
        XCTAssertFalse(TrackpadSystemMotionPolicy.blocks(commandSwipe, context: context(), touches: touches(4, .pending)))
    }

    func testCommandOnMacPocketsMotionYieldsItAndNamesTheTouchesToSilence() {
        let commandZoom = TrackpadSystemMotionEvent(motion: .zoom, phase: .began, command: true)
        let touches = [TrackpadTouchReading(device: 7, fingers: 2, claim: .pending), .init(device: 3, fingers: 2, claim: .pinch),
                       .init(device: 9, fingers: 2, claim: .rotation), .init(device: 5, fingers: 4, claim: .pending)]
        XCTAssertEqual(TrackpadSystemMotionPolicy.verdict(commandZoom, context: context(), touches: touches), .yield(devices: [3, 7]))
        XCTAssertEqual(TrackpadSystemMotionPolicy.verdict(zoomStart, context: context(), touches: touches), .holdBack)
        // Only a motion an enabled option covers: elsewhere ⌘ changes nothing and MacPocket's gesture runs.
        XCTAssertEqual(TrackpadSystemMotionPolicy.verdict(commandZoom, context: context(zoom: false), touches: touches), .pass)
        var maps = context(pinchApplication: browser)
        maps.application = "com.example.maps"
        XCTAssertEqual(TrackpadSystemMotionPolicy.verdict(commandZoom, context: maps, touches: touches), .pass, "no pinch assigned in this app")
        XCTAssertEqual(TrackpadSystemMotionPolicy.verdict(commandZoom, context: context(), touches: [.init(device: 9, fingers: 2, claim: .rotation)]), .pass)
    }

    func testOnlyAppsWithTheGestureAssignedAreAffected() {
        let pinchInBrowserOnly = context(pinchApplication: browser)
        XCTAssertTrue(TrackpadSystemMotionPolicy.blocks(zoomStart, context: pinchInBrowserOnly, touches: touches(2, .pending)))
        var elsewhere = pinchInBrowserOnly
        elsewhere.application = "com.example.maps"
        XCTAssertFalse(TrackpadSystemMotionPolicy.blocks(zoomStart, context: elsewhere, touches: touches(2, .pending)), "zoom works where no pinch is assigned")
        var optedOut = context()
        optedOut.settings.set(.init(.native), for: .pinchClose, application: browser)
        XCTAssertFalse(TrackpadSystemMotionPolicy.blocks(zoomStart, context: optedOut, touches: touches(2, .pending)))
        var excluded = context()
        excluded.settings.excludedBundleIDs = [browser]
        XCTAssertFalse(TrackpadSystemMotionPolicy.blocks(swipeStart, context: excluded, touches: touches(4, .pending)))
        var unavailable = context()
        unavailable.availableActions = []
        XCTAssertFalse(TrackpadSystemMotionPolicy.blocks(zoomStart, context: unavailable, touches: touches(2, .pending)),
                       "an action that cannot run must not cost the person their zoom")
    }

    func testTheOptionsAndTheirPreconditions() {
        XCTAssertFalse(TrackpadSystemMotionPolicy.blocks(zoomStart, context: context(zoom: false), touches: touches(2, .pending)))
        XCTAssertTrue(TrackpadSystemMotionPolicy.blocks(swipeStart, context: context(zoom: false), touches: touches(4, .pending)), "one switch per motion")
        XCTAssertFalse(TrackpadSystemMotionPolicy.blocks(swipeStart, context: context(swipe: false), touches: touches(4, .pending)))
        XCTAssertFalse(TrackpadSystemMotionPolicy.blocks(zoomStart, context: context(accepting: false), touches: touches(2, .pending)))
        var threeFingerPinch = context()
        threeFingerPinch.settings.pinchFingers = 3
        XCTAssertFalse(TrackpadSystemMotionPolicy.blocks(zoomStart, context: threeFingerPinch, touches: touches(2, .pending)),
                       "a three-finger pinch never collides with the system's two-finger zoom")
        var halfTaps = context()
        halfTaps.settings.sideGesture = .halfTaps
        XCTAssertFalse(TrackpadSystemMotionPolicy.blocks(swipeStart, context: halfTaps, touches: touches(4, .pending)))
        var off = context()
        off.settings.enabled = false
        XCTAssertFalse(TrackpadSystemMotionPolicy.blocks(zoomStart, context: off, touches: touches(2, .pending)))
        let vertical = TrackpadSystemMotionEvent(motion: .spacesSwipe, phase: .began, horizontal: false)
        XCTAssertFalse(TrackpadSystemMotionPolicy.blocks(vertical, context: context(), touches: touches(4, .pending)), "Mission Control passes")
    }
}

final class TrackpadSystemMotionSettingsTests: XCTestCase {
    func testBlockingIsOffByDefaultAndNeedsAnAssignedMotion() throws {
        var settings = TrackpadGestureSettings()
        XCTAssertFalse(settings.blockSystemZoom)
        XCTAssertFalse(settings.blockSystemSpacesSwipe)
        settings.enabled = true
        settings.blockSystemZoom = true
        settings.blockSystemSpacesSwipe = true
        XCTAssertEqual(settings.blockedSystemMotions, [], "nothing assigned: nothing to hold back, no tap")
        settings.set(.init(.closeTab), for: .pinchOpen, application: "com.example.browser")
        XCTAssertEqual(settings.blockedSystemMotions, [.zoom], "a profile's assignment counts")
        settings.set(.init(.leftSidebar), for: .swipeLeft, application: nil)
        XCTAssertEqual(settings.blockedSystemMotions, [.zoom, .spacesSwipe])
        settings.pinchFingers = 3
        settings.sideGesture = .halfTaps
        XCTAssertEqual(settings.blockedSystemMotions, [])
        settings.pinchFingers = 2
        settings.enabled = false
        XCTAssertEqual(settings.blockedSystemMotions, [])
    }

    func testSettingsSavedBeforeTheOptionsLoadWithThemOff() throws {
        let defaults = UserDefaults(suiteName: "TrackpadSystemMotionSettingsTests-\(UUID().uuidString)")!
        var settings = TrackpadGestureSettings()
        settings.enabled = true
        settings.save(to: defaults)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(defaults.data(forKey: TrackpadGestureSettings.storageKey))) as? [String: Any])
        object["blockSystemZoom"] = nil
        object["blockSystemSpacesSwipe"] = nil
        defaults.set(try JSONSerialization.data(withJSONObject: object), forKey: TrackpadGestureSettings.storageKey)
        let loaded = TrackpadGestureSettings.load(from: defaults)
        XCTAssertTrue(loaded.enabled, "the rest is kept")
        XCTAssertFalse(loaded.blockSystemZoom)
        XCTAssertFalse(loaded.blockSystemSpacesSwipe)
        settings.blockSystemZoom = true
        settings.save(to: defaults)
        XCTAssertTrue(TrackpadGestureSettings.load(from: defaults).blockSystemZoom)
    }

    func testTheZoomWarningGoesWhileZoomIsHeldBackButTheSpacesWarningStays() {
        var settings = TrackpadGestureSettings()
        settings.set(.init(.closeTab), for: .pinchClose, application: nil)
        settings.set(.init(.leftSidebar), for: .swipeRight, application: nil)
        settings.set(.init(.rightSidebar), for: .swipeLeft, application: nil)
        let preferences: [[String: Any]] = [[TrackpadSystemGestures.pinchKey: 1, TrackpadSystemGestures.fourFingerHorizontalSwipeKey: 2]]
        XCTAssertTrue(TrackpadSystemGestures.conflicts(with: settings, preferences: preferences).isSuperset(of: [.systemZoom, .systemSpacesSwipe]))
        settings.blockSystemZoom = true
        settings.blockSystemSpacesSwipe = true
        XCTAssertTrue(TrackpadSystemGestures.conflicts(with: settings, preferences: preferences).contains(.systemZoom),
                      "only pinching closed is assigned: zooming in still happens, so the warning stays")
        settings.set(.init(.reopenTab), for: .pinchOpen, application: nil)
        let conflicts = TrackpadSystemGestures.conflicts(with: settings, preferences: preferences)
        XCTAssertFalse(conflicts.contains(.systemZoom))
        XCTAssertTrue(conflicts.contains(.systemSpacesSwipe), "unverified on a live Mac: the advice stays (ADR 0013)")
    }
}

final class TrackpadSessionClaimTests: XCTestCase {
    private func two(_ spread: Double) -> [SwitcherGestureContact] {
        [.init(id: 1, x: 0.5 - spread, y: 0.5), .init(id: 2, x: 0.5 + spread, y: 0.5)]
    }

    func testTheArbiterReportsPendingThenThePinchUntilTheFingersLift() {
        var arbiter = TrackpadGestureArbiter(configuration: .init(pinch: true))
        XCTAssertNil(arbiter.claim(device: 1))
        _ = arbiter.process(device: 1, contacts: [], timestamp: 0)
        XCTAssertNil(arbiter.claim(device: 1), "no fingers: no session")
        _ = arbiter.process(device: 1, contacts: two(0.1), timestamp: 0.01)
        XCTAssertEqual(arbiter.claim(device: 1), .pending)
        var fired: [TrackpadGestureEvent] = []
        for step in 1...10 { fired += arbiter.process(device: 1, contacts: two(0.1 + Double(step) * 0.01), timestamp: 0.01 + Double(step) * 0.01) }
        XCTAssertEqual(fired, [.pinch(.open, fingers: 2)])
        XCTAssertEqual(arbiter.claim(device: 1), .pinch, "still the pinch's touch after it fired")
        _ = arbiter.process(device: 1, contacts: [], timestamp: 0.2)
        XCTAssertNil(arbiter.claim(device: 1))
    }

    func testASilencedTouchRunsNoGestureOfThatKindAndTheNextTouchDoes() {
        var arbiter = TrackpadGestureArbiter(configuration: .init(rotation: true, pinch: true))
        arbiter.silence(.pinch, device: 1)
        XCTAssertNil(arbiter.claim(device: 1), "no touch yet: nothing to silence")
        _ = arbiter.process(device: 1, contacts: [], timestamp: 0)
        func pinch(from start: Double) -> [TrackpadGestureEvent] {
            var fired: [TrackpadGestureEvent] = []
            for step in 0...10 { fired += arbiter.process(device: 1, contacts: two(0.1 + Double(step) * 0.01), timestamp: start + Double(step) * 0.01) }
            return fired
        }
        _ = arbiter.process(device: 1, contacts: two(0.1), timestamp: 0.001)
        arbiter.silence(.pinch, device: 1)
        XCTAssertEqual(pinch(from: 0.01), [], "the motion went to macOS")
        XCTAssertEqual(arbiter.claim(device: 1), .pinch, "still read as a pinch, so its system sequence stays decided")
        _ = arbiter.process(device: 1, contacts: [], timestamp: 0.2)
        XCTAssertEqual(pinch(from: 0.3), [.pinch(.open, fingers: 2)], "a new touch is not silenced")
    }

    func testSilencingOneKindLeavesTheOthers() {
        var arbiter = TrackpadGestureArbiter(configuration: .init(rotation: true, pinch: true))
        _ = arbiter.process(device: 1, contacts: [], timestamp: 0)
        let radius = 0.2, aspect = TrackpadGestureArbiter.Configuration.defaultAspect
        var fired: [TrackpadGestureEvent] = []
        for step in 0...10 {
            let angle = -70 * Double(step) / 10 * .pi / 180
            let contacts = [0.0, .pi].enumerated().map { index, offset in
                SwitcherGestureContact(id: Int32(index + 1), x: 0.5 + radius * cos(angle + offset) / aspect, y: 0.5 + radius * sin(angle + offset))
            }
            fired += arbiter.process(device: 1, contacts: contacts, timestamp: Double(step + 1) * 0.02)
            if step == 0 { arbiter.silence(.pinch, device: 1) }
        }
        XCTAssertFalse(fired.isEmpty)
        XCTAssertTrue(fired.allSatisfy { if case .rotation = $0 { true } else { false } })
    }

    func testAScrollIsNotOurs() {
        var arbiter = TrackpadGestureArbiter(configuration: .init(pinch: true))
        _ = arbiter.process(device: 1, contacts: [], timestamp: 0)
        for step in 0...10 {
            let y = 0.3 + Double(step) * 0.03
            _ = arbiter.process(device: 1, contacts: [.init(id: 1, x: 0.4, y: y), .init(id: 2, x: 0.6, y: y)], timestamp: Double(step) * 0.01)
        }
        XCTAssertEqual(arbiter.claim(device: 1), .other)
    }

    func testTheBoardKeepsTheClaimOfFreshTouchesOnly() {
        var board = TrackpadFingerBoard()
        board.record(device: 1, fingers: 2, claim: .pinch, at: 1)
        board.record(device: 2, fingers: 4, at: 1.05)
        XCTAssertEqual(board.touches(at: 1.06).sorted { $0.fingers < $1.fingers }, [.init(device: 1, fingers: 2, claim: .pinch), .init(device: 2, fingers: 4, claim: nil)])
        XCTAssertEqual(board.touches(at: 1.12), [.init(device: 2, fingers: 4, claim: nil)], "the first touch went stale")
        XCTAssertEqual(board.touches(at: 2), [])
    }
}
