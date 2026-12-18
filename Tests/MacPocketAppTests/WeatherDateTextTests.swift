import XCTest
@testable import MacPocketApp

/// The forecast's day and hour labels read the forecast location's time zone and stay 24-hour in every language.
final class WeatherDateTextTests: XCTestCase {
    private let tokyo = TimeZone(identifier: "Asia/Tokyo")!
    /// 2026-12-14 23:30 UTC, which is Tuesday 15 December 08:30 in Tokyo.
    private let timestamp: Double = 1_797_291_000

    func testTurkishLabelsUseTheForecastTimeZone() {
        let turkish = Locale(identifier: "tr_TR")
        XCTAssertEqual(WeatherDateText.hour(timestamp, in: tokyo, locale: turkish), "08")
        XCTAssertEqual(WeatherDateText.time(timestamp, in: tokyo, locale: turkish), "08:30")
        XCTAssertEqual(WeatherDateText.weekday(timestamp, in: tokyo, locale: turkish), "Sal")
        XCTAssertEqual(WeatherDateText.day(timestamp, in: tokyo, locale: turkish), "Salı 15 Aralık")
        XCTAssertEqual(WeatherDateText.dayAndTime(timestamp, in: tokyo, locale: turkish), "Sal 15 Ara, 08:30")
    }

    // How long ago a kept reading was fetched: relative within a day, then its date and time on this Mac's clock.
    func testTheAgeOfAReading() {
        let now = Date(timeIntervalSince1970: timestamp)
        let turkish = Locale(identifier: "tr_TR"), english = Locale(identifier: "en_US")
        XCTAssertEqual(WeatherDateText.age(of: now.addingTimeInterval(-3 * 3_600), now: now, in: tokyo, locale: turkish), "3 saat önce")
        XCTAssertEqual(WeatherDateText.age(of: now.addingTimeInterval(-3 * 3_600), now: now, in: tokyo, locale: english), "3 hours ago")
        XCTAssertEqual(WeatherDateText.age(of: now.addingTimeInterval(-26 * 3_600), now: now, in: tokyo, locale: turkish), "Pzt 14 Ara, 06:30")
    }

    func testEnglishAfternoonStaysTwentyFourHour() {
        let english = Locale(identifier: "en_US")
        let afternoon = timestamp + 9 * 3_600
        XCTAssertEqual(WeatherDateText.hour(afternoon, in: tokyo, locale: english), "17")
        XCTAssertEqual(WeatherDateText.time(afternoon, in: tokyo, locale: english), "17:30")
        XCTAssertEqual(WeatherDateText.dayAndTime(afternoon, in: tokyo, locale: english), "Tue 15 Dec, 17:30")
    }

    /// The labels read exactly as the per-row `DateFormatter` patterns they replace.
    func testMatchesTheFormatterPatterns() {
        let patterns: [(String, (Double, TimeZone, Locale) -> String)] = [
            ("HH", { WeatherDateText.hour($0, in: $1, locale: $2) }),
            ("HH:mm", { WeatherDateText.time($0, in: $1, locale: $2) }),
            ("EEE", { WeatherDateText.weekday($0, in: $1, locale: $2) }),
            ("EEEE d MMMM", { WeatherDateText.day($0, in: $1, locale: $2) }),
            ("EEE d MMM, HH:mm", { WeatherDateText.dayAndTime($0, in: $1, locale: $2) }),
        ]
        for locale in [Locale(identifier: "tr_TR"), Locale(identifier: "en_US")] {
            for hourOffset in stride(from: 0, to: 7 * 24, by: 5) {
                let time = timestamp + Double(hourOffset) * 3_600
                for (pattern, label) in patterns {
                    let formatter = DateFormatter()
                    formatter.locale = locale
                    formatter.timeZone = tokyo
                    formatter.dateFormat = pattern
                    XCTAssertEqual(label(time, tokyo, locale), formatter.string(from: Date(timeIntervalSince1970: time)),
                                   "\(pattern) \(locale.identifier) +\(hourOffset)h")
                }
            }
        }
    }
}
