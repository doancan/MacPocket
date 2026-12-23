import XCTest
@testable import MacPocketCore
import MacPocketTestSupport

/// The IOHID edge, in memory: every write is recorded and reads return what was written.
@MainActor private final class FakePointerAccess: PointerPropertyAccess {
    var services: [PointerService]
    var values: [UInt64: [String: Int]] = [:]
    var system: [String: Int] = [PointerController.linearScalingKey: 0]
    var refused: Set<String> = []
    var ignoresWrites: Set<String> = []
    private(set) var writes: [(service: UInt64, key: String, value: Int)] = []

    init(services: [PointerService]) { self.services = services }
    func pointerServices() -> [PointerService] { services }
    func value(forKey key: String, service: UInt64) -> Int? { values[service]?[key] }
    func systemValue(forKey key: String) -> Int? { system[key] }
    func setValue(_ value: Int, forKey key: String, service: UInt64) -> Bool {
        writes.append((service, key, value))
        guard !refused.contains(key) else { return false }
        if !ignoresWrites.contains(key) { values[service, default: [:]][key] = value }
        return true
    }
}

@MainActor
final class PointerAdjustmentTests: XCTestCase {
    private let acceleration = "HIDMouseAcceleration"
    private let linear = PointerController.linearScalingKey
    private let mouse = PointerService(id: 7, name: "MX Master", accelerationKey: "HIDMouseAcceleration")
    private let markerKey = "test.pointer.restore"

    private func fake(original: Int = 98_304) -> FakePointerAccess {
        let access = FakePointerAccess(services: [mouse])
        access.values[7] = [acceleration: original]
        return access
    }
    private func settings(speed: Double? = 2, accelerationOff: Bool = false) -> PointerSettings {
        var settings = PointerSettings()
        settings.enabled = true
        settings.speed = speed
        settings.accelerationOff = accelerationOff
        return settings
    }

    func testApplyWritesTheSpeedAndRestoreBringsBackTheOriginal() {
        let access = fake(), defaults = temporaryDefaults()
        let controller = PointerController(access: access, defaults: defaults, markerKey: markerKey)
        XCTAssertEqual(controller.apply(settings()), .applied(devices: 1))
        XCTAssertEqual(access.values[7]?[acceleration], 131_072)
        controller.restore()
        XCTAssertEqual(access.values[7]?[acceleration], 98_304)
        XCTAssertNil(defaults.data(forKey: markerKey), "nothing is left to recover once restored")
    }

    func testApplyingTwiceKeepsTheFirstOriginal() {
        let access = fake(), controller = PointerController(access: access, defaults: temporaryDefaults(), markerKey: markerKey)
        _ = controller.apply(settings(speed: 2))
        _ = controller.apply(settings(speed: 2.5))
        _ = controller.apply(settings(speed: 2.5))
        XCTAssertEqual(access.values[7]?[acceleration], 163_840)
        controller.restore()
        XCTAssertEqual(access.values[7]?[acceleration], 98_304, "our own value must never become the original")
    }

    func testTurningTheFeatureOffRestores() {
        let access = fake(), controller = PointerController(access: access, defaults: temporaryDefaults(), markerKey: markerKey)
        _ = controller.apply(settings())
        var off = settings()
        off.enabled = false
        XCTAssertEqual(controller.apply(off), .idle)
        XCTAssertEqual(access.values[7]?[acceleration], 98_304)
    }

    func testSystemSpeedWritesNothingForSpeed() {
        let access = fake(), controller = PointerController(access: access, defaults: temporaryDefaults(), markerKey: markerKey)
        _ = controller.apply(settings(speed: 2))
        XCTAssertEqual(controller.apply(settings(speed: nil)), .applied(devices: 1))
        XCTAssertEqual(access.values[7]?[acceleration], 98_304, "returning to the system value restores it")
    }

