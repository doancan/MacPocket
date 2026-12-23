import os
import XCTest
@testable import MacPocketCore

/// CPU time of other users' processes comes from `/bin/ps`, whose text is parsed strictly: a line that is not
/// exactly a PID and a time is left out instead of guessed.
final class ProcessCPUTimeReaderTests: XCTestCase {
    func testTimesInEveryFormAreSeconds() throws {
        XCTAssertEqual(try XCTUnwrap(ProcessCPUTime.seconds("0:00.07")), 0.07, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(ProcessCPUTime.seconds("405:07.39")), 24_307.39, accuracy: 0.0001, "macOS writes minutes past 59")
        XCTAssertEqual(try XCTUnwrap(ProcessCPUTime.seconds("1:02:03.50")), 3_723.5, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(ProcessCPUTime.seconds("2-01:02:03")), 176_523, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(ProcessCPUTime.seconds("0:01,25")), 1.25, accuracy: 0.0001, "a decimal comma")
    }

    func testAnythingElseIsRefused() {
        for text in ["", "-", "12", "1.5", "0:60.00", "0:-1.00", "1:60:00", "1-24:00:00", "1-02:03", "a:01.00", "0:01.", "0:01.x",
                     "0:+1.00", "::", "1:2:3:4", "0:01.00.00", "٣:٠١.٠٠", "99999999999999999999:00.00"] {
            XCTAssertNil(ProcessCPUTime.seconds(text), text)
        }
    }

    func testOutputKeepsOnlyWellFormedLines() {
        let output = "    1  213:59.65\n  410 0:01.50  \n\njunk\n 411 - \n412 0:01.00 extra\n-5 0:01.00\n  0 0:09.00\n"
        XCTAssertEqual(ProcessCPUTime.parse(output), [1: 12_839.65, 410: 1.5])
    }

    func testThisMacAnswersWithoutAPassword() async throws {
        let times = await ProcessCPUTimeReader().read()
        let launchd = try XCTUnwrap(times?[1], "launchd belongs to root")
        XCTAssertGreaterThan(launchd, 0)
    }

    func testTwoReadersAtOnceShareOneRun() async {
        let runs = OSAllocatedUnfairLock(initialState: 0)
        let reader = ProcessCPUTimeReader(run: {
            runs.withLock { $0 += 1 }
            try await Task.sleep(for: .milliseconds(80))
            return .init(status: 0, output: "1 0:01.00\n", errorOutput: "")
        })
        async let first = reader.read()
        async let second = reader.read()
        let results = await [first, second]
        XCTAssertEqual(results, [[1: 1], [1: 1]])
        XCTAssertEqual(runs.withLock { $0 }, 1)
        _ = await reader.read()
        XCTAssertEqual(runs.withLock { $0 }, 2, "a later read runs again")
    }

    func testAFailedRunGivesNothing() async {
        let failed = await ProcessCPUTimeReader(run: { .init(status: 1, output: "1 0:01.00\n", errorOutput: "") }).read()
        XCTAssertNil(failed)
        let timedOut = await ProcessCPUTimeReader(run: { throw BoundedProcess.Failure.timedOut }).read()
        XCTAssertNil(timedOut)
    }
}
