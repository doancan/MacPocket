import MacPocketUI
import SwiftUI
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore
import MacPocketTestSupport

@MainActor private final class PlaygroundDriver: MultitouchDeviceDriving {
    var isAvailable: Bool { true }
    private(set) var started = 0
    func deviceKeys() -> Set<UInt64> { [1] }
    func startDevices() -> Set<UInt64> { started += 1; return [1] }
    func stopDevices() {}
    func observeHardware(willSleep: @escaping @MainActor () -> Void, changed: @escaping @MainActor (Bool) -> Void) {}
    func stopObservingHardware() {}
}

/// The Trackpad page's trial panel: what it costs while closed and open, and what trial mode holds back.
@MainActor
final class TrackpadPlaygroundTests: XCTestCase {
    private let finger = [SwitcherGestureContact(id: 1, x: 0.4, y: 0.6)]

    /// Lets queued main-queue deliveries run.
    private func drainMainQueue() async {
        for _ in 0..<5 { await Task.yield(); try? await Task.sleep(for: .milliseconds(20)) }
    }

    /// One second of a finger moving at the driver's 120 Hz, then the lift.
    private func deliverOneSecond(to hub: TrackpadContactHub, from start: Double) {
        for frame in 0..<120 {
            let contact = SwitcherGestureContact(id: 1, x: 0.2 + Double(frame) / 200, y: 0.5)
            hub.deliver(device: 1, contacts: [contact], timestamp: start + Double(frame) / 120)
        }
        hub.deliver(device: 1, contacts: [], timestamp: start + 1)
    }

    func testAClosedPanelSubscribesNothingAndNothingReachesTheMainActor() async {
        let driver = PlaygroundDriver(), hub = TrackpadContactHub()
        let stream = TrackpadContactStream(driver: driver, hub: hub)
        let preview = TrackpadContactPreview(stream: stream)
        deliverOneSecond(to: hub, from: 0)
        await drainMainQueue()
        XCTAssertEqual(stream.subscriberCount, 0)
        XCTAssertEqual(hub.count, 0, "no sink runs on the callback thread")
        XCTAssertEqual(driver.started, 0, "the panel alone never starts the devices")
        XCTAssertEqual(preview.deliveredFrames, 0, "121 frames, no main-actor work")
    }

    func testAnOpenPanelGetsAtMostThirtyFramesASecondAndTheLift() async {
        let driver = PlaygroundDriver(), hub = TrackpadContactHub()
        let stream = TrackpadContactStream(driver: driver, hub: hub)
        let preview = TrackpadContactPreview(stream: stream)
        preview.setActive(true)
        XCTAssertEqual(stream.subscriberCount, 1)
        hub.deliver(device: 1, contacts: finger, timestamp: 0)
        await drainMainQueue()
        XCTAssertEqual(preview.contacts, finger)
        let before = preview.deliveredFrames
        deliverOneSecond(to: hub, from: 1)
        await drainMainQueue()
        let delivered = preview.deliveredFrames - before
        XCTAssertLessThanOrEqual(delivered, 31, "121 frames thinned to about 30 a second, plus the lift")
        XCTAssertGreaterThanOrEqual(delivered, 29)
        XCTAssertEqual(preview.contacts, [], "the lift always arrives")

        preview.setActive(false)
        XCTAssertEqual(stream.subscriberCount, 0, "closing unsubscribes")
        XCTAssertEqual(hub.count, 0)
        let closed = preview.deliveredFrames
        deliverOneSecond(to: hub, from: 3)
        await drainMainQueue()
        XCTAssertEqual(preview.deliveredFrames, closed, "nothing after closing")
    }

    func testFramesQueuedBeforeClosingAreDropped() async {
        let driver = PlaygroundDriver(), hub = TrackpadContactHub()
        let stream = TrackpadContactStream(driver: driver, hub: hub)
        let preview = TrackpadContactPreview(stream: stream)
        preview.setActive(true)
        hub.deliver(device: 1, contacts: finger, timestamp: 0)
        preview.setActive(false)
        await drainMainQueue()
        XCTAssertEqual(preview.deliveredFrames, 0)
        XCTAssertEqual(preview.contacts, [], "a late frame never leaves a finger drawn")
    }

