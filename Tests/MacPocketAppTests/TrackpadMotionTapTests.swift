import XCTest
@testable import MacPocketApp
import MacPocketTestSupport
import MacPocketCore

/// A key's state, and how often it was read.
private final class KeyState: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = false
    private var count = 0
    var value: Bool {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
    func read() -> Bool { lock.lock(); defer { lock.unlock() }; count += 1; return stored }
    var reads: Int { lock.lock(); defer { lock.unlock() }; return count }
}

private final class Silenced: @unchecked Sendable {
    struct Entry: Equatable { let device: UInt64; let motion: TrackpadSystemMotion }
    private let lock = NSLock()
    private var stored: [Entry] = []
    func add(_ device: UInt64, _ motion: TrackpadSystemMotion) { lock.lock(); stored.append(.init(device: device, motion: motion)); lock.unlock() }
    var entries: [Entry] { lock.lock(); defer { lock.unlock() }; return stored }
}

private final class Clock: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = 100.0
    var value: Double {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}

@MainActor private final class StreamDriver: MultitouchDeviceDriving {
    var isAvailable: Bool { true }
    func deviceKeys() -> Set<UInt64> { [1] }
    func startDevices() -> Set<UInt64> { [1] }
    func stopDevices() {}
    func observeHardware(willSleep: @escaping @MainActor () -> Void, changed: @escaping @MainActor (Bool) -> Void) {}
    func stopObservingHardware() {}
}

private final class FakeTap: TrackpadEventTapping {
    private(set) var stopped = 0
    func stop() { stopped += 1 }
}

private let gestureType = CGEventType(rawValue: 29)!
private let dockType = CGEventType(rawValue: 30)!

/// A constructed gesture event with the session fields the system sets; never posted.
private func gesture(_ type: CGEventType, hid: Int64, phase: Int64, motion: Int64 = 0, command: Bool = false) -> CGEvent {
    let event = CGEvent(source: nil)!
    event.setIntegerValueField(CGEventField(rawValue: 55)!, value: Int64(type.rawValue))
    event.setIntegerValueField(CGEventField(rawValue: 110)!, value: hid)
    event.setIntegerValueField(CGEventField(rawValue: 132)!, value: phase)
    event.setIntegerValueField(CGEventField(rawValue: 123)!, value: motion)
    if command { event.flags = .maskCommand }
    return event
}

private func magnify(_ phase: Int64, command: Bool = false) -> CGEvent { gesture(gestureType, hid: 8, phase: phase, command: command) }
private func dockSwipe(_ phase: Int64, motion: Int64 = 1) -> CGEvent { gesture(dockType, hid: 23, phase: phase, motion: motion) }

private func twoFingers(_ spread: Double) -> [SwitcherGestureContact] {
    [.init(id: 1, x: 0.5 - spread, y: 0.5), .init(id: 2, x: 0.5 + spread, y: 0.5)]
}

private func contacts(_ count: Int) -> [SwitcherGestureContact] {
    (0..<count).map { SwitcherGestureContact(id: Int32($0 + 1), x: 0.3 + Double($0) * 0.1, y: 0.5) }
}

final class TrackpadMotionHandlerTests: XCTestCase {
    private let clock = Clock()
    private lazy var fingers = TrackpadFingerMonitor(now: { [clock] in clock.value })
    private let command = KeyState()
    private let silenced = Silenced()
    private let secure = KeyState()
    private lazy var handler = TrackpadMotionHandler(fingers: fingers, now: { [clock] in clock.value }, secureInput: { [secure] in secure.read() },
                                                     commandDown: { [command] in command.read() },
                                                     silence: { [silenced] device, motion in silenced.add(device, motion) })

    private func context(application: String? = "com.example.browser") -> TrackpadSystemMotionPolicy.Context {
        var settings = TrackpadGestureSettings()
        settings.enabled = true
        settings.blockSystemZoom = true
        settings.blockSystemSpacesSwipe = true
        settings.set(.init(.closeTab), for: .pinchClose, application: "com.example.browser")
        settings.set(.init(.reopenTab), for: .pinchOpen, application: "com.example.browser")
        settings.set(.init(.leftSidebar), for: .swipeRight, application: nil)
        settings.set(.init(.rightSidebar), for: .swipeLeft, application: nil)
        return .init(settings: settings, application: application, availableActions: [.closeTab, .reopenTab, .leftSidebar, .rightSidebar],
                     accepting: true)
    }

