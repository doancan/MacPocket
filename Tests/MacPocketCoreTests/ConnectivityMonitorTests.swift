import Foundation
import os
import XCTest
@testable import MacPocketCore

/// Each read is a round trip to configd (VPN) or airportd (Wi-Fi signal), so the monitor makes them only when
/// something can have changed or something shows the result.
final class ConnectivityMonitorTests: XCTestCase {
    private final class CountingReaders: Sendable {
        private let counts = OSAllocatedUnfairLock(initialState: (vpn: 0, rssi: 0))
        private let interfaces = OSAllocatedUnfairLock(initialState: ["en0"])

        var vpnReads: Int { counts.withLock { $0.vpn } }
        var rssiReads: Int { counts.withLock { $0.rssi } }
        func setInterfaces(_ names: [String]) { interfaces.withLock { $0 = names } }

        var readers: ConnectivityMonitor.Readers {
            ConnectivityMonitor.Readers(
                scopedInterfaces: { [counts, interfaces] in
                    counts.withLock { $0.vpn += 1 }
                    return interfaces.withLock { $0 }
                },
                wifiRSSI: { [counts] in
                    counts.withLock { $0.rssi += 1 }
                    return -58
                })
        }
    }

    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)

    func testTicksWithoutAPathChangeOrASignalOnScreenMakeNoSystemReads() {
        let system = CountingReaders()
        let monitor = ConnectivityMonitor(readers: system.readers, observesPath: false)
        monitor.pathChanged(online: true, link: .wifi)
        for second in 0..<10 {
            let snapshot = monitor.sample(pingEnabled: false, readingWiFiSignal: false, now: start + Double(second * 2))
            XCTAssertNil(snapshot.wifiRSSI)
            XCTAssertFalse(snapshot.vpnActive)
        }
        XCTAssertEqual(system.rssiReads, 0, "no surface shows the signal")
        XCTAssertEqual(system.vpnReads, 1, "the VPN state is read once after the path change, not per tick")
    }

    func testThePathChangeThatBringsUpATunnelShowsTheVPN() {
        let system = CountingReaders()
        let monitor = ConnectivityMonitor(readers: system.readers, observesPath: false)
        monitor.pathChanged(online: true, link: .wifi)
        XCTAssertFalse(monitor.sample(pingEnabled: false, readingWiFiSignal: false, now: start).vpnActive)
        system.setInterfaces(["en0", "utun4"])
        XCTAssertFalse(monitor.sample(pingEnabled: false, readingWiFiSignal: false, now: start + 2).vpnActive,
                       "nothing rereads the services between path changes")
        monitor.pathChanged(online: true, link: .wifi)
        XCTAssertTrue(monitor.sample(pingEnabled: false, readingWiFiSignal: false, now: start + 4).vpnActive)
    }

    // A VPN can publish its network service a moment after the path change that announced it.
    func testTheVPNStateIsRecheckedAfterAWhileWithoutAPathChange() {
        let system = CountingReaders()
        let monitor = ConnectivityMonitor(readers: system.readers, observesPath: false)
        monitor.pathChanged(online: true, link: .wifi)
        _ = monitor.sample(pingEnabled: false, readingWiFiSignal: false, now: start)
        system.setInterfaces(["en0", "utun4"])
        let later = start + ConnectivityMonitor.vpnRecheckInterval
        XCTAssertTrue(monitor.sample(pingEnabled: false, readingWiFiSignal: false, now: later).vpnActive)
    }

    func testTheFirstSampleReadsTheVPNStateBeforeAnyPathUpdate() {
        let system = CountingReaders()
        system.setInterfaces(["utun4"])
        let monitor = ConnectivityMonitor(readers: system.readers, observesPath: false)
        XCTAssertTrue(monitor.sample(pingEnabled: false, readingWiFiSignal: false, now: start).vpnActive)
    }

    func testTheSignalIsReadOnEveryTickWhileShownOnWiFi() {
        let system = CountingReaders()
        let monitor = ConnectivityMonitor(readers: system.readers, observesPath: false)
        monitor.pathChanged(online: true, link: .wifi)
        for second in 0..<3 {
            XCTAssertEqual(monitor.sample(pingEnabled: false, readingWiFiSignal: true, now: start + Double(second * 2)).wifiRSSI, -58)
        }
        XCTAssertEqual(system.rssiReads, 3)
        monitor.pathChanged(online: true, link: .ethernet)
        XCTAssertNil(monitor.sample(pingEnabled: false, readingWiFiSignal: true, now: start + 6).wifiRSSI)
        XCTAssertEqual(system.rssiReads, 3, "no Wi-Fi link, no signal to read")
    }
}
