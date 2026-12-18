import XCTest
@testable import MacPocketCore

final class OwnProcessUsageTests: XCTestCase {
    func testTheAverageIsProcessorTimeOverTimeRunning() throws {
        let usage = OwnProcessUsage(footprintBytes: 1, cpuSeconds: 36, runningSeconds: 3_600)
        XCTAssertEqual(try XCTUnwrap(usage.averageCPUPercent), 1, accuracy: 0.000_1)
        XCTAssertNil(OwnProcessUsage(footprintBytes: 1, cpuSeconds: 1, runningSeconds: 2).averageCPUPercent,
                     "a few seconds after launch the start-up work would read as a lasting cost")
    }

    func testThisProcessReadsAsItself() throws {
        let usage = try XCTUnwrap(OwnProcessUsage.current())
        XCTAssertGreaterThan(usage.footprintBytes, 1_000_000)
        XCTAssertGreaterThan(usage.cpuSeconds, 0)
        XCTAssertGreaterThan(usage.runningSeconds, 0)
        XCTAssertLessThan(usage.runningSeconds, 86_400, "measured from this process's start, not the epoch")
    }
}