    private func passes(_ type: CGEventType, _ event: CGEvent) -> Bool { handler.handle(type, event) === event }

    func testTheFieldsAreReadFromTheEvent() {
        XCTAssertEqual(TrackpadMotionHandler.motionEvent(gestureType, magnify(1, command: true)),
                       .init(motion: .zoom, phase: .began, command: true))
        XCTAssertEqual(TrackpadMotionHandler.motionEvent(dockType, dockSwipe(4, motion: 2)),
                       .init(motion: .spacesSwipe, phase: .ended, horizontal: false))
        XCTAssertNil(TrackpadMotionHandler.motionEvent(gestureType, gesture(gestureType, hid: 5, phase: 1)), "rotation")
        XCTAssertNil(TrackpadMotionHandler.motionEvent(.scrollWheel, magnify(1)), "the event type decides, not the fields")
    }

    func testAPinchMacPocketRunsDropsTheWholeZoomSequence() {
        handler.publish(context())
        fingers.record(device: 1, contacts: contacts(2), claim: .pending)
        XCTAssertFalse(passes(gestureType, magnify(1)))
        // The fingers lift before the end arrives; the end follows its start anyway.
        fingers.record(device: 1, contacts: [], claim: nil)
        clock.value += 1
        XCTAssertFalse(passes(gestureType, magnify(2)))
        XCTAssertFalse(passes(gestureType, magnify(4)))
        XCTAssertTrue(passes(gestureType, magnify(2)), "the sequence ended")
    }

    func testZoomPassesElsewhereWithCommandWhenStaleOrReadAsRotation() {
        handler.publish(context(application: "com.example.maps"))
        fingers.record(device: 1, contacts: contacts(2), claim: .pending)
        XCTAssertTrue(passes(gestureType, magnify(1)), "no pinch assigned in this app")
        XCTAssertTrue(passes(gestureType, magnify(4)))
        handler.publish(context())
        XCTAssertTrue(passes(gestureType, magnify(1, command: true)), "⌘ at the start lets macOS zoom")
        XCTAssertTrue(passes(gestureType, magnify(2)), "and the rest of that sequence")
        XCTAssertTrue(passes(gestureType, magnify(4)))
        fingers.record(device: 1, contacts: contacts(2), claim: .rotation)
        XCTAssertTrue(passes(gestureType, magnify(1)))
        XCTAssertTrue(passes(gestureType, magnify(4)))
        fingers.record(device: 1, contacts: contacts(2), claim: .pinch)
        clock.value += 0.2
        XCTAssertTrue(passes(gestureType, magnify(1)), "stale finger data: fail open")
        XCTAssertTrue(passes(gestureType, magnify(4)))
    }

    func testOnlyAHorizontalFourFingerDockSwipeIsDropped() {
        handler.publish(context())
        fingers.record(device: 1, contacts: contacts(4), claim: .swipe)
        XCTAssertTrue(passes(dockType, dockSwipe(1, motion: 2)), "Mission Control")
        XCTAssertTrue(passes(dockType, dockSwipe(4, motion: 2)))
        XCTAssertFalse(passes(dockType, dockSwipe(1)))
        XCTAssertFalse(passes(dockType, dockSwipe(2)))
        XCTAssertFalse(passes(dockType, dockSwipe(8)), "cancelled ends it")
        fingers.record(device: 1, contacts: contacts(3), claim: .other)
        XCTAssertTrue(passes(dockType, dockSwipe(1)), "Spaces on three fingers")
        XCTAssertTrue(passes(dockType, dockSwipe(4)))
    }

