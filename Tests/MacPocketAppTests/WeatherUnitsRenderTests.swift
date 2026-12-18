import SwiftUI
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore

@MainActor private final class NoKeys: WeatherCredentialStoring {
    func contains(_ source: WeatherSource) -> Bool { false }
    func read(_ source: WeatherSource) throws -> String? { nil }
    func save(_ value: String?, for source: WeatherSource) throws {}
}

/// The weather panel in US units, with the chance of rain in the hourly strip, and the units picker. Opt-in
/// (`MACPOCKET_RENDER_DIR`).
@MainActor
final class WeatherUnitsRenderTests: XCTestCase {
    func testThePanelShowsTheChosenUnitsAndTheChanceOfRain() async throws {
        let directory = try PageRenderHarness.outputDirectory()
        PageRenderHarness.withPlainChrome(self)
        let location = WeatherLocation(name: "Austin, Texas", latitude: 30.27, longitude: -97.74, timeZone: "UTC")
        let start = Date(timeIntervalSince1970: 1_800_000_000 - 1_800_000_000.truncatingRemainder(dividingBy: 3_600))
        let hours = (0..<24).map { hour -> WeatherHour in
            var item = WeatherHour(night: nil, time: start.timeIntervalSince1970 + Double(hour) * 3_600,
                                   temperature: 24 + 8 * sin(Double(hour - 4) / 24 * 2 * .pi), icon: .init(icon: "rain", name: "Rain"))
            item.precipitationProbability = [0, 10, 20, 45, 80, 35][hour % 6]
            return item
        }
        let days = (0..<7).map { day in
            WeatherDay(start: start.timeIntervalSince1970 + Double(day) * 86_400, end: nil, low: 18 + Double(day % 3), high: 38 + Double(day % 4),
                       icon: .init(icon: "clear-day", name: "Clear"))
        }
        let snapshot = WeatherSnapshot(location: location,
                                       current: WeatherConditions(temperature: 31, apparent: 34, humidity: 58, pressure: 1_013, windSpeed: 6,
                                                                  conditions: "Clear", icon: .init(icon: "clear-day", name: "Clear")),
                                       hourly: hours, forecast: days, attributions: [], fetchedAt: start, serverTimeZone: "UTC")
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "weather-units-render-\(UUID().uuidString)"))
        let service = WeatherService(defaults: defaults, credentials: NoKeys(), now: { start }, client: { _, _, _, _ in snapshot })
        service.unitChoice = .imperial
        service.select(location)
        service.setEnabled(true)
        addTeardownBlock { @MainActor in service.setEnabled(false) }
        for _ in 0..<200 where service.snapshot == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNotNil(service.snapshot)
        let variants: [PageRenderHarness.Variant] = [.init(name: "light", width: 368, height: 620, dark: false),
                                                     .init(name: "dark", width: 368, height: 620, dark: true)]
        try PageRenderHarness.render(WeatherDetail(service: service).padding(12), name: "weather-us-units", into: directory, variants: variants)
        try PageRenderHarness.render(WeatherUnitPicker(service: service).padding(12), name: "weather-units-picker", into: directory,
                                     variants: [.init(name: "light", width: 368, height: 60, dark: false),
                                                .init(name: "dark", width: 368, height: 60, dark: true)])
    }

    func testTheChoiceIsKeptAndAMissingOneIsAutomatic() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "weather-units-\(UUID().uuidString)"))
        XCTAssertEqual(WeatherService(defaults: defaults, credentials: NoKeys()).unitChoice, .automatic)
        WeatherService(defaults: defaults, credentials: NoKeys()).unitChoice = .imperial
        XCTAssertEqual(WeatherService(defaults: defaults, credentials: NoKeys()).unitChoice, .imperial)
        defaults.set("kelvin", forKey: WeatherUnitChoice.defaultsKey)
        XCTAssertEqual(WeatherService(defaults: defaults, credentials: NoKeys()).unitChoice, .automatic)
    }
}
