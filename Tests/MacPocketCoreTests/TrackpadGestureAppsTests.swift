import XCTest
@testable import MacPocketCore
import MacPocketTestSupport

/// The app list's on/off switch, search and filters; the status shown outside the page; the full-screen tip.
final class TrackpadGestureAppsTests: XCTestCase {
    private let safari = "com.apple.Safari", notes = "com.apple.Notes", game = "com.example.game"

    private func profiled() -> TrackpadGestureSettings {
        var settings = TrackpadGestureSettings()
        settings.enabled = true
        settings.set(.init(.closeTab), for: .pinchClose, application: safari)
        settings.profiles[notes] = [:]
        settings.excludedBundleIDs = [game]
        return settings
    }

    // MARK: - On and off

    func testSwitchingAnAppOffKeepsItsProfileAndActsNowhere() {
        var settings = profiled()
        settings.set(.init(.middleClick), for: .threeFingerTap, application: nil)
        XCTAssertTrue(settings.setGesturesEnabled(false, in: safari))
        XCTAssertFalse(settings.gesturesEnabled(in: safari))
        XCTAssertEqual(settings.profiles[safari], ["pinchClose": .init(.closeTab)], "the profile stays")
        XCTAssertEqual(settings.binding(for: .pinchClose, application: safari), .init(.native))
        XCTAssertEqual(settings.binding(for: .threeFingerTap, application: safari), .init(.native), "not even the global ones")
        XCTAssertEqual(settings.excludedBundleIDs, [safari, game].sorted())
        XCTAssertTrue(settings.setGesturesEnabled(true, in: safari))
        XCTAssertEqual(settings.binding(for: .pinchClose, application: safari), .init(.closeTab), "the same assignments come back")
        XCTAssertEqual(settings.excludedBundleIDs, [game])
    }

    func testSwitchingIsIdempotentAndBounded() {
        var settings = profiled()
        settings.setGesturesEnabled(false, in: game)
        XCTAssertEqual(settings.excludedBundleIDs, [game], "never listed twice")
        XCTAssertFalse(settings.setGesturesEnabled(false, in: ""))
        XCTAssertFalse(settings.setGesturesEnabled(false, in: String(repeating: "a", count: 513)))
        settings.excludedBundleIDs = (0..<TrackpadGestureSettings.maximumExcludedApplications).map { "app.\($0)" }
        XCTAssertFalse(settings.setGesturesEnabled(false, in: safari), "the list is full")
        XCTAssertTrue(settings.setGesturesEnabled(true, in: "app.3"))
        XCTAssertTrue(settings.setGesturesEnabled(false, in: safari))
    }

    func testASwitchedOffAppsProfileDoesNotCountAsAssigned() {
        var settings = TrackpadGestureSettings()
        settings.enabled = true
        settings.set(.init(.nextTab), for: .rotateClockwise, application: safari)
        XCTAssertTrue(settings.isAssigned(.rotateClockwise))
        settings.setGesturesEnabled(false, in: safari)
        XCTAssertFalse(settings.isAssigned(.rotateClockwise), "the gesture can act nowhere, so it is not recognized")
        XCTAssertEqual(settings.arbiterConfiguration()?.rotation, false)
        settings.set(.init(.nextTab), for: .rotateClockwise, application: nil)
        XCTAssertTrue(settings.isAssigned(.rotateClockwise), "a global binding still acts in the other apps")
    }

    // MARK: - List

    func testTheListJoinsProfilesAndSwitchedOffApps() {
        let settings = profiled()
        XCTAssertEqual(settings.listedApplications, [game, notes, safari].sorted())
        let names = [safari: "Safari", notes: "Notlar", game: "İzmir Oyunu"]
        let name: (String) -> String = { names[$0] ?? $0 }
        XCTAssertEqual(settings.applications(.all, matching: "", name: name), [game, notes, safari], "by name, not identifier")
        XCTAssertEqual(settings.applications(.profiled, matching: "", name: name), [notes, safari])
        XCTAssertEqual(settings.applications(.excluded, matching: "", name: name), [game])
        var both = settings
        both.setGesturesEnabled(false, in: safari)
        XCTAssertEqual(both.applications(.profiled, matching: "", name: name), [notes, safari], "a switched-off profile is still a profile")
        XCTAssertEqual(both.applications(.excluded, matching: "", name: name), [game, safari])
        let renamed: (String) -> String = { [safari] in $0 == safari ? "Aaa Tarayıcı" : name($0) }
        XCTAssertEqual(settings.applications(.all, matching: "", name: renamed), [safari, game, notes], "the shown name decides")
    }

