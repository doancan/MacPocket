import XCTest
@testable import MacPocketCore

final class WeatherUnitsTests: XCTestCase {
    private func format<T>(_ locale: String, _ body: () -> T) -> T {
        MenuBarFormatter.$locale.withValue(Locale(identifier: locale), operation: body)
    }

    /// A US-region user got Celsius and km/h only.
    func testAutomaticFollowsTheRegionPerQuantity() {
        XCTAssertEqual(WeatherUnits.resolve(.automatic, locale: Locale(identifier: "en_US")), .imperial)
        XCTAssertEqual(WeatherUnits.resolve(.automatic, locale: Locale(identifier: "tr_TR")), .metric)
        let british = WeatherUnits.resolve(.automatic, locale: Locale(identifier: "en_GB"))
        XCTAssertEqual(british.temperature, .celsius)
        XCTAssertEqual(british.speed, .milesPerHour)
        XCTAssertEqual(british.pressure, .hectopascals)
        XCTAssertEqual(british.distance, .miles)
    }

    /// macOS keeps its own temperature setting (Language & Region), carried in the locale.
    func testAutomaticTakesTheSystemTemperatureSetting() {
        XCTAssertEqual(WeatherUnits.resolve(.automatic, locale: Locale(identifier: "tr_TR@mu=fahrenhe")).temperature, .fahrenheit)
        XCTAssertEqual(WeatherUnits.resolve(.automatic, locale: Locale(identifier: "en_US@mu=celsius")).temperature, .celsius)
    }

    func testAChosenSystemOverridesTheRegion() {
        XCTAssertEqual(WeatherUnits.resolve(.metric, locale: Locale(identifier: "en_US")), .metric)
        XCTAssertEqual(WeatherUnits.resolve(.imperial, locale: Locale(identifier: "tr_TR")), .imperial)
    }

    func testValuesAreConvertedAndLabelled() {
        format("en_US") {
            let units = WeatherUnits.imperial
            XCTAssertEqual(units.temperatureText(20), "68°F")
            XCTAssertEqual(units.temperatureText(20, showsUnit: false), "68°")
            XCTAssertEqual(units.speedText(10), "22 mph")
            XCTAssertEqual(units.pressureText(1_013.25), "29.92 inHg")
            XCTAssertEqual(units.precipitationText(25.4), "1.00 in")
            XCTAssertEqual(units.distanceText(16_093.44), "10.0 mi")
        }
        format("tr_TR") {
            let units = WeatherUnits.metric
            XCTAssertEqual(units.temperatureText(-3.5, fractionDigits: 1), "-3,5°C")
            XCTAssertEqual(units.speedText(10), String(localized: "\(MenuBarFormatter.number(36, fractionDigits: 1)) km/sa"))
            XCTAssertEqual(units.pressureText(1_013.25), "1013 hPa")
            XCTAssertEqual(units.precipitationText(1.25), "1,2 mm")
            XCTAssertEqual(units.distanceText(12_300), "12,3 km")
        }
    }

    func testTheMenuBarItemShowsTheChosenUnit() throws {
        let conditions = WeatherConditions(temperature: 20, apparent: 18, humidity: nil, pressure: nil, windSpeed: nil, conditions: nil, icon: nil)
        let weather = WeatherSnapshot(location: WeatherLocation(name: "Austin", latitude: 30.27, longitude: -97.74, timeZone: "America/Chicago"),
                                      current: conditions, hourly: [], forecast: [], attributions: [], fetchedAt: Date(), serverTimeZone: nil)
        let settings = MenuBarModuleSettings.defaults(for: .weather)
        format("en_US") {
            XCTAssertEqual(MenuBarFormatter.reading(.weather, settings: settings, snapshot: nil, weather: weather, weatherUnits: .imperial).lines,
                           ["68°"])
            XCTAssertEqual(MenuBarFormatter.reading(.weather, settings: settings, snapshot: nil, weather: weather).lines, ["20°"],
                           "without a choice the item stays in Celsius")
        }
    }
}
