import AppKit
import MacPocketCore
import XCTest
@testable import MacPocketApp
import MacPocketTestSupport

/// Fare Kaydırma once checked Accessibility only on start, on a settings change and when MacPocket came to the front,
/// and dropped a refused event tap without a word. These tests never touch real input: the tap is a fake.
@MainActor
final class MouseScrollServiceTests: XCTestCase {
    @MainActor private final class Fixture {
        var trusted = false
        var installs = 0
        var installSucceeds = true
    }

    private func service(_ fixture: Fixture) -> MouseScrollService {
        let defaults = temporaryDefaults()
        var settings = MouseScrollSettings.load(from: defaults)
        settings.enabled = true
        settings.save(to: defaults)
        return MouseScrollService(defaults: defaults, isTrusted: { fixture.trusted },
                                  tapInstaller: { _ in fixture.installs += 1; return fixture.installSucceeds })
    }

    func testAccessibilityGrantedInTheBackgroundTakesEffectWithoutActivatingMacPocket() {
        let fixture = Fixture()
        let service = service(fixture)
        service.start()
        defer { service.stopForModule() }
        XCTAssertEqual(fixture.installs, 0, "no tap without permission")

        fixture.trusted = true
        let installed = expectation(description: "tap installed")
        let poll = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in
            MainActor.assumeIsolated { if fixture.installs > 0 { installed.fulfill() } }
        }
        defer { poll.invalidate() }
        wait(for: [installed], timeout: 3)
    }

    func testARefusedTapIsReportedAndRetried() {
        let fixture = Fixture()
        fixture.trusted = true
        fixture.installSucceeds = false
        let service = service(fixture)
        service.start()
        defer { service.stopForModule() }
        XCTAssertNotNil(service.failure)
        XCTAssertEqual(fixture.installs, 1)

        service.configureTap()
        XCTAssertEqual(fixture.installs, 1, "the periodic check does not hammer a refused tap")

        fixture.installSucceeds = true
        service.retry()
        XCTAssertNil(service.failure)
        XCTAssertEqual(fixture.installs, 2)
    }

    func testTurningTheToolOffClearsTheFailure() {
        let fixture = Fixture()
        fixture.trusted = true
        fixture.installSucceeds = false
        let service = service(fixture)
        service.start()
        XCTAssertNotNil(service.failure)
        service.stopForModule()
        XCTAssertNil(service.failure)
    }

    func testAChosenDirectionRunsTheTapWithoutTheWheelSettings() {
        let fixture = Fixture()
        fixture.trusted = true
        let defaults = temporaryDefaults()
        let service = MouseScrollService(defaults: defaults, isTrusted: { fixture.trusted },
                                         tapInstaller: { _ in fixture.installs += 1; return true }, systemNatural: { true })
        service.start()
        defer { service.stopForModule() }
        XCTAssertEqual(fixture.installs, 0, "following macOS needs no tap")
        service.settings.mouseDirection = .standard
        XCTAssertFalse(service.settings.enabled)
        XCTAssertEqual(fixture.installs, 1)
        service.settings.mouseDirection = nil
        service.configureTap()
        XCTAssertEqual(fixture.installs, 1, "back to macOS's setting wants no tap")
    }

    func testAStoppedModuleWantsNoTap() {
        let fixture = Fixture()
        fixture.trusted = true
        let defaults = temporaryDefaults()
        var settings = MouseScrollSettings()
        settings.trackpadDirection = .standard
        settings.save(to: defaults)
        let service = MouseScrollService(defaults: defaults, isTrusted: { fixture.trusted },
                                         tapInstaller: { _ in fixture.installs += 1; return true }, systemNatural: { true })
        service.start()
        XCTAssertEqual(fixture.installs, 1)
        service.stopForModule()
        service.configureTap()
        XCTAssertEqual(fixture.installs, 1, "nothing of the direction outlives the module")
    }
}

