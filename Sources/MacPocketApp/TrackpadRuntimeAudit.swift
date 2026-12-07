#if DEBUG
import AppKit
import MacPocketCore

/// Synthetic contact frames through a fake multitouch driver: no private framework, no real trackpad, no posted
/// input (taps reach a recording executor). The three-finger click and the held-back system zoom are driven through
/// their handlers with constructed events; no event tap is created without hardware.
@MainActor enum TrackpadRuntimeAudit {
    static func run() async -> [String: Bool] {
        guard ModuleRuntimeAudit.requested else { return [:] }
        return await checks()
    }

    /// The audit itself, callable from tests: nothing it drives is real hardware or real input.
    static func checks() async -> [String: Bool] {
        var checks: [String: Bool] = [:]
        guard let store = try? AuditDefaults(), let defaults = store.make() else { return ["trackpadDefaults": false] }
        defer { store.remove() }
        let driver = AuditMultitouchDriver(), hub = TrackpadContactHub()
        let stream = TrackpadContactStream(driver: driver, hub: hub)
        let recorder = RecordingInputActions(defaults: defaults)
        var frontmost: String? = "com.example.editor"
        let service = TrackpadGestureService(defaults: defaults, stream: stream, executor: recorder, usesHardware: false,
                                             secondsSinceLeftClick: { .infinity }, frontmostApplication: { frontmost },
                                             systemPreferences: { [] }, secureInput: { false })
        let relay = TrackpadGestureRelay()
        let switcher = TrackpadSwipeMonitor(stream: stream, relay: relay)
        var swipes: [SwitcherGestureEvent] = []

        service.start()
        checks["trackpadDisabledByDefault"] = !service.settings.enabled && stream.subscriberCount == 0 && driver.started == 0
        service.settings.enabled = true
        checks["trackpadEnableSubscribes"] = service.listening && stream.isRunning && driver.started == 1
        switcher.configure(options: .init(fingers: 3)) { swipes.append($0) }
        checks["trackpadSecondSubscriberDoesNotRestartStream"] = driver.started == 1 && stream.subscriberCount == 2 && switcher.isRunning

        hub.deliver(device: 1, contacts: [], timestamp: 0)
        tap(hub, fingers: 3, at: 1)
        await settle()
        checks["trackpadThreeFingerTapDispatchesMiddleClickOnce"] = recorder.performed.map(\.action) == [.middleClick]
        swipe(hub, at: 2)
        await settle()
        checks["trackpadSwipeIsNotATap"] = recorder.performed.count == 1
        checks["trackpadSwitcherStillReceivesSwipes"] = swipes.contains { if case .step = $0 { true } else { false } }

        service.settings.set(.init(.missionControl), for: .fourFingerTap, application: nil)
        tap(hub, fingers: 4, at: 3)
        await settle()
        checks["trackpadFourFingerTapUsesItsBinding"] = recorder.performed.last?.action == .missionControl

        checks["trackpadRotationOffUntilAssigned"] = service.activeConfiguration?.rotation == false
        service.settings.set(.init(.nextTab), for: .rotateClockwise, application: nil)
        checks["trackpadAssigningRotationReconfigures"] = service.activeConfiguration?.rotation == true && driver.started == 1
        // A new recognizer waits for all fingers up before it listens.
        hub.deliver(device: 1, contacts: [], timestamp: 3.9)
        let beforeRotation = recorder.performed.count
        rotate(hub, degrees: -70, at: 4)
        await settle()
        let rotated = recorder.performed.dropFirst(beforeRotation).map(\.action)
        checks["trackpadRotationStepsPerformNextTab"] = rotated == [.nextTab, .nextTab]

        service.settings.set(.init(.native), for: .rotateClockwise, application: "com.example.editor")
        rotate(hub, degrees: -70, at: 5)
        await settle()
        checks["trackpadProfileOptOutWins"] = recorder.performed.count == beforeRotation + 2
        frontmost = "com.example.browser"
        service.settings.excludedBundleIDs = ["com.example.browser"]
        tap(hub, fingers: 4, at: 6)
        await settle()
        checks["trackpadExcludedAppDoesNothing"] = recorder.performed.count == beforeRotation + 2
        service.settings.excludedBundleIDs = []
        frontmost = "com.example.editor"

        service.settings.set(.init(.middleClick), for: .threeFingerClick, application: nil)
        checks["trackpadClickNeverTapsWithoutHardware"] = service.moduleDiagnosticResources["clickTap"] == 0
        let three = (1...3).map { SwitcherGestureContact(id: Int32($0), x: 0.3 + Double($0) * 0.05, y: 0.5) }
        hub.deliver(device: 1, contacts: three, timestamp: 6.5)
        let down = click(service, .leftMouseDown)
        // Turned off mid-click: the release still matches the press.
        service.settings.set(nil, for: .threeFingerClick, application: nil)
        let up = click(service, .leftMouseUp)
        hub.deliver(device: 1, contacts: [], timestamp: 6.6)
        checks["trackpadClickPairsAMarkedMiddleButton"] = down?.type == .otherMouseDown && up?.type == .otherMouseUp
            && [down, up].allSatisfy { $0?.getIntegerValueField(.mouseEventButtonNumber) == 2 && $0?.getIntegerValueField(.eventSourceUserData) == SystemInputActions.marker }
            && service.moduleDiagnosticResources["clickHeld"] == 0
        let plain = click(service, .leftMouseDown)
        _ = click(service, .leftMouseUp)
        checks["trackpadClickOffPassesUntouched"] = plain?.type == CGEventType.leftMouseDown && plain?.getIntegerValueField(.eventSourceUserData) == 0
        service.settings.set(.init(.closeTab), for: .pinchClose, application: nil)
        service.settings.set(.init(.reopenTab), for: .pinchOpen, application: nil)
        service.settings.blockSystemZoom = true
        checks["trackpadMotionNeverTapsWithoutHardware"] = service.moduleDiagnosticResources["motionTap"] == 0
        hub.deliver(device: 1, contacts: [], timestamp: 6.7)
        hub.deliver(device: 1, contacts: (1...2).map { .init(id: Int32($0), x: 0.3 + Double($0) * 0.1, y: 0.5) }, timestamp: 6.71)
        let zoomStart = magnify(service, phase: 1, command: false), zoomEnd = magnify(service, phase: 4, command: false)
        let commandStart = magnify(service, phase: 1, command: true), commandEnd = magnify(service, phase: 4, command: false)
        hub.deliver(device: 1, contacts: [], timestamp: 6.8)
        checks["trackpadMotionHoldsBackAWholeZoomUnlessCommand"] = zoomStart == nil && zoomEnd == nil && commandStart != nil && commandEnd != nil
        service.settings.blockSystemZoom = false
        service.settings.set(nil, for: .pinchClose, application: nil)
        service.settings.set(nil, for: .pinchOpen, application: nil)
        let performedBeforeDisable = recorder.performed.count

        service.settings.enabled = false
        checks["trackpadDisableKeepsSwitcher"] = !service.listening && stream.subscriberCount == 1 && stream.isRunning && driver.stopped == 0
        tap(hub, fingers: 3, at: 7)
        await settle()
        checks["trackpadDisabledTapDoesNothing"] = recorder.performed.count == performedBeforeDisable
        switcher.stop()
        checks["trackpadLastUnsubscribeStopsStream"] = stream.subscriberCount == 0 && !stream.isRunning && driver.stopped == 1 && hub.count == 0
        for _ in 1...3 {
            service.settings.enabled = true
            service.stopForModule()
            service.start()
            service.stopForModule()
            service.settings.enabled = false
        }
        checks["trackpadRestartsLeaveNothingRunning"] = stream.subscriberCount == 0 && hub.count == 0 && !driver.observing
            && service.moduleDiagnosticResources.values.allSatisfy { $0 == 0 }
        return checks
    }

