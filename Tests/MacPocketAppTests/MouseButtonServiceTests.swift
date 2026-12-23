import Combine
import MacPocketCore
import XCTest
@testable import MacPocketApp
import MacPocketTestSupport

@MainActor
final class MouseButtonServiceTests: XCTestCase {
    /// The permission check runs every second while the tool is on; when nothing changed it must not publish,
    /// or the Fare Tuşları page redraws its whole body every second.
    func testAnUnchangedPermissionCheckPublishesNothing() {
        let service = MouseButtonService(defaults: temporaryDefaults(), usesHardware: false)
        service.settings.enabled = true
        service.start()
        defer { service.stopForModule() }
        var changes = 0
        let subscription = service.objectWillChange.sink { changes += 1 }
        defer { subscription.cancel() }
        for _ in 0..<3 { service.refreshPermission() }
        XCTAssertEqual(changes, 0)
    }

    /// A side wheel's repeated ticks within 150 ms are one action. The gap is measured by the clock read as each tick
    /// is handled; the event's own timestamp field is not used, because its unit cannot be relied on.
    func testSideWheelTicksAreTimedWhenTheyAreHandled() async throws {
        let defaults = temporaryDefaults()
        let recorder = RecordingInputActions(defaults: defaults)
        final class Clock: @unchecked Sendable { var now: TimeInterval = 0 }
        let clock = Clock()
        let service = MouseButtonService(defaults: defaults, usesHardware: false, executor: recorder, now: { clock.now })
        service.settings.enabled = true
        service.settings.bindings["100"] = .init(.copy) // the side wheel, one way
        service.start()
        defer { service.stopForModule() }
        func tick(at seconds: TimeInterval, stamped stampSeconds: TimeInterval) throws -> Bool {
            let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2, wheel1: 0, wheel2: 2, wheel3: 0))
            event.timestamp = UInt64(stampSeconds * 1_000_000_000)
            clock.now = seconds
            return service.handle(.scrollWheel, event)
        }
        // Stamped a second apart, handled 10 ms apart: one action, then a new one a second later.
        XCTAssertFalse(try tick(at: 5, stamped: 1))
        XCTAssertFalse(try tick(at: 5.01, stamped: 2))
        XCTAssertFalse(try tick(at: 5.02, stamped: 3))
        XCTAssertFalse(try tick(at: 6.02, stamped: 3.01))
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(recorder.performed.map(\.action), [.copy, .copy])
    }
}

/// The mouse-button tap's handler on its own, fed events built in memory: nothing is posted and no tap is created.
final class MouseButtonTapHandlerTests: XCTestCase {
    private final class Box: @unchecked Sendable {
        var clock: TimeInterval = 10
        var secure = false
        var requests: [MouseButtonBinding] = []
        var resets = 0
    }

    /// Handed to the other thread while this one waits for it.
    private final class Lent: @unchecked Sendable {
        let event: CGEvent
        init(_ event: CGEvent) { self.event = event }
    }

    private final class Answer: @unchecked Sendable { var kept: Bool? }

    private func handler(_ box: Box, accepting: Bool = true) -> MouseButtonTapHandler {
        let handler = MouseButtonTapHandler(now: { box.clock }, secureInput: { box.secure },
                                            perform: { box.requests.append($0.binding) }, tapWasReset: { box.resets += 1 })
        var settings = MouseButtonSettings()
        settings.enabled = true
        settings.bindings["100"] = .init(.copy)
        settings.bindings["3"] = .init(.back)
        settings.bindings["4"] = .init(.forward)
        handler.publish(.init(settings: settings, frontmost: "com.apple.Safari", accepting: accepting,
                              availableActions: [.copy, .back, .forward]))
        return handler
    }