    func testOtherEventsAndUnknownGesturesPassUntouched() {
        handler.publish(context())
        fingers.record(device: 1, contacts: contacts(2), claim: .pending)
        XCTAssertTrue(passes(gestureType, gesture(gestureType, hid: 5, phase: 1)))
        XCTAssertTrue(passes(gestureType, gesture(gestureType, hid: 61, phase: 0)))
        XCTAssertTrue(passes(gestureType, magnify(2)), "a middle with no start passes")
    }

    func testCommandHeldInTheSessionCountsEvenWithoutTheEventsFlag() {
        handler.publish(context())
        fingers.record(device: 1, contacts: contacts(2), claim: .pending)
        command.value = true
        XCTAssertTrue(passes(gestureType, magnify(1)))
        command.value = false
        XCTAssertTrue(passes(gestureType, magnify(2)), "⌘ released mid-gesture: the sequence still passes")
        XCTAssertTrue(passes(gestureType, magnify(4)))
        XCTAssertFalse(passes(gestureType, magnify(1)))
        command.value = true
        XCTAssertFalse(passes(gestureType, magnify(4)), "⌘ pressed mid-gesture does not release a held sequence")
    }

    func testCommandYieldsTheMotionAndSilencesMacPocketsGestureInThatTouch() {
        handler.publish(context())
        fingers.record(device: 4, contacts: contacts(2), claim: .pending)
        XCTAssertTrue(passes(gestureType, magnify(1, command: true)))
        XCTAssertEqual(silenced.entries, [.init(device: 4, motion: .zoom)])
        XCTAssertTrue(passes(gestureType, magnify(2)))
        XCTAssertTrue(passes(gestureType, magnify(4)))
        XCTAssertEqual(silenced.entries.count, 1, "decided once, at the start")
        fingers.record(device: 4, contacts: contacts(4), claim: .pending)
        command.value = true
        XCTAssertTrue(passes(dockType, dockSwipe(1)), "⌘ read from the session works the same")
        XCTAssertEqual(silenced.entries.last, .init(device: 4, motion: .spacesSwipe))
    }

    func testCommandSilencesNothingWhereNoOptionCoversTheMotion() {
        var off = context()
        off.settings.blockSystemZoom = false
        handler.publish(off)
        fingers.record(device: 4, contacts: contacts(2), claim: .pending)
        XCTAssertTrue(passes(gestureType, magnify(1, command: true)))
        XCTAssertTrue(passes(gestureType, magnify(4)))
        handler.publish(context(application: "com.example.maps"))
        XCTAssertTrue(passes(gestureType, magnify(1, command: true)))
        XCTAssertTrue(passes(gestureType, magnify(4)))
        fingers.record(device: 4, contacts: contacts(2), claim: .rotation)
        handler.publish(context())
        XCTAssertTrue(passes(gestureType, magnify(1, command: true)))
        XCTAssertEqual(silenced.entries, [], "MacPocket's gesture runs as usual")
    }

    func testSecureInputAtTheStartPassesTheWholeSequence() {
        handler.publish(context())
        fingers.record(device: 4, contacts: contacts(2), claim: .pending)
        secure.value = true
        XCTAssertTrue(passes(gestureType, magnify(1)), "a password field anywhere: macOS's gesture is left alone")
        secure.value = false
        XCTAssertTrue(passes(gestureType, magnify(2)))
        XCTAssertTrue(passes(gestureType, magnify(4)))
        secure.value = true
        XCTAssertTrue(passes(gestureType, magnify(1, command: true)))
        XCTAssertTrue(passes(gestureType, magnify(4)))
        XCTAssertEqual(silenced.entries, [], "nor is MacPocket's gesture silenced")
        secure.value = false
        XCTAssertFalse(passes(gestureType, magnify(1)))
        secure.value = true
        XCTAssertFalse(passes(gestureType, magnify(4)), "turning on mid-gesture does not split a held sequence")
    }

