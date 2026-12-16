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

    private func handler(_ box: Box, settings: MouseClickFilterSettings? = nil) -> MouseClickFilterHandler {
        let handler = MouseClickFilterHandler(origin: { _ in box.origin }, filtered: { box.filtered.append($0) })
        var on = MouseClickFilterSettings()
        on.enabled = true
        handler.publish(settings ?? on)
        return handler
    }

    private func event(_ type: CGEventType, at milliseconds: UInt64, state: Int64 = 1, button: CGMouseButton = .left) throws -> CGEvent {
        let event = try XCTUnwrap(CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: .zero, mouseButton: button))
        event.timestamp = milliseconds * 1_000_000
        event.setIntegerValueField(.mouseEventClickState, value: state)
        return event
    }

    private func send(_ handler: MouseClickFilterHandler, _ event: CGEvent) -> CGEvent? { handler.handle(event.type, event, proxy: nil) }

    func testAMouseBounceIsSwallowedWholeAndCounted() throws {
        let box = Box()
        let handler = handler(box)
        XCTAssertNotNil(send(handler, try event(.leftMouseDown, at: 1_000)))
        XCTAssertNotNil(send(handler, try event(.leftMouseUp, at: 1_050)))
        XCTAssertNil(send(handler, try event(.leftMouseDown, at: 1_080, state: 2)))
        let drag = try XCTUnwrap(send(handler, try event(.leftMouseDragged, at: 1_085, state: 2)))
        XCTAssertEqual(drag.type, .mouseMoved, "the pointer keeps moving without the button")
        XCTAssertNil(send(handler, try event(.leftMouseUp, at: 1_090, state: 2)))
        XCTAssertEqual(box.filtered, [1])
        let next = try XCTUnwrap(send(handler, try event(.leftMouseDown, at: 1_400, state: 3)))
        XCTAssertEqual(next.getIntegerValueField(.mouseEventClickState), 2, "the bounce is not counted in the double click")
    }

    func testTrackpadClicksAreNeverFiltered() throws {
        let box = Box()
        box.origin = .trackpad
        let handler = handler(box)
        XCTAssertNotNil(send(handler, try event(.leftMouseDown, at: 1_000)))
        XCTAssertNotNil(send(handler, try event(.leftMouseUp, at: 1_050)))
        XCTAssertNotNil(send(handler, try event(.leftMouseDown, at: 1_060, state: 2)))
        XCTAssertTrue(box.filtered.isEmpty)
    }

    func testPostedAndUnreadableClicksAreNeverFiltered() throws {
        for origin in [PointerEventOrigin.posted, .unreadable, .unknownDevice] {
            let box = Box()
            box.origin = origin
            let handler = handler(box)
            _ = send(handler, try event(.leftMouseDown, at: 1_000))
            _ = send(handler, try event(.leftMouseUp, at: 1_050))
            XCTAssertNotNil(send(handler, try event(.leftMouseDown, at: 1_060, state: 2)), "\(origin)")
        }
    }

    func testMacPocketsOwnClicksPass() throws {
        let box = Box()
        let handler = handler(box)
        for (time, type) in [(1_000, CGEventType.leftMouseDown), (1_050, .leftMouseUp), (1_060, .leftMouseDown)] {
            let own = try event(type, at: UInt64(time))
            own.setIntegerValueField(.eventSourceUserData, value: MouseButtonService.marker)
            XCTAssertNotNil(send(handler, own))
        }
        XCTAssertTrue(box.filtered.isEmpty)
    }

    func testTheRightButtonIsFilteredOnlyWhenChosen() throws {
        let box = Box()
        let handler = handler(box)
        _ = send(handler, try event(.rightMouseDown, at: 1_000, button: .right))
        _ = send(handler, try event(.rightMouseUp, at: 1_050, button: .right))
        XCTAssertNotNil(send(handler, try event(.rightMouseDown, at: 1_060, state: 2, button: .right)))
        _ = send(handler, try event(.rightMouseUp, at: 1_070, state: 2, button: .right))

        var withRight = MouseClickFilterSettings()
        withRight.enabled = true
        withRight.buttons = [.right]
        handler.publish(withRight)
        XCTAssertNil(send(handler, try event(.rightMouseDown, at: 1_100, state: 3, button: .right)))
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
