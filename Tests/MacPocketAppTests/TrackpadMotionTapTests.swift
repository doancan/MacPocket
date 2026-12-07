import XCTest
@testable import MacPocketApp
import MacPocketTestSupport
import MacPocketCore

private final class CommandKey: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = false
    var value: Bool {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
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

private func contacts(_ count: Int) -> [SwitcherGestureContact] {
    (0..<count).map { SwitcherGestureContact(id: Int32($0 + 1), x: 0.3 + Double($0) * 0.1, y: 0.5) }
}

final class TrackpadMotionHandlerTests: XCTestCase {
    private let clock = Clock()
    private lazy var fingers = TrackpadFingerMonitor(now: { [clock] in clock.value })
    private let command = CommandKey()
    private lazy var handler = TrackpadMotionHandler(fingers: fingers, commandDown: { [command] in command.value })

    private func context(application: String? = "com.example.browser") -> TrackpadSystemMotionPolicy.Context {
        var settings = TrackpadGestureSettings()
        settings.enabled = true
        settings.blockSystemZoom = true
        settings.blockSystemSpacesSwipe = true
        settings.set(.init(.closeTab), for: .pinchClose, application: "com.example.browser")
        settings.set(.init(.leftSidebar), for: .swipeRight, application: nil)
        return .init(settings: settings, application: application, availableActions: [.closeTab, .leftSidebar], accepting: true)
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
        let service = TrackpadGestureService(defaults: defaults, stream: TrackpadContactStream(driver: StreamDriver(), hub: hub),
                                             executor: RecordingInputActions(defaults: defaults), usesHardware: false,
                                             frontmostApplication: { "com.example.browser" }, systemPreferences: { [] }, secureInput: { false },
                                             startMotionTap: { _ in
                                                 starts += 1
                                                 return refuse ? nil : tap
                                             })
        service.start()
        service.settings.enabled = true
        service.settings.blockSystemZoom = true
        XCTAssertEqual(starts, 0, "no pinch assigned: no tap")
        service.settings.set(.init(.closeTab), for: .pinchClose, application: nil)
        XCTAssertEqual(starts, 1)
        XCTAssertEqual(service.moduleDiagnosticResources["motionTap"], 1)
        XCTAssertEqual(service.moduleDiagnosticResources["frontmostObserver"], 1)
        XCTAssertEqual(service.moduleDiagnosticResources["clickTimer"], 1, "trust is followed while a tap is wanted")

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