/// The reversal is checked on events built in memory and read back the way apps read them; nothing is posted.
final class ScrollEventReversalTests: XCTestCase {
    private func event(vertical: Int32, horizontal: Int32, continuous: Bool) throws -> CGEvent {
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: continuous ? .pixel : .line, wheelCount: 2,
                                          wheel1: vertical, wheel2: horizontal, wheel3: 0))
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: continuous ? 1 : 0)
        return event
    }

    func testEveryDeltaAppsReadIsNegatedOnBothAxes() throws {
        for continuous in [true, false] {
            let original = try event(vertical: 7, horizontal: -3, continuous: continuous)
            let reversed = try XCTUnwrap(original.copy())
            MouseScrollService.reverse(reversed)
            for field in [CGEventField.scrollWheelEventDeltaAxis1, .scrollWheelEventDeltaAxis2, .scrollWheelEventPointDeltaAxis1, .scrollWheelEventPointDeltaAxis2] {
                XCTAssertEqual(reversed.getIntegerValueField(field), -original.getIntegerValueField(field), "\(field) continuous \(continuous)")
            }
            for field in [CGEventField.scrollWheelEventFixedPtDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis2] {
                XCTAssertEqual(reversed.getDoubleValueField(field), -original.getDoubleValueField(field), "\(field) continuous \(continuous)")
            }
            let before = try XCTUnwrap(NSEvent(cgEvent: original)), after = try XCTUnwrap(NSEvent(cgEvent: reversed))
            XCTAssertEqual(after.scrollingDeltaY, -before.scrollingDeltaY)
            XCTAssertEqual(after.scrollingDeltaX, -before.scrollingDeltaX)
            XCTAssertEqual(after.deltaY, -before.deltaY)
            XCTAssertNotEqual(after.isDirectionInvertedFromDevice, before.isDirectionInvertedFromDevice,
                              "apps that undo natural scrolling for their own controls see the new direction")
        }
    }

    func testAWheelRewriteKnowsWhichAxesItTurned() {
        XCTAssertTrue(MouseScrollService.opposite(-3, 1))
        XCTAssertTrue(MouseScrollService.opposite(3, -1))
        XCTAssertFalse(MouseScrollService.opposite(3, 1))
        XCTAssertFalse(MouseScrollService.opposite(0, 1), "an axis the rewrite emptied is not turned")
        XCTAssertFalse(MouseScrollService.opposite(3, 0), "⇧ moving a notch sideways is not a turn")
    }

    func testPhasesAreLeftAsTheyWere() throws {
        let original = try event(vertical: 4, horizontal: 0, continuous: true)
        original.setIntegerValueField(.scrollWheelEventScrollPhase, value: 2)
        original.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 0)
        MouseScrollService.reverse(original)
        XCTAssertEqual(original.getIntegerValueField(.scrollWheelEventScrollPhase), 2)
        XCTAssertEqual(original.getIntegerValueField(.scrollWheelEventMomentumPhase), 0)
    }

    func testReversingTwiceRestoresTheEvent() throws {
        let original = try event(vertical: 5, horizontal: 2, continuous: true)
        let twice = try XCTUnwrap(original.copy())
        MouseScrollService.reverse(twice)
        MouseScrollService.reverse(twice)
        let before = try XCTUnwrap(NSEvent(cgEvent: original)), after = try XCTUnwrap(NSEvent(cgEvent: twice))
        XCTAssertEqual(after.scrollingDeltaY, before.scrollingDeltaY)
        XCTAssertEqual(after.isDirectionInvertedFromDevice, before.isDirectionInvertedFromDevice)
    }

    func testAnEventPostedByAnAppHasNoSender() throws {
        XCTAssertEqual(PointerSenderDirectory(access: HIDEventAccess()).origin(of: try event(vertical: 1, horizontal: 0, continuous: true)),
                       HIDEventAccess().readsSender ? .posted : .unreadable)
    }
}
