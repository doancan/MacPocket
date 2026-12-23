import XCTest
@testable import MacPocketCore

final class WeatherTests: XCTestCase {
    private let location = WeatherLocation(name: "Berlin, Deutschland", latitude: 52.52, longitude: 13.405, timeZone: "Europe/Berlin")
    private func snapshot(temperature: Double = -3.5, apparent: Double = -7) throws -> WeatherSnapshot {
        let conditions = WeatherConditions(temperature: temperature, apparent: apparent, humidity: nil, pressure: nil,
                                           windSpeed: nil, conditions: nil, icon: nil)
        return WeatherSnapshot(location: location, current: conditions, hourly: [], forecast: [], attributions: [],
                               fetchedAt: Date(timeIntervalSince1970: 12345), serverTimeZone: nil)
    }

    // A forecast kept after failed refreshes must not read as live: it turns stale after two missed refreshes of its
    // source, and outdated (no condition symbol in the menu bar) after six hours.
    func testAReadingTurnsStaleAfterTwoMissedRefreshesAndOutdatedAfterSixHours() throws {
        var reading = try snapshot()
        reading.source = .openMeteo
        let fetched = reading.fetchedAt
        XCTAssertEqual(reading.freshness(at: fetched.addingTimeInterval(3_600)), .current)
        XCTAssertEqual(reading.freshness(at: fetched.addingTimeInterval(2 * 3_600 + 1)), .stale)
        XCTAssertEqual(reading.freshness(at: fetched.addingTimeInterval(6 * 3_600 + 1)), .outdated)
        reading.source = .metNorway
        XCTAssertEqual(reading.freshness(at: fetched.addingTimeInterval(5 * 3_600)), .current, "MET Norway refreshes every three hours")
        XCTAssertEqual(reading.freshness(at: fetched.addingTimeInterval(-60)), .current, "a clock set back is not an age")
    }

    func testInvalidCoordinatesCannotLeaveTheMachine() {
        for coordinate in [Double.nan, .infinity, 91, -91] {
            let place = WeatherLocation(name: "Invalid", latitude: coordinate, longitude: 0)
            XCTAssertThrowsError(try WeatherProviderClient.requests(source: .openMeteo, location: place, language: "tr")) { XCTAssertEqual($0 as? WeatherError, .invalidLocation) }
        }
        XCTAssertFalse(WeatherLocation(name: " ", latitude: 0, longitude: 0).isValid)
        XCTAssertFalse(WeatherLocation(name: "Invalid", latitude: 0, longitude: 181).isValid)
    }

    func testSelectedPlaceSurvivesStorageRoundTrip() throws {
        let stored = try JSONEncoder().encode(location)
        let restored = try JSONDecoder().decode(WeatherLocation.self, from: stored)
        XCTAssertEqual(restored, location)
        XCTAssertTrue(restored.isValid)
    }

    func testWeatherMenuReadingWorksWithoutSystemSnapshot() throws {
        let weather = try snapshot()
        var settings = MenuBarModuleSettings.defaults(for: .weather)
        var reading = MenuBarFormatter.reading(.weather, settings: settings, snapshot: nil, weather: weather)
        XCTAssertEqual(reading.magnitude, -3.5)
        XCTAssertTrue(reading.lines[0].hasSuffix("°"))
        XCTAssertTrue(reading.accessibility.contains(location.cityName))
        XCTAssertEqual(reading.reserve, reading.lines, "the item is as wide as its text, with no gap beside it")
        settings.showCity = true
        XCTAssertEqual(MenuBarFormatter.reading(.weather, settings: settings, snapshot: nil, weather: weather).lines,
                       [reading.lines[0] + " Berlin"])
        settings.showCity = false
        settings.value = .weatherApparent
        reading = MenuBarFormatter.reading(.weather, settings: settings, snapshot: nil, weather: weather)
        XCTAssertEqual(reading.magnitude, -7)
        XCTAssertNil(reading.thresholdValue)
        let pending = MenuBarFormatter.reading(.weather, settings: settings, snapshot: nil)
        XCTAssertNil(pending.magnitude)
        XCTAssertEqual(pending.lines, ["—°"])
        settings.style = .pie
        XCTAssertEqual(settings.normalized(for: .weather).style, .value)
    }

    func testLocationDisplayNameDropsARepeatedPlace() {
        func name(_ value: String) -> String { WeatherLocation(name: value, latitude: 1, longitude: 1).displayName }
        XCTAssertEqual(name("Ankara Ankara, Türkiye"), "Ankara, Türkiye")
        XCTAssertEqual(name("İzmir İzmir, Türkiye"), "İzmir, Türkiye")
        XCTAssertEqual(name("New York New York, ABD"), "New York, ABD")
        XCTAssertEqual(name("Kadıköy İstanbul, Türkiye"), "Kadıköy İstanbul, Türkiye")
        XCTAssertEqual(name("Paris"), "Paris")
        XCTAssertEqual(name("Izmir İzmir Türkiye"), "İzmir Türkiye")
    }

    func testACityWhoseOwnNameRepeatsAWordKeepsIt() throws {
        for (name, city) in [("Walla Walla, WA, United States", "Walla Walla"), ("Bora Bora, French Polynesia", "Bora Bora")] {
            let location = WeatherLocation(name: name, latitude: 1, longitude: 1, city: city)
            XCTAssertEqual(location.displayName, name)
            XCTAssertEqual(location.cityName, city)
            XCTAssertEqual(try JSONDecoder().decode(WeatherLocation.self, from: JSONEncoder().encode(location)), location)
        }
        XCTAssertEqual(WeatherLocation(name: "Ankara Ankara, Türkiye", latitude: 1, longitude: 1, city: "Ankara").displayName, "Ankara, Türkiye")
        let saved = Data(#"{"name":"Ankara Ankara, Türkiye","latitude":39.93,"longitude":32.86,"timeZone":"Europe/Istanbul"}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(WeatherLocation.self, from: saved).displayName, "Ankara, Türkiye")
    }

    func testCityNameUsesTheCatalogSpellingNearItsCoordinate() {
        func city(_ value: String, _ latitude: Double, _ longitude: Double) -> String {
            WeatherLocation(name: value, latitude: latitude, longitude: longitude).cityName
        }
        XCTAssertEqual(city("Izmir İzmir Türkiye", 38.42, 27.14), "İzmir")
        XCTAssertEqual(city("Izmir, Türkiye", 38.42, 27.14), "İzmir")
        XCTAssertEqual(city("Ankara Ankara, Türkiye", 39.93, 32.86), "Ankara")
        XCTAssertEqual(city("Kadıköy İstanbul, Türkiye", 40.99, 29.03), "Kadıköy İstanbul")
        // A same-named place far from the catalog city keeps its own name.
        XCTAssertEqual(city("Paris, Texas", 33.66, -95.55), "Paris")
        XCTAssertEqual(city("Springfield", 39.8, -89.6), "Springfield")
    }

    func testShowCityDecodesAsOffForOlderSettings() throws {
        let data = try JSONEncoder().encode(MenuBarModuleSettings.defaults(for: .weather))
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["showCity"] = nil
        let decoded = try JSONDecoder().decode(MenuBarModuleSettings.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertFalse(decoded.showCity)
    }
}
