import XCTest
@testable import MacPocketCore

/// Rotation, pinch, swipe and how the arbiter tells them apart. Hands are described in physical units (x grows
/// to `aspect`, y to 1, as on a trackpad 1.6 times wider than tall) and turned into the stream's normalized frames.
final class TrackpadGestureArbiterTests: XCTestCase {
    private typealias Arbiter = TrackpadGestureArbiter
    private static let aspect = Arbiter.Configuration.defaultAspect
    private static let center = (x: aspect / 2, y: 0.5)
    private let everything = Arbiter.Configuration(taps: true, rotation: true, pinch: true, swipe: true)

    /// Normalized contacts for physical points; ids count up from `firstID` unless given.
    private func frame(_ points: [(x: Double, y: Double)], ids: [Int32]? = nil, firstID: Int32 = 1) -> [SwitcherGestureContact] {
        points.enumerated().map { index, point in
            .init(id: ids?[index] ?? firstID + Int32(index), x: point.x / Self.aspect, y: point.y)
        }
    }
    /// Fingers evenly spread on a circle around `center`; two fingers sit on opposite ends of a diameter.
    private func circle(_ count: Int, radius: Double, degrees: Double, center: (x: Double, y: Double) = center,
                        ids: [Int32]? = nil) -> [SwitcherGestureContact] {
        frame((0..<count).map { index in
            let angle = (degrees + 360 * Double(index) / Double(count)) * .pi / 180
            return (center.x + radius * cos(angle), center.y + radius * sin(angle))
        }, ids: ids)
    }
    private func armed(_ configuration: Arbiter.Configuration, devices: [UInt64] = [1]) -> Arbiter {
        var arbiter = Arbiter(configuration: configuration)
        for device in devices { XCTAssertEqual(arbiter.process(device: device, contacts: [], timestamp: 0), []) }
        return arbiter
    }
    /// Feeds `steps + 1` frames from progress 0 to 1, 10 ms apart, and returns every event.
    private func drive(_ arbiter: inout Arbiter, device: UInt64 = 1, from start: Double, steps: Int = 20,
                       _ hand: (Double) -> [SwitcherGestureContact]) -> [TrackpadGestureEvent] {
        (0...steps).flatMap { step in
            let progress = Double(step) / Double(steps)
            return arbiter.process(device: device, contacts: hand(progress), timestamp: start + progress * Double(steps) * 0.01)
        }
    }
    private func lift(_ arbiter: inout Arbiter, device: UInt64 = 1, at timestamp: Double) -> [TrackpadGestureEvent] {
        arbiter.process(device: device, contacts: [], timestamp: timestamp)
    }
    /// Net rotation steps, counter-clockwise positive; fails on any other event.
    private func netSteps(_ events: [TrackpadGestureEvent], file: StaticString = #filePath, line: UInt = #line) -> Int {
        events.reduce(0) { total, event in
            guard case .rotation(let clockwise, let steps) = event else {
                XCTFail("unexpected \(event)", file: file, line: line)
                return total
            }
            XCTAssertGreaterThan(steps, 0, file: file, line: line)
            return total + (clockwise ? -steps : steps)
        }
    }
    private func rotate(_ arbiter: inout Arbiter, device: UInt64 = 1, from start: Double, degrees: ClosedRange<Double>,
                        reversed: Bool = false, radius: Double = 0.25) -> [TrackpadGestureEvent] {
        drive(&arbiter, device: device, from: start) { progress in
            let fraction = reversed ? 1 - progress : progress
            return self.circle(2, radius: radius, degrees: degrees.lowerBound + (degrees.upperBound - degrees.lowerBound) * fraction)
        }
    }

    // MARK: Rotation

