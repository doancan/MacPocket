import Foundation
import XCTest
@testable import MacPocketCore

final class ProcessDiskActivityTests: XCTestCase {
    private func counters(_ pid: Int32, start: UInt64 = 7, read: UInt64, written: UInt64) -> ProcessDiskCounters {
        ProcessDiskCounters(pid: pid, startAbsoluteTime: start, bytesRead: read, bytesWritten: written)
    }

    func testRateIsTheCounterDeltaOverTheInterval() throws {
        let rate = try XCTUnwrap(ProcessDiskMath.rate(previous: counters(1, read: 1_000, written: 500),
                                                      current: counters(1, read: 5_000, written: 2_500), interval: 2))
        XCTAssertEqual(rate.readBytesPerSecond, 2_000)
        XCTAssertEqual(rate.writeBytesPerSecond, 1_000)
        XCTAssertEqual(rate.totalBytesPerSecond, 3_000)
    }

    func testAReusedPIDOrBackwardCountersOrNoTimeIsNotARate() {
        let old = counters(1, read: 1_000, written: 1_000)
        XCTAssertNil(ProcessDiskMath.rate(previous: old, current: counters(1, start: 8, read: 2_000, written: 2_000), interval: 1))
        XCTAssertNil(ProcessDiskMath.rate(previous: old, current: counters(1, read: 10, written: 2_000), interval: 1))
        XCTAssertNil(ProcessDiskMath.rate(previous: old, current: counters(1, read: 2_000, written: 2_000), interval: 0))
        XCTAssertNil(ProcessDiskMath.rate(previous: old, current: counters(2, read: 2_000, written: 2_000), interval: 1))
    }

    func testActivityKeepsOnlyProcessesThatTouchedTheDiskInBothSamples() {
        let previous: [Int32: ProcessDiskCounters] = [1: counters(1, read: 0, written: 0), 2: counters(2, read: 100, written: 100)]
        let current: [Int32: ProcessDiskCounters] = [1: counters(1, read: 4_096, written: 0), 2: counters(2, read: 100, written: 100), 3: counters(3, read: 9_999, written: 0)]
        let activity = ProcessDiskMath.activity(previous: previous, current: current, interval: 1)
        XCTAssertEqual(Set(activity.keys), [1], "Idle and newly seen processes have no rate")
        XCTAssertEqual(activity[1]?.readBytesPerSecond, 4_096)
    }

    func testTheFirstSampleOnlyPrimes() async {
        let sampler = ProcessDiskActivitySampler()
        let first = await sampler.sample()
        XCTAssertFalse(first.measured)
        XCTAssertTrue(first.rates.isEmpty)
        let second = await sampler.sample()
        XCTAssertTrue(second.measured)
        XCTAssertTrue(second.rates.values.allSatisfy { $0.totalBytesPerSecond > 0 })
    }
}
