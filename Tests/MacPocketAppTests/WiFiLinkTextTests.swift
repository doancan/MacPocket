import XCTest
@testable import MacPocketApp

/// A connected Wi-Fi link never reads "0 Mb/s" or a bare dash for a value macOS withholds.
final class WiFiLinkTextTests: XCTestCase {
    private func link(rate: Double, bssid: String?) -> WiFiLink {
        WiFiLink(interfaceName: "en0", powerOn: true, ssid: nil, bssid: bssid, rssi: -60, noise: -92, transmitRate: rate,
                 channel: 36, band: .ghz5, widthMHz: 80, standard: "802.11ax", security: nil, countryCode: nil, hardwareAddress: nil)
    }

    func testAnUnknownRateIsADashNotZero() {
        XCTAssertEqual(link(rate: 0, bssid: nil).transmitRateText, "—")
        XCTAssertEqual(link(rate: 866.7, bssid: nil).transmitRateText, "867 Mb/s")
    }

    func testAHiddenBSSIDSaysWhy() {
        XCTAssertEqual(link(rate: 1, bssid: nil).bssidText(canShowNames: false), String(localized: "Konum izni gerekir"))
        XCTAssertEqual(link(rate: 1, bssid: nil).bssidText(canShowNames: true), "—")
        XCTAssertEqual(link(rate: 1, bssid: "aa:bb:cc:dd:ee:ff").bssidText(canShowNames: false), "aa:bb:cc:dd:ee:ff")
    }

    /// A placeholder sample (−128 dBm, noise 0) reads as unknown, not as a terrible signal.
    func testAPlaceholderSampleIsNotAReading() {
        let placeholder = WiFiLink(interfaceName: "en0", powerOn: true, ssid: nil, bssid: nil, rssi: -128, noise: 0, transmitRate: 0,
                                   channel: 36, band: .ghz5, widthMHz: 80, standard: nil, security: nil, countryCode: nil, hardwareAddress: nil)
        XCTAssertFalse(placeholder.hasValidSignal)
        XCTAssertEqual(placeholder.noiseText, "—")
        XCTAssertEqual(placeholder.snrText, "—")
        let real = link(rate: 1, bssid: nil)
        XCTAssertEqual(real.snrText, "32 dB")
        XCTAssertEqual(real.noiseText, "-92 dBm")
    }

    /// Between real samples CoreWLAN sometimes hands back −128 dBm; the page keeps the last real reading instead
    /// of flashing a dead signal.
    func testAPlaceholderKeepsTheLastRealReading() {
        let real = link(rate: 195, bssid: nil)
        var placeholder = real
        placeholder.rssi = -128
        placeholder.noise = 0
        XCTAssertEqual(WiFiLink.settled(placeholder, previous: real), real)
        var noiseOnly = real
        noiseOnly.noise = 0
        noiseOnly.transmitRate = 0
        XCTAssertEqual(WiFiLink.settled(noiseOnly, previous: real), real, "each placeholder field keeps its last real value")
        var elsewhere = placeholder
        elsewhere.channel = 149
        XCTAssertEqual(WiFiLink.settled(elsewhere, previous: real)?.rssi, -128, "on another channel the old reading is not carried over")
        XCTAssertEqual(WiFiLink.settled(real, previous: placeholder), real)
        XCTAssertEqual(WiFiLink.settled(placeholder, previous: nil), placeholder, "with nothing better it is shown, as unknown")
        XCTAssertNil(WiFiLink.settled(nil, previous: real), "a lost interface is not hidden")
    }
}

/// The English column header, metric and chart axis for the Wi-Fi channel read "Channel", not another word.
final class WiFiEnglishLabelTests: XCTestCase {
    func testTheChannelLabelReadsChannelInEnglish() throws {
        let table = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/en.lproj/Localizable.strings")
        let english = try XCTUnwrap(NSDictionary(contentsOf: table) as? [String: String])
        XCTAssertEqual(english["Kanal"], "Channel")
    }
}
