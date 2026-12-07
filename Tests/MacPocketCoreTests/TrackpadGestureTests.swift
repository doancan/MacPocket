import XCTest
@testable import MacPocketCore
import MacPocketTestSupport

/// The tap rules of the arbiter. Every test runs once with only taps enabled (what the Trackpad module uses) and
/// once with every gesture enabled, which proves the other gestures never interfere with a tap.
final class TrackpadGestureArbiterTapTests: XCTestCase {
    private typealias Arbiter = TrackpadGestureArbiter
    private let configurations: [Arbiter.Configuration] = [
        .tapsOnly,
        .init(taps: true, rotation: true, pinch: true, swipe: true, pinchFingers: 2),
        .init(taps: true, rotation: true, pinch: true, swipe: true, pinchFingers: 3),
    ]

    private func fingers(_ count: Int, x: Double = 0.4, y: Double = 0.5, firstID: Int32 = 1) -> [SwitcherGestureContact] {
        (0..<count).map { .init(id: firstID + Int32($0), x: x + Double($0) * 0.05, y: y) }
    }
    /// An armed arbiter: the first frame after configuration must be all fingers up.
    private func armed(_ configuration: Arbiter.Configuration) -> Arbiter {
        var arbiter = Arbiter(configuration: configuration)
        XCTAssertEqual(arbiter.process(device: 1, contacts: [], timestamp: 0), [])
        return arbiter
    }
    private func tapGesture(_ events: [TrackpadGestureEvent], file: StaticString = #filePath, line: UInt = #line) -> TrackpadTapGesture? {
        XCTAssertLessThanOrEqual(events.count, 1, "a tap fires at most once", file: file, line: line)
        guard let event = events.first else { return nil }
        guard case .tap(let gesture, _) = event else {
            XCTFail("unexpected \(event)", file: file, line: line)
            return nil
        }
        return gesture
    }
    private func process(_ arbiter: inout Arbiter, device: UInt64 = 1, _ contacts: [SwitcherGestureContact]?, at timestamp: Double,
                         file: StaticString = #filePath, line: UInt = #line) -> TrackpadTapGesture? {
        tapGesture(arbiter.process(device: device, contacts: contacts, timestamp: timestamp), file: file, line: line)
    }
    private func tap(_ arbiter: inout Arbiter, count: Int, at start: Double = 1, duration: Double = 0.1,
                     drift: Double = 0, file: StaticString = #filePath, line: UInt = #line) -> TrackpadTapGesture? {
        let events = arbiter.process(device: 1, contacts: fingers(count), timestamp: start)
            + arbiter.process(device: 1, contacts: fingers(count, x: 0.4 + drift), timestamp: start + duration / 2)
            + arbiter.process(device: 1, contacts: [], timestamp: start + duration)
        return tapGesture(events, file: file, line: line)
    }

    func testThreeAndFourFingerTapsFireOnceOnLift() {
        for configuration in configurations {
            var arbiter = armed(configuration)
            XCTAssertEqual(tap(&arbiter, count: 3), .threeFingerTap)
            XCTAssertEqual(tap(&arbiter, count: 4, at: 2), .fourFingerTap)
        }
    }

    func testOtherFingerCountsNeverFire() {
        for configuration in configurations {
            var arbiter = armed(configuration)
            for (index, count) in [1, 2, 5].enumerated() { XCTAssertNil(tap(&arbiter, count: count, at: Double(index + 1)), "\(count)") }
        }
    }

    func testMovementMakesItASwipeNotATap() {
        for configuration in configurations {
            var arbiter = armed(configuration)
            XCTAssertNil(tap(&arbiter, count: 3, drift: Arbiter.tapMovementThreshold * 1.5))
            XCTAssertEqual(tap(&arbiter, count: 3, at: 2, drift: Arbiter.tapMovementThreshold * 0.5), .threeFingerTap,
                           "finger jitter stays a tap")
        }
    }

    func testHoldingTooLongIsNotATap() {
        for configuration in configurations {
            var arbiter = armed(configuration)
            XCTAssertNil(tap(&arbiter, count: 3, duration: Arbiter.maximumTapDuration + 0.05))
            XCTAssertEqual(tap(&arbiter, count: 3, at: 3, duration: Arbiter.maximumTapDuration - 0.05), .threeFingerTap)
        }
    }

