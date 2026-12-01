import XCTest
@testable import MacPocketCore

/// One set of limits for every screen: the health verdict, the Overview, the pages and the menu bar defaults.
final class StatusScaleTests: XCTestCase {
    func testDiskFullnessIsInclusiveAtNinetyAndNinetyFive() {
        XCTAssertEqual(StatusScale.diskUsedPercent.level(89.9), .normal)
        XCTAssertEqual(StatusScale.diskUsedPercent.level(90), .warning)
        XCTAssertEqual(StatusScale.diskUsedPercent.level(94.9), .warning)
        XCTAssertEqual(StatusScale.diskUsedPercent.level(95), .critical)
    }

    func testBatteryAndWiFiGetWorseAsTheyFall() {
        XCTAssertEqual(StatusScale.batteryPercent.level(21), .normal)
        XCTAssertEqual(StatusScale.batteryPercent.level(20), .warning)
        XCTAssertEqual(StatusScale.batteryPercent.level(10), .critical)
        XCTAssertEqual(StatusScale.wifiRSSI.level(-69), .normal)
        XCTAssertEqual(StatusScale.wifiRSSI.level(-70), .warning)
        XCTAssertEqual(StatusScale.wifiRSSI.level(-80), .critical)
    }

    /// The Wi-Fi label and its colour cut at the same signal: "Orta" is the warning, "Zayıf" the critical level.
    func testWiFiQualityClassesMatchTheStatusLimits() {
        XCTAssertEqual(WiFiSignalQuality(rssi: -69), .good)
        XCTAssertEqual(WiFiSignalQuality(rssi: -70), .fair)
        XCTAssertEqual(WiFiSignalQuality(rssi: -79), .fair)
        XCTAssertEqual(WiFiSignalQuality(rssi: -80), .weak)
        for rssi in -95 ... -40 {
            let expected: MenuBarLevel = switch WiFiSignalQuality(rssi: rssi) {
            case .weak: .critical
            case .fair: .warning
            case .good, .excellent: .normal
            }
            XCTAssertEqual(StatusScale.wifiRSSI.level(Double(rssi)), expected, "\(rssi) dBm")
        }
    }

    func testTemperatureAndSwap() {
        XCTAssertEqual(StatusScale.temperatureCelsius.level(79), .normal)
        XCTAssertEqual(StatusScale.temperatureCelsius.level(80), .warning)
        XCTAssertEqual(StatusScale.temperatureCelsius.level(95), .critical)
        XCTAssertEqual(StatusScale.swapBytes.level(Double(2 << 30) - 1), .normal)
        XCTAssertEqual(StatusScale.swapBytes.level(Double(2 << 30)), .warning)
        XCTAssertEqual(StatusScale.swapBytes.level(Double(8 << 30)), .critical)
    }

    /// The kernel reports 1, 2 or 4; anything else (or no reading) is unknown, never "Kritik" or "Normal".
    func testMemoryPressureUnknownLevelsAreUnknown() {
        XCTAssertEqual(StatusScale.memoryPressure(1), .normal)
        XCTAssertEqual(StatusScale.memoryPressure(2), .warning)
        XCTAssertEqual(StatusScale.memoryPressure(4), .critical)
        for odd in [nil, 0, 3, 5] { XCTAssertNil(StatusScale.memoryPressure(odd), "level \(String(describing: odd))") }
        XCTAssertEqual(StatusScale.memoryPressureTitle(3), StatusScale.memoryPressureTitle(nil))
        XCTAssertNotEqual(StatusScale.memoryPressureTitle(3), StatusScale.memoryPressureTitle(4))
    }

    func testThermalState() {
        XCTAssertEqual(StatusScale.thermal("nominal"), .normal)
        XCTAssertEqual(StatusScale.thermal("fair"), .warning)
        XCTAssertEqual(StatusScale.thermal("serious"), .critical)
        XCTAssertEqual(StatusScale.thermal("critical"), .critical)
        XCTAssertNil(StatusScale.thermal(""))
    }

    /// The menu bar items start from the same limits; only the user's own values differ.
    func testMenuBarDefaultsComeFromTheScale() throws {
        for value in [MenuBarValue.diskUsedPercent, .diskFreePercent, .diskFreeBytes] {
            let limits = try XCTUnwrap(value.defaultThresholds)
            XCTAssertEqual(limits.warning, StatusScale.diskUsedPercent.warning)
            XCTAssertEqual(limits.critical, StatusScale.diskUsedPercent.critical)
        }
        XCTAssertEqual(MenuBarValue.powerBattery.defaultThresholds?.warning, StatusScale.batteryPercent.warning)
        XCTAssertEqual(MenuBarValue.powerTemperature.defaultThresholds?.warning, StatusScale.temperatureCelsius.warning)
        XCTAssertEqual(MenuBarValue.networkWifiSignal.defaultThresholds?.critical, StatusScale.wifiRSSI.critical)
    }

    /// A user who set only the critical limit keeps it; the warning limit follows the new default.
    func testAHalfCustomisedMenuBarItemKeepsTheUsersValue() throws {
        var settings = MenuBarModuleSettings.defaults(for: .disk)
        settings.value = .diskUsedPercent
        settings.criticalThreshold = 97
        let limits = try XCTUnwrap(settings.thresholds)
        XCTAssertEqual(limits.critical, 97)
        XCTAssertEqual(limits.warning, StatusScale.diskUsedPercent.warning)
    }

    /// The menu bar's thermal gauge reads fair as a warning, like the pages and the health verdict.
    func testMenuBarThermalItemColoursFairAsAWarning() throws {
        let limits = try XCTUnwrap(MenuBarValue.powerThermal.defaultThresholds)
        let fair = try XCTUnwrap(MenuBarFormatter.thermalLevel("fair")) * 100
        let nominal = try XCTUnwrap(MenuBarFormatter.thermalLevel("nominal")) * 100
        XCTAssertGreaterThanOrEqual(fair, limits.warning)
        XCTAssertLessThan(nominal, limits.warning)
    }

    /// The same nearly full disk is a warning in the health verdict and in the menu bar default alike.
    func testHealthVerdictAndMenuBarAgreeOnTheDisk() throws {
        let total: Int64 = 1_000_000_000_000
        for (freeBytes, expected) in [(Int64(100_000_000_001), MenuBarLevel.normal), (100_000_000_000, .warning), (50_000_000_000, .critical)] {
            let usedPercent = Double(total - freeBytes) / Double(total) * 100
            let health = SystemHealth.diskLevel(availableBytes: freeBytes, totalBytes: total)
            XCTAssertEqual(health, expected, "free \(freeBytes)")
            let limits = try XCTUnwrap(MenuBarValue.diskUsedPercent.defaultThresholds)
            let menuBar: MenuBarLevel = usedPercent >= limits.critical ? .critical : usedPercent >= limits.warning ? .warning : .normal
            XCTAssertEqual(menuBar, expected, "free \(freeBytes)")
        }
    }
}
