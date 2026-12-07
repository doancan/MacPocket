import XCTest
@testable import MacPocketCore
import MacPocketTestSupport

/// Pinch and swipe distances: the named steps, their arbiter values and where each fires.
final class TrackpadGestureDistanceTests: XCTestCase {
    private typealias Arbiter = TrackpadGestureArbiter
    private static let aspect = Arbiter.Configuration.defaultAspect

    private func circle(_ count: Int, radius: Double) -> [SwitcherGestureContact] {
        (0..<count).map { index in
            let angle = 2 * Double.pi * Double(index) / Double(count)
            return .init(id: Int32(index + 1), x: (Self.aspect / 2 + radius * cos(angle)) / Self.aspect, y: 0.5 + radius * sin(angle))
        }
    }

    private func row(x: Double) -> [SwitcherGestureContact] {
        (0..<4).map { .init(id: Int32($0 + 1), x: (x + Double($0) * 0.1) / Self.aspect, y: 0.5) }
    }

    private func armed(_ configuration: Arbiter.Configuration) -> Arbiter {
        var arbiter = Arbiter(configuration: configuration)
        _ = arbiter.process(device: 1, contacts: [], timestamp: 0)
        return arbiter
    }

    func testNormalIsTodaysDefaultAndTheStepsAreOrdered() {
        XCTAssertEqual(TrackpadGestureDistance.normal.pinchRatio, Arbiter.pinchRatio)
        XCTAssertEqual(TrackpadGestureDistance.normal.swipeTravel, Arbiter.swipeTravel)
        XCTAssertEqual(TrackpadGestureDistance.allCases.map(\.rawValue), ["short", "normal", "long"], "persisted values")
        let ratios = TrackpadGestureDistance.allCases.map(\.pinchRatio), travels = TrackpadGestureDistance.allCases.map(\.swipeTravel)
        XCTAssertEqual(ratios, ratios.sorted())
        XCTAssertEqual(travels, travels.sorted())
        for distance in TrackpadGestureDistance.allCases {
            XCTAssertTrue(Arbiter.Configuration.pinchRatioRange.contains(distance.pinchRatio), "\(distance) is not clamped")
            XCTAssertTrue(Arbiter.Configuration.swipeTravelRange.contains(distance.swipeTravel), "\(distance) is not clamped")
            XCTAssertGreaterThanOrEqual(distance.swipeTravel, 2 * Arbiter.decisionTravel, "classifying never also completes a swipe")
        }
    }

    func testTheSettingsMapToTheArbiterConfiguration() throws {
        var settings = TrackpadGestureSettings()
        settings.enabled = true
        settings.set(.init(.closeTab), for: .pinchClose, application: nil)
        settings.set(.init(.leftSidebar), for: .swipeRight, application: nil)
        XCTAssertEqual(try XCTUnwrap(settings.arbiterConfiguration()), .init(taps: true, pinch: true, swipe: true),
                       "the default distances are today's configuration")
        for distance in TrackpadGestureDistance.allCases {
            settings.pinchDistance = distance
            settings.swipeDistance = distance
            let configuration = try XCTUnwrap(settings.arbiterConfiguration())
            XCTAssertEqual(configuration.pinchRatio, distance.pinchRatio)
            XCTAssertEqual(configuration.swipeTravel, distance.swipeTravel)
        }
    }

    func testTheConfigurationClampsAndRejectsNonFiniteValues() {
        XCTAssertEqual(Arbiter.Configuration(pinchRatio: 0.5).pinchRatio, Arbiter.Configuration.pinchRatioRange.lowerBound)
        XCTAssertEqual(Arbiter.Configuration(pinchRatio: 9).pinchRatio, Arbiter.Configuration.pinchRatioRange.upperBound)
        XCTAssertEqual(Arbiter.Configuration(pinchRatio: .nan).pinchRatio, Arbiter.pinchRatio)
        XCTAssertEqual(Arbiter.Configuration(swipeTravel: 0).swipeTravel, Arbiter.Configuration.swipeTravelRange.lowerBound)
        XCTAssertEqual(Arbiter.Configuration(swipeTravel: 1).swipeTravel, Arbiter.Configuration.swipeTravelRange.upperBound)
        XCTAssertEqual(Arbiter.Configuration(swipeTravel: .infinity).swipeTravel, Arbiter.swipeTravel)
    }

