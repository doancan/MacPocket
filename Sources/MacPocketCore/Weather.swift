import Foundation

public struct WeatherLocation: Codable, Equatable, Sendable, Identifiable {
    public var name: String
    public var latitude: Double
    public var longitude: Double
    public var timeZone: String
    /// The city alone, as the map search names it; nil for places saved before it was kept.
    public var city: String?
    public var id: String { "\(latitude),\(longitude)" }
    public init(name: String, latitude: Double, longitude: Double, timeZone: String = "Europe/Istanbul", city: String? = nil) {
        self.name = name
        self.latitude = latitude
        self.longitude = longitude
        self.timeZone = timeZone
        self.city = city
    }
    /// MapKit addresses can repeat the place ("Ankara Ankara, Türkiye"); shown with the repeat dropped. A city
    /// whose own name repeats a word ("Walla Walla") keeps it.
    public var displayName: String { Self.collapsingRepeatedPrefix(name, city: city) }

    /// The place alone, for tight spots (menu bar, popover title): "Izmir İzmir Türkiye" → "İzmir". A catalog city
    /// named first and lying near the coordinate gives its own spelling; otherwise the part before the first comma.
    public var cityName: String {
        let display = displayName
        let first = display.split(whereSeparator: { $0 == " " || $0 == "," }).first.map(String.init) ?? display
        let here = Coordinate(latitude: latitude, longitude: longitude)
        if let city = CityCatalog.all.first(where: { Self.folded($0.name) == Self.folded(first) }),
           CityCatalog.distance(here, city.coordinate) <= 50 { return city.name }
        let head = display.split(separator: ",", maxSplits: 1).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        return head.isEmpty ? display : head
    }

