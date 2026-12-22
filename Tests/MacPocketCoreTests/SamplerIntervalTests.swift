import XCTest
@testable import MacPocketCore

/// Rates are only as good as the interval they are measured over: a read milliseconds after the previous
/// one (a wake or a manual refresh right after a tick) or hours after it (sleep) must not produce one.
final class SamplerIntervalTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func link(received: UInt64, sent: UInt64) -> [InterfaceCounters] {
        [InterfaceCounters(name: "en0", receivedBytes: received, sentBytes: sent)]
    }

    private func drivers(read: UInt64, written: UInt64) -> [InterfaceCounters] {
        [InterfaceCounters(name: "4294967300", receivedBytes: read, sentBytes: written)]
    }

    private func ticks(user: UInt32, idle: UInt32) -> [SystemCPUTicks] {
        [SystemCPUTicks(user: user, system: 0, idle: idle, nice: 0)]
    }

    func testEveryRefreshIntervalMeasuresARate() throws {
        let choices = RefreshInterval.choices
        XCTAssertLessThan(SampleInterval.minimum, try XCTUnwrap(choices.min()))
        XCTAssertGreaterThan(SampleInterval.maximumForRate, try XCTUnwrap(choices.max()))
    }

    // MARK: Network

    func testNetworkReadRightAfterAnotherRepeatsTheRateAndKeepsTheBaseline() throws {
        var sampler = NetworkSampler()
        XCTAssertNil(sampler.throughput(link(received: 0, sent: 0), at: start))
        let tick = try XCTUnwrap(sampler.throughput(link(received: 2_000, sent: 1_000), at: start + 2))
        XCTAssertEqual(tick.received, 1_000, accuracy: 0.001)

        // 100 bytes in 3 ms would read as 33 KB/s.
        let wake = try XCTUnwrap(sampler.throughput(link(received: 2_100, sent: 1_010), at: start + 2.003))
        XCTAssertEqual(wake.received, 1_000, accuracy: 0.001)
        XCTAssertEqual(wake.sent, 500, accuracy: 0.001)

        // The next tick measures from the kept baseline (start + 2), and no byte is counted twice.
        let next = try XCTUnwrap(sampler.throughput(link(received: 4_100, sent: 2_010), at: start + 4))
        XCTAssertEqual(next.received, 1_050, accuracy: 0.001)
        XCTAssertEqual(next.sent, 505, accuracy: 0.001)
        XCTAssertEqual(sampler.totalReceived, 4_100)
        XCTAssertEqual(sampler.totalSent, 2_010)
    }

    func testNetworkReadsOneSecondApartGiveTheIntervalRate() throws {
        var sampler = NetworkSampler()
        _ = sampler.throughput(link(received: 10_000, sent: 0), at: start)
        let rate = try XCTUnwrap(sampler.throughput(link(received: 12_500, sent: 300), at: start + 1))
        XCTAssertEqual(rate.received, 2_500, accuracy: 0.001)
        XCTAssertEqual(rate.sent, 300, accuracy: 0.001)
    }

    func testNetworkReadAcrossSleepGivesNoRateButCountsTheBytes() throws {
        var sampler = NetworkSampler()
        _ = sampler.throughput(link(received: 0, sent: 0), at: start)
        _ = sampler.throughput(link(received: 2_000, sent: 2_000), at: start + 2)
        // Eight hours asleep: averaging the few bytes over them would show a near-zero rate.
        XCTAssertNil(sampler.throughput(link(received: 9_000, sent: 3_000), at: start + 2 + 8 * 3_600))
        XCTAssertEqual(sampler.totalReceived, 9_000)
        XCTAssertEqual(sampler.totalSent, 3_000)

        let after = try XCTUnwrap(sampler.throughput(link(received: 11_000, sent: 3_000), at: start + 4 + 8 * 3_600))
        XCTAssertEqual(after.received, 1_000, accuracy: 0.001)
    }

    func testNetworkClockSetBackStartsOverFromTheNewReading() throws {
        var sampler = NetworkSampler()
        _ = sampler.throughput(link(received: 0, sent: 0), at: start)
        _ = sampler.throughput(link(received: 2_000, sent: 0), at: start + 2)
        XCTAssertNil(sampler.throughput(link(received: 2_000, sent: 0), at: start + 1.9))
        let rate = try XCTUnwrap(sampler.throughput(link(received: 4_000, sent: 0), at: start + 3.9))
        XCTAssertEqual(rate.received, 1_000, accuracy: 0.001)
    }

    // MARK: Disk

    func testDiskReadRightAfterAnotherRepeatsTheRateAndKeepsTheBaseline() throws {
        var sampler = DiskIOSampler()
        _ = sampler.throughput(drivers(read: 0, written: 0), at: start)
        let tick = sampler.throughput(drivers(read: 4_000, written: 2_000), at: start + 2)
        XCTAssertEqual(try XCTUnwrap(tick.readBytesPerSecond), 2_000, accuracy: 0.001)

        let wake = sampler.throughput(drivers(read: 4_400, written: 2_000), at: start + 2.002)
        XCTAssertEqual(wake, tick)

        let next = sampler.throughput(drivers(read: 8_400, written: 4_000), at: start + 4)
        XCTAssertEqual(try XCTUnwrap(next.readBytesPerSecond), 2_200, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(next.writeBytesPerSecond), 1_000, accuracy: 0.001)
    }

    func testDiskReadAcrossSleepGivesNoRate() throws {
        var sampler = DiskIOSampler()
        _ = sampler.throughput(drivers(read: 0, written: 0), at: start)
        _ = sampler.throughput(drivers(read: 4_000, written: 0), at: start + 2)
        let asleep = sampler.throughput(drivers(read: 5_000, written: 0), at: start + 2 + 8 * 3_600)
        XCTAssertNil(asleep.readBytesPerSecond)
        XCTAssertNil(asleep.writeBytesPerSecond)

        let after = sampler.throughput(drivers(read: 7_000, written: 0), at: start + 4 + 8 * 3_600)
        XCTAssertEqual(try XCTUnwrap(after.readBytesPerSecond), 1_000, accuracy: 0.001)
    }

    // MARK: CPU

    func testCPUReadRightAfterAnotherRepeatsTheUsageAndKeepsTheBaseline() throws {
        var sampler = CPUSampler()
        _ = sampler.sample(ticks(user: 0, idle: 0), at: start)
        let tick = try XCTUnwrap(sampler.sample(ticks(user: 100, idle: 100), at: start + 2).percentages)
        XCTAssertEqual(tick.user, 50, accuracy: 0.001)

        // One busy tick in 3 ms would read as 100 %.
        let wake = sampler.sample(ticks(user: 101, idle: 100), at: start + 2.003)
        XCTAssertEqual(try XCTUnwrap(wake.percentages).user, 50, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(wake.cores?.first), 50, accuracy: 0.001)

        // Measured from start + 2: 30 busy of 100 ticks.
        let next = sampler.sample(ticks(user: 130, idle: 170), at: start + 4)
        XCTAssertEqual(try XCTUnwrap(next.percentages).user, 30, accuracy: 0.001)
    }

    func testCPUReadsOneSecondApartGiveTheIntervalUsage() throws {
        var sampler = CPUSampler()
        _ = sampler.sample(ticks(user: 0, idle: 0), at: start)
        let usage = sampler.sample(ticks(user: 25, idle: 75), at: start + 1)
        XCTAssertEqual(try XCTUnwrap(usage.percentages).user, 25, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(usage.cores?.first), 25, accuracy: 0.001)
    }
}
