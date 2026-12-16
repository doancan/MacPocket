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
        final class Clock { var now: TimeInterval = 0 }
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