    func testRotationStepsInBothDirections() {
        var arbiter = armed(.init(rotation: true))
        let counterClockwise = rotate(&arbiter, from: 1, degrees: 0...95)
        XCTAssertEqual(netSteps(counterClockwise), 3, "95° at 30° a step")
        XCTAssertTrue(counterClockwise.allSatisfy { $0 == .rotation(clockwise: false, steps: 1) }, "\(counterClockwise)")
        XCTAssertEqual(lift(&arbiter, at: 1.5), [])
        XCTAssertEqual(netSteps(rotate(&arbiter, from: 2, degrees: 0...65, reversed: true)), -2)
    }

    func testRotationAcrossTheHalfTurnKeepsCounting() {
        var arbiter = armed(.init(rotation: true))
        XCTAssertEqual(netSteps(drive(&arbiter, from: 1, steps: 40) { self.circle(2, radius: 0.25, degrees: 120 + 310 * $0) }), 10,
                       "the angle wraps at ±180° without a jump")
    }

    func testSingleRotationStepsOncePerSession() {
        var arbiter = armed(.init(rotation: true, continuousRotation: false))
        XCTAssertEqual(rotate(&arbiter, from: 1, degrees: 0...150), [.rotation(clockwise: false, steps: 1)])
        _ = lift(&arbiter, at: 1.5)
        XCTAssertEqual(rotate(&arbiter, from: 2, degrees: 0...150, reversed: true), [.rotation(clockwise: true, steps: 1)],
                       "the next session steps again")
    }

    func testStepSizeIsConfigurableAndClamped() {
        var arbiter = armed(.init(rotation: true, degreesPerStep: 45))
        XCTAssertEqual(netSteps(rotate(&arbiter, from: 1, degrees: 0...100)), 2)
        XCTAssertEqual(Arbiter.Configuration(degreesPerStep: 5).degreesPerStep, 15)
        XCTAssertEqual(Arbiter.Configuration(degreesPerStep: 100).degreesPerStep, 45)
        XCTAssertEqual(Arbiter.Configuration(degreesPerStep: .nan).degreesPerStep, 30)
        XCTAssertEqual(Arbiter.Configuration(pinchFingers: 5).pinchFingers, 2)
        XCTAssertEqual(Arbiter.Configuration(aspect: 0).aspect, 1)
        XCTAssertEqual(Arbiter.Configuration(aspect: .infinity).aspect, Arbiter.Configuration.defaultAspect)
    }

    func testReversingNeedsAFullStepBack() {
        var arbiter = armed(.init(rotation: true))
        let turns: [Double] = [0, 10, 20, 30, 40, 30, 20, 15, 5, -5]
        let events = turns.enumerated().map { index, degrees in
            arbiter.process(device: 1, contacts: circle(2, radius: 0.25, degrees: degrees), timestamp: 1 + Double(index) * 0.01)
        }
        XCTAssertEqual(netSteps(events[0...7].flatMap { $0 }), 1, "backing off 25° after one step is not a step")
        XCTAssertEqual(events[9], [.rotation(clockwise: true, steps: 1)], "35° back from the last step is one")
    }

    func testRotationIsMeasuredOnThePhysicalSurface() {
        // 50° on the surface looks like about 62° in normalized coordinates, a trackpad being wider than tall.
        let frames = (0...20).map { circle(2, radius: 0.25, degrees: 50 * Double($0) / 20) }
        for (aspect, expected) in [(Self.aspect, 1), (1.0, 2)] {
            var arbiter = armed(.init(rotation: true, aspect: aspect))
            let events = frames.enumerated().flatMap { arbiter.process(device: 1, contacts: $1, timestamp: 1 + Double($0) * 0.01) }
            XCTAssertEqual(netSteps(events), expected, "aspect \(aspect)")
        }
    }

    func testAQuarterTurnFromWideToTallIsARotationNotASpread() {
        // Horizontal to vertical (and a little beyond) keeps the physical distance, though in normalized units it grows 1.6 times.
        var arbiter = armed(everything)
        XCTAssertEqual(netSteps(rotate(&arbiter, from: 1, degrees: 0...95, radius: 0.3)), 3)
    }