    func testSystemStateIsReadOnlyWhenTheMotionIsMacPocketsAndOnlyAtTheStart() {
        handler.publish(context(application: "com.example.maps"))
        fingers.record(device: 4, contacts: contacts(2), claim: .pending)
        XCTAssertTrue(passes(gestureType, magnify(1)))
        XCTAssertTrue(passes(gestureType, magnify(4)))
        XCTAssertEqual(command.reads + secure.reads, 0, "not MacPocket's motion: no system calls")
        handler.publish(context())
        XCTAssertTrue(passes(gestureType, magnify(1, command: true)))
        XCTAssertEqual(command.reads, 0, "the event's own ⌘ flag already decides")
        XCTAssertTrue(passes(gestureType, magnify(4)))
        XCTAssertFalse(passes(gestureType, magnify(1)))
        XCTAssertFalse(passes(gestureType, magnify(2)))
        XCTAssertFalse(passes(gestureType, magnify(4)))
        XCTAssertEqual(command.reads, 1, "read once, for the held-back start")
    }

    func testAStaleMayBeginDoesNotDecideALaterBegan() {
        handler.publish(context())
        fingers.record(device: 4, contacts: contacts(2), claim: .pending)
        XCTAssertFalse(passes(gestureType, magnify(128)))
        clock.value += 0.5
        fingers.record(device: 4, contacts: contacts(2), claim: .rotation)
        XCTAssertTrue(passes(gestureType, magnify(1)), "decided again: the touch is a rotation now")
        XCTAssertTrue(passes(gestureType, magnify(4)))
    }

    /// AppKit itself reads the type and fields the handler relies on (ADR 0013). Constructed only, never posted.
    func testAppKitDecodesTheConstructedEventAsMagnify() throws {
        for (raw, phase) in [(Int64(1), NSEvent.Phase.began), (2, .changed), (4, .ended), (8, .cancelled), (128, .mayBegin)] {
            let event = magnify(raw)
            let decoded = try XCTUnwrap(NSEvent(cgEvent: event))
            XCTAssertEqual(decoded.type, .magnify)
            XCTAssertEqual(decoded.phase, phase)
            XCTAssertNotNil(TrackpadMotionHandler.motionEvent(gestureType, event))
        }
        let withCommand = try XCTUnwrap(NSEvent(cgEvent: magnify(1, command: true)))
        XCTAssertTrue(withCommand.modifierFlags.contains(.command))
        XCTAssertEqual(NSEvent(cgEvent: gesture(gestureType, hid: 5, phase: 1))?.type, .rotate, "HID type 5 is rotation, which passes")
    }

    func testANewOrRemovedTapForgetsHeldSequences() {
        handler.publish(context())
        fingers.record(device: 1, contacts: contacts(2), claim: .pending)
        XCTAssertFalse(passes(gestureType, magnify(1)))
        handler.attach(nil)
        XCTAssertTrue(passes(gestureType, magnify(2)), "a sequence that began under the old tap passes")
        XCTAssertTrue(passes(gestureType, magnify(4)))
        XCTAssertFalse(passes(gestureType, magnify(128)), "a may-begin decides to hold back, but…")
        handler.attach(nil)
        handler.publish(context(application: "com.example.maps"))
        XCTAssertTrue(passes(gestureType, magnify(1)), "…a began under a new tap decides afresh, not from an old may-begin")
        XCTAssertTrue(passes(gestureType, magnify(4)))
    }

    func testReenablingLetsTheRestOfAHeldSequenceThrough() {
        handler.publish(context())
        fingers.record(device: 1, contacts: contacts(2), claim: .pinch)
        XCTAssertFalse(passes(gestureType, magnify(1)))
        handler.reenable()
        XCTAssertTrue(passes(gestureType, magnify(2)), "events passed while the tap was off; the end must reach the app too")
        XCTAssertTrue(passes(gestureType, magnify(4)))
    }
}

