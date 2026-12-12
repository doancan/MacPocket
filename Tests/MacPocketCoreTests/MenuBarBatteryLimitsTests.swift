import XCTest
@testable import MacPocketCore

/// The Power panel colors the charge with the same limits as the Power item.
final class MenuBarBatteryLimitsTests: XCTestCase {
    func testDefaultsMatchTheItemAtTheirBoundaries() {
        let settings = MenuBarModuleSettings.defaults(for: .power)
        XCTAssertEqual(MenuBarThresholds.batteryLevel(percent: 10, settings: settings), .critical)
        XCTAssertEqual(MenuBarThresholds.batteryLevel(percent: 20, settings: settings), .warning, "the item is orange at exactly 20%")
        XCTAssertEqual(MenuBarThresholds.batteryLevel(percent: 21, settings: settings), .normal)
    }

    func testEditedItemThresholdsMoveThePanelToo() {
        var settings = MenuBarModuleSettings.defaults(for: .power)
        settings.value = .powerBattery
        settings.warningThreshold = 40
        settings.criticalThreshold = 25
        XCTAssertEqual(MenuBarThresholds.batteryLevel(percent: 30, settings: settings), .warning)
        XCTAssertEqual(MenuBarThresholds.batteryLevel(percent: 25, settings: settings), .critical)
        let reading = MenuBarReading(lines: [""], reserve: [""], fraction: nil, magnitude: nil, accessibility: "", thresholdValue: 30)
        settings.colorMode = .thresholds
        XCTAssertEqual(MenuBarThresholds.level(reading, settings: settings), MenuBarThresholds.batteryLevel(percent: 30, settings: settings))
    }

    func testThresholdsOfAnotherPowerValueDoNotApplyToTheCharge() {
        var settings = MenuBarModuleSettings.defaults(for: .power)
        settings.value = .powerTemperature
        settings.warningThreshold = 60
        XCTAssertEqual(MenuBarThresholds.batteryLevel(percent: 50, settings: settings), .normal)
    }

    func testTemperatureAlertFollowsTheItemOnlyWhenItShowsATemperature() {
        var settings = MenuBarModuleSettings.defaults(for: .power)
        settings.sensorName = "NAND CH0 temp"
        settings.warningThreshold = 30
        settings.criticalThreshold = 15
        let hottest = MenuBarThresholds.temperatureAlert(settings)
        XCTAssertEqual(hottest.sensorName, "", "a sensor left behind when the item shows the battery is not watched")
        XCTAssertEqual(hottest.critical, StatusScale.temperatureCelsius.critical, "battery limits are not temperatures")
        settings.value = .powerTemperature
        settings.warningThreshold = 85
        settings.criticalThreshold = 100
        let item = MenuBarThresholds.temperatureAlert(settings)
        XCTAssertEqual(item.sensorName, "NAND CH0 temp")
        XCTAssertEqual(item.critical, 100)
        settings.criticalThreshold = nil
        XCTAssertEqual(MenuBarThresholds.temperatureAlert(settings).critical, StatusScale.temperatureCelsius.critical)
    }
}
