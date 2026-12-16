import AppKit
import MacPocketCore
import XCTest
@testable import MacPocketApp
import MacPocketTestSupport

/// The handler is fed events built in memory, with a made-up origin; nothing is posted and no tap is created.
final class MouseClickFilterHandlerTests: XCTestCase {
    private final class Box: @unchecked Sendable {
        var origin: PointerEventOrigin = .mouse
        var filtered: [Int] = []
    }

    /// The clock the handler reads; `send` moves it to the moment each event is handled.
    private final class Clock: @unchecked Sendable { var now: TimeInterval = 0 }
    private let clock = Clock()

    private func handler(_ box: Box, settings: MouseClickFilterSettings? = nil) -> MouseClickFilterHandler {
        let handler = MouseClickFilterHandler(origin: { _ in box.origin }, now: { [clock] in clock.now }, filtered: { box.filtered.append($0) })
        var on = MouseClickFilterSettings()
        on.enabled = true
        handler.publish(settings ?? on)
        return handler
    }

    private func event(_ type: CGEventType, stamped milliseconds: UInt64 = 0, state: Int64 = 1, button: CGMouseButton = .left) throws -> CGEvent {
        let event = try XCTUnwrap(CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: .zero, mouseButton: button))
        event.timestamp = milliseconds * 1_000_000
        event.setIntegerValueField(.mouseEventClickState, value: state)
        return event
    }

    /// Hands the event to the handler `milliseconds` after the clock's start.
    private func send(_ handler: MouseClickFilterHandler, at milliseconds: UInt64, _ event: CGEvent) -> CGEvent? {
        clock.now = Double(milliseconds) / 1_000
        return handler.handle(event.type, event, proxy: nil)
    }

    func testAMouseBounceIsSwallowedWholeAndCounted() throws {
        let box = Box()
        let handler = handler(box)
        XCTAssertNotNil(send(handler, at: 1_000, try event(.leftMouseDown)))
        XCTAssertNotNil(send(handler, at: 1_050, try event(.leftMouseUp)))
        XCTAssertNil(send(handler, at: 1_080, try event(.leftMouseDown, state: 2)))
        let drag = try XCTUnwrap(send(handler, at: 1_085, try event(.leftMouseDragged, state: 2)))
        XCTAssertEqual(drag.type, .mouseMoved, "the pointer keeps moving without the button")
        XCTAssertNil(send(handler, at: 1_090, try event(.leftMouseUp, state: 2)))
        XCTAssertEqual(box.filtered, [1])
        let next = try XCTUnwrap(send(handler, at: 1_400, try event(.leftMouseDown, state: 3)))
        XCTAssertEqual(next.getIntegerValueField(.mouseEventClickState), 2, "the bounce is not counted in the double click")
    }

    /// The time between clicks comes from the clock read as each event is handled; the event's own timestamp field
    /// is not used, because its unit is not the same on every Mac.
    func testTheGapBetweenClicksIsMeasuredWhenTheyAreHandled() throws {
        let handler = handler(Box())
        // The timestamps say half a second apart; the clicks really arrive 10 to 20 ms apart.
        XCTAssertNotNil(send(handler, at: 10_000, try event(.leftMouseDown, stamped: 1_000)))
        XCTAssertNotNil(send(handler, at: 10_020, try event(.leftMouseUp, stamped: 1_500)))
        XCTAssertNil(send(handler, at: 10_030, try event(.leftMouseDown, stamped: 2_000, state: 2)), "a bounce 10 ms after the release")
        XCTAssertNil(send(handler, at: 10_035, try event(.leftMouseUp, stamped: 2_500, state: 2)))
        // Timestamps 1 ms apart; the click comes a second later and is a real one.
        XCTAssertNotNil(send(handler, at: 11_035, try event(.leftMouseDown, stamped: 2_501, state: 3)))
    }

    func testTrackpadClicksAreNeverFiltered() throws {
        let box = Box()
        box.origin = .trackpad
        let handler = handler(box)
        XCTAssertNotNil(send(handler, at: 1_000, try event(.leftMouseDown)))
        XCTAssertNotNil(send(handler, at: 1_050, try event(.leftMouseUp)))
        XCTAssertNotNil(send(handler, at: 1_060, try event(.leftMouseDown, state: 2)))
        XCTAssertTrue(box.filtered.isEmpty)
    }

    func testPostedAndUnreadableClicksAreNeverFiltered() throws {
        for origin in [PointerEventOrigin.posted, .unreadable, .unknownDevice] {
            let box = Box()
            box.origin = origin
            let handler = handler(box)
            _ = send(handler, at: 1_000, try event(.leftMouseDown))
            _ = send(handler, at: 1_050, try event(.leftMouseUp))
            XCTAssertNotNil(send(handler, at: 1_060, try event(.leftMouseDown, state: 2)), "\(origin)")
        }
    }

    func testMacPocketsOwnClicksPass() throws {
        let box = Box()
        let handler = handler(box)
        for (time, type) in [(1_000, CGEventType.leftMouseDown), (1_050, .leftMouseUp), (1_060, .leftMouseDown)] {
            let own = try event(type)
            own.setIntegerValueField(.eventSourceUserData, value: MouseButtonService.marker)
            XCTAssertNotNil(send(handler, at: UInt64(time), own))
        }
        XCTAssertTrue(box.filtered.isEmpty)
    }

    func testTheRightButtonIsFilteredOnlyWhenChosen() throws {
        let box = Box()
        let handler = handler(box)
        _ = send(handler, at: 1_000, try event(.rightMouseDown, button: .right))
        _ = send(handler, at: 1_050, try event(.rightMouseUp, button: .right))
        XCTAssertNotNil(send(handler, at: 1_060, try event(.rightMouseDown, state: 2, button: .right)))
        _ = send(handler, at: 1_070, try event(.rightMouseUp, state: 2, button: .right))

        var withRight = MouseClickFilterSettings()
        withRight.enabled = true
        withRight.buttons = [.right]
        handler.publish(withRight)
        XCTAssertNil(send(handler, at: 1_100, try event(.rightMouseDown, state: 3, button: .right)))
    }
}