    func testEachPinchDistanceFiresJustPastItsRatio() {
        // A wide start keeps every finger's travel above the decision travel near the ratio.
        let start = 0.5
        for distance in TrackpadGestureDistance.allCases {
            var arbiter = armed(.init(pinch: true, pinchRatio: distance.pinchRatio))
            XCTAssertEqual(arbiter.process(device: 1, contacts: circle(2, radius: start), timestamp: 1), [])
            XCTAssertEqual(arbiter.process(device: 1, contacts: circle(2, radius: start * (distance.pinchRatio - 0.01)), timestamp: 1.05), [],
                           "\(distance): just below the ratio")
            XCTAssertEqual(arbiter.process(device: 1, contacts: circle(2, radius: start * (distance.pinchRatio + 0.01)), timestamp: 1.1),
                           [.pinch(.open, fingers: 2)], "\(distance): just past the ratio")
            _ = arbiter.process(device: 1, contacts: [], timestamp: 1.2)
            XCTAssertEqual(arbiter.process(device: 1, contacts: circle(2, radius: start), timestamp: 2), [])
            XCTAssertEqual(arbiter.process(device: 1, contacts: circle(2, radius: start / (distance.pinchRatio - 0.01)), timestamp: 2.05), [])
            XCTAssertEqual(arbiter.process(device: 1, contacts: circle(2, radius: start / (distance.pinchRatio + 0.01)), timestamp: 2.1),
                           [.pinch(.close, fingers: 2)], "\(distance): closing")
        }
    }

    func testEachSwipeDistanceFiresJustPastItsTravel() {
        for distance in TrackpadGestureDistance.allCases {
            var arbiter = armed(.init(swipe: true, swipeTravel: distance.swipeTravel))
            XCTAssertEqual(arbiter.process(device: 1, contacts: row(x: 0.4), timestamp: 1), [])
            XCTAssertEqual(arbiter.process(device: 1, contacts: row(x: 0.4 + distance.swipeTravel * 0.95), timestamp: 1.05), [], "\(distance)")
            XCTAssertEqual(arbiter.process(device: 1, contacts: row(x: 0.4 + distance.swipeTravel * 1.05), timestamp: 1.1), [.swipe(.right)], "\(distance)")
        }
    }

    func testALongerDistanceStaysQuietWhereAShorterOneFires() {
        var short = armed(.init(swipe: true, swipeTravel: TrackpadGestureDistance.short.swipeTravel))
        var long = armed(.init(swipe: true, swipeTravel: TrackpadGestureDistance.long.swipeTravel))
        let travel = TrackpadGestureDistance.normal.swipeTravel * 1.05
        _ = short.process(device: 1, contacts: row(x: 0.4), timestamp: 1)
        _ = long.process(device: 1, contacts: row(x: 0.4), timestamp: 1)
        XCTAssertEqual(short.process(device: 1, contacts: row(x: 0.4 + travel), timestamp: 1.05), [.swipe(.right)])
        XCTAssertEqual(long.process(device: 1, contacts: row(x: 0.4 + travel), timestamp: 1.05), [])
    }
}

/// Stored blobs from earlier versions, the new options, quick setup, profile management and the export format.
final class TrackpadGestureManagementTests: XCTestCase {
    // MARK: Compatibility

