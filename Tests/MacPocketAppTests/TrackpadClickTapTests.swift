import XCTest
@testable import MacPocketApp
import MacPocketTestSupport
import MacPocketCore

/// A value shared with the handler's closures, which run on the tap thread in the app.
private final class Shared<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value {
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

private final class FakeClickTap: TrackpadEventTapping {
    private(set) var stopped = 0
    func stop() { stopped += 1 }
}

/// Constructed events only: nothing here is posted.
private func mouse(_ type: CGEventType) -> CGEvent {
    CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: .zero, mouseButton: .left)!
}

private func contacts(_ count: Int) -> [SwitcherGestureContact] {
    (0..<count).map { SwitcherGestureContact(id: Int32($0 + 1), x: 0.3 + Double($0) * 0.1, y: 0.5) }
}

final class TrackpadClickHandlerTests: XCTestCase {
    private let clock = Shared(100.0)
    private let secure = Shared(false)
    private let performed = Shared<[MouseButtonBinding]>([])
    private let idle = Shared(0)
    private let leftDown = Shared(true)
    private let released = Shared(0)
    private lazy var fingers = TrackpadFingerMonitor(now: { [clock] in clock.value })
    private lazy var handler = TrackpadClickHandler(fingers: fingers, now: { [clock] in clock.value }, secureInput: { [secure] in secure.value },
                                                    perform: { [performed] in performed.value.append($0) }, becameIdle: { [idle] in idle.value += 1 },
                                                    leftButtonIsDown: { [leftDown] in leftDown.value }, releaseMiddleButton: { [released] _ in released.value += 1 })

    private func snapshot(_ action: MouseButtonAction, application: String? = "com.example.browser", excluded: [String] = [],
                          accepting: Bool = true) -> TrackpadClickHandler.Snapshot {
        var settings = TrackpadGestureSettings()
        settings.enabled = true
        settings.set(.init(action), for: .threeFingerClick, application: nil)
        settings.excludedBundleIDs = excluded
        return .init(settings: settings, application: application, availableActions: [action], accepting: accepting)
    }

    private func press(_ count: Int) { fingers.record(device: 7, contacts: contacts(count)) }

    private func marker(_ event: CGEvent) -> Int64 { event.getIntegerValueField(.eventSourceUserData) }
    private func button(_ event: CGEvent) -> Int64 { event.getIntegerValueField(.mouseEventButtonNumber) }

    func testAThreeFingerPressBecomesAMarkedMiddleClickFromDownToUp() throws {
        handler.publish(snapshot(.middleClick))
        press(3)
        let down = try XCTUnwrap(handler.handle(.leftMouseDown, mouse(.leftMouseDown)))
        XCTAssertEqual(down.type, .otherMouseDown)
        XCTAssertEqual(button(down), 2)
        XCTAssertEqual(marker(down), SystemInputActions.marker, "MacPocket's mouse-button tap ignores marked events")
        let drag = try XCTUnwrap(handler.handle(.leftMouseDragged, mouse(.leftMouseDragged)))
        XCTAssertEqual(drag.type, .otherMouseDragged)
        XCTAssertEqual(button(drag), 2)
        // Mid-click the fingers change and the click is turned off: the release still matches the press.
        press(1)
        handler.publish(snapshot(.native, accepting: false))
        XCTAssertEqual(idle.value, 0)
        let up = try XCTUnwrap(handler.handle(.leftMouseUp, mouse(.leftMouseUp)))
        XCTAssertEqual(up.type, .otherMouseUp)
        XCTAssertEqual(button(up), 2)
        XCTAssertEqual(marker(up), SystemInputActions.marker)
        XCTAssertTrue(handler.isIdle)
        XCTAssertEqual(idle.value, 1, "the service hears when the last converted press is released")
        XCTAssertTrue(performed.value.isEmpty, "a rewritten click posts nothing")
    }

    func testAnOptionClickKeepsTheLeftButtonAndAddsOption() throws {
        handler.publish(snapshot(.optionClick))
        press(3)
        let down = try XCTUnwrap(handler.handle(.leftMouseDown, mouse(.leftMouseDown)))
        XCTAssertEqual(down.type, .leftMouseDown)
        XCTAssertTrue(down.flags.contains(.maskAlternate))
        let up = try XCTUnwrap(handler.handle(.leftMouseUp, mouse(.leftMouseUp)))
        XCTAssertEqual(up.type, .leftMouseUp)
        XCTAssertTrue(up.flags.contains(.maskAlternate))
    }

    func testAnyOtherActionSwallowsTheClickAndRunsOnce() {
        handler.publish(snapshot(.missionControl))
        press(3)
        XCTAssertNil(handler.handle(.leftMouseDown, mouse(.leftMouseDown)))
        XCTAssertNil(handler.handle(.leftMouseDragged, mouse(.leftMouseDragged)))
        XCTAssertNil(handler.handle(.leftMouseUp, mouse(.leftMouseUp)))
        XCTAssertEqual(performed.value, [.init(.missionControl)])
    }

