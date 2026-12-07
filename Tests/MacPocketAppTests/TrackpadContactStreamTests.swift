import XCTest
@testable import MacPocketApp
import MacPocketTestSupport
import MacPocketCore

@MainActor private final class FakeMultitouchDriver: MultitouchDeviceDriving {
    var keys: Set<UInt64> = [1]
    private(set) var started = 0
    private(set) var stopped = 0
    private(set) var observing = false
    private var running = false
    var changed: (@MainActor (Bool) -> Void)?
    var willSleep: (@MainActor () -> Void)?
    var isAvailable = true
    func deviceKeys() -> Set<UInt64> { keys }
    func startDevices() -> Set<UInt64> { started += 1; running = true; return keys }
    func stopDevices() { if running { stopped += 1 }; running = false }
    func observeHardware(willSleep: @escaping @MainActor () -> Void, changed: @escaping @MainActor (Bool) -> Void) {
        observing = true
        self.willSleep = willSleep
        self.changed = changed
    }
    func stopObservingHardware() { observing = false; changed = nil; willSleep = nil }
}

/// Thread-safe frame counter for sinks that run off the main actor.
private final class FrameCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func increment() { lock.lock(); value += 1; lock.unlock() }
    var count: Int { lock.lock(); defer { lock.unlock() }; return value }
}

@MainActor
final class TrackpadContactStreamTests: XCTestCase {
    private final class Owner {}

    func testEverySubscriberReceivesFramesAndTheFirstStartsTheDevices() {
        let driver = FakeMultitouchDriver(), hub = TrackpadContactHub()
        let stream = TrackpadContactStream(driver: driver, hub: hub)
        let a = Owner(), b = Owner(), countA = FrameCounter(), countB = FrameCounter()
        var devicesB: [Set<UInt64>] = []
        stream.subscribe(a, sink: { _, _, _ in countA.increment() }, devicesChanged: { _ in }, willSleep: {})
        stream.subscribe(b, sink: { _, _, _ in countB.increment() }, devicesChanged: { devicesB.append($0) }, willSleep: {})
        XCTAssertEqual(driver.started, 1, "a second subscriber joins the running stream")
        XCTAssertEqual(devicesB, [[1]], "and learns the current devices at once")
        hub.deliver(device: 1, contacts: [], timestamp: 0)
        XCTAssertEqual(countA.count, 1)
        XCTAssertEqual(countB.count, 1)
    }

    func testUnsubscribingOneKeepsTheOtherAndTheLastStopsEverything() {
        let driver = FakeMultitouchDriver(), hub = TrackpadContactHub()
        let stream = TrackpadContactStream(driver: driver, hub: hub)
        let a = Owner(), b = Owner(), countA = FrameCounter(), countB = FrameCounter()
        stream.subscribe(a, sink: { _, _, _ in countA.increment() }, devicesChanged: { _ in }, willSleep: {})
        stream.subscribe(b, sink: { _, _, _ in countB.increment() }, devicesChanged: { _ in }, willSleep: {})
        stream.unsubscribe(a)
        XCTAssertTrue(stream.isRunning)
        XCTAssertEqual(driver.stopped, 0)
        hub.deliver(device: 1, contacts: [], timestamp: 0)
        XCTAssertEqual(countA.count, 0, "an unsubscribed sink gets no more frames")
        XCTAssertEqual(countB.count, 1)
        stream.unsubscribe(b)
        XCTAssertFalse(stream.isRunning)
        XCTAssertEqual(driver.stopped, 1)
        XCTAssertFalse(driver.observing)
        XCTAssertEqual(hub.count, 0)
        stream.unsubscribe(b)
        XCTAssertEqual(driver.stopped, 1, "unsubscribing twice is harmless")
        stream.subscribe(a, sink: { _, _, _ in }, devicesChanged: { _ in }, willSleep: {})
        XCTAssertEqual(driver.started, 2, "subscribing after the stop restarts the stream")
    }