    func testAccelerationOffUsesLinearScalingAndTurningItBackOnRestoresTheKey() {
        let access = fake(), controller = PointerController(access: access, defaults: temporaryDefaults(), markerKey: markerKey)
        XCTAssertEqual(controller.apply(settings(speed: nil, accelerationOff: true)), .applied(devices: 1))
        XCTAssertEqual(access.values[7]?[linear], 1)
        XCTAssertEqual(access.values[7]?[acceleration], 98_304, "the system speed becomes the linear factor")
        _ = controller.apply(settings(speed: nil, accelerationOff: false))
        XCTAssertEqual(access.values[7]?[linear], 0, "an absent key is restored to the system value")
    }

    func testARefusedWriteReportsTheDeviceAndLeavesNothingChanged() {
        let access = fake()
        access.refused = [linear]
        let controller = PointerController(access: access, defaults: temporaryDefaults(), markerKey: markerKey)
        XCTAssertEqual(controller.apply(settings(speed: 2, accelerationOff: true)), .failed(devices: ["MX Master"]))
        XCTAssertEqual(access.values[7]?[acceleration], 98_304, "a partly applied device is put back")
    }

    func testAWriteThatDoesNotReadBackCountsAsFailed() {
        let access = fake()
        access.ignoresWrites = [acceleration]
        let controller = PointerController(access: access, defaults: temporaryDefaults(), markerKey: markerKey)
        XCTAssertEqual(controller.apply(settings()), .failed(devices: ["MX Master"]))
    }

    func testNoDeviceIsNotAnErrorAndAppliesOnceOneConnects() {
        let access = fake()
        access.services = []
        let controller = PointerController(access: access, defaults: temporaryDefaults(), markerKey: markerKey)
        XCTAssertEqual(controller.apply(settings()), .noDevice)
        XCTAssertTrue(access.writes.isEmpty)
        access.services = [mouse]
        XCTAssertEqual(controller.apply(settings()), .applied(devices: 1))
        XCTAssertEqual(access.values[7]?[acceleration], 131_072)
    }

    func testReconnectAppliesToTheNewServiceOnly() {
        let access = fake(), controller = PointerController(access: access, defaults: temporaryDefaults(), markerKey: markerKey)
        _ = controller.apply(settings())
        let reconnected = PointerService(id: 8, name: "MX Master", accelerationKey: acceleration)
        access.services = [reconnected]
        access.values[8] = [acceleration: 98_304]
        let before = access.writes.count
        _ = controller.apply(settings())
        XCTAssertTrue(access.writes[before...].allSatisfy { $0.service == 8 }, "a vanished service is not written to")
        controller.restore()
        XCTAssertEqual(access.values[8]?[acceleration], 98_304)
    }

    func testAUserChangeInSystemSettingsIsNeverOverwrittenOnRestore() {
        let access = fake(), controller = PointerController(access: access, defaults: temporaryDefaults(), markerKey: markerKey)
        _ = controller.apply(settings())
        access.values[7]?[acceleration] = 65_536
        controller.restore()
        XCTAssertEqual(access.values[7]?[acceleration], 65_536)
    }

    func testAUserChangeWhileActiveBecomesTheNewOriginal() {
        let access = fake(), controller = PointerController(access: access, defaults: temporaryDefaults(), markerKey: markerKey)
        _ = controller.apply(settings())
        access.values[7]?[acceleration] = 65_536
        _ = controller.apply(settings())
        controller.restore()
        XCTAssertEqual(access.values[7]?[acceleration], 65_536)
    }

    func testTheMarkerIsWrittenBeforeTheFirstWriteAndRecoversAfterACrash() {
        let access = fake(), defaults = temporaryDefaults()
        let crashed = PointerController(access: access, defaults: defaults, markerKey: markerKey)
        _ = crashed.apply(settings(speed: 2, accelerationOff: true))
        XCTAssertNotNil(defaults.data(forKey: markerKey))
        // The process dies here: no restore. The next launch recovers before anything else.
        PointerController.recover(access: access, defaults: defaults, markerKey: markerKey)
        XCTAssertEqual(access.values[7]?[acceleration], 98_304)
        XCTAssertEqual(access.values[7]?[linear], 0)
        XCTAssertNil(defaults.data(forKey: markerKey))
    }

