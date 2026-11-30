import XCTest
@testable import MacPocketCore

/// The process list cannot add up to the header by itself: root processes (kernel_task, WindowServer) cannot be
/// read, and short-lived ones exit between two samples. The difference is shown as one row so the list reconciles.
final class ProcessCPUResidualTests: XCTestCase {
    private func process(_ pid: Int32, perCore: Double, sampled: Bool = true) throws -> ProcessEntry {
        try JSONDecoder().decode(ProcessEntry.self, from: Data("""
        {"canTerminate":true,"command":"/bin/p\(pid)","cpuPercent":\(perCore),"cpuSampleAvailable":\(sampled),
        "identity":{"effectiveUserID":1,"executablePath":"/bin/p\(pid)","pid":\(pid),"realUserID":1,"startMicroseconds":1,"startSeconds":1},
        "memorySampleAvailable":true,"name":"p\(pid)","parentPID":1,"pid":\(pid),"residentBytes":1,"state":"running","threadCount":1,"user":"u"}
        """.utf8))
    }

    func testTheResidualIsTheSystemTotalMinusWhatTheListShows() throws {
        // measured on a 16-core Mac under load: header 99.7 %, listed processes 1481 per-core % = 92.6 % of the Mac
        let listed = try [process(1, perCore: 1200), process(2, perCore: 281)]
        let residual = try XCTUnwrap(ProcessCPUResidual.wholeMacPercent(systemTotal: 99.7, processes: listed, logicalCPUCount: 16))
        XCTAssertEqual(residual, 99.7 - 1481.0 / 16, accuracy: 0.0001)
    }

    func testAListThatAddsUpToMoreThanTheTotalNeverShowsANegativeRow() throws {
        let listed = try [process(1, perCore: 1700)]
        XCTAssertNil(ProcessCPUResidual.wholeMacPercent(systemTotal: 99, processes: listed, logicalCPUCount: 16),
                     "rounding and window offsets can make the sum exceed the total; the row disappears instead of going negative")
    }

    func testASmallDifferenceIsNotWorthARow() throws {
        let listed = try [process(1, perCore: 800)]
        XCTAssertNil(ProcessCPUResidual.wholeMacPercent(systemTotal: 50.4, processes: listed, logicalCPUCount: 16), "0.4 points")
        XCTAssertNotNil(ProcessCPUResidual.wholeMacPercent(systemTotal: 51.2, processes: listed, logicalCPUCount: 16), "1.2 points")
    }

    func testProcessesWithoutASampleDoNotCountAsZeroCPU() throws {
        // A process without a baseline reports 0 and must not be mistaken for an idle one: with no usable
        // sample at all the list says nothing about the total, so there is no residual to show.
        let none = try [process(1, perCore: 0, sampled: false), process(2, perCore: 0, sampled: false)]
        XCTAssertNil(ProcessCPUResidual.wholeMacPercent(systemTotal: 60, processes: none, logicalCPUCount: 16))
    }

    func testMissingInputsGiveNoResidual() throws {
        XCTAssertNil(ProcessCPUResidual.wholeMacPercent(systemTotal: nil, processes: [try process(1, perCore: 50)], logicalCPUCount: 16))
        XCTAssertNil(ProcessCPUResidual.wholeMacPercent(systemTotal: 80, processes: [], logicalCPUCount: 16))
    }

    func testAZeroCoreCountDoesNotDivideByZero() throws {
        let listed = try [process(1, perCore: 40)]
        XCTAssertEqual(try XCTUnwrap(ProcessCPUResidual.wholeMacPercent(systemTotal: 90, processes: listed, logicalCPUCount: 0)), 50, accuracy: 0.0001)
    }

    func testTheRowIsOnlyForTheWholeMacScale() {
        XCTAssertTrue(ProcessCPUScale.wholeMac.showsResidualRow)
        XCTAssertFalse(ProcessCPUScale.perCore.showsResidualRow, "per-core values never add up to the header")
    }
}