@MainActor final class TrackpadMotionTapServiceTests: XCTestCase {
    func testTheTapExistsOnlyWhileAnOptionHasItsMotionAssigned() {
        let defaults = temporaryDefaults()
        let tap = FakeTap()
        var starts = 0
        var refuse = false
        let hub = TrackpadContactHub()
        // A stopped clock: a reading is current for 0.1 s, which a loaded machine can spend between two lines here.
        let clock = Clock()
        let service = TrackpadGestureService(defaults: defaults, stream: TrackpadContactStream(driver: StreamDriver(), hub: hub),
                                             executor: RecordingInputActions(defaults: defaults), usesHardware: false,
                                             frontmostApplication: { "com.example.browser" }, systemPreferences: { [] },
                                             fingers: TrackpadFingerMonitor(now: { clock.value }), secureInput: { false },
                                             startMotionTap: { _ in
                                                 starts += 1
                                                 return refuse ? nil : tap
                                             })
        service.start()
        service.settings.enabled = true
        service.settings.blockSystemZoom = true
        XCTAssertEqual(starts, 0, "no pinch assigned: no tap")
        service.settings.set(.init(.closeTab), for: .pinchClose, application: nil)
        XCTAssertEqual(starts, 1, "the tap waits for events once one direction is assigned somewhere")
        service.settings.set(.init(.reopenTab), for: .pinchOpen, application: nil)
        XCTAssertEqual(starts, 1)
        XCTAssertEqual(service.moduleDiagnosticResources["motionTap"], 1)
        XCTAssertEqual(service.moduleDiagnosticResources["frontmostObserver"], 1)
        XCTAssertEqual(service.moduleDiagnosticResources["permissionTimer"], 1, "trust is followed while a tap is wanted")

        // The relay's reading of the touch reaches the tap's handler.
        hub.deliver(device: 1, contacts: [], timestamp: 1)
        hub.deliver(device: 1, contacts: contacts(2), timestamp: 1.01)
        XCTAssertNil(service.diagnosticMotion(gestureType, magnify(1)), "a pending two-finger touch: zoom held back")
        XCTAssertNil(service.diagnosticMotion(gestureType, magnify(4)))
        XCTAssertNotNil(service.diagnosticMotion(gestureType, magnify(1, command: true)))
        XCTAssertNotNil(service.diagnosticMotion(gestureType, magnify(4)))

        service.settings.pinchFingers = 3
        XCTAssertEqual(tap.stopped, 1, "a three-finger pinch never meets the system zoom")
        XCTAssertEqual(service.moduleDiagnosticResources["motionTap"], 0)
        service.settings.pinchFingers = 2
        XCTAssertEqual(starts, 2)
        service.settings.blockSystemZoom = false
        XCTAssertEqual(tap.stopped, 2, "turning the option off removes the tap at once")

        refuse = true
        service.settings.blockSystemZoom = true
        XCTAssertTrue(service.motionTapFailed)
        XCTAssertEqual(starts, 3)
        service.settings.blockSystemZoom = false
        XCTAssertFalse(service.motionTapFailed, "nothing to report once the option is off")
        refuse = false
        service.settings.blockSystemZoom = true
        XCTAssertEqual(service.moduleDiagnosticResources["motionTap"], 1)
        service.stopForModule()
        XCTAssertEqual(tap.stopped, 3)
        XCTAssertTrue(service.moduleDiagnosticResources.values.allSatisfy { $0 == 0 })
    }

