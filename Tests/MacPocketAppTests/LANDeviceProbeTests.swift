import XCTest
@testable import MacPocketApp

/// The live latency of a selected device on Yerel Ağ. The ping is a stand-in: nothing is sent to the network.
@MainActor
final class LANDeviceProbeTests: XCTestCase {
    private var pinged: [String] = []

    private func makeProbe() -> LANDeviceProbe {
        LANDeviceProbe(ping: { [weak self] ip in self?.pinged.append(ip); return 0.004 }, interval: .milliseconds(1))
    }

    /// Runs for a moment, then ends the run, so a loop that should not have started fails the test instead of hanging it.
    private func runBriefly(_ probe: LANDeviceProbe, isSelf: Bool = false, visible: Bool) async {
        let running = Task { await probe.run("192.0.2.7", isSelf: isSelf, visible: visible) }
        for _ in 0..<20 { await Task.yield() }
        running.cancel()
        await running.value
    }

    private func runUntil(_ count: Int, _ probe: LANDeviceProbe) async throws {
        let running = Task { await probe.run("192.0.2.7", isSelf: false, visible: true) }
        for _ in 0..<500 where probe.samples.count < count { try await Task.sleep(for: .milliseconds(5)) }
        running.cancel()
        await running.value
    }

    func testAHiddenWindowSendsNoPing() async {
        let probe = makeProbe()
        await runBriefly(probe, visible: false)
        XCTAssertEqual(pinged, [])
        XCTAssertTrue(probe.samples.isEmpty)
    }

    func testThisMacIsNotPinged() async {
        await runBriefly(makeProbe(), isSelf: true, visible: true)
        XCTAssertEqual(pinged, [])
    }

    func testSamplesStayWhileTheWindowIsHiddenAndGoOnAfterwards() async throws {
        let probe = makeProbe()
        try await runUntil(3, probe)
        let before = probe.samples.count
        XCTAssertGreaterThanOrEqual(before, 3)
        await runBriefly(probe, visible: false)
        XCTAssertEqual(probe.samples.count, before, "hiding the window cleared or added samples")
        try await runUntil(before + 2, probe)
        XCTAssertGreaterThanOrEqual(probe.samples.count, before + 2)
        XCTAssertEqual(Set(pinged), ["192.0.2.7"])
    }

    /// A ping that was cut short by hiding the window says nothing about the device: it must not count as lost.
    func testAPingInterruptedByHidingTheWindowIsNotRecorded() async {
        let probe = LANDeviceProbe(ping: { _ in
            try? await Task.sleep(for: .seconds(30))
            return nil
        }, interval: .milliseconds(1))
        await runBriefly(probe, visible: true)
        XCTAssertTrue(probe.samples.isEmpty)
    }
}