    // MARK: Pinch

    func testSpreadFiresOnceWhenTheRatioIsCrossedNotOnLift() {
        var arbiter = armed(.init(pinch: true))
        let start = 0.3
        XCTAssertEqual(arbiter.process(device: 1, contacts: circle(2, radius: start, degrees: 0), timestamp: 1), [])
        XCTAssertEqual(arbiter.process(device: 1, contacts: circle(2, radius: start * 1.24, degrees: 0), timestamp: 1.05), [],
                       "just below the ratio")
        XCTAssertEqual(arbiter.process(device: 1, contacts: circle(2, radius: start * 1.26, degrees: 0), timestamp: 1.1), [.pinch(.open, fingers: 2)])
        XCTAssertEqual(arbiter.process(device: 1, contacts: circle(2, radius: start * 1.6, degrees: 0), timestamp: 1.15), [])
        XCTAssertEqual(arbiter.process(device: 1, contacts: circle(2, radius: start * 0.5, degrees: 0), timestamp: 1.2), [],
                       "one pinch per session")
        XCTAssertEqual(lift(&arbiter, at: 1.25), [])
    }

    func testPinchInFiresOnceTheRatioIsCrossed() {
        var arbiter = armed(.init(pinch: true))
        let start = 0.3
        XCTAssertEqual(arbiter.process(device: 1, contacts: circle(2, radius: start, degrees: 30), timestamp: 1), [])
        XCTAssertEqual(arbiter.process(device: 1, contacts: circle(2, radius: start * 0.81, degrees: 30), timestamp: 1.05), [])
        XCTAssertEqual(arbiter.process(device: 1, contacts: circle(2, radius: start * 0.79, degrees: 30), timestamp: 1.1), [.pinch(.close, fingers: 2)])
    }

    func testFingersStartingCloseNeedTheMinimumTravelToo() {
        var arbiter = armed(.init(pinch: true))
        XCTAssertEqual(arbiter.process(device: 1, contacts: circle(2, radius: 0.03, degrees: 0), timestamp: 1), [])
        XCTAssertEqual(arbiter.process(device: 1, contacts: circle(2, radius: 0.07, degrees: 0), timestamp: 1.05), [],
                       "more than twice as far apart, but each finger moved only 0.04")
        XCTAssertEqual(arbiter.process(device: 1, contacts: circle(2, radius: 0.09, degrees: 0), timestamp: 1.1), [.pinch(.open, fingers: 2)])
    }

    func testThreeFingerPinch() {
        var arbiter = armed(.init(pinch: true, pinchFingers: 3))
        XCTAssertEqual(drive(&arbiter, from: 1) { self.circle(3, radius: 0.3 - 0.15 * $0, degrees: 90) }, [.pinch(.close, fingers: 3)])
        _ = lift(&arbiter, at: 1.5)
        XCTAssertEqual(drive(&arbiter, from: 2) { self.circle(3, radius: 0.2 + 0.15 * $0, degrees: 90) }, [.pinch(.open, fingers: 3)])
        _ = lift(&arbiter, at: 2.5)
        XCTAssertEqual(drive(&arbiter, from: 3) { self.circle(2, radius: 0.2 + 0.15 * $0, degrees: 0) }, [], "two fingers are not this pinch")
    }

    func testTwoFingerPinchIgnoresThreeFingers() {
        var arbiter = armed(.init(pinch: true, pinchFingers: 2))
        XCTAssertEqual(drive(&arbiter, from: 1) { self.circle(3, radius: 0.2 + 0.15 * $0, degrees: 90) }, [])
    }

    // MARK: Swipe

    private func row(_ count: Int = 4, x: Double, y: Double = 0.5) -> [SwitcherGestureContact] {
        frame((0..<count).map { (x + Double($0) * 0.1, y) })
    }

