import XCTest
@testable import MacPocketApp
@testable import MacPocketCore

/// Placeholders that read as broken ("0 çekirdek", a bar that is never empty), levels told only by colour, and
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

    func testTheDiskIsSpokenWithWordsForReadAndWrite() {
        let spoken = OverviewText.spokenDisk(read: "12 MB/s", write: "3 MB/s")
        XCTAssertTrue(spoken.contains("12 MB/s") && spoken.contains("3 MB/s"))
        XCTAssertFalse(spoken.contains("↓") || spoken.contains("↑"))
    }

    func testTheCoreStripSaysHowManyCoresAndTheBusiest() {
        let spoken = OverviewText.spokenCores([10, 45, 3], locale: Locale(identifier: "tr_TR"))
        XCTAssertEqual(spoken, String(localized: "3 çekirdek, en yoğunu %45"))
        XCTAssertEqual(OverviewText.spokenCores([]), String(localized: "Ölçülüyor…"))
    }

    func testTheCoreStripSpeaksEachKindOfCoreOnItsOwn() {
        let kinds: [CPUTopology.CoreKind] = [.efficiency, .efficiency, .performance, .performance, .performance]
        let spoken = OverviewText.spokenCores([90, 20, 10, 45, 3], kinds: kinds, locale: Locale(identifier: "tr_TR"))
        XCTAssertEqual(spoken, String(localized: "3 performans çekirdeği, en yoğunu %45") + "; "
                       + String(localized: "2 verimlilik çekirdeği, en yoğunu %90"))
        XCTAssertEqual(OverviewText.spokenCores([10, 45], kinds: [.performance, .performance], locale: Locale(identifier: "tr_TR")),
                       String(localized: "2 çekirdek, en yoğunu %45"), "one kind of core speaks as before")
    }

    func testMemoryPressureIsNamedInWords() {
        let bytes: (UInt64) -> String = { "\($0 / 1_000_000_000) GB" }
        XCTAssertEqual(OverviewText.memoryDetail(pressureLevel: 2, swapUsedBytes: 3_000_000_000, bytes: bytes),
                       String(localized: "Baskı \(String(localized: "Uyarı"))") + " · " + String(localized: "Takas 3 GB"))
        XCTAssertEqual(OverviewText.memoryDetail(pressureLevel: 7, swapUsedBytes: nil, bytes: bytes), "", "an undefined level says nothing")
        XCTAssertEqual(OverviewText.memoryDetail(pressureLevel: nil, swapUsedBytes: 0, bytes: bytes), String(localized: "Takas kullanılmıyor"),
                       "no swap is said in words, not as \"0 bytes\"")
    }

    func testLoadAveragesShowAllThreeOrOneDash() {
        XCTAssertEqual(OverviewText.loadAverages([1.234, 1.1, 0.98], locale: Locale(identifier: "tr_TR")), "1,23 · 1,10 · 0,98")
        XCTAssertEqual(OverviewText.loadAverages(nil), "—")
        XCTAssertEqual(OverviewText.loadAverages([]), "—")
    }

    func testTheWiFiBarCoversTheMenuBarRangeAndStaysInside() {
        XCTAssertEqual(OverviewText.wifiFraction(rssi: -90), 0)
        XCTAssertEqual(OverviewText.wifiFraction(rssi: -60), 0.5)
        XCTAssertEqual(OverviewText.wifiFraction(rssi: -20), 1)
        XCTAssertEqual(OverviewText.wifiFraction(rssi: -100), 0)
    }

    func testTheConnectionCaptionSaysWhetherTheInternetIsReachable() {
        XCTAssertEqual(OverviewText.connectionCaption(online: true, vpnActive: false), String(localized: "İnternete bağlı"))
        XCTAssertEqual(OverviewText.connectionCaption(online: false, vpnActive: false), String(localized: "İnternet erişimi yok"))
        XCTAssertEqual(OverviewText.connectionCaption(online: nil, vpnActive: false), String(localized: "Denetleniyor…"),
                       "before the first path update nothing is claimed")
        XCTAssertTrue(OverviewText.connectionCaption(online: true, vpnActive: true).hasSuffix(String(localized: "VPN açık")))
    }

    func testTheConnectionValueIsADashUntilThereIsALink() {
        XCTAssertEqual(OverviewText.connectionValue(nil), "—")
        XCTAssertEqual(OverviewText.connectionValue(ConnectivitySnapshot()), "—", "before the first path update, not \"Yok\"")
        XCTAssertEqual(OverviewText.connectionValue(ConnectivitySnapshot(online: false, link: .wifi)), String(localized: "Bağlantı yok"))
        XCTAssertEqual(OverviewText.connectionValue(ConnectivitySnapshot(online: true, link: .ethernet)), "Ethernet")
    }
}