    func testThePanelSharesTheStreamWithTheGestureService() async {
        let driver = PlaygroundDriver(), hub = TrackpadContactHub()
        let stream = TrackpadContactStream(driver: driver, hub: hub)
        let service = TrackpadGestureService(defaults: temporaryDefaults(), stream: stream, executor: nil, usesHardware: false)
        service.start()
        service.settings.enabled = true
        XCTAssertTrue(service.listening)
        let preview = TrackpadContactPreview(stream: stream)
        preview.setActive(true)
        preview.setActive(false)
        XCTAssertTrue(service.listening)
        XCTAssertEqual(stream.subscriberCount, 1, "the service keeps its subscription")
        XCTAssertEqual(driver.started, 1, "joining and leaving never restarts the devices")
        service.stopForModule()
    }

    // MARK: - Trial mode

    func testTrialModeShowsGesturesWithoutRunningThem() {
        let driver = PlaygroundDriver(), hub = TrackpadContactHub()
        let stream = TrackpadContactStream(driver: driver, hub: hub)
        let defaults = temporaryDefaults()
        let recorder = RecordingInputActions(defaults: defaults)
        var frontmost: String? = "com.example.browser"
        let service = TrackpadGestureService(defaults: defaults, stream: stream, executor: recorder, usesHardware: false,
                                             secondsSinceLeftClick: { .infinity }, frontmostApplication: { frontmost })
        service.start()
        service.settings.enabled = true
        service.settings.set(.init(.nextTab), for: .rotateClockwise, application: nil)
        service.settings.excludedBundleIDs = ["com.example.maps"]
        var seen: [TrackpadRecognizedGesture] = []
        service.gestureObserver = { seen.append($0) }

        service.trialMode = true
        service.handle(.rotation(clockwise: true, steps: 2))
        XCTAssertTrue(recorder.performed.isEmpty, "trial mode runs nothing")
        XCTAssertEqual(seen.last, .init(preview: .init(event: .rotation(clockwise: true, steps: 2), gesture: .rotateClockwise, repeats: 2,
                                                       outcome: .runs(.init(.nextTab))), application: "com.example.browser", run: .heldForTrial))
        frontmost = "com.example.maps"
        service.handle(.rotation(clockwise: true, steps: 1))
        XCTAssertEqual(seen.last?.preview.outcome, .excludedApp, "the observer sees what the frontmost app gets")
        XCTAssertEqual(seen.last?.run, .nothing)

        service.trialMode = false
        frontmost = "com.example.browser"
        service.handle(.rotation(clockwise: true, steps: 1))
        XCTAssertEqual(recorder.performed.map(\.action), [.nextTab], "off again, the gesture runs and is still shown")
        XCTAssertEqual(seen.count, 3)
        XCTAssertEqual(seen.last?.run, .ran, "what happened is recorded when the gesture fires")
        XCTAssertEqual(seen.first?.run, .heldForTrial, "and turning trial mode off later does not rewrite it")

        service.trialMode = true
        service.stopForModule()
        XCTAssertFalse(service.trialMode, "stopping the module ends trial mode")
    }

