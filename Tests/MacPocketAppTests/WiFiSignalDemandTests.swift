import XCTest
@testable import MacPocketApp

/// The Wi-Fi signal is an airportd round trip per refresh, so it is read only while something shows it.
@MainActor final class WiFiSignalDemandTests: XCTestCase {
    func testTheSignalIsWantedOnlyWhileSomethingShowsIt() {
        let model = PocketModel(startMonitoring: false)
        model.navigation.select(.power)
        XCTAssertFalse(model.wifiSignalWanted, "the window is closed and the menu bar shows no signal")

        model.menuBarWiFiSignalSelected = true
        XCTAssertFalse(model.wifiSignalWanted, "the network item is not in the menu bar")
        model.menuBarNetworkItemShown = true
        XCTAssertTrue(model.wifiSignalWanted)
        model.menuBarNetworkItemShown = false

        model.setMainWindowVisible(true)
        XCTAssertFalse(model.wifiSignalWanted, "the Power page does not show it")
        model.navigation.select(.menuBar)
        XCTAssertTrue(model.wifiSignalWanted, "the İstatistik Çubuğu page previews the item even while it is hidden")
        model.menuBarWiFiSignalSelected = false
        XCTAssertFalse(model.wifiSignalWanted, "the previews show another network value")
        model.navigation.select(.overview)
        XCTAssertTrue(model.wifiSignalWanted, "the Overview's connection tile shows it")
        model.setMainWindowVisible(false)
        XCTAssertFalse(model.wifiSignalWanted)
    }
}