    private func wheel(horizontal: Int32, continuous: Bool = false) throws -> CGEvent {
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: continuous ? .pixel : .line, wheelCount: 2,
                                          wheel1: 0, wheel2: horizontal, wheel3: 0))
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: continuous ? 1 : 0)
        return event
    }

    private func button(_ number: Int64, _ type: CGEventType) throws -> CGEvent {
        let event = try XCTUnwrap(CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: .zero, mouseButton: .center))
        event.setIntegerValueField(.mouseEventButtonNumber, value: number)
        return event
    }

    /// Runs the handler on another thread while the main thread waits: one that needed the main thread would never
    /// finish.
    private func offMain(_ handler: MouseButtonTapHandler, _ type: CGEventType, _ event: CGEvent) throws -> Bool {
        let lent = Lent(event), answer = Answer()
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInteractive).async {
            answer.kept = handler.handle(type, lent.event, proxy: nil) != nil
            done.signal()
        }
        XCTAssertEqual(done.wait(timeout: .now() + 2), .success, "the tap thread waited for the main thread")
        return try XCTUnwrap(answer.kept)
    }

    func testTrackpadScrollingPassesWithoutTheMainThread() throws {
        let box = Box()
        let handler = handler(box)
        XCTAssertTrue(try offMain(handler, .scrollWheel, try wheel(horizontal: 4, continuous: true)))
        XCTAssertFalse(handler.claims(try wheel(horizontal: 4, continuous: true)))
        XCTAssertTrue(box.requests.isEmpty)
    }

    func testABoundSideWheelIsDecidedOnTheTapThread() throws {
        let box = Box()
        let handler = handler(box)
        XCTAssertTrue(handler.claims(try wheel(horizontal: 2)))
        XCTAssertFalse(try offMain(handler, .scrollWheel, try wheel(horizontal: 2)))
        box.clock += 0.01
        XCTAssertFalse(try offMain(handler, .scrollWheel, try wheel(horizontal: 2)), "chatter within a burst is dropped")
        XCTAssertEqual(box.requests.map(\.action), [.copy])
    }

    func testAButtonPairIsOwnedFromPressToRelease() throws {
        let box = Box()
        let handler = handler(box)
        XCTAssertFalse(try offMain(handler, .otherMouseDown, try button(3, .otherMouseDown)))
        XCTAssertFalse(handler.handle(.otherMouseDragged, try button(3, .otherMouseDragged), proxy: nil) != nil)
        XCTAssertFalse(handler.handle(.otherMouseUp, try button(3, .otherMouseUp), proxy: nil) != nil)
        XCTAssertEqual(box.requests.map(\.action), [.back])
        XCTAssertEqual(handler.pressedCount, 0)
    }

    func testSecureInputNotAcceptingAndOwnEventsPass() throws {
        let box = Box()
        box.secure = true
        XCTAssertTrue(try offMain(handler(box), .otherMouseDown, try button(3, .otherMouseDown)), "secure input")
        XCTAssertFalse(handler(box).claims(try wheel(horizontal: 2)))
        box.secure = false
        XCTAssertTrue(try offMain(handler(box, accepting: false), .otherMouseDown, try button(3, .otherMouseDown)))
        let marked = try button(3, .otherMouseDown)
        marked.setIntegerValueField(.eventSourceUserData, value: MouseButtonService.marker)
        XCTAssertTrue(try offMain(handler(box), .otherMouseDown, marked))
        XCTAssertTrue(box.requests.isEmpty)
    }

    func testATapTurnedOffForgetsHeldButtonsAndDropsPendingActions() throws {
        let box = Box()
        let handler = handler(box)
        XCTAssertFalse(handler.handle(.otherMouseDown, try button(4, .otherMouseDown), proxy: nil) != nil)
        XCTAssertEqual(handler.pressedCount, 1)
        handler.reenable()
        XCTAssertEqual(handler.pressedCount, 0)
        XCTAssertEqual(box.resets, 1)
        XCTAssertTrue(handler.handle(.otherMouseUp, try button(4, .otherMouseUp), proxy: nil) != nil, "the release is not ours anymore")
    }
}