@MainActor
final class MouseClickFilterServiceTests: XCTestCase {
    @MainActor private final class Permission { var trusted = true }

    private final class FakeTap: TrackpadEventTapping {
        var stopped = false
        func stop() { stopped = true }
    }

    func testTheTapRunsOnlyWhileTheFilterIsOnWithPermission() {
        let permission = Permission()
        var started: [FakeTap] = []
        let service = MouseClickFilterService(defaults: temporaryDefaults(), isTrusted: { permission.trusted }, tapStarter: { _ in
            let tap = FakeTap()
            started.append(tap)
            return tap
        })
        service.start()
        defer { service.stopForModule() }
        XCTAssertTrue(started.isEmpty, "off by default")
        service.settings.enabled = true
        guard service.readsOrigin else {
            XCTAssertTrue(started.isEmpty, "without the device of a click the filter never runs")
            return
        }
        XCTAssertEqual(started.count, 1)
        XCTAssertTrue(service.tapActive)
        permission.trusted = false
        service.configureTap()
        XCTAssertTrue(started[0].stopped)
        XCTAssertFalse(service.tapActive)
        permission.trusted = true
        service.configureTap()
        XCTAssertEqual(started.count, 2)
        service.stopForModule()
        XCTAssertTrue(started[1].stopped, "stopping the module removes the tap")
    }

    func testARefusedTapIsReported() {
        let service = MouseClickFilterService(defaults: temporaryDefaults(), isTrusted: { true }, tapStarter: { _ in nil })
        service.start()
        defer { service.stopForModule() }
        service.settings.enabled = true
        guard service.readsOrigin else { return }
        XCTAssertNotNil(service.failure)
        service.settings.enabled = false
        XCTAssertNil(service.failure)
    }
}
