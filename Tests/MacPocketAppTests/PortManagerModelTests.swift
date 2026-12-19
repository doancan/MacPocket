import MacPocketCore
import MacPocketTestSupport
import XCTest
@testable import MacPocketApp

@MainActor
final class PortManagerModelTests: XCTestCase {
    /// Records each scan's UDP setting; the first scan waits until the test lets it finish.
    private actor Scans {
        private(set) var settings: [Bool] = []
        private var release: CheckedContinuation<Void, Never>?
        private var released = false

        func run(_ includeUDP: Bool) async {
            settings.append(includeUDP)
            guard settings.count == 1, !released else { return }
            await withCheckedContinuation { release = $0 }
        }

        func finishFirst() {
            released = true
            release?.resume()
            release = nil
        }
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<500 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
    }

    /// The automatic refresh is mid-scan when "UDP'yi de göster" is turned on: the list must end up with UDP.
    func testTogglingUDPDuringARefreshShowsTheNewSetting() async {
        let scans = Scans()
        let model = PortManagerModel(scan: { includeUDP in
            await scans.run(includeUDP)
            return LocalServerScan(servers: [], lanAddress: includeUDP ? "with-udp" : "tcp-only")
        }, defaults: temporaryDefaults())
        let refresh = Task { await model.load() }
        await waitUntil { model.loading }
        model.includeUDP = true
        await scans.finishFirst()
        await refresh.value
        await waitUntil { !model.loading }
        let settings = await scans.settings
        XCTAssertEqual(settings, [false, true])
        XCTAssertEqual(model.lanAddress, "with-udp")
    }

    /// A container is stopped while the automatic refresh is mid-scan: the scan that began before the stop must not
    /// be the last one shown.
    func testALoadRequestedDuringAScanRunsOneMoreScanAndShowsIt() async {
        let scans = Scans()
        let model = PortManagerModel(scan: { includeUDP in
            await scans.run(includeUDP)
            let count = await scans.settings.count
            return LocalServerScan(servers: [], lanAddress: "scan-\(count)")
        }, defaults: temporaryDefaults())
        let refresh = Task { await model.load() }
        await waitUntil { model.loading }
        await Task { await model.load() }.value
        await scans.finishFirst()
        await refresh.value
        await waitUntil { !model.loading }
        let settings = await scans.settings
        XCTAssertEqual(settings.count, 2)
        XCTAssertEqual(model.lanAddress, "scan-2")
    }

    func testTheSettingIsKeptInItsDefaults() {
        let defaults = temporaryDefaults()
        let model = PortManagerModel(scan: { _ in LocalServerScan(servers: [], lanAddress: nil) }, defaults: defaults)
        XCTAssertFalse(model.includeUDP)
        model.includeUDP = true
        XCTAssertTrue(defaults.bool(forKey: PortManagerModel.includeUDPKey))
        XCTAssertTrue(PortManagerModel(scan: { _ in LocalServerScan(servers: [], lanAddress: nil) }, defaults: defaults).includeUDP)
    }
}