    func testStaggeredLandingCountsTheMostFingers() {
        for configuration in configurations {
            var arbiter = armed(configuration)
            XCTAssertNil(process(&arbiter, fingers(1), at: 1))
            XCTAssertNil(process(&arbiter, fingers(2), at: 1.02))
            XCTAssertNil(process(&arbiter, fingers(3), at: 1.04))
            XCTAssertNil(process(&arbiter, Array(fingers(3).dropFirst()), at: 1.1), "lift order does not matter")
            XCTAssertEqual(process(&arbiter, [], at: 1.12), .threeFingerTap)
        }
    }

    func testAFifthFingerCancelsTheTap() {
        for configuration in configurations {
            var arbiter = armed(configuration)
            _ = arbiter.process(device: 1, contacts: fingers(4), timestamp: 1)
            _ = arbiter.process(device: 1, contacts: fingers(5), timestamp: 1.05)
            XCTAssertNil(process(&arbiter, fingers(4), at: 1.08))
            XCTAssertNil(process(&arbiter, [], at: 1.1))
        }
    }

    func testFingersAlreadyDownAtStartAreIgnoredUntilAllLift() {
        for configuration in configurations {
            var arbiter = Arbiter(configuration: configuration)
            XCTAssertNil(process(&arbiter, fingers(3), at: 1))
            XCTAssertNil(process(&arbiter, [], at: 1.05), "a gesture that began before we listened never fires")
            XCTAssertEqual(tap(&arbiter, count: 3, at: 2), .threeFingerTap)
        }
    }

    func testUndecodableFrameCancelsAndRequiresALift() {
        for configuration in configurations {
            var arbiter = armed(configuration)
            _ = arbiter.process(device: 1, contacts: fingers(3), timestamp: 1)
            XCTAssertNil(process(&arbiter, nil, at: 1.02))
            XCTAssertNil(process(&arbiter, fingers(3), at: 1.04))
            XCTAssertNil(process(&arbiter, [], at: 1.06))
            XCTAssertEqual(tap(&arbiter, count: 3, at: 2), .threeFingerTap)
        }
    }

    func testInvalidCoordinatesAndTimestampsCancel() {
        for configuration in configurations {
            var arbiter = armed(configuration)
            _ = arbiter.process(device: 1, contacts: fingers(3), timestamp: 1)
            XCTAssertNil(process(&arbiter, [.init(id: 1, x: .nan, y: 0.5), .init(id: 2, x: 0.5, y: 0.5), .init(id: 3, x: 0.6, y: 0.5)], at: 1.02))
            XCTAssertNil(process(&arbiter, [], at: 1.04))

            arbiter = armed(configuration)
            _ = arbiter.process(device: 1, contacts: fingers(3), timestamp: 5)
            XCTAssertNil(process(&arbiter, fingers(3), at: 4), "time going backwards")
            XCTAssertNil(process(&arbiter, [], at: 5.1))

            arbiter = armed(configuration)
            _ = arbiter.process(device: 1, contacts: fingers(3, x: 1.5), timestamp: 1)
            XCTAssertNil(process(&arbiter, [], at: 1.05), "out-of-range coordinates")
        }
    }

    func testTwoQuickTapsAreTwoTaps() {
        for configuration in configurations {
            var arbiter = armed(configuration)
            XCTAssertEqual(tap(&arbiter, count: 3, at: 1, duration: 0.08), .threeFingerTap)
            XCTAssertEqual(tap(&arbiter, count: 3, at: 1.1, duration: 0.08), .threeFingerTap)
        }
    }

    func testDevicesAreIndependent() {
        for configuration in configurations {
            var arbiter = armed(configuration)
            XCTAssertNil(process(&arbiter, device: 2, fingers(3), at: 1), "a second trackpad must arm on its own")
            XCTAssertNil(process(&arbiter, device: 2, [], at: 1.05))
            _ = arbiter.process(device: 1, contacts: fingers(3), timestamp: 2)
            _ = arbiter.process(device: 2, contacts: fingers(4), timestamp: 2.01)
            XCTAssertEqual(process(&arbiter, device: 2, [], at: 2.05), .fourFingerTap)
            XCTAssertEqual(process(&arbiter, device: 1, [], at: 2.06), .threeFingerTap)
        }
    }

