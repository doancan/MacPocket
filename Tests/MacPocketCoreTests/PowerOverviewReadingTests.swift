import Foundation
import XCTest
@testable import MacPocketCore

final class PowerOverviewReadingTests: XCTestCase {
    private func overview(at seconds: TimeInterval, source: String = "AC Power", lowPower: Bool = false,
                          thermal: String = "nominal", charge: Int? = nil) -> PowerOverview {
        let sources = charge.map { [PowerSourceInfo(description: ["Type": "InternalBattery", "Current Capacity": $0, "Max Capacity": 100])] } ?? []
        return PowerOverview(capturedAt: Date(timeIntervalSinceReferenceDate: seconds), providingSource: source, sources: sources,
                             adapter: nil, battery: nil, lowPowerMode: lowPower, thermalState: thermal)
    }

    func testTimestampAloneIsTheSameReading() {
        XCTAssertTrue(overview(at: 0).hasSameReading(as: overview(at: 2)))
        XCTAssertNotEqual(overview(at: 0), overview(at: 2))
    }

    func testEveryShownFieldBreaksTheMatch() {
        let base = overview(at: 0, charge: 80)
        XCTAssertFalse(base.hasSameReading(as: overview(at: 2, source: "Battery Power", charge: 80)))
        XCTAssertFalse(base.hasSameReading(as: overview(at: 2, lowPower: true, charge: 80)))
        XCTAssertFalse(base.hasSameReading(as: overview(at: 2, thermal: "serious", charge: 80)))
        XCTAssertFalse(base.hasSameReading(as: overview(at: 2, charge: 79)))
    }
}

final class BatteryHealthSummaryTests: XCTestCase {
    private func overview(sources: [PowerSourceInfo] = [], registry: [String: Any]? = nil) -> PowerOverview {
        PowerOverview(capturedAt: Date(timeIntervalSinceReferenceDate: 0), providingSource: "AC Power", sources: sources,
                      adapter: nil, battery: registry.map(BatteryRegistryInfo.init(properties:)), lowPowerMode: false,
                      thermalState: "nominal")
    }

    func testDesktopHasNoHealth() {
        XCTAssertNil(overview().batteryHealth)
        XCTAssertNil(overview(registry: ["BatteryInstalled": false]).batteryHealth)
    }

    func testPowerSourcePercentWinsOverRegistryRatio() throws {
        let source = PowerSourceInfo(description: ["Type": "InternalBattery", "Maximum Capacity Percent": 91])
        let health = try XCTUnwrap(overview(sources: [source], registry: [
            "BatteryInstalled": true, "CycleCount": 312, "DesignCapacity": 5000, "AppleRawMaxCapacity": 4000,
        ]).batteryHealth)
        XCTAssertEqual(health.maximumCapacityPercent, 91)
        XCTAssertEqual(health.cycleText, "312")
        XCTAssertFalse(health.isWorn)
    }

    func testRegistryRatioIsCappedAndRatedCyclesShown() throws {
        let fresh = try XCTUnwrap(overview(registry: [
            "BatteryInstalled": true, "CycleCount": 4, "DesignCycleCount9C": 1000, "DesignCapacity": 5000, "AppleRawMaxCapacity": 5100,
        ]).batteryHealth)
        XCTAssertEqual(fresh.maximumCapacityPercent, 100)
        XCTAssertEqual(fresh.cycleText, "4 / 1000")
    }

    func testWornBelowServiceThreshold() throws {
        let worn = try XCTUnwrap(overview(registry: [
            "BatteryInstalled": true, "DesignCapacity": 5000, "AppleRawMaxCapacity": 3950,
        ]).batteryHealth)
        XCTAssertEqual(try XCTUnwrap(worn.maximumCapacityPercent), 79, accuracy: 0.001)
        XCTAssertTrue(worn.isWorn)
        XCTAssertNil(worn.cycleText)
        XCTAssertTrue(worn.hasDetails)
        XCTAssertFalse(BatteryHealthSummary(maximumCapacityPercent: nil, cycleCount: nil, designCycleCount: nil).hasDetails)
    }
}
