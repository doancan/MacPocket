import XCTest
@testable import MacPocketCore
import MacPocketTestSupport

final class TrackpadTapRecognizerTests: XCTestCase {
    private func fingers(_ count: Int, x: Double = 0.4, y: Double = 0.5, firstID: Int32 = 1) -> [SwitcherGestureContact] {
        (0..<count).map { .init(id: firstID + Int32($0), x: x + Double($0) * 0.05, y: y) }
    }
    /// An armed recognizer: the first frame after configuration must be all fingers up.
    private func armed() -> TrackpadTapRecognizer {
        var recognizer = TrackpadTapRecognizer()
        XCTAssertNil(recognizer.process(device: 1, contacts: [], timestamp: 0))
        return recognizer
    }
    private func tap(_ recognizer: inout TrackpadTapRecognizer, count: Int, at start: Double = 1, duration: Double = 0.1,
                     drift: Double = 0) -> TrackpadTapGesture? {
        var results: [TrackpadTapGesture] = []
        for frame in [recognizer.process(device: 1, contacts: fingers(count), timestamp: start),
                      recognizer.process(device: 1, contacts: fingers(count, x: 0.4 + drift), timestamp: start + duration / 2),
                      recognizer.process(device: 1, contacts: [], timestamp: start + duration)] {
            if let frame { results.append(frame) }
        }
        XCTAssertLessThanOrEqual(results.count, 1, "a tap fires at most once")
        return results.first
    }

    func testThreeAndFourFingerTapsFireOnceOnLift() {
        var recognizer = armed()
        XCTAssertEqual(tap(&recognizer, count: 3), .threeFingerTap)
        XCTAssertEqual(tap(&recognizer, count: 4, at: 2), .fourFingerTap)
    }

    func testOtherFingerCountsNeverFire() {
        var recognizer = armed()
        for (index, count) in [1, 2, 5].enumerated() { XCTAssertNil(tap(&recognizer, count: count, at: Double(index + 1)), "\(count)") }
    }

    func testMovementMakesItASwipeNotATap() {
        var recognizer = armed()
        XCTAssertNil(tap(&recognizer, count: 3, drift: TrackpadTapRecognizer.movementThreshold * 1.5))
        XCTAssertEqual(tap(&recognizer, count: 3, at: 2, drift: TrackpadTapRecognizer.movementThreshold * 0.5), .threeFingerTap,
                       "finger jitter stays a tap")
    }

    func testHoldingTooLongIsNotATap() {
        var recognizer = armed()
        XCTAssertNil(tap(&recognizer, count: 3, duration: TrackpadTapRecognizer.maximumDuration + 0.05))
        XCTAssertEqual(tap(&recognizer, count: 3, at: 3, duration: TrackpadTapRecognizer.maximumDuration - 0.05), .threeFingerTap)
    }

    func testStaggeredLandingCountsTheMostFingers() {
        var recognizer = armed()
        XCTAssertNil(recognizer.process(device: 1, contacts: fingers(1), timestamp: 1))
        XCTAssertNil(recognizer.process(device: 1, contacts: fingers(2), timestamp: 1.02))
        XCTAssertNil(recognizer.process(device: 1, contacts: fingers(3), timestamp: 1.04))
        XCTAssertNil(recognizer.process(device: 1, contacts: Array(fingers(3).dropFirst()), timestamp: 1.1), "lift order does not matter")
        XCTAssertEqual(recognizer.process(device: 1, contacts: [], timestamp: 1.12), .threeFingerTap)
    }

    func testAFifthFingerCancelsTheTap() {
        var recognizer = armed()
        _ = recognizer.process(device: 1, contacts: fingers(4), timestamp: 1)
        _ = recognizer.process(device: 1, contacts: fingers(5), timestamp: 1.05)
        XCTAssertNil(recognizer.process(device: 1, contacts: fingers(4), timestamp: 1.08))
        XCTAssertNil(recognizer.process(device: 1, contacts: [], timestamp: 1.1))
    }

    func testFingersAlreadyDownAtStartAreIgnoredUntilAllLift() {
        var recognizer = TrackpadTapRecognizer()
        XCTAssertNil(recognizer.process(device: 1, contacts: fingers(3), timestamp: 1))
        XCTAssertNil(recognizer.process(device: 1, contacts: [], timestamp: 1.05), "a gesture that began before we listened never fires")
        XCTAssertEqual(tap(&recognizer, count: 3, at: 2), .threeFingerTap)
    }

    func testUndecodableFrameCancelsAndRequiresALift() {
        var recognizer = armed()
        _ = recognizer.process(device: 1, contacts: fingers(3), timestamp: 1)
        XCTAssertNil(recognizer.process(device: 1, contacts: nil, timestamp: 1.02))
        XCTAssertNil(recognizer.process(device: 1, contacts: fingers(3), timestamp: 1.04))
        XCTAssertNil(recognizer.process(device: 1, contacts: [], timestamp: 1.06))
        XCTAssertEqual(tap(&recognizer, count: 3, at: 2), .threeFingerTap)
    }

    func testInvalidCoordinatesAndTimestampsCancel() {
        var recognizer = armed()
        _ = recognizer.process(device: 1, contacts: fingers(3), timestamp: 1)
        XCTAssertNil(recognizer.process(device: 1, contacts: [.init(id: 1, x: .nan, y: 0.5), .init(id: 2, x: 0.5, y: 0.5), .init(id: 3, x: 0.6, y: 0.5)], timestamp: 1.02))
        XCTAssertNil(recognizer.process(device: 1, contacts: [], timestamp: 1.04))

        recognizer = armed()
        _ = recognizer.process(device: 1, contacts: fingers(3), timestamp: 5)
        XCTAssertNil(recognizer.process(device: 1, contacts: fingers(3), timestamp: 4), "time going backwards")
        XCTAssertNil(recognizer.process(device: 1, contacts: [], timestamp: 5.1))

        recognizer = armed()
        _ = recognizer.process(device: 1, contacts: fingers(3, x: 1.5), timestamp: 1)
        XCTAssertNil(recognizer.process(device: 1, contacts: [], timestamp: 1.05), "out-of-range coordinates")
    }

    func testTwoQuickTapsAreTwoTaps() {
        var recognizer = armed()
        XCTAssertEqual(tap(&recognizer, count: 3, at: 1, duration: 0.08), .threeFingerTap)
        XCTAssertEqual(tap(&recognizer, count: 3, at: 1.1, duration: 0.08), .threeFingerTap)
    }

    func testDevicesAreIndependent() {
        var recognizer = armed()
        XCTAssertNil(recognizer.process(device: 2, contacts: fingers(3), timestamp: 1), "a second trackpad must arm on its own")
        XCTAssertNil(recognizer.process(device: 2, contacts: [], timestamp: 1.05))
        _ = recognizer.process(device: 1, contacts: fingers(3), timestamp: 2)
        _ = recognizer.process(device: 2, contacts: fingers(4), timestamp: 2.01)
        XCTAssertEqual(recognizer.process(device: 2, contacts: [], timestamp: 2.05), .fourFingerTap)
        XCTAssertEqual(recognizer.process(device: 1, contacts: [], timestamp: 2.06), .threeFingerTap)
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