    func testATapReportsTheHalfItLandedOn() {
        var arbiter = armed(.tapsOnly)
        func tapEvent(count: Int, x: Double, at start: Double) -> [TrackpadGestureEvent] {
            arbiter.process(device: 1, contacts: fingers(count, x: x), timestamp: start)
                + arbiter.process(device: 1, contacts: [], timestamp: start + 0.1)
        }
        XCTAssertEqual(tapEvent(count: 4, x: 0.1, at: 1), [.tap(.fourFingerTap, half: .left)])
        XCTAssertEqual(tapEvent(count: 4, x: 0.6, at: 2), [.tap(.fourFingerTap, half: .right)])
        let middle: [SwitcherGestureContact] = [0.25, 0.375, 0.625, 0.75].enumerated().map { .init(id: Int32($0 + 1), x: $1, y: 0.5) }
        XCTAssertEqual(arbiter.process(device: 1, contacts: middle, timestamp: 3) + arbiter.process(device: 1, contacts: [], timestamp: 3.1),
                       [.tap(.fourFingerTap, half: .right)], "a centroid exactly in the middle is the right half")
        XCTAssertEqual(tapEvent(count: 3, x: 0.1, at: 4), [.tap(.threeFingerTap, half: .left)])
    }

    func testTapsOffNeverTap() {
        var arbiter = armed(.init(rotation: true, pinch: true, swipe: true))
        XCTAssertNil(tap(&arbiter, count: 3))
        XCTAssertNil(tap(&arbiter, count: 4, at: 2))
    }
}

final class TrackpadGestureSettingsTests: XCTestCase {
    func testDefaultsAreOffWithThreeFingerTapAsMiddleClick() {
        let settings = TrackpadGestureSettings()
        XCTAssertFalse(settings.enabled)
        XCTAssertEqual(settings.binding(for: .threeFingerTap).action, .middleClick)
        XCTAssertEqual(settings.binding(for: .fourFingerTap).action, .native)
        XCTAssertEqual(TrackpadTapGesture.allCases.map(\.rawValue), ["threeFingerTap", "fourFingerTap"])
    }

    func testRoundTripAndCorruptData() {
        let defaults = temporaryDefaults()
        var settings = TrackpadGestureSettings()
        settings.enabled = true
        settings.set(.init(.missionControl), for: .fourFingerTap)
        settings.save(to: defaults)
        XCTAssertEqual(TrackpadGestureSettings.load(from: defaults), settings)
        defaults.set(Data(#"{"enabled":true,"bindings":{"fourFingerTap":{"action":"warp"},"sixFingerTap":{"action":"copy"}}}"#.utf8),
                     forKey: TrackpadGestureSettings.storageKey)
        let loaded = TrackpadGestureSettings.load(from: defaults)
        XCTAssertTrue(loaded.enabled)
        XCTAssertEqual(loaded.binding(for: .fourFingerTap).action, .native, "an unknown action does nothing")
        XCTAssertNil(loaded.bindings["sixFingerTap"])
        defaults.set(Data("bad".utf8), forKey: TrackpadGestureSettings.storageKey)
        XCTAssertEqual(TrackpadGestureSettings.load(from: defaults), TrackpadGestureSettings())
    }

    func testABlobStoredByTheCurrentReleaseKeepsItsBindings() {
        let defaults = temporaryDefaults()
        // Written by 1.3.4 (JSONEncoder of TrackpadGestureSettings): the format must keep loading.
        let stored = #"{"enabled":true,"bindings":{"threeFingerTap":{"action":"shortcut","shortcut":{"keyCode":8,"modifiers":5}},"fourFingerTap":{"action":"missionControl"}}}"#
        defaults.set(Data(stored.utf8), forKey: TrackpadGestureSettings.storageKey)
        let loaded = TrackpadGestureSettings.load(from: defaults)
        XCTAssertTrue(loaded.enabled)
        XCTAssertEqual(loaded.binding(for: .threeFingerTap), .init(.shortcut, shortcut: .init(keyCode: 8, modifiers: [.command, .control])))
        XCTAssertEqual(loaded.binding(for: .fourFingerTap), .init(.missionControl))
    }

    func testSystemThreeFingerTapConflictIsAWarningForThatGestureOnly() {
        var settings = TrackpadGestureSettings()
        let lookUp: [[String: Any]] = [["TrackpadThreeFingerTapGesture": 2], ["TrackpadThreeFingerTapGesture": 0]]
        XCTAssertEqual(TrackpadSystemGestures.conflicts(with: settings, preferences: lookUp), [.threeFingerTap])
        XCTAssertEqual(TrackpadSystemGestures.conflicts(with: settings, preferences: [["TrackpadThreeFingerTapGesture": 0], [:]]), [])
        settings.set(.init(.native), for: .threeFingerTap)
        XCTAssertEqual(TrackpadSystemGestures.conflicts(with: settings, preferences: lookUp), [], "no conflict when we do nothing")
        XCTAssertEqual(TrackpadSystemGestures.conflicts(with: settings, preferences: [["TrackpadThreeFingerTapGesture": "garbage"]]), [])
    }
}
