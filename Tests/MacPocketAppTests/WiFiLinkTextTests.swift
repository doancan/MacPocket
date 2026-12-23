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

    func testAWidthMacOSDoesNotNameIsNotCalled20MHz() {
        XCTAssertNil(WiFiReader.width(.widthUnknown))
        var link = link(rate: 1, bssid: nil)
        link.widthMHz = WiFiReader.width(.widthUnknown)
        XCTAssertEqual(link.channelText, "36 · 5 GHz")
    }

    func testChannelNamesNumberBandAndWidth() {
        XCTAssertEqual(link(rate: 1, bssid: nil).channelText, String(localized: "\(36) · \("5 GHz") · \(80) MHz"))
        var unjoined = link(rate: 1, bssid: nil)
        unjoined.channel = nil
        XCTAssertEqual(unjoined.channelText, "—")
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

    /// The other documented placeholder is 0 dBm; it must not read as "not connected" for a moment.
    func testAZeroDecibelPlaceholderKeepsTheLastRealReading() {
        let real = link(rate: 195, bssid: nil)
        var placeholder = real
        placeholder.rssi = 0
        placeholder.noise = 0
        XCTAssertTrue(placeholder.isAssociated)
        XCTAssertEqual(WiFiLink.settled(placeholder, previous: real), real)
        XCTAssertEqual(WiFiLink.settled(real, previous: placeholder), real)
        XCTAssertEqual(placeholder.signalText, "—", "with no earlier reading the signal is unknown, not 0 dBm")
        XCTAssertNil(placeholder.signalQuality, "and it is not rated Excellent")
        XCTAssertEqual(real.signalText, "-60 dBm")
        XCTAssertNotNil(real.signalQuality)
        var disconnected = placeholder
        disconnected.channel = nil
        XCTAssertFalse(disconnected.isAssociated)
    }

    func testAFailedScanIsRetriedOnTheAutoScanCadence() {
        let now = Date(timeIntervalSince1970: 1_000)
        XCTAssertTrue(WiFiModel.autoScanIsDue(lastAttempt: nil, now: now))
        XCTAssertFalse(WiFiModel.autoScanIsDue(lastAttempt: now - 2, now: now))
        XCTAssertTrue(WiFiModel.autoScanIsDue(lastAttempt: now - WiFiModel.autoScanInterval, now: now))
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

    func testAClockSetBackDoesNotStopTheAutoScan() {
        let now = Date(timeIntervalSince1970: 1_000)
        XCTAssertTrue(WiFiModel.autoScanIsDue(lastAttempt: now + 86_400, now: now))
    }
}