    func testUncertainPressesPassUntouched() throws {
        handler.publish(snapshot(.middleClick))
        func passes(_ message: String) throws {
            let down = try XCTUnwrap(handler.handle(.leftMouseDown, mouse(.leftMouseDown)), message)
            XCTAssertEqual(down.type, .leftMouseDown, message)
            XCTAssertEqual(marker(down), 0, message)
            XCTAssertFalse(down.flags.contains(.maskAlternate), message)
            XCTAssertEqual(try XCTUnwrap(handler.handle(.leftMouseUp, mouse(.leftMouseUp))).type, .leftMouseUp, message)
        }
        try passes("no finger data")
        press(2)
        try passes("two fingers")
        press(4)
        try passes("four fingers")
        press(3)
        clock.value += 0.2
        try passes("stale finger data")
        press(3)
        fingers.record(device: 7, contacts: nil)
        try passes("an unreadable frame")
        press(3)
        secure.value = true
        try passes("secure input")
        secure.value = false
        handler.publish(snapshot(.middleClick, excluded: ["com.example.browser"]))
        try passes("an excluded frontmost app")
        handler.publish(snapshot(.middleClick, accepting: false))
        try passes("module stopped or Accessibility missing")
        var unavailable = snapshot(.clipboard)
        unavailable.availableActions = []
        handler.publish(unavailable)
        try passes("an action that cannot run")
        XCTAssertTrue(performed.value.isEmpty)
        XCTAssertEqual(handler.secondsSinceConversion, .infinity)
    }

    func testMarkedAndOtherEventsPassWithoutTouchingThePress() throws {
        handler.publish(snapshot(.middleClick))
        press(3)
        _ = handler.handle(.leftMouseDown, mouse(.leftMouseDown))
        let synthetic = mouse(.leftMouseUp)
        synthetic.setIntegerValueField(.eventSourceUserData, value: SystemInputActions.marker)
        XCTAssertEqual(try XCTUnwrap(handler.handle(.leftMouseUp, synthetic)).type, .leftMouseUp)
        let other = mouse(.otherMouseDown)
        XCTAssertEqual(try XCTUnwrap(handler.handle(.otherMouseDown, other)).type, .otherMouseDown)
        XCTAssertFalse(handler.isIdle)
        XCTAssertEqual(try XCTUnwrap(handler.handle(.leftMouseUp, mouse(.leftMouseUp))).type, .otherMouseUp)
    }

    func testAReEnabledTapKeepsAPressThatIsStillDown() throws {
        handler.publish(snapshot(.middleClick))
        press(3)
        _ = handler.handle(.leftMouseDown, mouse(.leftMouseDown))
        handler.reenable()
        XCTAssertFalse(handler.isIdle)
        XCTAssertEqual(released.value, 0)
        XCTAssertEqual(try XCTUnwrap(handler.handle(.leftMouseUp, mouse(.leftMouseUp))).type, .otherMouseUp)
        XCTAssertEqual(released.value, 0, "the real release did it")
    }

    func testAReleaseLostWhileTheTapWasOffIsOwedToTheSystem() throws {
        handler.publish(snapshot(.middleClick))
        press(3)
        _ = handler.handle(.leftMouseDown, mouse(.leftMouseDown))
        leftDown.value = false
        handler.reenable()
        XCTAssertEqual(released.value, 1, "the middle button the system still holds is lifted")
        XCTAssertTrue(handler.isIdle)
        XCTAssertEqual(idle.value, 1)
        handler.reenable()
        XCTAssertEqual(released.value, 1, "only once")
    }

    func testANewPressAfterALostReleaseLiftsTheMiddleButtonFirst() throws {
        handler.publish(snapshot(.middleClick))
        press(3)
        _ = handler.handle(.leftMouseDown, mouse(.leftMouseDown))
        press(1)
        let next = try XCTUnwrap(handler.handle(.leftMouseDown, mouse(.leftMouseDown)))
        XCTAssertEqual(released.value, 1)
        XCTAssertEqual(next.type, .leftMouseDown, "a one-finger press is a plain click")
        XCTAssertTrue(handler.isIdle)
        handler.publish(snapshot(.optionClick))
        press(3)
        _ = handler.handle(.leftMouseDown, mouse(.leftMouseDown))
        _ = handler.handle(.leftMouseDown, mouse(.leftMouseDown))
        XCTAssertEqual(released.value, 1, "a lost ⌥-click owes nothing: the left button was never replaced")
    }

