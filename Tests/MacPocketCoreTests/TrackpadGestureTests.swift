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
    private let lookUp: [[String: Any]] = [["TrackpadThreeFingerTapGesture": 2], ["TrackpadThreeFingerTapGesture": 0]]

    func testDefaultsAreOffWithThreeFingerTapAsMiddleClick() {
        let settings = TrackpadGestureSettings()
        XCTAssertFalse(settings.enabled)
        XCTAssertEqual(settings.explicitBinding(for: .threeFingerTap, application: nil)?.action, .middleClick)
        for gesture in TrackpadGesture.allCases where gesture != .threeFingerTap {
            XCTAssertNil(settings.explicitBinding(for: gesture, application: nil), "\(gesture) starts off")
        }
        XCTAssertEqual(settings.binding(for: .threeFingerTap, application: nil).action, .native, "nothing acts while the switch is off")
        XCTAssertNil(settings.arbiterConfiguration())
        XCTAssertEqual(TrackpadTapGesture.allCases.map(\.rawValue), ["threeFingerTap", "fourFingerTap"])
        XCTAssertEqual(TrackpadGesture.allCases.map(\.rawValue),
                       ["threeFingerTap", "fourFingerTap", "rotateClockwise", "rotateCounterClockwise", "pinchClose", "pinchOpen",
                        "swipeLeft", "swipeRight", "fourFingerTapLeftHalf", "fourFingerTapRightHalf", "threeFingerClick"], "persisted keys")
        XCTAssertFalse(settings.convertsClicks(systemThreeFingerDrag: false), "the click starts off")
    }

    func testTurningTheSwitchOnStartsOnlyTheThreeFingerTap() throws {
        var settings = TrackpadGestureSettings()
        settings.enabled = true
        let configuration = try XCTUnwrap(settings.arbiterConfiguration())
        XCTAssertEqual(configuration, .init(taps: true))
        XCTAssertNil(settings.command(for: .rotation(clockwise: true, steps: 1), application: nil))
        XCTAssertNil(settings.command(for: .pinch(.close, fingers: 2), application: nil))
        XCTAssertNil(settings.command(for: .swipe(.right), application: nil))
    }

    func testRoundTripAndCorruptData() {
        let defaults = temporaryDefaults()
        var settings = TrackpadGestureSettings()
        settings.enabled = true
        settings.set(.init(.missionControl), for: .fourFingerTap, application: nil)
        settings.set(.init(.nextTab), for: .rotateClockwise, application: "com.example.editor")
        settings.excludedBundleIDs = ["com.example.game"]
        settings.pinchFingers = 3
        settings.rotationSensitivity = .high
        settings.continuousRotation = false
        settings.sideGesture = .halfTaps
        settings.invertSwipe = true
        settings.save(to: defaults)
        XCTAssertEqual(TrackpadGestureSettings.load(from: defaults), settings)
        defaults.set(Data(#"{"enabled":true,"bindings":{"fourFingerTap":{"action":"warp"},"sixFingerTap":{"action":"copy"}},"rotationSensitivity":"wild","pinchFingers":5}"#.utf8),
                     forKey: TrackpadGestureSettings.storageKey)
        let loaded = TrackpadGestureSettings.load(from: defaults)
        XCTAssertTrue(loaded.enabled)
        XCTAssertEqual(loaded.binding(for: .fourFingerTap, application: nil).action, .native, "an unknown action does nothing")
        XCTAssertNil(loaded.bindings["sixFingerTap"])
        XCTAssertEqual(loaded.rotationSensitivity, .medium, "an unknown sensitivity falls back alone")
        XCTAssertEqual(loaded.pinchFingers, 2)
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
        XCTAssertEqual(loaded.binding(for: .threeFingerTap, application: nil), .init(.shortcut, shortcut: .init(keyCode: 8, modifiers: [.command, .control])))
        XCTAssertEqual(loaded.binding(for: .fourFingerTap, application: nil), .init(.missionControl))
    }

    func testA134BlobWithOnlyTapsNeverStartsTheNewGestures() throws {
        let defaults = temporaryDefaults()
        defaults.set(Data(#"{"enabled":true,"bindings":{"threeFingerTap":{"action":"middleClick"}}}"#.utf8), forKey: TrackpadGestureSettings.storageKey)
        let loaded = TrackpadGestureSettings.load(from: defaults)
        XCTAssertEqual(try XCTUnwrap(loaded.arbiterConfiguration()), .init(taps: true), "rotation, pinch and swipe stay unrecognized")
        for gesture in TrackpadGesture.allCases where !gesture.isTap {
            XCTAssertFalse(loaded.isAssigned(gesture), "\(gesture)")
        }
        XCTAssertEqual(loaded.sideGesture, .swipe)
        XCTAssertEqual(loaded.command(for: .tap(.fourFingerTap, half: .left), application: nil), nil)
    }

    func testAProfileBiggerThanTheOldLimitStillLoads() {
        let defaults = temporaryDefaults()
        var settings = TrackpadGestureSettings()
        let everything = Dictionary(uniqueKeysWithValues: TrackpadGesture.allCases.map { ($0.rawValue, MouseButtonBinding(.shortcut, shortcut: .init(keyCode: 8, modifiers: .command))) })
        for index in 0..<120 { settings.profiles["com.example.app\(index)"] = everything }
        settings.save(to: defaults)
        XCTAssertGreaterThan(defaults.data(forKey: TrackpadGestureSettings.storageKey)?.count ?? 0, 65_536)
        XCTAssertEqual(TrackpadGestureSettings.load(from: defaults), settings)
    }

    func testLoadDropsInvalidProfilesAndExclusions() {
        let defaults = temporaryDefaults()
        let stored = #"{"enabled":true,"profiles":{"":{"pinchOpen":{"action":"copy"}},"com.example.a":{"pinchOpen":{"action":"copy"},"tenFingerTap":{"action":"copy"}}},"excludedBundleIDs":["","b","b"]}"#
        defaults.set(Data(stored.utf8), forKey: TrackpadGestureSettings.storageKey)
        let loaded = TrackpadGestureSettings.load(from: defaults)
        XCTAssertEqual(loaded.profiles, ["com.example.a": ["pinchOpen": .init(.copy)]])
        XCTAssertEqual(loaded.excludedBundleIDs, ["b"])
    }

    func testProfilesInheritOptOutAndExclusionsWinLikeMouseButtons() {
        var settings = TrackpadGestureSettings()
        settings.enabled = true
        settings.set(.init(.closeTab), for: .pinchClose, application: nil)
        settings.set(.init(.copy), for: .pinchOpen, application: "com.example.editor")
        settings.set(.init(.native), for: .pinchClose, application: "com.example.editor")
        settings.excludedBundleIDs = ["com.example.game"]
        XCTAssertEqual(settings.binding(for: .pinchClose, application: "com.example.other").action, .closeTab, "a missing profile inherits")
        XCTAssertEqual(settings.binding(for: .pinchClose, application: "com.example.editor").action, .native, "explicit native opts out")
        XCTAssertEqual(settings.binding(for: .pinchOpen, application: "com.example.editor").action, .copy)
        XCTAssertEqual(settings.binding(for: .pinchOpen, application: nil).action, .native)
        XCTAssertEqual(settings.binding(for: .pinchClose, application: "com.example.game").action, .native, "an excluded app gets nothing")
        XCTAssertTrue(settings.isAssigned(.pinchOpen), "a gesture assigned only in a profile is still recognized")
        XCTAssertEqual(settings.arbiterConfiguration()?.pinch, true)
        settings.enabled = false
        XCTAssertEqual(settings.binding(for: .pinchClose, application: nil).action, .native)
    }

    func testEventsMapToTheirSlotsAndRotationStepsRepeat() {
        var settings = TrackpadGestureSettings()
        settings.enabled = true
        let typical: [TrackpadGesture: MouseButtonAction] = [.threeFingerTap: .middleClick, .fourFingerTap: .missionControl, .rotateClockwise: .nextTab, .rotateCounterClockwise: .previousTab,
                       .pinchClose: .closeTab, .pinchOpen: .reopenTab, .swipeRight: .leftSidebar, .swipeLeft: .rightSidebar,
                       .fourFingerTapLeftHalf: .leftSidebar, .fourFingerTapRightHalf: .rightSidebar]
        for (gesture, action) in typical { settings.set(.init(action), for: gesture, application: nil) }
        XCTAssertEqual(settings.command(for: .rotation(clockwise: true, steps: 3), application: nil),
                       .init(gesture: .rotateClockwise, binding: .init(.nextTab), repeats: 3))
        XCTAssertEqual(settings.command(for: .rotation(clockwise: false, steps: 1), application: nil)?.binding.action, .previousTab)
        XCTAssertEqual(settings.command(for: .pinch(.close, fingers: 2), application: nil)?.binding.action, .closeTab)
        XCTAssertEqual(settings.command(for: .pinch(.open, fingers: 2), application: nil)?.binding.action, .reopenTab)
        XCTAssertEqual(settings.command(for: .tap(.threeFingerTap, half: .right), application: nil)?.binding.action, .middleClick)
        XCTAssertEqual(settings.command(for: .tap(.fourFingerTap, half: .left), application: nil)?.gesture, .fourFingerTap)
        // Content follows the fingers: a swipe to the right brings in the left sidebar.
        XCTAssertEqual(settings.command(for: .swipe(.right), application: nil)?.binding.action, .leftSidebar)
        XCTAssertEqual(settings.command(for: .swipe(.left), application: nil)?.binding.action, .rightSidebar)
        settings.invertSwipe = true
        XCTAssertEqual(settings.command(for: .swipe(.right), application: nil)?.binding.action, .rightSidebar)
        XCTAssertEqual(settings.command(for: .swipe(.left), application: nil)?.binding.action, .leftSidebar)
    }

    func testHalfTapsReplaceTheFourFingerTapAndTheSwipes() throws {
        var settings = TrackpadGestureSettings()
        settings.enabled = true
        settings.set(.init(.missionControl), for: .fourFingerTap, application: nil)
        settings.set(.init(.leftSidebar), for: .swipeRight, application: nil)
        settings.set(.init(.leftSidebar), for: .fourFingerTapLeftHalf, application: nil)
        XCTAssertEqual(try XCTUnwrap(settings.arbiterConfiguration()).swipe, true)
        XCTAssertEqual(settings.command(for: .tap(.fourFingerTap, half: .left), application: nil)?.binding.action, .missionControl,
                       "half taps are inert while swiping is chosen")
        settings.sideGesture = .halfTaps
        let configuration = try XCTUnwrap(settings.arbiterConfiguration())
        XCTAssertFalse(configuration.swipe, "swipes are not recognized while half taps are chosen")
        XCTAssertTrue(configuration.taps)
        XCTAssertEqual(settings.command(for: .tap(.fourFingerTap, half: .left), application: nil)?.binding.action, .leftSidebar)
        XCTAssertNil(settings.command(for: .tap(.fourFingerTap, half: .right), application: nil),
                     "an unassigned half does nothing; the whole-trackpad tap never stands in for it")
        XCTAssertNil(settings.command(for: .swipe(.right), application: nil))
        settings.set(.init(.native), for: .fourFingerTapLeftHalf, application: "com.example.editor")
        XCTAssertNil(settings.command(for: .tap(.fourFingerTap, half: .left), application: "com.example.editor"), "a profile opts out")
    }

    func testTheRecognizerFollowsTheOptions() throws {
        var settings = TrackpadGestureSettings()
        settings.enabled = true
        settings.bindings = [:]
        XCTAssertNil(settings.arbiterConfiguration(), "nothing assigned: the contact stream is not needed")
        settings.set(.init(.nextTab), for: .rotateClockwise, application: nil)
        settings.set(.init(.closeTab), for: .pinchClose, application: nil)
        settings.pinchFingers = 3
        settings.rotationSensitivity = .low
        settings.continuousRotation = false
        XCTAssertEqual(try XCTUnwrap(settings.arbiterConfiguration()),
                       .init(taps: false, rotation: true, pinch: true, swipe: false, pinchFingers: 3, degreesPerStep: 45, continuousRotation: false))
        XCTAssertEqual(TrackpadRotationSensitivity.allCases.map(\.degreesPerStep), [45, 30, 20])
        settings.set(.init(.shortcut), for: .rotateClockwise, application: nil)
        XCTAssertEqual(settings.arbiterConfiguration()?.rotation, false, "a shortcut not yet recorded does not count")
    }

    func testSystemThreeFingerTapConflictIsAWarningForThatGestureOnly() {
        var settings = TrackpadGestureSettings()
        XCTAssertEqual(TrackpadSystemGestures.conflicts(with: settings, preferences: lookUp), [.systemLookUp])
        XCTAssertEqual(TrackpadSystemGestures.conflicts(with: settings, preferences: [["TrackpadThreeFingerTapGesture": 0], [:]]), [])
        settings.set(.init(.native), for: .threeFingerTap, application: nil)
        XCTAssertEqual(TrackpadSystemGestures.conflicts(with: settings, preferences: lookUp), [], "no conflict when we do nothing")
        XCTAssertEqual(TrackpadSystemGestures.conflicts(with: settings, preferences: [["TrackpadThreeFingerTapGesture": "garbage"]]), [])
    }

    func testSystemGestureConflictsFollowTheAssignedGestures() {
        var settings = TrackpadGestureSettings()
        settings.bindings = [:]
        let everything: [[String: Any]] = [["TrackpadPinch": 1, "TrackpadRotate": 1, "TrackpadThreeFingerDrag": 1,
                                            "TrackpadFourFingerHorizSwipeGesture": 2], [:]]
        XCTAssertEqual(TrackpadSystemGestures.conflicts(with: settings, preferences: everything), [], "nothing assigned, nothing to warn")
        settings.set(.init(.closeTab), for: .pinchClose, application: nil)
        settings.set(.init(.nextTab), for: .rotateClockwise, application: nil)
        settings.set(.init(.leftSidebar), for: .swipeRight, application: nil)
        XCTAssertEqual(TrackpadSystemGestures.conflicts(with: settings, preferences: everything), [.systemZoom, .systemRotation, .systemSpacesSwipe])
        settings.pinchFingers = 3
        XCTAssertEqual(TrackpadSystemGestures.conflicts(with: settings, preferences: everything), [.systemThreeFingerMotion, .systemRotation, .systemSpacesSwipe])
        XCTAssertEqual(TrackpadSystemGestures.conflicts(with: settings, preferences: [["TrackpadThreeFingerHorizSwipeGesture": 1]]), [.systemThreeFingerMotion])
        XCTAssertEqual(TrackpadSystemGestures.conflicts(with: settings, preferences: [["TrackpadThreeFingerVertSwipeGesture": 2]]), [.systemThreeFingerMotion])
        XCTAssertEqual(TrackpadSystemGestures.conflicts(with: settings, preferences: [["TrackpadFourFingerHorizSwipeGesture": 0]]), [],
                       "Spaces on three fingers leave four free")
        settings.sideGesture = .halfTaps
        XCTAssertEqual(TrackpadSystemGestures.conflicts(with: settings, preferences: everything), [.systemThreeFingerMotion, .systemRotation],
                       "half taps are the way out of the Spaces swipe")
    }

    func testTheWindowSwitcherOnFourFingerSwipesWarnsSidebarSwipes() {
        var settings = TrackpadGestureSettings()
        settings.bindings = [:]
        settings.set(.init(.rightSidebar), for: .swipeLeft, application: "com.example.editor")
        let horizontalFour = SwitcherGestureOptions(fingers: 4, axis: .horizontal)
        XCTAssertEqual(TrackpadSystemGestures.conflicts(with: settings, preferences: [], switcher: horizontalFour), [.windowSwitcherSwipe])
        XCTAssertEqual(TrackpadSystemGestures.conflicts(with: settings, preferences: [], switcher: .init(fingers: 3, axis: .horizontal)), [])
        XCTAssertEqual(TrackpadSystemGestures.conflicts(with: settings, preferences: [], switcher: .init(fingers: 4, axis: .vertical)), [])
        XCTAssertFalse(TrackpadGestureConflict.windowSwitcherSwipe.isSystemSetting)
        XCTAssertEqual(Set(TrackpadGestureConflict.allCases.map(\.group)), Set(TrackpadGestureGroup.allCases))
    }
}