    private static func tap(_ hub: TrackpadContactHub, fingers: Int, at time: Double) {
        let contacts = (1...fingers).map { SwitcherGestureContact(id: Int32($0), x: 0.3 + Double($0) * 0.05, y: 0.5) }
        hub.deliver(device: 1, contacts: contacts, timestamp: time)
        hub.deliver(device: 1, contacts: contacts, timestamp: time + 0.05)
        hub.deliver(device: 1, contacts: [], timestamp: time + 0.1)
    }

    private static func swipe(_ hub: TrackpadContactHub, at time: Double) {
        for step in 0...10 {
            let x = 0.2 + Double(step) * 0.05
            hub.deliver(device: 1, contacts: (1...3).map { .init(id: Int32($0), x: x, y: 0.3 + Double($0) * 0.05) }, timestamp: time + Double(step) * 0.02)
        }
        hub.deliver(device: 1, contacts: [], timestamp: time + 0.3)
    }

    /// Two fingers turning around their midpoint; negative degrees turn clockwise.
    private static func rotate(_ hub: TrackpadContactHub, degrees: Double, at time: Double) {
        let aspect = TrackpadGestureArbiter.Configuration.defaultAspect, radius = 0.2
        for step in 0...10 {
            let angle = degrees * Double(step) / 10 * .pi / 180
            let contacts = [0.0, .pi].enumerated().map { index, offset in
                SwitcherGestureContact(id: Int32(index + 1), x: 0.5 + radius * cos(angle + offset) / aspect, y: 0.5 + radius * sin(angle + offset))
            }
            hub.deliver(device: 1, contacts: contacts, timestamp: time + Double(step) * 0.02)
        }
        hub.deliver(device: 1, contacts: [], timestamp: time + 0.3)
    }

