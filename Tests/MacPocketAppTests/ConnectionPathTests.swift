import MacPocketCore
import XCTest
@testable import MacPocketApp

/// The path card's text, badge and verdict wording agree with what was measured.
@MainActor
final class ConnectionPathTests: XCTestCase {
    private func probe(_ ms: Double?) -> ConnectionProbe { ConnectionProbe(milliseconds: ms, loss: ms == nil ? 1 : 0) }

    private func measurement(router: ConnectionProbe?, internet: ConnectionProbe, dns: ConnectionProbe) -> ConnectionMeasurement {
        ConnectionMeasurement(hasLink: true, gateway: router == nil ? nil : "192.168.1.1", router: router, internet: internet, dns: dns, wifiRSSI: -60)
    }

    func testASilentRouterIsNeitherGreenNorFailing() {
        let m = measurement(router: probe(nil), internet: probe(12), dns: probe(20))
        let verdict = ConnectionDiagnosis.verdict(m)
        XCTAssertEqual(verdict, .healthy)
        XCTAssertEqual(ConnectionPath.detail(for: .router, in: m), String(localized: "Ping’e kapalı"))
        XCTAssertEqual(ConnectionPath.state(for: .router, in: m, verdict: verdict), .unknown, "no green check next to a silent router")
        XCTAssertNotNil(ConnectionPath.help(for: .router, in: m))
        XCTAssertNotEqual(ConnectionPath.advice(verdict, in: m), verdict.adviceText, "the advice must not say the router answered")
    }

    func testANetworkThatBlocksPingIsNotAnOutage() {
        let m = measurement(router: probe(3), internet: probe(nil), dns: probe(25))
        let verdict = ConnectionDiagnosis.verdict(m)
        XCTAssertEqual(verdict, .healthy)
        XCTAssertEqual(ConnectionPath.detail(for: .internet, in: m), String(localized: "Ping’e kapalı"))
        XCTAssertEqual(ConnectionPath.state(for: .internet, in: m, verdict: verdict), .unknown)
        XCTAssertEqual(ConnectionPath.state(for: .router, in: m, verdict: verdict), .ok)
    }

    func testWithoutAGatewayTheRouterIsNotCalledWorking() {
        let m = measurement(router: nil, internet: probe(nil), dns: probe(nil))
        let verdict = ConnectionDiagnosis.verdict(m)
        XCTAssertEqual(verdict, .noInternet)
        XCTAssertNotEqual(ConnectionPath.title(verdict, in: m), verdict.titleText)
        XCTAssertEqual(ConnectionPath.state(for: .router, in: m, verdict: verdict), .unknown)
        XCTAssertEqual(ConnectionPath.detail(for: .router, in: m), String(localized: "Ağ geçidi yok"))
    }

    func testSlowLookupsTurnTheDNSStepAmberWithoutChangingTheVerdict() {
        let m = measurement(router: probe(3), internet: probe(12), dns: probe(228))
        let verdict = ConnectionDiagnosis.verdict(m)
        XCTAssertEqual(verdict, .healthy)
        XCTAssertEqual(ConnectionPath.state(for: .dns, in: m, verdict: verdict), .warning)
        XCTAssertEqual(ConnectionPath.state(for: .internet, in: m, verdict: verdict), .ok)
        XCTAssertEqual(ConnectionPath.notes(in: m).count, 1)
    }

    func testASignInNetworkPointsAtTheInternetStep() {
        var m = measurement(router: probe(3), internet: probe(12), dns: probe(20))
        m.web = .signInRequired(nil)
        let verdict = ConnectionDiagnosis.verdict(m)
        XCTAssertEqual(verdict.failingHop, .internet)
        XCTAssertEqual(ConnectionPath.signInPage(in: m), ConnectionDiagnostics.webCheckURL, "without a redirect the check page itself leads to the portal")
    }

    func testAnAnsweringPathKeepsItsChecksAndAdvice() {
        let m = measurement(router: probe(3), internet: probe(12), dns: probe(20))
        let verdict = ConnectionDiagnosis.verdict(m)
        for hop in ConnectionHop.allCases { XCTAssertEqual(ConnectionPath.state(for: hop, in: m, verdict: verdict), .ok) }
        XCTAssertEqual(ConnectionPath.advice(verdict, in: m), verdict.adviceText)
        XCTAssertEqual(ConnectionPath.detail(for: .router, in: m), "3 ms")
    }
}