    func testAConversionIsRememberedForTheTapGuard() {
        handler.publish(snapshot(.middleClick))
        press(3)
        _ = handler.handle(.leftMouseDown, mouse(.leftMouseDown))
        clock.value += 0.05
        XCTAssertEqual(handler.secondsSinceConversion, 0.05, accuracy: 1e-9)
    }
}

@MainActor
final class TrackpadClickServiceTests: XCTestCase {
    private let clock = Shared(50.0)

    private func makeService(_ defaults: UserDefaults, recorder: RecordingInputActions) -> (TrackpadGestureService, TrackpadContactHub) {
        let hub = TrackpadContactHub()
        let stream = TrackpadContactStream(driver: StreamDriver(), hub: hub)
        let service = TrackpadGestureService(defaults: defaults, stream: stream, executor: recorder, usesHardware: false,
                                             secondsSinceLeftClick: { .infinity }, frontmostApplication: { "com.example.browser" },
                                             systemPreferences: { [] }, fingers: TrackpadFingerMonitor(now: { [clock] in clock.value }),
                                             secureInput: { false })
        return (service, hub)
    }

    func testTheClickAloneListensForFingersButNeverCreatesATapInTests() {
        let defaults = temporaryDefaults()
        let (service, _) = makeService(defaults, recorder: RecordingInputActions(defaults: defaults))
        service.start()
        service.settings.bindings = [:]
        service.settings.enabled = true
        XCTAssertFalse(service.listening)
        service.settings.set(.init(.middleClick), for: .threeFingerClick, application: nil)
        XCTAssertTrue(service.listening, "finger counts need the contact stream")
        XCTAssertNil(service.activeConfiguration, "the arbiter is not needed for the click")
        XCTAssertEqual(service.moduleDiagnosticResources["clickTap"], 0, "no real tap without hardware")
        service.settings.set(nil, for: .threeFingerClick, application: nil)
        XCTAssertFalse(service.listening)
        service.stopForModule()
        XCTAssertTrue(service.moduleDiagnosticResources.values.allSatisfy { $0 == 0 })
    }

    func testAPhysicalThreeFingerClickRunsItsActionOnceAndSilencesTheTap() async throws {
        let defaults = temporaryDefaults()
        let recorder = RecordingInputActions(defaults: defaults)
        let (service, hub) = makeService(defaults, recorder: recorder)
        service.start()
        service.settings.enabled = true
        service.settings.set(.init(.missionControl), for: .threeFingerClick, application: nil)
        hub.deliver(device: 1, contacts: contacts(3), timestamp: 1)
        XCTAssertNil(service.diagnosticClick(.leftMouseDown, mouse(.leftMouseDown)), "swallowed")
        XCTAssertNil(service.diagnosticClick(.leftMouseUp, mouse(.leftMouseUp)))
        for _ in 0..<50 where recorder.performed.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(recorder.performed.map(\.action), [.missionControl])
        // The same touch also looks like a three-finger tap to the arbiter: it must not act a second time.
        service.handle(.tap(.threeFingerTap, half: .left))
        XCTAssertEqual(recorder.performed.count, 1)
        service.stopForModule()
    }

    func testTheTapOutlivesTheSettingsUntilAConvertedPressIsReleased() async throws {
        let defaults = temporaryDefaults()
        let tap = FakeClickTap()
        var starts = 0
        let hub = TrackpadContactHub()
        let service = TrackpadGestureService(defaults: defaults, stream: TrackpadContactStream(driver: StreamDriver(), hub: hub),
                                             executor: RecordingInputActions(defaults: defaults), usesHardware: false,
                                             frontmostApplication: { "com.example.browser" }, systemPreferences: { [] },
                                             fingers: TrackpadFingerMonitor(now: { [clock] in clock.value }), secureInput: { false },
                                             startClickTap: { _ in starts += 1; return tap })
        service.start()
        service.settings.enabled = true
        XCTAssertEqual(service.moduleDiagnosticResources["clickTap"], 0, "no tap until the click has an action")
        service.settings.set(.init(.middleClick), for: .threeFingerClick, application: "com.example.browser")
        XCTAssertEqual(starts, 1)
        XCTAssertEqual(service.moduleDiagnosticResources["clickTap"], 1)
        XCTAssertEqual(service.moduleDiagnosticResources["frontmostObserver"], 1)
        XCTAssertEqual(service.moduleDiagnosticResources["permissionTimer"], 1)
        hub.deliver(device: 1, contacts: contacts(3), timestamp: 1)
        XCTAssertEqual(service.diagnosticClick(.leftMouseDown, mouse(.leftMouseDown))?.type, .otherMouseDown)
        service.settings.enabled = false
        service.stopForModule()
        XCTAssertEqual(service.moduleDiagnosticResources["clickTap"], 1, "a held middle button keeps the tap")
        XCTAssertEqual(service.moduleDiagnosticResources["clickHeld"], 1)
        XCTAssertEqual(tap.stopped, 0)
        XCTAssertEqual(service.diagnosticClick(.leftMouseUp, mouse(.leftMouseUp))?.type, .otherMouseUp)
        for _ in 0..<50 where tap.stopped == 0 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(tap.stopped, 1, "removed once released")
        XCTAssertTrue(service.moduleDiagnosticResources.values.allSatisfy { $0 == 0 })
        XCTAssertEqual(service.diagnosticClick(.leftMouseDown, mouse(.leftMouseDown))?.type, .leftMouseDown, "off now")
        _ = service.diagnosticClick(.leftMouseUp, mouse(.leftMouseUp))
    }