    func testHardwareChangesAndSleepReachEverySubscriberOnce() {
        let driver = FakeMultitouchDriver(), hub = TrackpadContactHub()
        let stream = TrackpadContactStream(driver: driver, hub: hub)
        let a = Owner(), b = Owner()
        var changesA = 0, changesB = 0, sleeps = 0
        stream.subscribe(a, sink: { _, _, _ in }, devicesChanged: { _ in changesA += 1 }, willSleep: { sleeps += 1 })
        stream.subscribe(b, sink: { _, _, _ in }, devicesChanged: { _ in changesB += 1 }, willSleep: { sleeps += 1 })
        driver.changed?(false)
        XCTAssertEqual(changesA, 1, "an unchanged device list does not restart")
        driver.keys = [1, 2]
        driver.changed?(false)
        XCTAssertEqual(changesA, 2)
        XCTAssertEqual(changesB, 2)
        driver.willSleep?()
        XCTAssertEqual(sleeps, 2)
        XCTAssertFalse(stream.isRunning)
        driver.changed?(true)
        XCTAssertTrue(stream.isRunning, "wake restarts the devices")
    }

    func testUnavailableFrameworkSubscribesNothing() {
        let driver = FakeMultitouchDriver(), hub = TrackpadContactHub()
        driver.isAvailable = false
        let stream = TrackpadContactStream(driver: driver, hub: hub)
        stream.subscribe(Owner(), sink: { _, _, _ in }, devicesChanged: { _ in }, willSleep: {})
        XCTAssertEqual(stream.subscriberCount, 0)
        XCTAssertEqual(hub.count, 0)
        XCTAssertEqual(driver.started, 0)
    }

    func testSwitcherMonitorStopDropsOnlyItsOwnSubscription() {
        let driver = FakeMultitouchDriver(), hub = TrackpadContactHub()
        let stream = TrackpadContactStream(driver: driver, hub: hub)
        let other = Owner()
        stream.subscribe(other, sink: { _, _, _ in }, devicesChanged: { _ in }, willSleep: {})
        let monitor = TrackpadSwipeMonitor(stream: stream, relay: TrackpadGestureRelay())
        monitor.configure(options: .init(fingers: 3)) { _ in }
        XCTAssertTrue(monitor.isRunning)
        XCTAssertEqual(stream.subscriberCount, 2)
        monitor.stop()
        XCTAssertFalse(monitor.isRunning)
        XCTAssertEqual(stream.subscriberCount, 1)
        XCTAssertTrue(stream.isRunning)
        monitor.configure(options: .init(fingers: 0)) { _ in }
        XCTAssertFalse(monitor.isRunning, "disabled options never subscribe")
    }

    func testTapServiceListensOnlyWhileRunningAndEnabled() {
        let driver = FakeMultitouchDriver(), hub = TrackpadContactHub()
        let stream = TrackpadContactStream(driver: driver, hub: hub)
        let defaults = temporaryDefaults()
        let service = TrackpadGestureService(defaults: defaults, stream: stream, executor: nil, usesHardware: false)
        service.settings.enabled = true
        XCTAssertFalse(service.listening, "settings alone never start the stream")
        service.start()
        XCTAssertTrue(service.listening)
        XCTAssertEqual(stream.subscriberCount, 1)
        service.stopForModule()
        XCTAssertFalse(service.listening)
        XCTAssertEqual(stream.subscriberCount, 0)
        XCTAssertEqual(TrackpadGestureSettings.load(from: defaults), service.settings, "settings survive the stop")
    }

