import MacPocketCore
import MacPocketUI
import SwiftUI
import XCTest
@testable import MacPocketApp

/// Writes images of the diagnosis cards for a sign-in network and for slow, rewritten name lookups, light and dark,
/// for review. Opt-in (`MACPOCKET_RENDER_DIR`); the measurements are fixed and nothing is measured.
@MainActor
final class ConnectionDiagnosisRenderTests: XCTestCase {
    func testDiagnosisCardsRender() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        func probe(_ ms: Double?) -> ConnectionProbe { ConnectionProbe(milliseconds: ms, loss: ms == nil ? 1 : 0) }
        var portal = ConnectionMeasurement(hasLink: true, gateway: "10.0.0.1", router: probe(4), internet: probe(18), dns: probe(31), wifiRSSI: -58)
        portal.web = .signInRequired(URL(string: "http://portal.hotel.example/login"))
        var lookups = ConnectionMeasurement(hasLink: true, gateway: "192.168.1.1", router: probe(3), internet: probe(14), dns: probe(228), wifiRSSI: -52)
        lookups.dnsAnswersMadeUpNames = true
        let variants = [PageRenderHarness.Variant(name: "light", width: 820, height: 420, dark: false),
                        PageRenderHarness.Variant(name: "dark", width: 820, height: 420, dark: true)]
        for (name, measurement) in [("sign-in", portal), ("dns-notes", lookups)] {
            let cards = VStack(spacing: PocketSpacing.l) {
                ConnectionVerdictCard(measurement: measurement, measuredAt: Date(timeIntervalSince1970: 1_800_000_000), running: false)
                ConnectionPathCard(measurement: measurement, running: false)
            }
            .padding(PocketSpacing.xl)
            try PageRenderHarness.render(cards, name: "connection-\(name)", into: directory, variants: variants)
        }
    }
}
