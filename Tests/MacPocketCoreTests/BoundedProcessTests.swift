import XCTest
@testable import MacPocketCore

final class BoundedProcessTests: XCTestCase {
    func testCollectsOutputAndStatus() async throws {
        let ok = try await BoundedProcess.run("/bin/zsh", ["-c", "printf 'Merhaba İstanbul'; printf hata >&2"], timeout: 5)
        XCTAssertEqual(ok.status, 0)
        XCTAssertEqual(ok.output, "Merhaba İstanbul")
        XCTAssertEqual(ok.errorOutput, "hata")
        let failed = try await BoundedProcess.run("/bin/zsh", ["-c", "exit 7"], timeout: 5)
        XCTAssertEqual(failed.status, 7)
    }

    func testLargeOutputDoesNotDeadlock() async throws {
        // 1 MB is far beyond a pipe buffer; without draining while running this would hang until the timeout.
        let result = try await BoundedProcess.run("/bin/zsh", ["-c", "head -c 1048576 /dev/zero | tr '\\\\0' a"], timeout: 10)
        XCTAssertEqual(result.output.count, 1_048_576)
    }

    func testTimeoutKillsACommandThatIgnoresSIGTERM() async throws {
        let start = Date()
        do {
            _ = try await BoundedProcess.run("/bin/zsh", ["-c", "trap '' TERM; sleep 30"], timeout: 0.5)
            XCTFail("expected a timeout")
        } catch {
            XCTAssertEqual(error as? BoundedProcess.Failure, .timedOut)
        }
        XCTAssertLessThan(Date().timeIntervalSince(start), 0.5 + BoundedProcess.killGrace + 2, "escalated to SIGKILL")
    }

    /// After a Mac stood still for a moment, the time limit can pass before the reading thread gets its turn. What the
    /// tool wrote is in the pipe by then and still belongs to the result, also while a leftover child holds it open.
    func testOutputTheReadingThreadHadNoTimeForIsKept() async throws {
        let pipe = Pipe(), stalled = DispatchQueue(label: "stalled")
        stalled.suspend()
        let reader = PipeReader(pipe.fileHandleForReading, queue: stalled)
        // As much as a pipe holds, in one write that doesn't wait for a reader.
        let written = Data((0..<60_000).map { UInt8(truncatingIfNeeded: $0) })
        try pipe.fileHandleForWriting.write(contentsOf: written)
        let collected = await reader.collect(limit: 0)
        XCTAssertEqual(collected, written)
        stalled.resume()
        try pipe.fileHandleForWriting.close()
        stalled.sync {}
    }

    /// Every run parks two reader tasks until its process exits. With more runs than CPU cores, blocking those
    /// reads (or the kill grace) on the cooperative pool starves the watchdogs that would end the processes.
    func testManyConcurrentTimeoutsDoNotStarveTheThreadPool() async throws {
        let count = ProcessInfo.processInfo.activeProcessorCount * 2 + 2
        let start = Date()
        let allTimedOut = await withTaskGroup(of: Bool.self) { group in
            for _ in 0..<count {
                group.addTask {
                    do {
                        _ = try await BoundedProcess.run("/bin/sleep", ["5"], timeout: 0.3)
                        return false
                    } catch {
                        return (error as? BoundedProcess.Failure) == .timedOut
                    }
                }
            }
            var all = true
            for await timedOut in group { all = all && timedOut }
            return all
        }
        XCTAssertTrue(allTimedOut)
        XCTAssertLessThan(Date().timeIntervalSince(start), 3, "\(count) concurrent timeouts must finish promptly")
    }

    /// On a busy machine the task waiting for a tool can resume long after the tool exited, past its time limit,
    /// and the watchdog wakes then too. A tool that exited in time is a result, not a timeout.
    func testAToolThatExitedInTimeIsNotATimeoutWhenTheCallerResumesLate() async throws {
        let run = Task { try await BoundedProcess.run("/bin/zsh", ["-c", "sleep 0.5; echo ok"], timeout: 2) }
        try await Task.sleep(for: .milliseconds(100))
        // Every cooperative thread busy well past the limit, the way long synchronous work in other tasks keeps it.
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<ProcessInfo.processInfo.activeProcessorCount {
                group.addTask { usleep(3_000_000) }
            }
        }
        let result = try await run.value
        XCTAssertEqual(result.output, "ok\n")
    }

    func testCancellationIsReportedAsCancellationNotTimeout() async throws {
        let task = Task { try await BoundedProcess.run("/bin/zsh", ["-c", "sleep 30"], timeout: 60) }
        try await Task.sleep(for: .milliseconds(300))
        task.cancel()
        let start = Date()
        switch await task.result {
        case .success: XCTFail("expected cancellation")
        case let .failure(error): XCTAssertEqual(error as? BoundedProcess.Failure, .cancelled)
        }
        XCTAssertLessThan(Date().timeIntervalSince(start), 3)
    }

    /// A background child inherits the pipe, so EOF only comes when it exits; the caller must not wait for it.
    func testALeftoverChildHoldingThePipeDoesNotBlockTheResult() async throws {
        let start = Date()
        let result = try await BoundedProcess.run("/bin/zsh", ["-c", "sleep 8 & echo done"], timeout: 10)
        XCTAssertEqual(result.output, "done\n")
        XCTAssertLessThan(Date().timeIntervalSince(start), 4, "returned without waiting for the background child")
    }
}