    func testA134BlobLoadsWithTheNewOptionsAtTheirDefaults() {
        let defaults = temporaryDefaults()
        // As 1.3.4 wrote it: only the switch and the tap bindings.
        defaults.set(Data(#"{"enabled":true,"bindings":{"threeFingerTap":{"action":"middleClick"},"fourFingerTap":{"action":"missionControl"}}}"#.utf8),
                     forKey: TrackpadGestureSettings.storageKey)
        let loaded = TrackpadGestureSettings.load(from: defaults)
        XCTAssertTrue(loaded.enabled)
        XCTAssertEqual(loaded.bindings, ["threeFingerTap": .init(.middleClick), "fourFingerTap": .init(.missionControl)])
        XCTAssertFalse(loaded.hapticFeedback)
        XCTAssertEqual(loaded.pinchDistance, .normal)
        XCTAssertEqual(loaded.swipeDistance, .normal)
    }

    func testABlobFromTheCurrentReleaseKeepsEverythingAndGainsTheDefaults() throws {
        let defaults = temporaryDefaults()
        // As main writes it before this change: every option up to holding back macOS's motions, none of the new keys.
        let stored = #"""
        {"enabled":true,"bindings":{"threeFingerTap":{"action":"middleClick"},"pinchClose":{"action":"closeTab"},"pinchOpen":{"action":"reopenTab"},
        "swipeLeft":{"action":"rightSidebar"},"swipeRight":{"action":"leftSidebar"}},"profiles":{"com.example.editor":{"pinchOpen":{"action":"newTab"}}},
        "excludedBundleIDs":["com.example.game"],"pinchFingers":2,"rotationSensitivity":"high","continuousRotation":false,"sideGesture":"swipe",
        "invertSwipe":true,"blockSystemZoom":true,"blockSystemSpacesSwipe":true}
        """#
        defaults.set(Data(stored.utf8), forKey: TrackpadGestureSettings.storageKey)
        let loaded = TrackpadGestureSettings.load(from: defaults)
        XCTAssertEqual(loaded.bindings.count, 5)
        XCTAssertEqual(loaded.profiles, ["com.example.editor": ["pinchOpen": .init(.newTab)]])
        XCTAssertEqual(loaded.excludedBundleIDs, ["com.example.game"])
        XCTAssertEqual(loaded.rotationSensitivity, .high)
        XCTAssertFalse(loaded.continuousRotation)
        XCTAssertTrue(loaded.invertSwipe && loaded.blockSystemZoom && loaded.blockSystemSpacesSwipe)
        XCTAssertFalse(loaded.hapticFeedback)
        XCTAssertEqual(loaded.pinchDistance, .normal)
        XCTAssertEqual(loaded.swipeDistance, .normal)
        let configuration = try XCTUnwrap(loaded.arbiterConfiguration())
        XCTAssertEqual(configuration.pinchRatio, TrackpadGestureArbiter.pinchRatio, "nothing changes for an updated Mac")
        XCTAssertEqual(configuration.swipeTravel, TrackpadGestureArbiter.swipeTravel)
    }

    func testTheNewOptionsRoundTripAndUnknownValuesFallBackAlone() {
        let defaults = temporaryDefaults()
        var settings = TrackpadGestureSettings()
        settings.enabled = true
        settings.hapticFeedback = true
        settings.pinchDistance = .short
        settings.swipeDistance = .long
        settings.save(to: defaults)
        XCTAssertEqual(TrackpadGestureSettings.load(from: defaults), settings)
        defaults.set(Data(#"{"enabled":true,"hapticFeedback":"yes","pinchDistance":"tiny","swipeDistance":"long","invertSwipe":true}"#.utf8),
                     forKey: TrackpadGestureSettings.storageKey)
        let loaded = TrackpadGestureSettings.load(from: defaults)
        XCTAssertTrue(loaded.enabled)
        XCTAssertTrue(loaded.invertSwipe)
        XCTAssertFalse(loaded.hapticFeedback, "an unreadable value takes its default")
        XCTAssertEqual(loaded.pinchDistance, .normal, "an unknown step takes its default")
        XCTAssertEqual(loaded.swipeDistance, .long)
    }

    // MARK: Quick setup

    func testRecommendedSettingsAssignTheSetAndTurnTheSwitchOn() throws {
        var settings = TrackpadGestureSettings()
        settings.set(.init(.copy), for: .pinchOpen, application: "com.example.editor")
        settings.excludedBundleIDs = ["com.example.game"]
        settings.applyRecommended(systemSpacesSwipe: false)
        XCTAssertTrue(settings.enabled)
        XCTAssertEqual(settings.sideGesture, .swipe)
        let expected: [TrackpadGesture: MouseButtonAction] = [.threeFingerTap: .middleClick, .rotateClockwise: .nextTab, .rotateCounterClockwise: .previousTab,
                                                              .pinchClose: .closeTab, .pinchOpen: .reopenOrNewTab, .swipeRight: .leftSidebar, .swipeLeft: .rightSidebar]
        for (gesture, action) in expected { XCTAssertEqual(settings.bindings[gesture.rawValue], .init(action), "\(gesture)") }
        XCTAssertEqual(settings.profiles["com.example.editor"], ["pinchOpen": .init(.copy)], "profiles stay")
        XCTAssertEqual(settings.excludedBundleIDs, ["com.example.game"])
        XCTAssertEqual(settings.command(for: .swipe(.right), application: nil)?.binding.action, .leftSidebar, "content follows the fingers")
        XCTAssertNotNil(settings.arbiterConfiguration())
    }

    func testRecommendedSettingsFollowTheReversedDirection() {
        var settings = TrackpadGestureSettings()
        settings.invertSwipe = true
        settings.applyRecommended(systemSpacesSwipe: false)
        XCTAssertEqual(settings.command(for: .swipe(.right), application: nil)?.binding.action, .leftSidebar,
                       "a physical swipe to the right still brings in the left sidebar")
        XCTAssertEqual(settings.command(for: .swipe(.left), application: nil)?.binding.action, .rightSidebar)
    }

    func testRecommendedSettingsUseHalfTapsWhenTheSystemSwipesBetweenSpaces() {
        var settings = TrackpadGestureSettings()
        settings.applyRecommended(systemSpacesSwipe: true)
        XCTAssertEqual(settings.sideGesture, .halfTaps)
        XCTAssertEqual(settings.bindings[TrackpadGesture.fourFingerTapLeftHalf.rawValue], .init(.leftSidebar))
        XCTAssertEqual(settings.bindings[TrackpadGesture.fourFingerTapRightHalf.rawValue], .init(.rightSidebar))
        XCTAssertNil(settings.bindings[TrackpadGesture.swipeLeft.rawValue])
        XCTAssertFalse(settings.isAssigned(.swipeRight))
        XCTAssertEqual(settings.arbiterConfiguration()?.swipe, false, "no swipe competes with the system's")
    }

    // MARK: Profiles

    func testOverriddenCountsIncludeOptOutsAndOnlyActiveSlots() {
        var settings = TrackpadGestureSettings()
        let app = "com.example.editor"
        settings.profiles[app] = [:]
        XCTAssertEqual(settings.overriddenGestureCount(for: app), 0)
        settings.set(.init(.copy), for: .pinchOpen, application: app)
        settings.set(.init(.native), for: .rotateClockwise, application: app)
        settings.set(.init(.leftSidebar), for: .fourFingerTapLeftHalf, application: app)
        XCTAssertEqual(settings.overriddenGestureCount(for: app), 2, "half taps do nothing while swipes are chosen")
        settings.sideGesture = .halfTaps
        XCTAssertEqual(settings.overriddenGestureCount(for: app), 3)
        XCTAssertEqual(settings.overriddenGestureCount(for: "com.example.none"), 0)
    }

    func testCopyingAProfileReplacesTheTargetAndRefusesNonsense() {
        var settings = TrackpadGestureSettings()
        settings.profiles["a"] = ["pinchOpen": .init(.copy)]
        settings.profiles["b"] = ["pinchClose": .init(.paste)]
        XCTAssertTrue(settings.copyProfile(from: "a", to: "c"))
        XCTAssertEqual(settings.profiles["c"], ["pinchOpen": .init(.copy)])
        XCTAssertTrue(settings.copyProfile(from: "a", to: "b"))
        XCTAssertEqual(settings.profiles["b"], ["pinchOpen": .init(.copy)], "the target's own profile is replaced")
        XCTAssertFalse(settings.copyProfile(from: "a", to: "a"))
        XCTAssertFalse(settings.copyProfile(from: "missing", to: "d"))
        XCTAssertFalse(settings.copyProfile(from: "a", to: ""))
        for index in settings.profiles.count..<TrackpadGestureSettings.maximumProfiles { settings.profiles["app\(index)"] = [:] }
        XCTAssertFalse(settings.copyProfile(from: "a", to: "one.too.many"), "the stored limit")
        XCTAssertTrue(settings.copyProfile(from: "a", to: "c"), "replacing stays possible at the limit")
    }

    // MARK: Pause

    func testPauseDurationsAndActivity() {
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        XCTAssertEqual(TrackpadGesturePause.starting(.fifteenMinutes, at: now), .until(now.addingTimeInterval(900)))
        XCTAssertEqual(TrackpadGesturePause.starting(.oneHour, at: now), .until(now.addingTimeInterval(3_600)))
        XCTAssertEqual(TrackpadGesturePause.starting(.untilResumed, at: now), .untilResumed)
        let quarter = TrackpadGesturePause.starting(.fifteenMinutes, at: now)
        XCTAssertTrue(quarter.isActive(at: now.addingTimeInterval(899)))
        XCTAssertFalse(quarter.isActive(at: now.addingTimeInterval(900)), "ends at its end")
        XCTAssertTrue(TrackpadGesturePause.untilResumed.isActive(at: .distantFuture))
        XCTAssertFalse(TrackpadGesturePause.until(now.addingTimeInterval(86_400)).isActive(at: now), "an end a clock change put far ahead is not believed")
    }

    func testAPauseSurvivesARelaunchUntilItsEnd() {
        let defaults = temporaryDefaults()
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        XCTAssertNil(TrackpadGesturePause.load(from: defaults, now: now))
        TrackpadGesturePause.save(.starting(.oneHour, at: now), to: defaults)
        XCTAssertEqual(TrackpadGesturePause.load(from: defaults, now: now.addingTimeInterval(60)), .until(now.addingTimeInterval(3_600)))
        XCTAssertNil(TrackpadGesturePause.load(from: defaults, now: now.addingTimeInterval(3_601)))
        TrackpadGesturePause.save(.untilResumed, to: defaults)
        XCTAssertEqual(TrackpadGesturePause.load(from: defaults, now: now.addingTimeInterval(1_000_000)), .untilResumed)
        TrackpadGesturePause.save(nil, to: defaults)
        XCTAssertNil(defaults.object(forKey: TrackpadGesturePause.storageKey))
        defaults.set(Data("junk".utf8), forKey: TrackpadGesturePause.storageKey)
        XCTAssertNil(TrackpadGesturePause.load(from: defaults, now: now))
    }

    func testThePauseIsNotPartOfTheSettings() throws {
        let data = try TrackpadGestureSettingsDocument.encode(TrackpadGestureSettings())
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("pause"))
    }

    // MARK: Import and export

    private func everything() -> TrackpadGestureSettings {
        var settings = TrackpadGestureSettings()
        settings.applyRecommended(systemSpacesSwipe: false)
        settings.set(.init(.shortcut, shortcut: .init(keyCode: 8, modifiers: [.command, .shift])), for: .fourFingerTap, application: nil)
        settings.set(.init(.newTab), for: .pinchOpen, application: "com.example.browser")
        settings.set(.init(.native), for: .rotateClockwise, application: "com.example.browser")
        settings.excludedBundleIDs = ["com.example.game"]
        settings.pinchFingers = 3
        settings.rotationSensitivity = .low
        settings.continuousRotation = false
        settings.invertSwipe = true
        settings.blockSystemSpacesSwipe = true
        settings.hapticFeedback = true
        settings.pinchDistance = .long
        settings.swipeDistance = .short
        return settings
    }

    func testExportRoundTripsEveryOption() throws {
        let settings = everything()
        let data = try TrackpadGestureSettingsDocument.encode(settings)
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["format"] as? String, "MacPocket.trackpadGestures")
        XCTAssertEqual(object["version"] as? Int, 1)
        XCTAssertEqual(try TrackpadGestureSettingsDocument.decode(data), settings)
        XCTAssertEqual(try TrackpadGestureSettingsDocument.decode(try TrackpadGestureSettingsDocument.encode(TrackpadGestureSettings())), TrackpadGestureSettings())
    }

    func testAnOlderExportTakesDefaultsForMissingOptions() throws {
        let file = #"{"format":"MacPocket.trackpadGestures","version":1,"settings":{"enabled":true,"bindings":{"pinchOpen":{"action":"reopenTab"}},"sixFingerTap":1}}"#
        let settings = try TrackpadGestureSettingsDocument.decode(Data(file.utf8))
        XCTAssertTrue(settings.enabled)
        XCTAssertEqual(settings.bindings, ["pinchOpen": .init(.reopenTab)])
        XCTAssertEqual(settings.pinchDistance, .normal)
    }

    func testImportSanitizesLikeLoad() throws {
        let file = #"{"format":"MacPocket.trackpadGestures","version":1,"settings":{"bindings":{"tenFingerTap":{"action":"copy"}},"profiles":{"":{"pinchOpen":{"action":"copy"}},"b":{}},"excludedBundleIDs":["z","","z","a"]}}"#
        let settings = try TrackpadGestureSettingsDocument.decode(Data(file.utf8))
        XCTAssertEqual(settings.bindings, [:])
        XCTAssertEqual(settings.profiles, ["b": [:]])
        XCTAssertEqual(settings.excludedBundleIDs, ["a", "z"])
    }

    func testImportRefusesWhatIsNotAValidExport() {
        func refusal(_ text: String) -> TrackpadGestureImportError? {
            do {
                _ = try TrackpadGestureSettingsDocument.decode(Data(text.utf8))
                return nil
            } catch {
                return error
            }
        }
        XCTAssertEqual(refusal("not json"), .unreadable)
        XCTAssertEqual(refusal("[1, 2]"), .unreadable)
        XCTAssertEqual(refusal(""), .unreadable)
        XCTAssertEqual(refusal(#"{"enabled":true}"#), .notTrackpadSettings, "stored settings without the envelope")
        XCTAssertEqual(refusal(#"{"format":"MacPocket.mouseButtons","version":1,"settings":{}}"#), .notTrackpadSettings)
        XCTAssertEqual(refusal(#"{"format":"MacPocket.trackpadGestures","version":"1","settings":{}}"#), .notTrackpadSettings)
        XCTAssertEqual(refusal(#"{"format":"MacPocket.trackpadGestures","version":0,"settings":{}}"#), .notTrackpadSettings)
        XCTAssertEqual(refusal(#"{"format":"MacPocket.trackpadGestures","version":true,"settings":{}}"#), .notTrackpadSettings)
        XCTAssertEqual(refusal(#"{"format":"MacPocket.trackpadGestures","version":1.5,"settings":{}}"#), .notTrackpadSettings)
        XCTAssertNoThrow(try TrackpadGestureSettingsDocument.decode(Data(#"{"format":"MacPocket.trackpadGestures","version":1.0,"settings":{}}"#.utf8)))
        XCTAssertEqual(refusal(#"{"format":"MacPocket.trackpadGestures","version":1,"settings":{"pinchFingers":7}}"#), .invalidSettings)
        XCTAssertEqual(refusal(#"{"format":"MacPocket.trackpadGestures","version":1,"settings":[]}"#), .notTrackpadSettings)
        XCTAssertEqual(refusal(#"{"format":"MacPocket.trackpadGestures","version":2,"settings":{}}"#), .newerVersion(2))
        XCTAssertEqual(refusal(#"{"format":"MacPocket.trackpadGestures","version":1,"settings":{"enabled":"yes"}}"#), .invalidSettings,
                       "a wrong value is reported, not replaced by its default")
        XCTAssertEqual(refusal(#"{"format":"MacPocket.trackpadGestures","version":1,"settings":{"pinchDistance":"tiny"}}"#), .invalidSettings)
        XCTAssertEqual(refusal(#"{"format":"MacPocket.trackpadGestures","version":1,"settings":{"profiles":{"a":[1]}}}"#), .invalidSettings)
        let huge = #"{"format":"MacPocket.trackpadGestures","version":1,"settings":{},"padding":""# + String(repeating: "x", count: TrackpadGestureSettingsDocument.maximumBytes) + #""}"#
        XCTAssertEqual(refusal(huge), .tooLarge)
        for error in [TrackpadGestureImportError.tooLarge, .unreadable, .notTrackpadSettings, .newerVersion(2), .invalidSettings] {
            XCTAssertFalse(error.localizedMessage.isEmpty)
        }
    }

    func testTurkishAndUnicodeAppIdentifiersSurviveTheRoundTrip() throws {
        var settings = TrackpadGestureSettings()
        settings.set(.init(.copy), for: .pinchOpen, application: "com.örnek.çizim-ğüşıİ")
        settings.excludedBundleIDs = ["com.例え.アプリ"]
        XCTAssertEqual(try TrackpadGestureSettingsDocument.decode(try TrackpadGestureSettingsDocument.encode(settings)), settings)
    }
}
