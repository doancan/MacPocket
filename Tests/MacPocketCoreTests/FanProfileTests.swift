import XCTest
@testable import MacPocketCore

final class FanProfileTests: XCTestCase {
    private let range = 1100.0...3500.0

    func testSystemProfileLeavesFansToMacOS() {
        var state = FanCurveState()
        XCTAssertNil(state.targetRPM(profile: .system, temperature: 70, range: range))
    }

    func testFixedPercentMapsOntoTheFanRange() {
        var state = FanCurveState()
        XCTAssertEqual(state.targetRPM(profile: .fixed(percent: 50), temperature: 40, range: range), 2300)
        XCTAssertEqual(state.targetRPM(profile: .fixed(percent: 0), temperature: 40, range: range), 1100)
        XCTAssertEqual(state.targetRPM(profile: .fixed(percent: 250), temperature: 40, range: range), 3500)
    }

    func testCurveInterpolatesAndClampsAtTheEnds() {
        var state = FanCurveState()
        let curve = FanProfile.curve([CurvePoint(celsius: 40, percent: 0), CurvePoint(celsius: 80, percent: 100)])
        XCTAssertEqual(state.targetRPM(profile: curve, temperature: 20, range: range), 1100)
        XCTAssertEqual(state.targetRPM(profile: curve, temperature: 60, range: range), 2300)
        XCTAssertEqual(state.targetRPM(profile: curve, temperature: 95, range: range), 3500)
    }

    func testCurveRisesImmediatelyButFallsOnlyAfterTheHysteresis() {
        var state = FanCurveState()
        let curve = FanProfile.curve([CurvePoint(celsius: 40, percent: 0), CurvePoint(celsius: 80, percent: 100)])
        let high = state.targetRPM(profile: curve, temperature: 70, range: range)
        XCTAssertEqual(state.targetRPM(profile: curve, temperature: 68, range: range), high)
        let lower = state.targetRPM(profile: curve, temperature: 66, range: range)
        XCTAssertLessThan(lower ?? 0, high ?? 0)
    }

    func testEmptyCurveFallsBackToSystem() {
        var state = FanCurveState()
        XCTAssertNil(state.targetRPM(profile: .curve([]), temperature: 70, range: range))
    }
}

final class FanCurvePresetTests: XCTestCase {
    /// Profiles saved before the presets keep running as Balanced, unchanged.
    func testBalancedIsTheCurveSavedBefore() {
        XCTAssertEqual(FanCurvePreset.balanced.profile, .curve([
            CurvePoint(celsius: 45, percent: 0), CurvePoint(celsius: 60, percent: 35),
            CurvePoint(celsius: 75, percent: 75), CurvePoint(celsius: 85, percent: 100),
        ]))
    }

    func testEveryPresetRisesWithTemperatureAndReachesFullSpeed() throws {
        for preset in FanCurvePreset.allCases {
            let points = preset.points
            XCTAssertEqual(points.map(\.celsius), points.map(\.celsius).sorted(), "\(preset)")
            XCTAssertEqual(points.map(\.percent), points.map(\.percent).sorted(), "\(preset)")
            XCTAssertEqual(points.first?.percent, 0, "\(preset) idles at the minimum")
            XCTAssertEqual(points.last?.percent, 100, "\(preset) reaches full speed")
            XCTAssertLessThan(try XCTUnwrap(points.last).celsius, ThermalGuard.tripCelsius,
                              "\(preset) is at full speed before the helper hands the fans back to macOS")
        }
        // Quieter presets reach every speed at a higher temperature.
        for temperature in stride(from: 40.0, through: 95.0, by: 5) {
            let percent = { (preset: FanCurvePreset) in FanCurveState.percent(preset.points, at: temperature) }
            XCTAssertLessThanOrEqual(percent(.quiet), percent(.balanced), "\(temperature)")
            XCTAssertLessThanOrEqual(percent(.balanced), percent(.cool), "\(temperature)")
        }
    }

    func testAProfileIsMatchedToItsPresetAndACustomCurveToNone() {
        for preset in FanCurvePreset.allCases { XCTAssertEqual(FanCurvePreset(profile: preset.profile), preset) }
        XCTAssertNil(FanCurvePreset(profile: .curve([CurvePoint(celsius: 40, percent: 0), CurvePoint(celsius: 80, percent: 100)])))
        XCTAssertNil(FanCurvePreset(profile: .fixed(percent: 50)))
        XCTAssertNil(FanCurvePreset(profile: .system))
    }

    func testTheTargetOfAFixedShareIsShownInRPM() {
        XCTAssertEqual(FanCurveState.rpm(percent: 0, range: 1_100...5_800), 1_100)
        XCTAssertEqual(FanCurveState.rpm(percent: 50, range: 1_100...5_800), 3_450)
    }
}
