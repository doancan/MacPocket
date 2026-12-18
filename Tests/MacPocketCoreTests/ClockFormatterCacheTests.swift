import XCTest
@testable import MacPocketCore

@MainActor
final class ClockFormatterCacheTests: XCTestCase {
    private let locale = Locale(identifier: "en_US_POSIX")
    // 2026-01-01T12:00:00Z
    private let noonUTC = Date(timeIntervalSince1970: 1_767_268_800)

    func testFormatsInTheRequestedTimeZone() throws {
        let cache = ClockFormatterCache()
        let istanbul = try XCTUnwrap(TimeZone(identifier: "Europe/Istanbul"))
        let tokyo = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        XCTAssertEqual(cache.string(from: noonUTC, template: "HHmm", timeZone: istanbul, locale: locale), "15:00")
        XCTAssertEqual(cache.string(from: noonUTC, template: "HHmm", timeZone: tokyo, locale: locale), "21:00")
    }

    func testReusesOneFormatterPerZoneTemplateAndLocale() throws {
        let cache = ClockFormatterCache()
        let istanbul = try XCTUnwrap(TimeZone(identifier: "Europe/Istanbul"))
        for tick in 0..<60 {
            _ = cache.string(from: noonUTC.addingTimeInterval(Double(tick)), template: "HHmmss", timeZone: istanbul, locale: locale)
        }
        XCTAssertEqual(cache.count, 1)
        _ = cache.string(from: noonUTC, template: "HHmm", timeZone: istanbul, locale: locale)
        XCTAssertEqual(cache.count, 2, "A different template needs its own formatter")
        _ = cache.string(from: noonUTC, template: "HHmm", timeZone: istanbul, locale: Locale(identifier: "tr_TR"))
        XCTAssertEqual(cache.count, 3, "A different locale needs its own formatter")
    }

    func testCachedResultMatchesAFreshFormatter() throws {
        let cache = ClockFormatterCache()
        let zone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let fresh = DateFormatter()
        fresh.locale = locale
        fresh.timeZone = zone
        fresh.setLocalizedDateFormatFromTemplate("jms")
        _ = cache.string(from: noonUTC, template: "jms", timeZone: zone, locale: locale)
        XCTAssertEqual(cache.string(from: noonUTC.addingTimeInterval(61), template: "jms", timeZone: zone, locale: locale),
                       fresh.string(from: noonUTC.addingTimeInterval(61)))
    }

    @MainActor
    func testRemovingAllBuildsFreshFormatters() {
        let cache = ClockFormatterCache()
        _ = cache.string(from: Date(), template: "jm", timeZone: .gmt)
        cache.removeAll()
        XCTAssertEqual(cache.count, 0)
        _ = cache.string(from: Date(), template: "jm", timeZone: .gmt)
        XCTAssertEqual(cache.count, 1)
    }
}