    func testFourFingerSwipeFiresOnceEachWay() {
        var arbiter = armed(.init(swipe: true))
        let right = drive(&arbiter, from: 1) { self.row(x: 0.4 + 0.3 * $0) }
        XCTAssertEqual(right, [.swipe(.right)])
        XCTAssertEqual(lift(&arbiter, at: 1.5), [])
        XCTAssertEqual(drive(&arbiter, from: 2) { self.row(x: 0.7 - 0.3 * $0, y: 0.5 + 0.05 * $0) }, [.swipe(.left)],
                       "a little vertical drift is still horizontal")
    }

    func testSwipeFiresAtTheTravelThreshold() {
        var arbiter = armed(.init(swipe: true))
        XCTAssertEqual(arbiter.process(device: 1, contacts: row(x: 0.4), timestamp: 1), [])
        XCTAssertEqual(arbiter.process(device: 1, contacts: row(x: 0.4 + Arbiter.swipeTravel * 0.95), timestamp: 1.05), [])
        XCTAssertEqual(arbiter.process(device: 1, contacts: row(x: 0.4 + Arbiter.swipeTravel * 1.05), timestamp: 1.1), [.swipe(.right)])
    }

    func testVerticalOrOtherFingerCountsAreNotSwipes() {
        var arbiter = armed(everything)
        XCTAssertEqual(drive(&arbiter, from: 1) { self.row(x: 0.4, y: 0.2 + 0.4 * $0) }, [], "vertical")
        _ = lift(&arbiter, at: 1.5)
        XCTAssertEqual(drive(&arbiter, from: 2) { self.row(3, x: 0.4 + 0.3 * $0) }, [], "three fingers")
        _ = lift(&arbiter, at: 2.5)
        XCTAssertEqual(drive(&arbiter, from: 3) { self.row(x: 0.4 + 0.3 * $0) }, [.swipe(.right)])
    }

    func testTheSwipeAxisIsJudgedWhileTravelling() {
        var arbiter = armed(.init(swipe: true))
        // A slightly diagonal start that then runs sideways is a swipe.
        let diagonalStart = drive(&arbiter, from: 1) { progress in
            progress < 0.2 ? self.row(x: 0.4 + 0.25 * progress, y: 0.5 + 0.15 * progress)
                : self.row(x: 0.4 + 0.3 * progress, y: 0.53 + 0.01 * progress)
        }
        XCTAssertEqual(diagonalStart, [.swipe(.right)])
        _ = lift(&arbiter, at: 1.5)
        // Sideways first, then mostly up while still creeping sideways past the travel: not a swipe.
        let turnsVertical = drive(&arbiter, from: 2) { progress in
            progress < 0.2 ? self.row(x: 0.4 + 0.3 * progress, y: 0.2)
                : self.row(x: 0.46 + 0.125 * (progress - 0.2), y: 0.2 + 0.5 * (progress - 0.2))
        }
        XCTAssertEqual(turnsVertical, [])
    }

    func testAShrinkingFourFingerHandThatDriftsIsNoSwipe() {
        var arbiter = armed(.init(swipe: true))
        XCTAssertEqual(drive(&arbiter, from: 1) { self.circle(4, radius: 0.3 - 0.15 * $0, degrees: 45, center: (0.6 + 0.2 * $0, 0.5)) }, [])
    }

    func testASwipeIsNeverAlsoATap() {
        // Less movement than breaks a tap (0.06 / 1.6 < 0.04 normalized) but a clear start of a swipe.
        let hand: (Double) -> [SwitcherGestureContact] = { self.row(x: 0.4 + 0.06 * $0) }
        var swipeOn = armed(.init(taps: true, swipe: true))
        XCTAssertEqual(drive(&swipeOn, from: 1, steps: 4, hand) + lift(&swipeOn, at: 1.08), [])
        var tapsOnly = armed(.tapsOnly)
        XCTAssertEqual(drive(&tapsOnly, from: 1, steps: 4, hand) + lift(&tapsOnly, at: 1.08), [.tap(.fourFingerTap, half: .left)],
                       "without swipes the same touch stays a tap")
        var fast = armed(.init(taps: true, swipe: true))
        XCTAssertEqual(drive(&fast, from: 1, steps: 4) { self.row(x: 0.4 + 0.3 * $0) } + lift(&fast, at: 1.08), [.swipe(.right)])
    }

