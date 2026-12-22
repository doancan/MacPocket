import XCTest
import MacPocketCore
@testable import MacPocketApp

private actor SystemReads {
    private(set) var count = 0
    func read() throws -> SystemSnapshot {
        count += 1
        return try JSONDecoder().decode(SystemSnapshot.self, from: Data(#"{"capturedAt":0,"hardwareModel":"Fixture","logicalCPUCount":1,"physicalMemoryBytes":1024,"freeMemoryBytes":768,"wiredMemoryBytes":100,"compressedMemoryBytes":0,"uptimeSeconds":100,"thermalState":"nominal","volumes":[],"power":{"source":"AC","batteryPresent":false,"lowPowerMode":false}}"#.utf8))
    }
}

/// The Wi-Fi signal is an airportd round trip per refresh, so it is read only while something shows it.
@MainActor final class WiFiSignalDemandTests: XCTestCase {
    private func fixture() -> (PocketModel, SystemReads) {
        let reads = SystemReads()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("MacPocket.WiFiSignalTests." + UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let model = PocketModel(startMonitoring: false, readSystemSnapshot: { try await reads.read() },
                                historyStore: PowerHistoryStore(url: directory.appendingPathComponent("history.json")))
        return (model, reads)
    }

    func testTheSignalIsWantedOnlyWhileSomethingShowsIt() async {
        let (model, _) = fixture()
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
        await model.signalRefresh?.value
    }

    // The item would otherwise show the last sample, taken without the signal, until the next tick.
    func testShowingTheSignalInTheMenuBarReadsItOnceRightAway() async {
        let (model, reads) = fixture()
        model.menuBarWiFiSignalSelected = true
        XCTAssertNil(model.signalRefresh, "the item is not in the menu bar yet")
        model.menuBarNetworkItemShown = true
        await model.signalRefresh?.value
        let afterShowing = await reads.count
        XCTAssertEqual(afterShowing, 1)

        model.menuBarNetworkItemShown = true
        model.menuBarWiFiSignalSelected = true
        await model.signalRefresh?.value
        let afterRepeating = await reads.count
        XCTAssertEqual(afterRepeating, 1, "setting the same preferences again reads nothing")
    }

    func testOpeningTheOverviewInTheOpenWindowReadsTheSignalOnceRightAway() async {
        let (model, reads) = fixture()
        model.navigation.select(.power)
        model.setMainWindowVisible(true)
        XCTAssertNil(model.signalRefresh, "the Power page does not show the signal")
        model.navigation.select(.overview)
        await model.signalRefresh?.value
        let afterOverview = await reads.count
        XCTAssertEqual(afterOverview, 1)

        model.navigation.select(.menuBar)
        await model.signalRefresh?.value
        let afterMenuBarPage = await reads.count
        XCTAssertEqual(afterMenuBarPage, 1, "the İstatistik Çubuğu page previews another network value")
    }
}