    /// A constructed (never posted) left-button event through the click handler; nil when it was swallowed.
    private static func click(_ service: TrackpadGestureService, _ type: CGEventType) -> CGEvent? {
        CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: .zero, mouseButton: .left).flatMap { service.diagnosticClick(type, $0) }
    }

    /// A constructed (never posted) magnify event through the motion handler; nil when it was held back.
    private static func magnify(_ service: TrackpadGestureService, phase: Int64, command: Bool) -> CGEvent? {
        guard let type = CGEventType(rawValue: UInt32(TrackpadSystemMotionEvent.gestureEventType)), let event = CGEvent(source: nil),
              let typeField = CGEventField(rawValue: 55), let hidType = CGEventField(rawValue: 110),
              let phaseField = CGEventField(rawValue: 132) else { return nil }
        // The gesture fields exist only on an event of the gesture type.
        event.setIntegerValueField(typeField, value: TrackpadSystemMotionEvent.gestureEventType)
        event.setIntegerValueField(hidType, value: TrackpadSystemMotionEvent.zoomHIDType)
        event.setIntegerValueField(phaseField, value: phase)
        if command { event.flags = .maskCommand }
        return service.diagnosticMotion(type, event)
    }

    private static func settle() async { try? await Task.sleep(for: .milliseconds(120)) }
}

@MainActor private final class AuditMultitouchDriver: MultitouchDeviceDriving {
    private(set) var started = 0
    private(set) var stopped = 0
    private(set) var observing = false
    private var running = false
    var isAvailable: Bool { true }
    func deviceKeys() -> Set<UInt64> { [1] }
    func startDevices() -> Set<UInt64> {
        started += 1
        running = true
        return [1]
    }
    func stopDevices() {
        if running { stopped += 1 }
        running = false
    }
    func observeHardware(willSleep: @escaping @MainActor () -> Void, changed: @escaping @MainActor (Bool) -> Void) { observing = true }
    func stopObservingHardware() { observing = false }
}
#endif
