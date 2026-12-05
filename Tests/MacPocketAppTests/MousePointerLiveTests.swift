import XCTest
@testable import MacPocketApp
import MacPocketCore
import MacPocketTestSupport

/// Writes the real pointer properties of every connected mouse and reads them back, then restores them. Off by
/// default: it changes this Mac's pointer for a moment.
@MainActor
final class MousePointerLiveTests: XCTestCase {
    func testSpeedAndLinearScalingReadBackAndRestoreOnRealMice() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["MACPOCKET_TEST_POINTER_HID"] == "1",
                          "Set MACPOCKET_TEST_POINTER_HID=1 on a Mac with a connected mouse.")
        let access = MousePointerHIDAccess()
        let mice = access.pointerServices()
        try XCTSkipIf(mice.isEmpty, "No mouse is connected.")
        let defaults = temporaryDefaults()
        let controller = PointerController(access: access, defaults: defaults, markerKey: "live.pointer")
        let originals = mice.map { access.value(forKey: $0.accelerationKey, service: $0.id) }
        let linearOriginals = mice.map { access.value(forKey: PointerController.linearScalingKey, service: $0.id) }
        defer { controller.restore() }

        var settings = PointerSettings()
        settings.enabled = true
        settings.speed = 1.5
        settings.accelerationOff = true
        let outcome = controller.apply(settings)

        for (index, mouse) in mice.enumerated() {
            let speed = access.value(forKey: mouse.accelerationKey, service: mouse.id)
            let linear = access.value(forKey: PointerController.linearScalingKey, service: mouse.id)
            print("\(mouse.name): \(mouse.accelerationKey) \(originals[index].map(String.init) ?? "nil") → \(speed.map(String.init) ?? "nil"), "
                  + "linear \(linearOriginals[index].map(String.init) ?? "nil") → \(linear.map(String.init) ?? "nil"), outcome \(outcome)")
            XCTAssertEqual(speed, PointerSettings.fixed(1.5), "\(mouse.name) speed reads back")
            XCTAssertEqual(linear, 1, "\(mouse.name) linear scaling reads back")
        }
        XCTAssertEqual(outcome, .applied(devices: mice.count))
        controller.restore()
        for (index, mouse) in mice.enumerated() {
            XCTAssertEqual(access.value(forKey: mouse.accelerationKey, service: mouse.id), originals[index], "\(mouse.name) speed restored")
            XCTAssertEqual(access.value(forKey: PointerController.linearScalingKey, service: mouse.id) ?? 0, linearOriginals[index] ?? 0,
                           "\(mouse.name) linear scaling restored")
        }
        XCTAssertNil(defaults.data(forKey: "live.pointer"), "nothing is left to restore")
    }
}