    /// Case and accents ignored, so MapKit's "Izmir" matches "İzmir" (whose lowercase keeps a combining dot).
    static func folded(_ word: some StringProtocol) -> String {
        word.trimmingCharacters(in: CharacterSet(charactersIn: ","))
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    static func collapsingRepeatedPrefix(_ text: String, city: String? = nil) -> String {
        let cityWords = city.map { $0.split(separator: " ").map(folded) }
        let words = text.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        func bare(_ word: String) -> String { folded(word) }
        for length in stride(from: words.count / 2, through: 1, by: -1) {
            let head = words[0..<length].map(bare), next = words[length..<(2 * length)].map(bare)
            if head == next, head + next != cityWords { return words[length...].joined(separator: " ") }
        }
        return text
    }

    public var isValid: Bool { !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        && latitude.isFinite && longitude.isFinite && (-90...90).contains(latitude) && (-180...180).contains(longitude) }
}

public struct WeatherConditions: Sendable {
    public let temperature: Double?
    public let apparent: Double?
    public let humidity: Double?
    public let pressure: Double?
    public let windSpeed: Double?
    public let conditions: String?
    public let icon: WeatherIcon?
}

public struct WeatherIcon: Sendable {
    public let icon: String?
    public let name: String?
    public var symbol: String { symbol(isNight: false) }
    public var localizedDescription: String? {
        guard let token = icon?.lowercased() else { return name }
        if token.contains("thunder") || token.contains("storm") { return String(localized: "Gök gürültülü") }
        if token.contains("snow") { return String(localized: "Karlı") }
        if token.contains("sleet") { return String(localized: "Karla karışık yağmurlu") }
        if token.contains("rain") || token.contains("drizzle") { return String(localized: "Yağmurlu") }
        if token.contains("fog") || token.contains("mist") { return String(localized: "Sisli") }
        if token.contains("partly") { return String(localized: "Parçalı bulutlu") }
        if token.contains("cloud") { return String(localized: "Bulutlu") }
        if token.contains("clear") || token.contains("sun") { return String(localized: "Weather.condition.clear", defaultValue: "Açık") }
        return name
    }
    public func symbol(isNight: Bool) -> String {
        let name = icon?.lowercased() ?? ""
        let night = isNight || name.contains("night")
        if name.contains("thunder") || name.contains("storm") { return "cloud.bolt.rain.fill" }
        if name.contains("snow") { return "cloud.snow.fill" }
        if name.contains("sleet") || name.contains("hail") { return "cloud.sleet.fill" }
        if name.contains("rain") || name.contains("drizzle") { return "cloud.rain.fill" }
        if name.contains("fog") || name.contains("mist") || name.contains("haze") { return "cloud.fog.fill" }
        if name.contains("partly") { return night ? "cloud.moon.fill" : "cloud.sun.fill" }
        if name.contains("cloud") || name.contains("overcast") { return "cloud.fill" }
        if name.contains("wind") { return "wind" }
        if name.contains("night") { return "moon.stars.fill" }
        if name.contains("clear") || name.contains("sun") { return night ? "moon.stars.fill" : "sun.max.fill" }
        return "cloud.sun.fill"
    }
}

public struct WeatherHour: Sendable, Identifiable {
    public let night: Int?
    public var symbol: String { icon?.symbol(isNight: night == 1) ?? "thermometer.medium" }
    public let time: Double
    public let temperature: Double?
    public let icon: WeatherIcon?
    // Temperatures are Celsius, wind m/s, pressure hPa, visibility metres, probabilities percent.
    // Precipitation amounts (mm) retain their provider interval; intensity is a separate mm/h rate.
    public var apparent: Double? = nil
    public var humidity: Double? = nil
    public var windSpeed: Double? = nil
    public var windGust: Double? = nil
    public var windDirection: Double? = nil
    public var pressure: Double? = nil
    public var cloudCover: Double? = nil
    public var precipitationProbability: Double? = nil
    public var rainProbability: Double? = nil
    public var snowProbability: Double? = nil
    public var precipitation: Double? = nil
    public var precipitationHours: Int? = nil
    public var precipitationTiming: WeatherPrecipitationTiming? = nil
    public var precipitationIntensity: Double? = nil
    public var intensityIsRainOnly: Bool? = nil
    public var visibility: Double? = nil
    public var uvIndex: Double? = nil
    public var clearSkyUVIndex: Double? = nil
    public var dewPoint: Double? = nil
    public var detailCount: Int {
        [apparent, humidity, windSpeed, windGust, windDirection, pressure, cloudCover, precipitationProbability,
         rainProbability, snowProbability, precipitation, precipitationIntensity, visibility, uvIndex, clearSkyUVIndex, dewPoint].compactMap { $0 }.count
    }
    public var id: Double { time }
}

public enum WeatherPrecipitationTiming: String, Sendable { case preceding, following }

public struct WeatherDay: Sendable, Identifiable {
    public let start: Double
    public let end: Double?
    public let low: Double?
    public let high: Double?
    public let icon: WeatherIcon?
    public var id: Double { start }
}

public struct WeatherAttribution: Sendable {
    public let link: String?
    public var url: URL? { link.flatMap(URL.init(string:)).flatMap { $0.scheme == "https" ? $0 : nil } }
    public var title: String {
        if let host = url?.host {
            let sources: [(String, String)] = [("open-meteo.com", "Open-Meteo"), ("visualcrossing.com", "Visual Crossing"),
                ("met.no", "MET Norway"), ("weatherapi.com", "WeatherAPI.com"), ("pirateweather.net", "Pirate Weather"),
                ("openweathermap.org", "OpenWeather"), ("tomorrow.io", "Tomorrow.io"), ("ecmwf.int", "ECMWF"),
                ("dwd.de", "DWD"), ("noaa.gov", "NOAA")]
            if let match = sources.first(where: { host == $0.0 || host.hasSuffix("." + $0.0) }) { return match.1 }
        }
        return String(localized: "Veri kaynağı")
    }
}

public struct WeatherSnapshot: Sendable {
    public let location: WeatherLocation
    public let current: WeatherConditions
    public let hourly: [WeatherHour]
    public let forecast: [WeatherDay]
    public let attributions: [WeatherAttribution]
    public let fetchedAt: Date
    public let serverTimeZone: String?
    public var source: WeatherSource? = nil
    public var nextRefreshAt: Date? = nil
    public var timeZone: TimeZone { TimeZone(identifier: serverTimeZone ?? location.timeZone) ?? .current }
    public var symbol: String { current.icon?.symbol ?? "thermometer.medium" }

    /// How a reading kept after failed refreshes should be presented.
    public enum Freshness: Sendable, Equatable {
        /// Within two refresh intervals of its source.
        case current
        /// Two refreshes were missed: still shown, marked with its age.
        case stale
        /// Older than `outdatedAge`: its conditions no longer describe the sky.
        case outdated
    }

    /// Six hours: past this the menu bar shows no condition symbol for the reading.
    public static let outdatedAge: TimeInterval = 6 * 3_600

    public func freshness(at now: Date) -> Freshness {
        let age = now.timeIntervalSince(fetchedAt)
        if age > Self.outdatedAge { return .outdated }
        return age > 2 * (source ?? .openMeteo).refreshInterval ? .stale : .current
    }
}

public enum WeatherError: Error, LocalizedError, Equatable {
    case invalidLocation, invalidResponse
    public var errorDescription: String? {
        switch self {
        case .invalidLocation: String(localized: "Geçerli bir hava durumu konumu seç.")
        case .invalidResponse: String(localized: "Hava durumu yanıtı okunamadı. Son veriler korunuyor.")
        }
    }
}