    // MARK: Disambiguation

    func testTwoFingerScrollNeverRotatesOrPinches() {
        var arbiter = armed(everything)
        // Scrolling down with a slight twist and spread, as real fingers do.
        let scroll = drive(&arbiter, from: 1, steps: 30) { progress in
            self.circle(2, radius: 0.2 * (1 + 0.1 * progress), degrees: 10 * progress, center: (Self.center.x, 0.8 - 0.5 * progress))
        }
        XCTAssertEqual(scroll, [])
        XCTAssertEqual(drive(&arbiter, from: 2) { self.circle(2, radius: 0.2 + 0.15 * $0, degrees: 10 + 90 * $0, center: (Self.center.x, 0.3)) }, [],
                       "a scroll stays a scroll until all fingers lift")
        _ = lift(&arbiter, at: 2.5)
        XCTAssertEqual(netSteps(rotate(&arbiter, from: 3, degrees: 0...70)), 2)
    }

    func testARotationNeverPinches() {
        var arbiter = armed(everything)
        let events = drive(&arbiter, from: 1) { self.circle(2, radius: 0.25 + 0.15 * $0, degrees: 125 * $0) }
        XCTAssertEqual(netSteps(events), 4, "the spread grew 1.6 times, yet only the rotation counts")
    }

    func testAPinchNeverRotates() {
        var arbiter = armed(everything)
        XCTAssertEqual(drive(&arbiter, from: 1) { self.circle(2, radius: 0.25 + 0.15 * $0, degrees: 10 * $0) }, [.pinch(.open, fingers: 2)])
        XCTAssertEqual(drive(&arbiter, from: 2) { self.circle(2, radius: 0.4, degrees: 10 + 80 * $0) }, [], "turning afterwards")
    }

    func testTurningOrSpreadingAroundOneRestingFinger() {
        let pivot = (x: 0.6, y: 0.5)
        var arbiter = armed(everything)
        let turn = drive(&arbiter, from: 1) { progress in
            let angle = 100 * progress * .pi / 180
            return self.frame([pivot, (pivot.x + 0.4 * cos(angle), pivot.y + 0.4 * sin(angle))])
        }
        XCTAssertEqual(netSteps(turn), 3, "the moving finger drags the centroid, but it is a rotation")
        _ = lift(&arbiter, at: 1.5)
        XCTAssertEqual(drive(&arbiter, from: 2) { self.frame([pivot, (pivot.x + 0.3 + 0.2 * $0, pivot.y)]) }, [.pinch(.open, fingers: 2)])
    }

    func testAnAmbiguousMotionIsLeftAlone() {
        var arbiter = armed(everything)
        // Spread and turn grow equally: neither wins, so nothing fires, even when it later turns cleanly.
        let ambiguous = drive(&arbiter, from: 1) { progress in
            let radius = 0.3 + 0.2 * progress, travel = 0.2 * progress
            return self.circle(2, radius: radius, degrees: travel / ((0.3 + radius) / 2) * 180 / .pi)
        }
        XCTAssertEqual(ambiguous, [])
        XCTAssertEqual(drive(&arbiter, from: 2) { self.circle(2, radius: 0.5, degrees: 38 + 90 * $0) }, [])
    }