    func testRecognizedTapsReachTheSharedExecutorOnlyWhileEnabled() async {
        let driver = FakeMultitouchDriver(), hub = TrackpadContactHub()
        let stream = TrackpadContactStream(driver: driver, hub: hub)
        let defaults = temporaryDefaults()
        let recorder = RecordingInputActions(defaults: defaults)
        let service = TrackpadGestureService(defaults: defaults, stream: stream, executor: recorder, usesHardware: false,
                                             secondsSinceLeftClick: { .infinity })
        service.start()
        service.handle(.tap(.threeFingerTap, half: .left))
        XCTAssertTrue(recorder.performed.isEmpty, "off by default")
        service.settings.enabled = true
        hub.deliver(device: 1, contacts: [], timestamp: 0)
        let fingers = (1...3).map { SwitcherGestureContact(id: Int32($0), x: 0.3 + Double($0) * 0.05, y: 0.5) }
        hub.deliver(device: 1, contacts: fingers, timestamp: 1)
        hub.deliver(device: 1, contacts: [], timestamp: 1.1)
        for _ in 0..<50 where recorder.performed.isEmpty { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(recorder.performed.map(\.action), [.middleClick])
        service.handle(.tap(.fourFingerTap, half: .left))
        XCTAssertEqual(recorder.performed.count, 1, "an unassigned gesture does nothing")
        service.stopForModule()
        service.handle(.tap(.threeFingerTap, half: .left))
        XCTAssertEqual(recorder.performed.count, 1, "a stopped module does nothing")
    }

    func testGesturesStopForSleepAndWorkAgainAfterWake() async {
        let driver = FakeMultitouchDriver(), hub = TrackpadContactHub()
        let stream = TrackpadContactStream(driver: driver, hub: hub)
        let defaults = temporaryDefaults()
        let recorder = RecordingInputActions(defaults: defaults)
        let service = TrackpadGestureService(defaults: defaults, stream: stream, executor: recorder, usesHardware: false,
                                             secondsSinceLeftClick: { .infinity }, systemPreferences: { [] })
        service.start()
        service.settings.enabled = true
        let fingers = (1...3).map { SwitcherGestureContact(id: Int32($0), x: 0.3 + Double($0) * 0.05, y: 0.5) }
        func tap(at time: Double) {
            hub.deliver(device: 1, contacts: [], timestamp: time)
            hub.deliver(device: 1, contacts: fingers, timestamp: time + 0.05)
            hub.deliver(device: 1, contacts: [], timestamp: time + 0.1)
        }
        driver.willSleep?()
        XCTAssertFalse(stream.isRunning)
        tap(at: 1)
        driver.changed?(true)
        XCTAssertTrue(stream.isRunning, "wake starts the devices again")
        XCTAssertEqual(service.activeConfiguration, .tapsOnly)
        tap(at: 2)
        for _ in 0..<50 where recorder.performed.isEmpty { try? await Task.sleep(for: .milliseconds(10)) }
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(recorder.performed.map(\.action), [.middleClick], "only the tap after wake acts")
        service.stopForModule()
        XCTAssertEqual(stream.subscriberCount, 0)
    }

    func testATapThatWasAlsoAPhysicalClickDoesNothing() {
        let driver = FakeMultitouchDriver(), hub = TrackpadContactHub()
        let stream = TrackpadContactStream(driver: driver, hub: hub)
        let defaults = temporaryDefaults()
        let recorder = RecordingInputActions(defaults: defaults)
        var sinceClick = 0.1
        let service = TrackpadGestureService(defaults: defaults, stream: stream, executor: recorder, usesHardware: false,
                                             secondsSinceLeftClick: { sinceClick })
        service.start()
        service.settings.enabled = true
        service.handle(.tap(.threeFingerTap, half: .left))
        XCTAssertTrue(recorder.performed.isEmpty, "three fingers pressed the trackpad down: the click already happened")
        sinceClick = 5
        service.handle(.tap(.threeFingerTap, half: .left))
        XCTAssertEqual(recorder.performed.map(\.action), [.middleClick], "a light tap without a click runs its action")
        service.stopForModule()
    }

    func testAssigningAGestureSwapsTheRecognizerWithoutResubscribing() {
        let driver = FakeMultitouchDriver(), hub = TrackpadContactHub()
        let stream = TrackpadContactStream(driver: driver, hub: hub)
        let service = TrackpadGestureService(defaults: temporaryDefaults(), stream: stream, executor: nil, usesHardware: false)
        service.start()
        service.settings.bindings = [:]
        service.settings.enabled = true
        XCTAssertFalse(service.listening, "no gesture has an action: the stream stays off")
        XCTAssertEqual(stream.subscriberCount, 0)
        service.settings.set(.init(.nextTab), for: .rotateClockwise, application: nil)
        XCTAssertTrue(service.listening)
        XCTAssertEqual(service.activeConfiguration, .init(rotation: true))
        service.settings.rotationSensitivity = .high
        XCTAssertEqual(service.activeConfiguration?.degreesPerStep, 20)
        XCTAssertEqual(stream.subscriberCount, 1)
        XCTAssertEqual(driver.started, 1, "a new recognizer never restarts the devices")
        service.settings.set(nil, for: .rotateClockwise, application: nil)
        XCTAssertFalse(service.listening)
        XCTAssertEqual(stream.subscriberCount, 0)
        service.stopForModule()
    }

    func testGesturesActForTheFrontmostAppAndRotationRepeats() {
        let driver = FakeMultitouchDriver(), hub = TrackpadContactHub()
        let stream = TrackpadContactStream(driver: driver, hub: hub)
        let defaults = temporaryDefaults()
        let recorder = RecordingInputActions(defaults: defaults)
        var frontmost: String? = "com.example.browser"
        let service = TrackpadGestureService(defaults: defaults, stream: stream, executor: recorder, usesHardware: false,
                                             secondsSinceLeftClick: { 0 }, frontmostApplication: { frontmost })
        service.start()
        service.settings.enabled = true
        service.settings.set(.init(.nextTab), for: .rotateClockwise, application: nil)
        service.settings.set(.init(.copy), for: .rotateClockwise, application: "com.example.editor")
        service.settings.set(.init(.closeTab), for: .pinchClose, application: nil)
        service.handle(.rotation(clockwise: true, steps: 3))
        XCTAssertEqual(recorder.performed.map(\.action), [.nextTab, .nextTab, .nextTab], "each step runs once")
        service.handle(.pinch(.close, fingers: 2))
        XCTAssertEqual(recorder.performed.last?.action, .closeTab, "the recent-click guard is for taps only")
        frontmost = "com.example.editor"
        service.handle(.rotation(clockwise: true, steps: 1))
        XCTAssertEqual(recorder.performed.last?.action, .copy, "the frontmost app's profile applies")
        service.settings.excludedBundleIDs = ["com.example.editor"]
        let count = recorder.performed.count
        service.handle(.pinch(.close, fingers: 2))
        XCTAssertEqual(recorder.performed.count, count, "an excluded app gets nothing")
        service.stopForModule()
    }

    func testATurnOnTheTrackpadReachesTheExecutorAsSteps() async {
        let driver = FakeMultitouchDriver(), hub = TrackpadContactHub()
        let stream = TrackpadContactStream(driver: driver, hub: hub)
        let defaults = temporaryDefaults()
        let recorder = RecordingInputActions(defaults: defaults)
        let service = TrackpadGestureService(defaults: defaults, stream: stream, executor: recorder, usesHardware: false,
                                             frontmostApplication: { nil })
        service.start()
        service.settings.enabled = true
        service.settings.set(.init(.nextTab), for: .rotateClockwise, application: nil)
        hub.deliver(device: 1, contacts: [], timestamp: 0)
        // Two fingers turning 70° clockwise around their midpoint: two 30° steps.
        let aspect = TrackpadGestureArbiter.Configuration.defaultAspect
        for step in 0...10 {
            let angle = -70.0 * Double(step) / 10 * .pi / 180
            let contacts = [0.0, Double.pi].enumerated().map { index, offset in
                SwitcherGestureContact(id: Int32(index + 1), x: 0.5 + 0.2 * cos(angle + offset) / aspect, y: 0.5 + 0.2 * sin(angle + offset))
            }
            hub.deliver(device: 1, contacts: contacts, timestamp: 1 + Double(step) * 0.02)
        }
        hub.deliver(device: 1, contacts: [], timestamp: 1.3)
        for _ in 0..<50 where recorder.performed.count < 2 { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(recorder.performed.map(\.action), [.nextTab, .nextTab])
        service.stopForModule()
    }

    /// The runtime audit's checks, without launching the app.
    func testTheRuntimeAuditPasses() async {
        let checks = await TrackpadRuntimeAudit.checks()
        XCTAssertFalse(checks.isEmpty)
        XCTAssertEqual(checks.filter { !$0.value }.keys.sorted(), [])
    }
}