    func testAFailedChangeOfAnAppliedSpeedStillRestoresTheOriginal() {
        let access = fake(), defaults = temporaryDefaults()
        let controller = PointerController(access: access, defaults: defaults, markerKey: markerKey)
        _ = controller.apply(settings(speed: 2))
        access.ignoresWrites = [acceleration]
        XCTAssertEqual(controller.apply(settings(speed: 2.5)), .failed(devices: ["MX Master"]))
        XCTAssertEqual(access.values[7]?[acceleration], 131_072, "the fake still holds our earlier value")
        access.ignoresWrites = []
        controller.restore()
        XCTAssertEqual(access.values[7]?[acceleration], 98_304, "our earlier value is still recognized as ours")
    }

    func testACrashBetweenTheMarkerAndTheWriteOfAChangedSpeedRecovers() {
        let access = fake(), defaults = temporaryDefaults()
        let crashed = PointerController(access: access, defaults: defaults, markerKey: markerKey)
        _ = crashed.apply(settings(speed: 2))
        access.ignoresWrites = [acceleration]
        _ = crashed.apply(settings(speed: 2.5))
        access.ignoresWrites = []
        PointerController.recover(access: access, defaults: defaults, markerKey: markerKey)
        XCTAssertEqual(access.values[7]?[acceleration], 98_304)
    }

    func testARefusedRestoreKeepsTheRecordForTheNextAttempt() {
        let access = fake(), defaults = temporaryDefaults()
        let controller = PointerController(access: access, defaults: defaults, markerKey: markerKey)
        _ = controller.apply(settings(speed: 2))
        access.refused = [acceleration]
        controller.restore()
        XCTAssertNotNil(defaults.data(forKey: markerKey), "a value that could not be put back stays recorded")
        access.refused = []
        PointerController.recover(access: access, defaults: defaults, markerKey: markerKey)
        XCTAssertEqual(access.values[7]?[acceleration], 98_304)
    }

    func testRecoveryIgnoresACorruptMarker() {
        let access = fake(), defaults = temporaryDefaults()
        defaults.set(Data("garbage".utf8), forKey: markerKey)
        PointerController.recover(access: access, defaults: defaults, markerKey: markerKey)
        XCTAssertTrue(access.writes.isEmpty)
        XCTAssertNil(defaults.data(forKey: markerKey))
    }

    func testSettingsClampSpeedOnLoad() {
        let defaults = temporaryDefaults()
        for (stored, expected) in [(9.0, 3.0), (-1, 0), (1.25, 1.25)] as [(Double, Double?)] {
            var settings = PointerSettings()
            settings.speed = stored
            settings.save(to: defaults, key: "pointer")
            XCTAssertEqual(PointerSettings.load(from: defaults, key: "pointer").speed, expected, "\(stored)")
        }
        defaults.set(Data("bad".utf8), forKey: "pointer")
        XCTAssertEqual(PointerSettings.load(from: defaults, key: "pointer"), PointerSettings())
        XCTAssertFalse(PointerSettings().enabled)
    }

    func testFixedPointConversionIsBounded() {
        XCTAssertEqual(PointerSettings.fixed(1.5), 98_304)
        XCTAssertEqual(PointerSettings.fixed(.nan), nil)
        XCTAssertEqual(PointerSettings.speed(fromFixed: 196_608), 3)
    }

    func testMissingMouseAsksForBluetoothOnlyWhileThePermissionIsMissing() {
        XCTAssertEqual(MouseAbsenceNotice.notice(miceFound: true, bluetoothAllowed: false), .none)
        XCTAssertEqual(MouseAbsenceNotice.notice(miceFound: true, bluetoothAllowed: true), .none)
        XCTAssertEqual(MouseAbsenceNotice.notice(miceFound: false, bluetoothAllowed: false), .bluetoothPermission)
        XCTAssertEqual(MouseAbsenceNotice.notice(miceFound: false, bluetoothAllowed: true), .noMouse)
    }
}
