import Foundation

/// The units the person picked for weather: the region's (and macOS's temperature setting), or one system.
public enum WeatherUnitChoice: String, CaseIterable, Identifiable, Sendable {
    case automatic, metric, imperial

    public var id: String { rawValue }
    public static let defaultsKey = "MacPocket.weather.units"

    /// A missing or unknown stored value is Automatic.
    public init(stored: String?) {
        self = stored.flatMap(Self.init(rawValue:)) ?? .automatic
    }
}

/// How weather values are shown. Forecasts are always kept in metric (°C, m/s, hPa, mm, m) and converted only here,
/// for display, each quantity on its own: the UK uses °C with mph and miles.
public struct WeatherUnits: Equatable, Sendable {
    public enum Temperature: Sendable { case celsius, fahrenheit }
    public enum Speed: Sendable { case kilometersPerHour, milesPerHour }
    public enum Pressure: Sendable { case hectopascals, inchesOfMercury }
    public enum Precipitation: Sendable { case millimeters, inches }
    public enum Distance: Sendable { case kilometers, miles }

    public var temperature: Temperature
    public var speed: Speed
    public var pressure: Pressure
    public var precipitation: Precipitation
    public var distance: Distance

    public static let metric = WeatherUnits(temperature: .celsius, speed: .kilometersPerHour, pressure: .hectopascals,
                                            precipitation: .millimeters, distance: .kilometers)
    public static let imperial = WeatherUnits(temperature: .fahrenheit, speed: .milesPerHour, pressure: .inchesOfMercury,
                                              precipitation: .inches, distance: .miles)

    /// Automatic takes the region's measurement system, and the temperature scale from the locale (it carries the
    /// Language & Region temperature setting).
    public static func resolve(_ choice: WeatherUnitChoice, locale: Locale) -> WeatherUnits {
        switch choice {
        case .metric: return .metric
        case .imperial: return .imperial
        case .automatic:
            let system = locale.measurementSystem
            let us = system == .us, uk = system == .uk
            return WeatherUnits(temperature: prefersFahrenheit(locale) ? .fahrenheit : .celsius,
                                speed: us || uk ? .milesPerHour : .kilometersPerHour,
                                pressure: us ? .inchesOfMercury : .hectopascals,
                                precipitation: us ? .inches : .millimeters,
                                distance: us || uk ? .miles : .kilometers)
        }
    }

    /// Foundation applies the region and the temperature setting when it formats a weather temperature; 100 °C comes
    /// out as 212 only in Fahrenheit.
    private static func prefersFahrenheit(_ locale: Locale) -> Bool {
        Measurement(value: 100, unit: UnitTemperature.celsius)
            .formatted(.measurement(width: .narrow, usage: .weather, numberFormatStyle: .number.grouping(.never)).locale(locale))
            .contains("212")
    }

    // MARK: Values

    public func temperature(_ celsius: Double) -> Double {
        temperature == .fahrenheit ? celsius * 9 / 5 + 32 : celsius
    }

    // MARK: Text

    /// "20°C", or "20°" without the scale where the surrounding text makes it clear.
    public func temperatureText(_ celsius: Double, fractionDigits: Int = 0, showsUnit: Bool = true) -> String {
        MenuBarFormatter.number(temperature(celsius), fractionDigits: fractionDigits) + (showsUnit ? temperatureSymbol : "°")
    }

    public var temperatureSymbol: String { temperature == .fahrenheit ? "°F" : "°C" }

    public var speedSymbol: String { speed == .milesPerHour ? "mph" : String(localized: "km/sa") }

    public func speedText(_ metersPerSecond: Double) -> String {
        switch speed {
        case .kilometersPerHour: String(localized: "\(MenuBarFormatter.number(metersPerSecond * 3.6, fractionDigits: 1)) km/sa")
        case .milesPerHour: MenuBarFormatter.number(metersPerSecond * 3_600 / Self.metersPerMile, fractionDigits: 0) + " mph"
        }
    }

    public func pressureText(_ hectopascals: Double) -> String {
        switch pressure {
        case .hectopascals: MenuBarFormatter.number(hectopascals, fractionDigits: 0) + " hPa"
        case .inchesOfMercury: MenuBarFormatter.number(hectopascals / Self.hectopascalsPerInchOfMercury, fractionDigits: 2) + " inHg"
        }
    }

    public func precipitationText(_ millimeters: Double) -> String {
        switch precipitation {
        case .millimeters: MenuBarFormatter.number(millimeters, fractionDigits: 1) + " mm"
        case .inches: MenuBarFormatter.number(millimeters / Self.millimetersPerInch, fractionDigits: 2) + " in"
        }
    }

    public func precipitationRateText(_ millimetersPerHour: Double) -> String {
        switch precipitation {
        case .millimeters: String(localized: "\(MenuBarFormatter.number(millimetersPerHour, fractionDigits: 1)) mm/sa")
        case .inches: String(localized: "\(MenuBarFormatter.number(millimetersPerHour / Self.millimetersPerInch, fractionDigits: 2)) in/sa")
        }
    }

    public func distanceText(_ meters: Double) -> String {
        switch distance {
        case .kilometers: MenuBarFormatter.number(meters / 1_000, fractionDigits: 1) + " km"
        case .miles: MenuBarFormatter.number(meters / Self.metersPerMile, fractionDigits: 1) + " mi"
        }
    }

    static let metersPerMile = 1_609.344
    static let millimetersPerInch = 25.4
    static let hectopascalsPerInchOfMercury = 33.8639
}