    func testAnIdleTapGoesAtOnceAndARefusedTapIsReported() {
        let defaults = temporaryDefaults()
        let tap = FakeClickTap()
        var refuse = false
        let service = TrackpadGestureService(defaults: defaults, stream: TrackpadContactStream(driver: StreamDriver(), hub: TrackpadContactHub()),
                                             usesHardware: false, systemPreferences: { [] }, secureInput: { false },
                                             startClickTap: { _ in refuse ? nil : tap })
        service.start()
        service.settings.enabled = true
        service.settings.set(.init(.missionControl), for: .threeFingerClick, application: nil)
        XCTAssertEqual(service.moduleDiagnosticResources["clickTap"], 1)
        service.settings.set(.init(.native), for: .threeFingerClick, application: nil)
        XCTAssertEqual(tap.stopped, 1)
        XCTAssertEqual(service.moduleDiagnosticResources["clickTap"], 0)
        refuse = true
        service.settings.set(.init(.missionControl), for: .threeFingerClick, application: nil)
        XCTAssertTrue(service.clickTapFailed)
        service.settings.enabled = false
        XCTAssertFalse(service.clickTapFailed, "nothing to report once the click is off")
        service.stopForModule()
        XCTAssertTrue(service.moduleDiagnosticResources.values.allSatisfy { $0 == 0 })
    }

    func testTheSystemThreeFingerDragMeansNoTapUntilItIsTurnedOff() {
        let defaults = temporaryDefaults()
        let tap = FakeClickTap()
        var starts = 0
        var drag: [[String: Any]] = [[:], [TrackpadSystemGestures.threeFingerDragKey: 1]]
        let hub = TrackpadContactHub()
        let service = TrackpadGestureService(defaults: defaults, stream: TrackpadContactStream(driver: StreamDriver(), hub: hub),
                                             executor: RecordingInputActions(defaults: defaults), usesHardware: false,
                                             frontmostApplication: { nil }, systemPreferences: { drag },
                                             fingers: TrackpadFingerMonitor(now: { [clock] in clock.value }), secureInput: { false },
                                             startClickTap: { _ in starts += 1; return tap })
        service.start()
        service.settings.bindings = [:]
        service.settings.enabled = true
        service.settings.set(.init(.middleClick), for: .threeFingerClick, application: nil)
        XCTAssertTrue(service.systemThreeFingerDrag)
        XCTAssertEqual(starts, 0, "no tap while the system drags with three fingers")
        XCTAssertFalse(service.listening, "nothing else needs the stream")
        XCTAssertTrue(service.conflicts.contains(.systemThreeFingerDrag), "the row says why")
        hub.deliver(device: 1, contacts: contacts(3), timestamp: 1)
        XCTAssertEqual(service.diagnosticClick(.leftMouseDown, mouse(.leftMouseDown))?.type, .leftMouseDown, "the slot has no effect")
        _ = service.diagnosticClick(.leftMouseUp, mouse(.leftMouseUp))
        // Turned off in System Settings; MacPocket reads it again when it becomes active.
        drag = [[:], [:]]
        service.refreshEnvironment()
        XCTAssertFalse(service.systemThreeFingerDrag)
        XCTAssertEqual(starts, 1, "the saved choice takes effect")
        XCTAssertTrue(service.listening)
        drag = [[TrackpadSystemGestures.threeFingerDragKey: 1]]
        service.refreshEnvironment()
        XCTAssertEqual(tap.stopped, 1, "turned on again: the tap goes")
        XCTAssertFalse(service.listening)
        service.stopForModule()
        XCTAssertTrue(service.moduleDiagnosticResources.values.allSatisfy { $0 == 0 })
    }

    func testTheSystemThreeFingerDragWarningReachesTheService() {
        let defaults = temporaryDefaults()
        let service = TrackpadGestureService(defaults: defaults, stream: TrackpadContactStream(driver: StreamDriver(), hub: TrackpadContactHub()),
                                             usesHardware: false, systemPreferences: { [[TrackpadSystemGestures.threeFingerDragKey: 1]] })
        service.settings.set(.init(.middleClick), for: .threeFingerClick, application: nil)
        XCTAssertTrue(service.conflicts.contains(.systemThreeFingerDrag))
    }
}