    func testDisabledGesturesNeitherFireNorCompete() {
        // A pinch with a twist where the turn would win against the spread if rotation were on.
        let twistedPinch: (Double) -> [SwitcherGestureContact] = { self.circle(2, radius: 0.25 + 0.1 * $0, degrees: 30 * $0) }
        var both = armed(everything)
        XCTAssertFalse(drive(&both, from: 1, twistedPinch).contains(.pinch(.open, fingers: 2)), "precondition: not a pinch while rotation competes")
        var pinchOnly = armed(.init(pinch: true))
        XCTAssertEqual(drive(&pinchOnly, from: 1, twistedPinch), [.pinch(.open, fingers: 2)])

        // The mirror case: a rotation with a spread that would win if pinch were on.
        let spreadingTurn: (Double) -> [SwitcherGestureContact] = { self.circle(2, radius: 0.2 + 0.25 * $0, degrees: 35 * $0) }
        var mirror = armed(everything)
        XCTAssertEqual(drive(&mirror, from: 1, spreadingTurn), [.pinch(.open, fingers: 2)], "precondition: pinch wins")
        var rotationOnly = armed(.init(rotation: true))
        XCTAssertEqual(netSteps(drive(&rotationOnly, from: 1, spreadingTurn)), 1)

        var threeFingerPinch = armed(.init(rotation: true, pinch: true, pinchFingers: 3))
        XCTAssertEqual(netSteps(rotate(&threeFingerPinch, from: 1, degrees: 0...70)), 2, "pinch on three fingers leaves two to rotation")
        _ = lift(&threeFingerPinch, at: 1.5)
        XCTAssertEqual(drive(&threeFingerPinch, from: 2) { self.circle(3, radius: 0.2 + 0.15 * $0, degrees: 90) }, [.pinch(.open, fingers: 3)])
    }

    func testAnExtraFingerEndsTheRotationWithoutBecomingAPinch() {
        var arbiter = armed(.init(rotation: true, pinch: true, pinchFingers: 3))
        XCTAssertEqual(netSteps(rotate(&arbiter, from: 1, degrees: 0...40)), 1)
        let third = SwitcherGestureContact(id: 9, x: 0.5, y: 0.9)
        XCTAssertEqual(drive(&arbiter, from: 2) { self.circle(2, radius: 0.25, degrees: 40 + 60 * $0) + [third] }, [])
        XCTAssertEqual(drive(&arbiter, from: 3) { self.circle(3, radius: 0.2 + 0.2 * $0, degrees: 90, ids: [1, 2, 9]) }, [],
                       "a session that rotated never pinches")
        XCTAssertEqual(drive(&arbiter, from: 4) { self.circle(2, radius: 0.25, degrees: 100 + 60 * $0) }, [])
    }

    func testAReplacedOrLiftedFingerEndsTheSessionsGestures() {
        var arbiter = armed(everything)
        XCTAssertEqual(arbiter.process(device: 1, contacts: circle(2, radius: 0.25, degrees: 0), timestamp: 1), [])
        XCTAssertEqual(drive(&arbiter, from: 1.01) { self.circle(2, radius: 0.25, degrees: 90 * $0, ids: [1, 7]) }, [], "finger 2 replaced")
        _ = lift(&arbiter, at: 1.5)

        // Three fingers resting, one lifts, the remaining two turn.
        XCTAssertEqual(arbiter.process(device: 1, contacts: circle(3, radius: 0.25, degrees: 90), timestamp: 2), [])
        XCTAssertEqual(drive(&arbiter, from: 2.01) { self.circle(2, radius: 0.25, degrees: 90 * $0) }, [], "the rest of an uneven lift")
    }