    func testAPinchStartedWithCommandZoomsAndRunsNoActionInThatTouchOnly() async {
        let defaults = temporaryDefaults()
        let recorder = RecordingInputActions(defaults: defaults)
        let hub = TrackpadContactHub()
        let clock = Clock()
        let service = TrackpadGestureService(defaults: defaults, stream: TrackpadContactStream(driver: StreamDriver(), hub: hub),
                                             executor: recorder, usesHardware: false, frontmostApplication: { "com.example.browser" },
                                             systemPreferences: { [] }, fingers: TrackpadFingerMonitor(now: { clock.value }),
                                             secureInput: { false }, startMotionTap: { _ in FakeTap() })
        service.start()
        service.settings.enabled = true
        service.settings.set(.init(.reopenTab), for: .pinchOpen, application: nil)
        service.settings.set(.init(.closeTab), for: .pinchClose, application: nil)
        func spread(_ start: Double, command: Bool) -> (start: CGEvent?, end: CGEvent?) {
            clock.value = 100 + start   // the finger monitor's time moves with the frames, and stops between them
            hub.deliver(device: 1, contacts: [], timestamp: start)
            hub.deliver(device: 1, contacts: twoFingers(0.1), timestamp: start + 0.01)
            let began = service.diagnosticMotion(gestureType, magnify(1, command: command))
            for step in 1...10 { hub.deliver(device: 1, contacts: twoFingers(0.1 + Double(step) * 0.01), timestamp: start + 0.01 + Double(step) * 0.01) }
            let ended = service.diagnosticMotion(gestureType, magnify(4))
            hub.deliver(device: 1, contacts: [], timestamp: start + 0.2)
            return (began, ended)
        }
        // An action reaches the recorder through the main queue, which can take any time under load, so the checks
        // below wait for it. Only the check that nothing ran waits a fixed time; an action that arrives later still
        // shows up in the exact list at the end.
        func settle() async { try? await Task.sleep(for: .milliseconds(120)) }

        // Option off: ⌘ changes nothing; macOS zooms and the action runs, as before.
        var result = spread(1, command: true)
        await waitUntil { recorder.performed.count == 1 }
        XCTAssertTrue(result.start != nil && result.end != nil)
        XCTAssertEqual(recorder.performed.map(\.action), [.reopenTab])

        service.settings.blockSystemZoom = true
        result = spread(2, command: true)
        await settle()
        XCTAssertTrue(result.start != nil && result.end != nil, "⌘: macOS zooms")
        XCTAssertEqual(recorder.performed.count, 1, "and MacPocket's pinch stays silent in that touch")

        result = spread(3, command: false)
        await waitUntil { recorder.performed.count == 2 }
        XCTAssertTrue(result.start == nil && result.end == nil, "without ⌘ the zoom is held back")
        XCTAssertEqual(recorder.performed.map(\.action), [.reopenTab, .reopenTab], "and the action runs again")
        service.stopForModule()
    }

    func testWithoutHardwareNoRealTapIsEverCreated() {
        let defaults = temporaryDefaults()
        let service = TrackpadGestureService(defaults: defaults, stream: TrackpadContactStream(driver: StreamDriver(), hub: TrackpadContactHub()),
                                             usesHardware: false, systemPreferences: { [] }, secureInput: { false })
        service.start()
        service.settings.enabled = true
        service.settings.blockSystemSpacesSwipe = true
        service.settings.set(.init(.leftSidebar), for: .swipeRight, application: nil)
        XCTAssertEqual(service.moduleDiagnosticResources["motionTap"], 0)
        XCTAssertFalse(service.motionTapFailed)
        service.stopForModule()
        XCTAssertTrue(service.moduleDiagnosticResources.values.allSatisfy { $0 == 0 })
    }
}

/// The full-screen ⌘ tip: offered from the tap's thread only for a dropped Spaces swipe, shown on the main actor
/// only in a full-screen app, at most three times.
@MainActor final class TrackpadFullScreenTipServiceTests: XCTestCase {
    private final class Offers: @unchecked Sendable {
        private let lock = NSLock()
        private var stored = 0
        func add() { lock.lock(); stored += 1; lock.unlock() }
        var count: Int { lock.lock(); defer { lock.unlock() }; return stored }
    }

    func testTheHandlerOffersOnlyADroppedBeganWhileArmedOncePerBurst() {
        let clock = Clock()
        let fingers = TrackpadFingerMonitor(now: { [clock] in clock.value })
        let offers = Offers()
        let handler = TrackpadMotionHandler(fingers: fingers, now: { [clock] in clock.value }, secureInput: { false }, commandDown: { false },
                                            silence: { _, _ in }, offerTip: { [offers] in offers.add() })
        var settings = TrackpadGestureSettings()
        settings.enabled = true
        settings.blockSystemSpacesSwipe = true
        settings.set(.init(.leftSidebar), for: .swipeRight, application: nil)
        settings.set(.init(.rightSidebar), for: .swipeLeft, application: nil)
        handler.publish(.init(settings: settings, application: "com.example.video", availableActions: [.leftSidebar, .rightSidebar], accepting: true))
        func swipe() -> Bool {
            fingers.record(device: 1, contacts: contacts(4), claim: .pending)
            let mayBegin = handler.handle(dockType, dockSwipe(128)) == nil
            let began = handler.handle(dockType, dockSwipe(1)) == nil
            _ = handler.handle(dockType, dockSwipe(4))
            return mayBegin && began
        }
        XCTAssertTrue(swipe())
        XCTAssertEqual(offers.count, 0, "not armed")
        handler.armTip(true)
        clock.value += 1
        XCTAssertTrue(swipe())
        XCTAssertEqual(offers.count, 1, "the began, not the may-begin")
        clock.value += 1
        XCTAssertTrue(swipe())
        XCTAssertEqual(offers.count, 1, "one hop per burst")
        clock.value += TrackpadFullScreenTipTrigger.minimumInterval
        fingers.record(device: 1, contacts: contacts(3), claim: .pending)
        XCTAssertNotNil(handler.handle(dockType, dockSwipe(1)), "three fingers: not MacPocket's swipe")
        _ = handler.handle(dockType, dockSwipe(4))
        XCTAssertEqual(offers.count, 1, "a swipe that went to macOS offers nothing")
    }

