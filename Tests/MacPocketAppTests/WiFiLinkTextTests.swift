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
}
