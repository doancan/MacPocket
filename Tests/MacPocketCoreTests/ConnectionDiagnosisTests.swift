import XCTest
@testable import MacPocketCore

final class ConnectionDiagnosisTests: XCTestCase {
    private func probe(_ milliseconds: Double?, loss: Double = 0) -> ConnectionProbe {
        ConnectionProbe(milliseconds: milliseconds, loss: milliseconds == nil ? 1 : loss)
    }

    private func measurement(link: Bool = true, router: ConnectionProbe? = nil, internet: ConnectionProbe,
                             dns: ConnectionProbe, rssi: Int? = nil) -> ConnectionMeasurement {
        ConnectionMeasurement(hasLink: link, gateway: router == nil ? nil : "192.168.1.1", router: router,
                              internet: internet, dns: dns, wifiRSSI: rssi)
    }

    func testNoLinkWinsOverEverythingElse() {
        XCTAssertEqual(ConnectionDiagnosis.verdict(measurement(link: false, internet: probe(nil), dns: probe(nil))), .noLink)
    }

    func testRouterIsBlamedOnlyWhenTheInternetIsAlsoUnreachable() {
        XCTAssertEqual(ConnectionDiagnosis.verdict(measurement(router: probe(nil), internet: probe(nil), dns: probe(nil))),
                       .routerUnreachable)
        // Many routers ignore ping; a working internet path means the router is fine.
        XCTAssertEqual(ConnectionDiagnosis.verdict(measurement(router: probe(nil), internet: probe(12), dns: probe(20))), .healthy)
    }

    func testRouterUpButNoInternetIsTheProvider() {
        XCTAssertEqual(ConnectionDiagnosis.verdict(measurement(router: probe(3), internet: probe(nil), dns: probe(nil))), .noInternet)
    }

    func testBlockedPingWithWorkingDNSIsNotAnOutage() {
        XCTAssertEqual(ConnectionDiagnosis.verdict(measurement(router: probe(3), internet: probe(nil), dns: probe(25))), .healthy)
    }

    func testInternetUpButNamesFailingIsDNS() {
        XCTAssertEqual(ConnectionDiagnosis.verdict(measurement(router: probe(3), internet: probe(14), dns: probe(nil))), .dnsFailing)
    }

    func testWeakWiFiNeedsBothAWeakSignalAndASlowOrLossyRouter() {
        XCTAssertEqual(ConnectionDiagnosis.verdict(measurement(router: probe(45), internet: probe(60), dns: probe(30), rssi: -80)), .weakWiFi)
        XCTAssertEqual(ConnectionDiagnosis.verdict(measurement(router: probe(4), internet: probe(15), dns: probe(20), rssi: -80)), .healthy)
        XCTAssertEqual(ConnectionDiagnosis.verdict(measurement(router: probe(5, loss: 1.0 / 3), internet: probe(15), dns: probe(20), rssi: -78)), .weakWiFi)
    }

    /// A router that ignores ping while the internet answers is forwarding traffic: that is not a weak first
    /// hop, however weak the signal.
    func testARouterThatIgnoresPingIsNotBlamedOnTheWiFi() {
        XCTAssertEqual(ConnectionDiagnosis.verdict(measurement(router: probe(nil), internet: probe(15), dns: probe(20), rssi: -80)), .healthy)
        // With only names answering the silent router still says nothing about the first hop.
        XCTAssertEqual(ConnectionDiagnosis.verdict(measurement(router: probe(nil), internet: probe(nil), dns: probe(20), rssi: -80)), .healthy)
    }

    /// How the router hop is described: a silent router behind a working path is "ignores ping", not "no reply".
    func testRouterReplyDistinguishesASilentRouterFromADeadOne() {
        XCTAssertEqual(ConnectionDiagnosis.routerReply(measurement(router: probe(3), internet: probe(12), dns: probe(20))), .answered)
        XCTAssertEqual(ConnectionDiagnosis.routerReply(measurement(router: probe(nil), internet: probe(12), dns: probe(20))), .ignoresPing)
        XCTAssertEqual(ConnectionDiagnosis.routerReply(measurement(router: probe(nil), internet: probe(nil), dns: probe(20))), .ignoresPing)
        XCTAssertEqual(ConnectionDiagnosis.routerReply(measurement(router: probe(nil), internet: probe(nil), dns: probe(nil))), .noReply)
        XCTAssertEqual(ConnectionDiagnosis.routerReply(measurement(internet: probe(12), dns: probe(20))), .noGateway)
    }

    func testInternetReplyTellsABlockedPingFromAnOutage() {
        XCTAssertEqual(ConnectionDiagnosis.internetReply(measurement(router: probe(3), internet: probe(12), dns: probe(20))), .answered)
        XCTAssertEqual(ConnectionDiagnosis.internetReply(measurement(router: probe(3), internet: probe(nil), dns: probe(20))), .ignoresPing)
        XCTAssertEqual(ConnectionDiagnosis.internetReply(measurement(router: probe(3), internet: probe(nil), dns: probe(nil))), .noReply)
    }

