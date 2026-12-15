import Synchronization
import MacPocketCore
import XCTest
@testable import MacPocketApp

/// The Wi-Fi page's reads stop with the page: its scans belong to the loop, not to free-standing tasks.
@MainActor
final class WiFiModelLoopTests: XCTestCase {
    private final class Radio: Sendable {
        let reads = Mutex(0)
        let scans = Mutex(0)
        let scanDuration: Duration
        init(scanDuration: Duration) { self.scanDuration = scanDuration }

        func link() -> WiFiLink? {
            reads.withLock { $0 += 1 }
            return WiFiLink(interfaceName: "en0", powerOn: true, ssid: nil, bssid: nil, rssi: -60, noise: -92, transmitRate: 300,
                            channel: 36, band: .ghz5, widthMHz: 80, standard: nil, security: nil, countryCode: nil, hardwareAddress: nil)
        }

        func scan() -> [WiFiScannedNetwork] {
            scans.withLock { $0 += 1 }
            Thread.sleep(forTimeInterval: Double(scanDuration.components.seconds) + Double(scanDuration.components.attoseconds) / 1e18)
            return [WiFiScannedNetwork(id: "aa", observation: .init(ssid: "Cafe", bssid: "aa", rssi: -50, channel: 1, band: .ghz2_4, widthMHz: 20),
                                       security: nil, standard: nil)]
        }
    }

    private func model(_ radio: Radio) -> WiFiModel {
        WiFiModel(readLink: { radio.link() }, scanNetworks: { radio.scan() })
    }

    private func waitUntil(_ condition: @escaping () -> Bool) async {
        for _ in 0..<500 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
    }

    func testLeavingThePageEndsTheScanWithTheLoop() async {
        let radio = Radio(scanDuration: .milliseconds(300))
        let wifi = model(radio)
        let loop = Task { await wifi.run(visible: true) }
        await waitUntil { radio.scans.withLock { $0 } == 1 && radio.reads.withLock { $0 } >= 1 }
        loop.cancel()
        await loop.value
        // `run` returns only after its scan child: nothing it started is left running, and what it found is kept,
        // so a window shown again does not need to scan.
        XCTAssertFalse(wifi.scanning)
        XCTAssertEqual(wifi.networks.map(\.id), ["aa"])
        let reads = radio.reads.withLock { $0 }
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(radio.reads.withLock { $0 }, reads, "no link reads after the page is gone")
    }

    func testAHiddenWindowReadsNothing() async {
        let radio = Radio(scanDuration: .zero)
        let wifi = model(radio)
        await wifi.run(visible: false)
        XCTAssertEqual(radio.reads.withLock { $0 }, 0)
        XCTAssertEqual(radio.scans.withLock { $0 }, 0)
    }

    /// Coming back to the window does not scan again unless the last scan never finished.
    func testReturningToTheWindowScansOnlyWhenNoScanFinished() async {
        let radio = Radio(scanDuration: .zero)
        let wifi = model(radio)
        let first = Task { await wifi.run(visible: true) }
        await waitUntil { !wifi.networks.isEmpty }
        first.cancel()
        await first.value
        let second = Task { await wifi.run(visible: true) }
        await waitUntil { radio.reads.withLock { $0 } >= 2 }
        second.cancel()
        await second.value
        XCTAssertEqual(radio.scans.withLock { $0 }, 1)
    }

    /// Hiding and showing the window while the first scan runs: the scan finishes and its networks are shown.
    func testHidingDuringTheFirstScanKeepsItsResult() async {
        let radio = Radio(scanDuration: .milliseconds(300))
        let wifi = model(radio)
        let hidden = Task { await wifi.run(visible: true) }
        await waitUntil { radio.scans.withLock { $0 } == 1 }
        hidden.cancel()
        let shown = Task { await wifi.run(visible: true) }
        await hidden.value
        await waitUntil { !wifi.networks.isEmpty }
        shown.cancel()
        await shown.value
        XCTAssertEqual(wifi.networks.map(\.id), ["aa"])
        XCTAssertEqual(radio.scans.withLock { $0 }, 1)
    }
}