    func testTrialModeLeavesAThreeFingerPressAlone() throws {
        let driver = PlaygroundDriver(), hub = TrackpadContactHub()
        let stream = TrackpadContactStream(driver: driver, hub: hub)
        // The system's three-finger drag is read as off, whatever this Mac has.
        let service = TrackpadGestureService(defaults: temporaryDefaults(), stream: stream, executor: nil, usesHardware: false,
                                             systemPreferences: { [[:]] }, secureInput: { false })
        service.start()
        service.settings.enabled = true
        service.settings.set(.init(.middleClick), for: .threeFingerClick, application: nil)
        let three = (1...3).map { SwitcherGestureContact(id: Int32($0), x: 0.3 + Double($0) * 0.1, y: 0.5) }
        var timestamp = 1.0
        func press() throws -> CGEventType {
            // Fresh fingers right before each press: the click ignores finger data older than 0.1 s.
            timestamp += 1
            hub.deliver(device: 1, contacts: three, timestamp: timestamp)
            let down = try XCTUnwrap(CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: .zero, mouseButton: .left))
            let type = try XCTUnwrap(service.diagnosticClick(.leftMouseDown, down)).type
            // The release follows the press's decision; it ends the pairing before the next press.
            let up = try XCTUnwrap(CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: .zero, mouseButton: .left))
            _ = service.diagnosticClick(.leftMouseUp, up)
            return type
        }
        service.trialMode = true
        XCTAssertEqual(try press(), .leftMouseDown, "in trial mode the press stays a left click")
        service.trialMode = false
        XCTAssertEqual(try press(), .otherMouseDown, "outside it the press converts")
        service.stopForModule()
    }

    func testRotationStepsOfOneTurnAddUpInTheLog() {
        let service = TrackpadGestureService(defaults: temporaryDefaults(), executor: nil, usesHardware: false)
        let log = TrackpadGestureLog(service: service)
        log.setActive(true)
        let step = TrackpadRecognizedGesture(preview: .init(event: .rotation(clockwise: true, steps: 1), gesture: .rotateClockwise, repeats: 1,
                                                            outcome: .nothing), application: nil, run: .nothing)
        service.gestureObserver?(step)
        XCTAssertEqual(log.last?.continuesTurn, false, "a new turn is announced")
        service.gestureObserver?(step)
        XCTAssertEqual(log.last?.recognized.preview.repeats, 2)
        XCTAssertEqual(log.last?.sequence, 2)
        XCTAssertEqual(log.last?.continuesTurn, true, "its further steps only update the count")
        log.setActive(false)
        XCTAssertNil(service.gestureObserver)
    }

    // MARK: - Images

    /// The Trackpad page with the panel open on made-up fingers and a gesture, and the glyph sheet with every
    /// motion on and off. Opt-in (`MACPOCKET_RENDER_DIR`); nothing reads the trackpad.
    func testTrialPanelAndGlyphsRender() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let defaults = temporaryDefaults()
        defaults.set(true, forKey: TrackpadPlaygroundView.expandedKey)
        let stream = TrackpadContactStream(driver: PlaygroundDriver(), hub: TrackpadContactHub())
        let service = TrackpadGestureService(defaults: defaults, stream: stream, usesHardware: false)
        var settings = TrackpadGestureSettings()
        settings.enabled = true
        for (gesture, action) in [(TrackpadGesture.rotateClockwise, MouseButtonAction.nextTab), (.rotateCounterClockwise, .previousTab),
                                  (.pinchClose, .closeTab), (.swipeRight, .leftSidebar), (.threeFingerTap, .middleClick)] {
            settings.set(.init(action), for: gesture, application: nil)
        }
        settings.set(.init(.native), for: .threeFingerTap, application: nil)
        service.settings = settings
        let fingers = [SwitcherGestureContact(id: 1, x: 0.38, y: 0.62), SwitcherGestureContact(id: 2, x: 0.6, y: 0.4)]
        let last = TrackpadRecognizedGesture(preview: settings.preview(for: .rotation(clockwise: true, steps: 2), application: "com.apple.finder"),
                                             application: "com.apple.finder", run: .ran)
        let variants = [PageRenderHarness.Variant(name: "narrow", width: 720, height: 1_500, dark: false),
                        PageRenderHarness.Variant(name: "light", width: 1_000, height: 1_500, dark: false),
                        PageRenderHarness.Variant(name: "dark", width: 1_000, height: 1_500, dark: true),
                        PageRenderHarness.Variant(name: "wide", width: 1_400, height: 1_500, dark: false)]
        try PageRenderHarness.render(ScrollView {
            VStack(alignment: .leading, spacing: PocketSpacing.l) {
                TrackpadPlaygroundView(service: service, stream: stream, defaults: defaults, contacts: fingers, last: last)
                TrackpadPlaygroundView(service: service, stream: stream, defaults: defaults)
            }.padding(PocketSpacing.page)
        }, name: "trackpad-playground", into: directory, variants: variants)

        let motions: [TrackpadGestureGlyph.Motion] = [.tap(fingers: 3), .tap(fingers: 4), .press, .halfTap(.left), .halfTap(.right),
                                                      .rotate(clockwise: true), .rotate(clockwise: false), .pinch(.close, fingers: 2),
                                                      .pinch(.open, fingers: 2), .pinch(.close, fingers: 3), .pinch(.open, fingers: 3),
                                                      .swipe(.left), .swipe(.right)]
        let sheet = VStack(alignment: .leading, spacing: 12) {
            ForEach([true, false], id: \.self) { active in
                HStack(spacing: 14) {
                    ForEach(Array(motions.enumerated()), id: \.offset) { _, motion in TrackpadGestureGlyph(motion: motion, active: active) }
                }
            }
        }.scaleEffect(3, anchor: .topLeading).padding(24)
        try PageRenderHarness.render(sheet, name: "trackpad-glyphs", into: directory,
                                     variants: [.init(name: "light", width: 2_000, height: 300, dark: false),
                                                .init(name: "dark", width: 2_000, height: 300, dark: true)])
    }
}
