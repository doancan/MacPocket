import Foundation
import XCTest
@testable import MacPocketCore

final class PublicIPLookupTests: XCTestCase {
    private func address(_ body: String) -> String? { PublicIPLookup.address(from: Data(body.utf8)) }

    func testReadsIPv4AndIPv6Answers() {
        XCTAssertEqual(address(#"{"ip":"203.0.113.7"}"#), "203.0.113.7")
        XCTAssertEqual(address(#"{"ip":" 2001:db8::1 "}"#), "2001:db8::1")
    }

    func testRejectsAnythingThatIsNotAnAddress() {
        XCTAssertNil(address(#"{"ip":"<script>"}"#))
        XCTAssertNil(address(#"{"ip":"203.0.113"}"#))
        XCTAssertNil(address(#"{"address":"203.0.113.7"}"#))
        XCTAssertNil(address("<html>captive portal</html>"))
        XCTAssertNil(address(""))
        let padded = #"{"ip":"203.0.113.7","pad":""# + String(repeating: "x", count: 2_000) + #""}"#
        XCTAssertNil(address(padded), "An answer far larger than the service's is not it")
    }

    func testTheEndpointIsTheDocumentedHTTPSService() {
        XCTAssertEqual(PublicIPLookup.endpoint.scheme, "https")
        XCTAssertEqual(PublicIPLookup.endpoint.host, "api.ipify.org")
    }
}

final class PublicIPStateTests: XCTestCase {
    private let home = PublicIPState.networkKey(interface: "en0", localIPv4: "192.168.1.20", vpnActive: false)
    private let start = Date(timeIntervalSinceReferenceDate: 1_000)

    func testAnAnswerHoldsForItsLifetimeOnTheSameNetwork() {
        var state = PublicIPState()
        XCTAssertTrue(state.isDue(on: home, now: start))
        state.record(.address("203.0.113.7"), on: home, at: start)
        XCTAssertFalse(state.isDue(on: home, now: start.addingTimeInterval(PublicIPState.lifetime - 1)))
        XCTAssertTrue(state.isDue(on: home, now: start.addingTimeInterval(PublicIPState.lifetime)))
        XCTAssertEqual(state.result(on: home), .address("203.0.113.7"))
    }

    func testANetworkChangeDropsTheAnswer() {
        var state = PublicIPState()
        state.record(.address("203.0.113.7"), on: home, at: start)
        let vpn = PublicIPState.networkKey(interface: "en0", localIPv4: "192.168.1.20", vpnActive: true)
        let cafe = PublicIPState.networkKey(interface: "en0", localIPv4: "10.0.0.5", vpnActive: false)
        for other in [vpn, cafe] {
            XCTAssertNotEqual(other, home)
            XCTAssertTrue(state.isDue(on: other, now: start.addingTimeInterval(1)))
            XCTAssertNil(state.result(on: other), "Another network never shows this one's address")
        }
    }

    func testAFailureIsRetriedAfterTheDelay() {
        var state = PublicIPState()
        state.record(.failed, on: home, at: start)
        XCTAssertFalse(state.isDue(on: home, now: start.addingTimeInterval(PublicIPState.retryDelay - 1)))
        XCTAssertTrue(state.isDue(on: home, now: start.addingTimeInterval(PublicIPState.retryDelay)))
        XCTAssertEqual(state.result(on: home), .failed)
    }

    func testAClockThatWentBackIsDue() {
        var state = PublicIPState()
        state.record(.address("203.0.113.7"), on: home, at: start)
        XCTAssertTrue(state.isDue(on: home, now: start.addingTimeInterval(-60)))
    }

    func testAddressIsAskedForOnlyOnANetworkThatIsOnline() {
        var snapshot = SystemSnapshot(capturedAt: Date(), hardwareModel: "fixture", logicalCPUCount: 1,
                                      cpuUserPercent: 0, cpuSystemPercent: 0, cpuIdlePercent: 100, physicalMemoryBytes: 1_000,
                                      freeMemoryBytes: 100, wiredMemoryBytes: 200, compressedMemoryBytes: 50, uptimeSeconds: 1,
                                      thermalState: "nominal", volumes: [],
                                      power: .init(source: "AC Power", batteryPresent: false, chargePercent: nil, isCharging: nil, lowPowerMode: false))
        XCTAssertNil(PublicIPState.askableNetwork(of: nil))
        XCTAssertNil(PublicIPState.askableNetwork(of: snapshot), "no primary interface")
        snapshot.network = NetworkSnapshot(receivedBytesPerSecond: nil, sentBytesPerSecond: nil, primaryInterface: "en0", localIPv4: "192.168.1.20")
        snapshot.connectivity = ConnectivitySnapshot(online: true, link: .wifi)
        XCTAssertEqual(PublicIPState.askableNetwork(of: snapshot), home)
        XCTAssertEqual(PublicIPState.networkKey(of: snapshot), home)
        snapshot.connectivity = ConnectivitySnapshot(online: false, link: .wifi)
        XCTAssertNil(PublicIPState.askableNetwork(of: snapshot), "offline")
        XCTAssertEqual(PublicIPState.networkKey(of: snapshot), home, "the network is still known offline")
    }
}