    func testSearchFoldsCaseDiacriticsAndTurkishI() {
        let settings = profiled()
        let names = [safari: "Safari", notes: "Notlar", game: "İzmir Oyunu"]
        let name: (String) -> String = { names[$0] ?? $0 }
        XCTAssertEqual(settings.applications(.all, matching: "izmir", name: name), [game])
        XCTAssertEqual(settings.applications(.all, matching: "IZMİR oyu", name: name), [game])
        XCTAssertEqual(settings.applications(.all, matching: "ızmir", name: name), [game], "dotless ı folds to i")
        XCTAssertEqual(settings.applications(.all, matching: "  NOTLAR ", name: name), [notes])
        XCTAssertEqual(settings.applications(.all, matching: "com.apple", name: name), [notes, safari], "the identifier counts too")
        XCTAssertEqual(settings.applications(.excluded, matching: "safari", name: name), [])
        XCTAssertEqual(settings.applications(.all, matching: "safari notlar", name: name), [], "every word must match")
    }

    // MARK: - Stored formats

    func testA134BlobLoadsWithNothingSwitchedOff() {
        let defaults = temporaryDefaults()
        defaults.set(Data(#"{"enabled":true,"bindings":{"threeFingerTap":{"action":"middleClick"}}}"#.utf8), forKey: TrackpadGestureSettings.storageKey)
        let loaded = TrackpadGestureSettings.load(from: defaults)
        XCTAssertEqual(loaded.listedApplications, [])
        XCTAssertTrue(loaded.gesturesEnabled(in: safari))
        XCTAssertEqual(loaded.binding(for: .threeFingerTap, application: safari), .init(.middleClick))
    }

    func testACurrentBlobWithAProfileAndAnExclusionRoundTrips() {
        let defaults = temporaryDefaults()
        let stored = #"{"enabled":true,"bindings":{"pinchOpen":{"action":"reopenTab"}},"profiles":{"com.apple.Safari":{"pinchOpen":{"action":"newTab"}}},"excludedBundleIDs":["com.apple.Safari"],"pinchFingers":2,"rotationSensitivity":"medium","continuousRotation":true,"sideGesture":"swipe","invertSwipe":false,"blockSystemZoom":false,"blockSystemSpacesSwipe":false,"hapticFeedback":false,"pinchDistance":"normal","swipeDistance":"normal"}"#
        defaults.set(Data(stored.utf8), forKey: TrackpadGestureSettings.storageKey)
        var loaded = TrackpadGestureSettings.load(from: defaults)
        XCTAssertFalse(loaded.gesturesEnabled(in: safari), "an app excluded before the switch existed reads as off")
        XCTAssertEqual(loaded.profiles[safari], ["pinchOpen": .init(.newTab)])
        loaded.setGesturesEnabled(true, in: safari)
        loaded.save(to: defaults)
        let reloaded = TrackpadGestureSettings.load(from: defaults)
        XCTAssertEqual(reloaded, loaded)
        XCTAssertEqual(reloaded.binding(for: .pinchOpen, application: safari), .init(.newTab))
        let object = try? JSONSerialization.jsonObject(with: defaults.data(forKey: TrackpadGestureSettings.storageKey)!) as? [String: Any]
        XCTAssertEqual(Set(object?.keys.map { $0 } ?? []), Set(["enabled", "bindings", "profiles", "excludedBundleIDs", "pinchFingers", "rotationSensitivity",
                                                               "continuousRotation", "sideGesture", "invertSwipe", "blockSystemZoom",
                                                               "blockSystemSpacesSwipe", "hapticFeedback", "pinchDistance", "swipeDistance"]),
                       "no new stored key: older versions read the switch as their exclusion")
    }

    func testTheNewActionDecodesAsOffInAnOlderReaderAndAsItselfHere() throws {
        let stored = Data(#"{"action":"reopenOrNewTab"}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(MouseButtonBinding.self, from: stored).action, .reopenOrNewTab)
        XCTAssertEqual(try JSONDecoder().decode(MouseButtonBinding.self, from: Data(#"{"action":"fromTheFuture"}"#.utf8)).action, .native)
    }

    // MARK: - Status

    func testStatusPrecedence() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        func status(module: Bool = true, enabled: Bool = true, pause: TrackpadGesturePause? = nil, trusted: Bool = true, trackpad: Bool = true) -> TrackpadGestureStatus {
            .resolve(moduleAvailable: module, enabled: enabled, pause: pause, now: now, trusted: trusted, trackpadConnected: trackpad)
        }
        XCTAssertEqual(status(), .active)
        XCTAssertEqual(status(module: false, pause: .untilResumed, trusted: false), .off)
        XCTAssertEqual(status(enabled: false, trusted: false, trackpad: false), .off)
        let end = now.addingTimeInterval(600)
        XCTAssertEqual(status(pause: .until(end), trusted: false, trackpad: false), .paused(end: end))
        XCTAssertEqual(status(pause: .untilResumed), .paused(end: nil))
        XCTAssertEqual(status(pause: .until(now.addingTimeInterval(-1))), .active, "an ended pause no longer counts")
        XCTAssertEqual(status(pause: .until(now.addingTimeInterval(5 * 3600))), .active, "nor an unbelievable one")
        XCTAssertEqual(status(trusted: false, trackpad: false), .waitingForAccessibility)
        XCTAssertEqual(status(trackpad: false), .noTrackpad)
        XCTAssertTrue(TrackpadGestureStatus.paused(end: nil).needsAttention)
        XCTAssertTrue(TrackpadGestureStatus.waitingForAccessibility.needsAttention)
        XCTAssertFalse(TrackpadGestureStatus.noTrackpad.needsAttention)
        XCTAssertFalse(TrackpadGestureStatus.active.needsAttention)
    }

    func testRemainingMinutesRoundUpAndNeverReachZero() {
        let now = Date(timeIntervalSince1970: 0)
        XCTAssertEqual(TrackpadGesturePause.remainingMinutes(until: now.addingTimeInterval(15 * 60), now: now), 15)
        XCTAssertEqual(TrackpadGesturePause.remainingMinutes(until: now.addingTimeInterval(14 * 60 + 1), now: now), 15)
        XCTAssertEqual(TrackpadGesturePause.remainingMinutes(until: now.addingTimeInterval(5), now: now), 1)
        XCTAssertEqual(TrackpadGesturePause.remainingMinutes(until: now.addingTimeInterval(-5), now: now), 1)
    }

    func testRemainingTimeShowsWholeHoursAsHours() {
        let now = Date(timeIntervalSince1970: 0)
        let text = { (seconds: TimeInterval) in TrackpadGesturePause.remainingText(until: now.addingTimeInterval(seconds), now: now) }
        XCTAssertEqual(text(59 * 60), String(localized: "\(59) dk"))
        XCTAssertEqual(text(60 * 60), String(localized: "\(1) sa"), "a fresh one-hour pause is 1 hour, not 60 minutes")
        XCTAssertEqual(text(59 * 60 + 1), String(localized: "\(1) sa"), "rounded up like the minutes")
        XCTAssertEqual(text(65 * 60), String(localized: "\(1) sa \(5) dk"))
        XCTAssertNotEqual(text(60 * 60), text(59 * 60))
    }

    // MARK: - Full-screen tip

    func testTheTipIsCountedAndStopsAtThree() {
        let defaults = temporaryDefaults()
        XCTAssertEqual(TrackpadFullScreenTip.shownCount(in: defaults), 0)
        for _ in 0..<5 { if TrackpadFullScreenTip.isAvailable(in: defaults) { TrackpadFullScreenTip.recordShown(in: defaults) } }
        XCTAssertEqual(TrackpadFullScreenTip.shownCount(in: defaults), 3)
        XCTAssertFalse(TrackpadFullScreenTip.isAvailable(in: defaults))
        TrackpadFullScreenTip.recordShown(in: defaults)
        XCTAssertEqual(TrackpadFullScreenTip.shownCount(in: defaults), 3, "never past the maximum")
        defaults.set(-4, forKey: TrackpadFullScreenTip.storageKey)
        XCTAssertEqual(TrackpadFullScreenTip.shownCount(in: defaults), 0, "a broken value reads as none shown")
    }

    func testTheTriggerFiresOnADroppedHorizontalSpacesBeganOnlyWhileArmedAndThrottled() {
        let began = TrackpadSystemMotionEvent(motion: .spacesSwipe, phase: .began)
        var trigger = TrackpadFullScreenTipTrigger()
        XCTAssertFalse(trigger.offer(began, dropped: true, at: 0), "not armed")
        trigger.armed = true
        XCTAssertFalse(trigger.offer(began, dropped: false, at: 0), "passed to macOS")
        XCTAssertFalse(trigger.offer(.init(motion: .spacesSwipe, phase: .mayBegin), dropped: true, at: 0), "a may-begin can lead nowhere")
        XCTAssertFalse(trigger.offer(.init(motion: .spacesSwipe, phase: .changed), dropped: true, at: 0))
        XCTAssertFalse(trigger.offer(.init(motion: .zoom, phase: .began), dropped: true, at: 0), "zoom has no tip")
        XCTAssertFalse(trigger.offer(.init(motion: .spacesSwipe, phase: .began, horizontal: false), dropped: true, at: 0))
        XCTAssertTrue(trigger.offer(began, dropped: true, at: 100))
        XCTAssertFalse(trigger.offer(began, dropped: true, at: 105), "one hop per burst")
        XCTAssertTrue(trigger.offer(began, dropped: true, at: 100 + TrackpadFullScreenTipTrigger.minimumInterval))
        XCTAssertTrue(trigger.offer(began, dropped: true, at: 50), "a clock that went back does not block it")
        trigger.armed = false
        XCTAssertFalse(trigger.offer(began, dropped: true, at: 1_000))
    }
}