    func testSlowLatencyLossOrDNS() {
        XCTAssertEqual(ConnectionDiagnosis.verdict(measurement(router: probe(3), internet: probe(220), dns: probe(20))), .slow)
        XCTAssertEqual(ConnectionDiagnosis.verdict(measurement(router: probe(3), internet: probe(20, loss: 1.0 / 3), dns: probe(20))), .slow)
        XCTAssertEqual(ConnectionDiagnosis.verdict(measurement(router: probe(3), internet: probe(20), dns: probe(900))), .slow)
        XCTAssertEqual(ConnectionDiagnosis.verdict(measurement(internet: probe(20), dns: probe(30))), .healthy)
    }

    func testOneSpikeDoesNotMakeAFastLinkLookSlow() {
        // Wi-Fi power saving or a busy moment delays one echo; the median of three ignores it.
        let output = """
        3 packets transmitted, 3 packets received, 0.0% packet loss
        round-trip min/avg/max/stddev = 4.000/340.000/1010.000/474.000 ms
        """
        XCTAssertEqual(ConnectionProbe.parsePing(output).milliseconds ?? 0, 6, accuracy: 0.001)
    }

    func testPingSummaryParsing() {
        let output = """
        PING 1.1.1.1 (1.1.1.1): 56 data bytes

        --- 1.1.1.1 ping statistics ---
        3 packets transmitted, 2 packets received, 33.3% packet loss
        round-trip min/avg/max/stddev = 14.112/15.650/17.188/1.538 ms
        """
        let probe = ConnectionProbe.parsePing(output)
        XCTAssertEqual(probe.milliseconds ?? 0, 15.65, accuracy: 0.001)
        XCTAssertEqual(probe.loss, 0.333, accuracy: 0.001)
        XCTAssertTrue(probe.reachable)

        let lost = ConnectionProbe.parsePing("3 packets transmitted, 0 packets received, 100.0% packet loss")
        XCTAssertNil(lost.milliseconds)
        XCTAssertEqual(lost.loss, 1)
        XCTAssertFalse(lost.reachable)
        XCTAssertFalse(ConnectionProbe.parsePing("").reachable, "no output means unreachable, never a crash")
    }

    // MARK: Automatic run

