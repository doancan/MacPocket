import XCTest
@testable import MacPocketApp
import MacPocketCore
import MacPocketTestSupport

/// In-memory mouse services: no real pointer is touched.
@MainActor private final class InMemoryPointerAccess: PointerPropertyAccess {
    var services = [PointerService(id: 1, name: "Test Mouse", accelerationKey: "HIDMouseAcceleration")]
    var values: [UInt64: [String: Int]] = [1: ["HIDMouseAcceleration": 98_304]]
    func pointerServices() -> [PointerService] { services }
    func value(forKey key: String, service: UInt64) -> Int? { values[service]?[key] }
    func setValue(_ value: Int, forKey key: String, service: UInt64) -> Bool {
        values[service, default: [:]][key] = value
        return true
    }
    func systemValue(forKey key: String) -> Int? { key == PointerController.linearScalingKey ? 0 : 98_304 }
}

@MainActor
final class MousePointerServiceTests: XCTestCase {
    private let speedKey = "HIDMouseAcceleration"

    func testSettingsAloneNeverWriteUntilTheModuleRuns() {
        let access = InMemoryPointerAccess()
        let service = MousePointerService(defaults: temporaryDefaults(), access: access, monitor: nil)
        service.settings.enabled = true
        service.settings.speed = 2
        XCTAssertEqual(access.values[1]?[speedKey], 98_304)
        XCTAssertEqual(service.outcome, .idle)
        service.start()
        XCTAssertEqual(access.values[1]?[speedKey], 131_072)
        XCTAssertEqual(service.outcome, .applied(devices: 1))
    }

    func testTurningTheSwitchOffAndStoppingTheModuleRestore() {
        let access = InMemoryPointerAccess(), defaults = temporaryDefaults()
        let service = MousePointerService(defaults: defaults, access: access, monitor: nil)
        service.start()
        service.settings.enabled = true
        service.settings.speed = 2.5
        service.settings.accelerationOff = true
        XCTAssertEqual(access.values[1]?[PointerController.linearScalingKey], 1)
        service.settings.enabled = false
        XCTAssertEqual(access.values[1]?[speedKey], 98_304, "the switch puts the speed back")
        XCTAssertEqual(access.values[1]?[PointerController.linearScalingKey], 0)
        service.settings.enabled = true
        XCTAssertEqual(access.values[1]?[speedKey], 163_840)
        service.stopForModule()
        XCTAssertEqual(access.values[1]?[speedKey], 98_304, "stopping the module puts the speed back")
        XCTAssertNil(defaults.data(forKey: MousePointerService.restoreMarkerKey))
        XCTAssertEqual(PointerSettings.load(from: defaults, key: MousePointerService.settingsKey), service.settings, "settings survive the stop")
    }

    func testNoMouseReportsNoDevice() {
        let access = InMemoryPointerAccess()
        access.services = []
        let service = MousePointerService(defaults: temporaryDefaults(), access: access, monitor: nil)
        service.start()
        service.settings.enabled = true
        XCTAssertEqual(service.outcome, .noDevice)
    }
}
