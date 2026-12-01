import XCTest
@testable import MacPocketApp

/// Placeholders that read as broken ("0 çekirdek", a bar that is never empty, "↓ —"), readings with no age, and
/// controls VoiceOver reads as symbols ("∞", "30 dk").
final class OverviewTextTests: XCTestCase {
    func testTheCPUCaptionNamesUserAndSystemOnceThereIsAReading() {
        XCTAssertEqual(OverviewText.cpuCaption(user: 5, system: 4, coreCount: 16, locale: Locale(identifier: "tr_TR")),
                       String(localized: "Kullanıcı %5 · Sistem %4"))
    }

    func testBeforeTheFirstReadingTheCPUCaptionDoesNotClaimZeroCores() {
        XCTAssertEqual(OverviewText.cpuCaption(user: nil, system: nil, coreCount: nil, locale: Locale(identifier: "tr_TR")),
                       String(localized: "Ölçülüyor…"))
        XCTAssertEqual(OverviewText.cpuCaption(user: nil, system: nil, coreCount: 16, locale: Locale(identifier: "tr_TR")),
                       String(localized: "16 çekirdek"))
    }

    func testAnEmptyBarIsEmptyAndATinyOneIsStillVisible() {
        XCTAssertEqual(OverviewBarGeometry.fillWidth(fraction: 0, total: 200), 0, "0 % or unknown must not look like a reading")
        XCTAssertEqual(OverviewBarGeometry.fillWidth(fraction: .nan, total: 200), 0)
        XCTAssertEqual(OverviewBarGeometry.fillWidth(fraction: -1, total: 200), 0)
        XCTAssertEqual(OverviewBarGeometry.fillWidth(fraction: 0.001, total: 200), 8, "a real but tiny reading keeps a visible sliver")
        XCTAssertEqual(OverviewBarGeometry.fillWidth(fraction: 0.5, total: 200), 100)
        XCTAssertEqual(OverviewBarGeometry.fillWidth(fraction: 3, total: 200), 200, "never wider than the bar")
    }

    func testNoSpeedMeasurementIsOneDashNotAnArrowWithADash() {
        XCTAssertEqual(OverviewText.speedValue(downloadBitsPerSecond: nil), "—")
        XCTAssertTrue(OverviewText.speedValue(downloadBitsPerSecond: 250_000_000).hasPrefix("↓ "))
    }

    func testTheCleanupCaptionSaysHowOldTheScanIs() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let tr = Locale(identifier: "tr_TR")
        let fresh = OverviewText.cleanupCaption(cleanableCount: 7, scannedAt: now - 20, now: now, locale: tr)
        XCTAssertEqual(fresh, String(localized: "7 kalem şimdi temizlenebilir"), "a scan from seconds ago needs no age")
        let old = OverviewText.cleanupCaption(cleanableCount: 7, scannedAt: now - 7_200, now: now, locale: tr)
        XCTAssertTrue(old.hasPrefix(String(localized: "7 kalem şimdi temizlenebilir")), old)
        XCTAssertTrue(old.contains("2"), "two hours: \(old)")
        XCTAssertNotEqual(old, fresh)
    }

    func testAnUnscannedCleanupSaysItHasNotBeenScanned() {
        XCTAssertEqual(OverviewText.unscannedCleanupCaption, String(localized: "Henüz taranmadı"))
    }

    func testKeepAwakeDurationsAreSpokenAsWordsNotSymbols() {
        let tr = Locale(identifier: "tr_TR"), en = Locale(identifier: "en_US")
        XCTAssertEqual(OverviewText.spokenDuration(seconds: nil, locale: tr), String(localized: "Süresiz"))
        XCTAssertEqual(OverviewText.spokenDuration(seconds: 1800, locale: tr), "30 dakika")
        XCTAssertEqual(OverviewText.spokenDuration(seconds: 3600, locale: tr), "1 saat")
        XCTAssertEqual(OverviewText.spokenDuration(seconds: 7200, locale: tr), "2 saat")
        XCTAssertEqual(OverviewText.spokenDuration(seconds: 3600, locale: en), "1 hour", "singular and plural come from the formatter")
        XCTAssertEqual(OverviewText.spokenDuration(seconds: 1800, locale: en), "30 minutes")
    }

    func testTheNetworkIsSpokenWithWordsForTheArrows() {
        let spoken = OverviewText.spokenNetwork(down: "68 KB/s", up: "12 KB/s")
        XCTAssertTrue(spoken.contains("68 KB/s") && spoken.contains("12 KB/s"))
        XCTAssertFalse(spoken.contains("↓") || spoken.contains("↑"))
    }
}