    func testStaggeredLandingStillRecognizes() {
        var arbiter = armed(.init(pinch: true, pinchFingers: 3))
        let landing = circle(3, radius: 0.2, degrees: 90)
        XCTAssertEqual(arbiter.process(device: 1, contacts: [landing[0]], timestamp: 1), [])
        XCTAssertEqual(arbiter.process(device: 1, contacts: Array(landing[0...1]), timestamp: 1.02), [])
        XCTAssertEqual(drive(&arbiter, from: 1.04) { self.circle(3, radius: 0.2 + 0.15 * $0, degrees: 90) }, [.pinch(.open, fingers: 3)])

        var swipe = armed(.init(swipe: true))
        XCTAssertEqual(swipe.process(device: 1, contacts: Array(row(x: 0.4).prefix(3)), timestamp: 1), [])
        XCTAssertEqual(drive(&swipe, from: 1.02) { self.row(x: 0.4 + 0.3 * $0) }, [.swipe(.right)])
    }

    func testFiveFingersAreNeverOurs() {
        var arbiter = armed(everything)
        XCTAssertEqual(drive(&arbiter, from: 1) { self.circle(5, radius: 0.2 + 0.2 * $0, degrees: 90 * $0) }, [])
        XCTAssertEqual(drive(&arbiter, from: 2) { self.row(x: 0.4 + 0.3 * $0) }, [], "dropping back to four fingers")
    }

    func testDevicesAreIndependent() {
        var arbiter = armed(everything, devices: [1, 2])
        var events: [(device: UInt64, events: [TrackpadGestureEvent])] = []
        for step in 0...20 {
            let progress = Double(step) / 20, timestamp = 1 + Double(step) * 0.01
            events.append((1, arbiter.process(device: 1, contacts: circle(2, radius: 0.25, degrees: 70 * progress), timestamp: timestamp)))
            events.append((2, arbiter.process(device: 2, contacts: circle(2, radius: 0.2 + 0.15 * progress, degrees: 0), timestamp: timestamp)))
        }
        XCTAssertEqual(netSteps(events.filter { $0.device == 1 }.flatMap(\.events)), 2)
        XCTAssertEqual(events.filter { $0.device == 2 }.flatMap(\.events), [.pinch(.open, fingers: 2)])
    }

    func testAnUnarmedDeviceAndAnInvalidFrameStayQuietUntilALift() {
        var arbiter = Arbiter(configuration: everything)
        XCTAssertEqual(rotate(&arbiter, from: 1, degrees: 0...95), [], "fingers were down before listening")
        _ = lift(&arbiter, at: 1.5)
        XCTAssertEqual(arbiter.process(device: 1, contacts: circle(2, radius: 0.25, degrees: 0), timestamp: 2), [])
        XCTAssertEqual(arbiter.process(device: 1, contacts: nil, timestamp: 2.01), [])
        XCTAssertEqual(rotate(&arbiter, from: 2.02, degrees: 0...95), [], "an undecodable frame disarms")
        _ = lift(&arbiter, at: 2.5)
        XCTAssertEqual(netSteps(rotate(&arbiter, from: 3, degrees: 0...95)), 3)
    }

    func testFingersAreFollowedByIdentityWhateverTheirOrder() {
        var arbiter = armed(.init(rotation: true))
        let events = drive(&arbiter, from: 1) { progress in
            let fingers = self.circle(2, radius: 0.25, degrees: 95 * progress)
            // The driver may list the same fingers in another order from one frame to the next.
            return Int(progress * 20) % 2 == 0 ? fingers : fingers.reversed()
        }
        XCTAssertEqual(netSteps(events), 3, "the same turn as with a stable order")
    }

    func testARepeatedFingerIdDisarmsUntilALift() {
        var arbiter = armed(everything)
        XCTAssertEqual(arbiter.process(device: 1, contacts: circle(2, radius: 0.25, degrees: 0, ids: [4, 4]), timestamp: 1), [])
        XCTAssertNil(arbiter.claim(device: 1), "an unreadable frame leaves no session")
        XCTAssertEqual(rotate(&arbiter, from: 1.01, degrees: 0...95), [], "disarmed until every finger lifts")
        _ = lift(&arbiter, at: 1.5)
        XCTAssertEqual(netSteps(rotate(&arbiter, from: 2, degrees: 0...95)), 3)
    }
}