    func testTheServiceShowsTheTipOnlyInFullScreenAndAtMostThreeTimes() async {
        let defaults = temporaryDefaults()
        let hub = TrackpadContactHub()
        @MainActor final class Window { var fullScreen: Bool? = false; var shown: [String] = []; var reads = 0 }
        let window = Window()
        let clock = Clock()
        let service = TrackpadGestureService(defaults: defaults, stream: TrackpadContactStream(driver: StreamDriver(), hub: hub),
                                             executor: RecordingInputActions(defaults: defaults), usesHardware: false,
                                             frontmostApplication: { "com.example.video" }, systemPreferences: { [] },
                                             fingers: TrackpadFingerMonitor(now: { clock.value }), secureInput: { false },
                                             startMotionTap: { _ in FakeTap() }, frontmostIsFullScreen: { window.reads += 1; return window.fullScreen },
                                             showTip: { window.shown.append($0) })
        service.start()
        service.settings.enabled = true
        service.settings.blockSystemSpacesSwipe = true
        service.settings.set(.init(.leftSidebar), for: .swipeRight, application: nil)
        service.settings.set(.init(.rightSidebar), for: .swipeLeft, application: nil)
        var time = 1.0
        func swipe() async {
            // The motion handler reads the finger monitor's clock, which moves only with the frames.
            clock.value = 100 + time
            hub.deliver(device: 1, contacts: [], timestamp: time)
            hub.deliver(device: 1, contacts: contacts(4), timestamp: time + 0.01)
            XCTAssertNil(service.diagnosticMotion(dockType, dockSwipe(1)), "held back")
            _ = service.diagnosticMotion(dockType, dockSwipe(4))
            hub.deliver(device: 1, contacts: [], timestamp: time + 0.2)
            time += 1
        }
        await swipe()
        await waitUntil { window.reads == 1 }
        XCTAssertEqual(window.reads, 1, "the dropped swipe reached the main actor, which read the window once")
        XCTAssertEqual(window.shown, [], "not full screen")
        XCTAssertEqual(TrackpadFullScreenTip.shownCount(in: defaults), 0)
        window.fullScreen = true
        for _ in 0..<5 {
            // An offer made while the previous check still runs is dropped, so each one waits for its check: the check
            // reads the window and finishes in the same main-actor turn. Once three were shown, no check starts.
            let readsBefore = window.reads
            service.diagnosticOfferFullScreenTip()
            await waitUntil { window.reads > readsBefore || TrackpadFullScreenTip.shownCount(in: defaults) >= 3 }
        }
        XCTAssertEqual(window.shown.count, 3, "at most three, in all")
        XCTAssertEqual(Set(window.shown).count, 1)
        XCTAssertEqual(TrackpadFullScreenTip.shownCount(in: defaults), 3)
        service.stopForModule()
    }
}

/// Waits until `condition` holds, polling the main actor, for at most 30 s. Under load a hop through the main
/// queue can take far longer than any fixed pause; the time limit only ends a test that would otherwise hang.
@MainActor private func waitUntil(_ condition: @MainActor () -> Bool) async {
    let deadline = ContinuousClock.now + .seconds(30)
    while !condition(), ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(10)) }
}
