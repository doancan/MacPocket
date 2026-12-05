import XCTest
import MacPocketAIUsage
@testable import MacPocketApp
@testable import MacPocketCore

/// The menu bar item colors a module the way its own alert setting does.
@MainActor final class MenuBarSharedThresholdsTests: XCTestCase {
    private func level(_ module: MenuBarModule, value: Double, settings: MenuBarModuleSettings) -> MenuBarLevel {
        let reading = MenuBarReading(lines: ["x"], reserve: ["x"], fraction: nil, magnitude: value, accessibility: "", thresholdValue: value)
        return MenuBarThresholds.level(reading, settings: settings)
    }

    func testBluetoothItemUsesTheAlertThreshold() {
        var settings = MenuBarModuleSettings.defaults(for: .bluetooth)
        settings.colorMode = .thresholds
        MenuBarSharedThresholds.apply(.bluetooth, to: &settings, bluetoothThreshold: 20)
        // The lists and the panel: at or below 20 red, up to 35 orange, above that normal.
        XCTAssertEqual(level(.bluetooth, value: 15, settings: settings), .critical)
        XCTAssertEqual(level(.bluetooth, value: 20, settings: settings), .critical)
        XCTAssertEqual(level(.bluetooth, value: 30, settings: settings), .warning)
        XCTAssertEqual(level(.bluetooth, value: 36, settings: settings), .normal)

        MenuBarSharedThresholds.apply(.bluetooth, to: &settings, bluetoothThreshold: 10)
        XCTAssertEqual(level(.bluetooth, value: 15, settings: settings), .warning, "changing the alert threshold moves the item's colors")
    }

    func testAIUsageItemUsesTheQuotaAlertsAndOffersResetOnlyAfterAChange() {
        var ai = AIUsageSettings()
        var settings = MenuBarModuleSettings.defaults(for: .aiUsage)
        settings.colorMode = .thresholds
        MenuBarSharedThresholds.apply(.aiUsage, to: &settings, aiUsage: ai)
        XCTAssertNil(settings.warningThreshold)
        XCTAssertNil(settings.criticalThreshold)
        XCTAssertEqual(settings.thresholds?.warning, ai.warning)
        XCTAssertEqual(settings.thresholds?.critical, ai.critical)

        ai.warning = 50
        ai.critical = 70
        MenuBarSharedThresholds.apply(.aiUsage, to: &settings, aiUsage: ai)
        XCTAssertEqual(level(.aiUsage, value: 60, settings: settings), .warning)
        XCTAssertEqual(level(.aiUsage, value: 75, settings: settings), .critical)
    }

    func testOtherModulesKeepTheirStatsBarThresholds() {
        var settings = MenuBarModuleSettings.defaults(for: .cpu)
        settings.warningThreshold = 40
        MenuBarSharedThresholds.apply(.cpu, to: &settings, aiUsage: AIUsageSettings(), bluetoothThreshold: 20)
        XCTAssertEqual(settings.warningThreshold, 40)
    }
}

/// Network rates and transferred data print in the unit chosen in the Stats Bar, on every surface.
@MainActor final class SharedUnitsTests: XCTestCase {
    func testUnitChoiceReachesEverySurface() {
        let store = MenuBarSettingsStore.shared
        let saved = store.preferences.binaryUnits
        addTeardownBlock { @MainActor in store.preferences.binaryUnits = saved }
        store.preferences.binaryUnits = false
        XCTAssertFalse(pocketBinaryUnits)
        XCTAssertEqual(MenuBarFormatter.rate(1_000_000, binary: pocketBinaryUnits), MenuBarFormatter.rate(1_000_000, binary: false))
        store.preferences.binaryUnits = true
        XCTAssertTrue(pocketBinaryUnits)
    }
}
