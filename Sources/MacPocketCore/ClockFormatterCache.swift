import Foundation

/// Hands out one `DateFormatter` per time zone, template and locale. Building a formatter costs far more than
/// formatting with it, and a clock redraws every second.
@MainActor
public final class ClockFormatterCache {
    private struct Key: Hashable {
        let timeZoneID: String
        let template: String
        let localeID: String
    }

    private var formatters: [Key: DateFormatter] = [:]

    public init() {}

    /// Drops every formatter, so the next call builds them with the user's current region settings (a 12/24-hour
    /// change keeps the locale identifier).
    public func removeAll() { formatters.removeAll() }

    /// Number of formatters built so far.
    public var count: Int { formatters.count }

    /// Formats `date` with the localized form of `template` (a `setLocalizedDateFormatFromTemplate` skeleton such as "jms").
    public func string(from date: Date, template: String, timeZone: TimeZone, locale: Locale = .current) -> String {
        let key = Key(timeZoneID: timeZone.identifier, template: template, localeID: locale.identifier)
        if let cached = formatters[key] { return cached.string(from: date) }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.setLocalizedDateFormatFromTemplate(template)
        formatters[key] = formatter
        return formatter.string(from: date)
    }
}