    func testAutomaticRunOnFirstVisibleEntryOfTheSession() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertTrue(ConnectionAutoDiagnosis.shouldRun(lastMeasuredAt: nil, running: false, visible: true, now: now))
    }

    func testAutomaticRunWaitsWhileHiddenOrRunning() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertFalse(ConnectionAutoDiagnosis.shouldRun(lastMeasuredAt: nil, running: false, visible: false, now: now))
        XCTAssertFalse(ConnectionAutoDiagnosis.shouldRun(lastMeasuredAt: nil, running: true, visible: true, now: now))
        XCTAssertFalse(ConnectionAutoDiagnosis.shouldRun(lastMeasuredAt: now.addingTimeInterval(-3_600), running: true, visible: true, now: now))
    }

    func testAutomaticRunSkipsAFreshResultAndRepeatsAStaleOne() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let limit = ConnectionAutoDiagnosis.staleAfter
        XCTAssertFalse(ConnectionAutoDiagnosis.shouldRun(lastMeasuredAt: now.addingTimeInterval(-10), running: false, visible: true, now: now))
        XCTAssertFalse(ConnectionAutoDiagnosis.shouldRun(lastMeasuredAt: now.addingTimeInterval(-(limit - 1)), running: false, visible: true, now: now))
        XCTAssertTrue(ConnectionAutoDiagnosis.shouldRun(lastMeasuredAt: now.addingTimeInterval(-limit), running: false, visible: true, now: now))
        XCTAssertFalse(ConnectionAutoDiagnosis.shouldRun(lastMeasuredAt: now.addingTimeInterval(-limit), running: false, visible: false, now: now))
    }

    func testAutomaticRunRepeatsOnAnotherNetworkOnly() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let fresh = now.addingTimeInterval(-10)
        XCTAssertTrue(ConnectionAutoDiagnosis.shouldRun(lastMeasuredAt: fresh, measuredNetwork: "en0|192.168.1.20|direct",
                                                        currentNetwork: "en0|10.0.0.7|direct", running: false, visible: true, now: now))
        XCTAssertFalse(ConnectionAutoDiagnosis.shouldRun(lastMeasuredAt: fresh, measuredNetwork: "en0|192.168.1.20|direct",
                                                         currentNetwork: "en0|192.168.1.20|direct", running: false, visible: true, now: now))
        XCTAssertFalse(ConnectionAutoDiagnosis.shouldRun(lastMeasuredAt: fresh, measuredNetwork: nil,
                                                         currentNetwork: "en0|10.0.0.7|direct", running: false, visible: true, now: now),
                       "an unknown network is not a change")
        XCTAssertFalse(ConnectionAutoDiagnosis.shouldRun(lastMeasuredAt: fresh, measuredNetwork: "a", currentNetwork: "b",
                                                         running: true, visible: true, now: now))
        XCTAssertFalse(ConnectionAutoDiagnosis.shouldRun(lastMeasuredAt: fresh, measuredNetwork: "a", currentNetwork: "b",
                                                         running: false, visible: false, now: now))
    }

    func testAutomaticRunTreatsAResultFromTheFutureAsStale() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertTrue(ConnectionAutoDiagnosis.shouldRun(lastMeasuredAt: now.addingTimeInterval(120), running: false, visible: true, now: now))
    }

    // MARK: Web check, second provider, resolver answers

    func testAPortalThatRedirectsIsASignInNetworkEvenWhenPingAndNamesWork() {
        var m = measurement(router: probe(3), internet: probe(14), dns: probe(20))
        m.web = .signInRequired(URL(string: "http://portal.hotel.example/login"))
        XCTAssertEqual(ConnectionDiagnosis.verdict(m), .signInRequired)
        m.web = .open
        XCTAssertEqual(ConnectionDiagnosis.verdict(m), .healthy)
        m.web = .noAnswer
        XCTAssertEqual(ConnectionDiagnosis.verdict(m), .healthy, "a web check that got no answer blames nothing on its own")
    }

    func testTheWebCheckReadsApplesSuccessPage() {
        let success = "HTTP/1.1 200 OK\r\nContent-Type: text/html\r\n\r\n<HTML><HEAD><TITLE>Success</TITLE></HEAD><BODY>Success</BODY></HTML>"
        XCTAssertEqual(WebCheck.classify(success), .open)
        XCTAssertEqual(WebCheck.classify("HTTP/1.1 302 Found\r\nLocation: http://portal.hotel.example/login?x=1\r\n\r\n"),
                       .signInRequired(URL(string: "http://portal.hotel.example/login?x=1")))
        XCTAssertEqual(WebCheck.classify("HTTP/1.1 200 OK\r\n\r\n<html>Welcome to Airport Wi-Fi</html>"), .signInRequired(nil),
                       "a portal that answers in place of the page")
        XCTAssertEqual(WebCheck.classify("HTTP/1.1 302 Found\r\nLocation: javascript:alert(1)\r\n\r\n"), .signInRequired(nil),
                       "only a web address is offered to open")
        XCTAssertEqual(WebCheck.classify("HTTP/1.1 503 Service Unavailable\r\n\r\n"), .noAnswer)
        XCTAssertEqual(WebCheck.classify(""), .noAnswer)
    }

    func testASecondProviderKeepsABlockedFirstOneFromReadingAsAnOutage() {
        var m = measurement(router: probe(3), internet: probe(nil), dns: probe(nil))
        XCTAssertEqual(ConnectionDiagnosis.verdict(m), .noInternet)
        m.secondProviderReached = true
        XCTAssertEqual(ConnectionDiagnosis.verdict(m), .dnsFailing, "the internet answers elsewhere; names are what fail")
        XCTAssertEqual(ConnectionDiagnosis.internetReply(m), .ignoresPing)
    }

    func testDNSConcernsKeepTheHealthyVerdict() {
        var m = measurement(router: probe(3), internet: probe(14), dns: probe(228))
        XCTAssertEqual(ConnectionDiagnosis.verdict(m), .healthy)
        XCTAssertEqual(ConnectionDiagnosis.dnsConcerns(m), [.slowLookups(milliseconds: 228)])
        m.dns = probe(120)
        XCTAssertEqual(ConnectionDiagnosis.dnsConcerns(m), [])
        m.dnsAnswersMadeUpNames = true
        XCTAssertEqual(ConnectionDiagnosis.dnsConcerns(m), [.answersMadeUpNames])
        m.dns = probe(800)
        XCTAssertEqual(ConnectionDiagnosis.verdict(m), .slow)
        XCTAssertEqual(ConnectionDiagnosis.dnsConcerns(m), [.answersMadeUpNames], "past the slow limit the verdict already says so")
    }

    // MARK: Resolvers

    func testDNSServersKeepOrderAndDropBlanksAndRepeats() {
        XCTAssertEqual(LocalNetwork.dnsServers(from: ["ServerAddresses": ["192.168.1.1", " 1.1.1.1 ", "", "192.168.1.1", "fe80::1%en0"]]),
                       ["192.168.1.1", "1.1.1.1", "fe80::1%en0"])
        XCTAssertEqual(LocalNetwork.dnsServers(from: nil), [])
        XCTAssertEqual(LocalNetwork.dnsServers(from: ["ServerAddresses": "1.1.1.1"]), [], "not a list")
        XCTAssertEqual(LocalNetwork.dnsServers(from: ["SearchDomains": ["lan"]]), [])
    }
}
