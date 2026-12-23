import Darwin
import Foundation
import os
import XCTest
@testable import MacPocketCore

/// `snapshotAccountingForCPU` against real processes: what the list shows and what is left must add up to the Mac's
/// total. The total is given, so the tests do not depend on what else the Mac does.
final class ProcessCPUAccountingTests: XCTestCase {
    private static let cores = Double(ProcessInfo.processInfo.activeProcessorCount)

    /// A clock that can be moved on, so no test has to wait for an interval.
    private final class Clock: Sendable {
        private let offset = OSAllocatedUnfairLock(initialState: UInt64(0))
        private static let ticksPerSecond: Double = {
            var info = mach_timebase_info_data_t()
            mach_timebase_info(&info)
            return 1e9 * Double(info.denom) / Double(info.numer)
        }()
        func advance(seconds: Double) { offset.withLock { $0 += UInt64(seconds * Self.ticksPerSecond) } }
        var now: UInt64 { mach_absolute_time() + offset.withLock { $0 } }
    }

    private func monitor(_ clock: Clock, times: @escaping @Sendable () -> String? = { "" }) -> ProcessMonitor {
        ProcessMonitor(maximumSampleGap: 30, clock: { clock.now }, cpuTimeReader: ProcessCPUTimeReader(run: {
            guard let output = times() else { throw BoundedProcess.Failure.timedOut }
            return .init(status: 0, output: output, errorOutput: "")
        }))
    }

    /// Uses about `seconds` of CPU time, then runs `last`.
    private static func burn(_ seconds: Double, then last: String = "") -> String {
        "while ((times)[0] < \(seconds)) { $x++ for 1..20000 } \(last)"
    }

    private func perl(_ script: String) throws -> Process {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        child.arguments = ["-e", script]
        child.standardOutput = Pipe()
        try child.run()
        addTeardownBlock { if child.isRunning { child.terminate() } }
        return child
    }

    /// Waits for a line from the child.
    private func line(from child: Process) throws -> String {
        let pipe = try XCTUnwrap(child.standardOutput as? Pipe)
        return String(decoding: pipe.fileHandleForReading.availableData, as: UTF8.self)
    }

    /// The compiler that used 800 % for three seconds was listed with 0 %.
    func testAProcessThatStartedSinceTheLastSampleShowsWhatItUsed() async throws {
        let clock = Clock(), monitor = monitor(clock)
        _ = try await monitor.snapshotAccountingForCPU(systemCPUPercent: 50)
        let child = try perl("$| = 1; " + Self.burn(0.2, then: "print 'done'; sleep 30"))
        _ = try line(from: child)
        clock.advance(seconds: 2)
        let snapshot = try await monitor.snapshotAccountingForCPU(systemCPUPercent: 100)
        let entry = try XCTUnwrap(snapshot.processes.first { $0.pid == child.processIdentifier })
        XCTAssertTrue(entry.cpuSampleAvailable)
        XCTAssertGreaterThan(entry.cpuPercent, 1)
        XCTAssertLessThan(entry.cpuPercent, 15, "0.2 s of work over an interval of more than 2 s")
    }

    func testTheFirstSampleMeasuresNothing() async throws {
        let snapshot = try await monitor(Clock()).snapshotAccountingForCPU(systemCPUPercent: 50)
        XCTAssertFalse((snapshot.processes + snapshot.otherUserProcesses).contains(where: \.cpuSampleAvailable))
        XCTAssertNil(snapshot.unattributedCPUPercent)
    }

    /// The parent only starts programs that end before the next sample: they are its CPU use.
    func testShortLivedChildrenCountForTheProcessThatStartedThem() async throws {
        let clock = Clock(), monitor = monitor(clock)
        let gate = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        addTeardownBlock { try? FileManager.default.removeItem(atPath: gate) }
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = ["-c", "while [ ! -e '\(gate)' ]; do :; done; /usr/bin/perl -e '\(Self.burn(0.3))'; echo done; read -r line"]
        // Held open: the shell waits for a line without starting another program.
        shell.standardInput = Pipe()
        shell.standardOutput = Pipe()
        try shell.run()
        addTeardownBlock { if shell.isRunning { shell.terminate() } }
        _ = try await monitor.snapshotAccountingForCPU(systemCPUPercent: 50)
        FileManager.default.createFile(atPath: gate, contents: nil)
        _ = try line(from: shell)
        clock.advance(seconds: 2)
        let snapshot = try await monitor.snapshotAccountingForCPU(systemCPUPercent: 100)
        let entry = try XCTUnwrap(snapshot.processes.first { $0.pid == shell.processIdentifier })
        let shortLived = try XCTUnwrap(entry.shortLivedCPUPercent)
        XCTAssertGreaterThan(shortLived, 1)
        XCTAssertGreaterThanOrEqual(entry.cpuPercent, shortLived, "the row's CPU includes it")
    }

    /// Rows, short-lived work and remainder are the header, whatever the load is.
    func testTheListAddsUpToTheGivenTotal() async throws {
        let clock = Clock(), monitor = monitor(clock)
        _ = try await monitor.snapshotAccountingForCPU(systemCPUPercent: 50)
        clock.advance(seconds: 2)
        let snapshot = try await monitor.snapshotAccountingForCPU(systemCPUPercent: 100)
        let listed = (snapshot.processes + snapshot.otherUserProcesses).reduce(0) { $0 + $1.cpuPercent } / Self.cores
        XCTAssertEqual(listed + (try XCTUnwrap(snapshot.unattributedCPUPercent)), 100, accuracy: 0.001)
    }

    /// Coming from the memory list, the user's own processes have values at once but the system's do not.
    func testTheFirstSampleAfterAPlainOneLeavesTheRemainderUnknown() async throws {
        let clock = Clock(), monitor = monitor(clock)
        _ = try await monitor.snapshot()
        clock.advance(seconds: 2)
        let snapshot = try await monitor.snapshotAccountingForCPU(systemCPUPercent: 100)
        XCTAssertTrue(snapshot.processes.contains(where: \.cpuSampleAvailable))
        XCTAssertNil(snapshot.unattributedCPUPercent)
    }

    /// With a total the rows already reach, a parent gets nothing on top.
    func testShortLivedWorkNeverTakesTheListPastTheTotal() async throws {
        let clock = Clock(), monitor = monitor(clock)
        let parent = try perl("$| = 1; while (1) { system($^X, '-e', '1'); print '.' }")
        _ = try line(from: parent)
        _ = try await monitor.snapshotAccountingForCPU(systemCPUPercent: 50)
        try await Task.sleep(for: .milliseconds(100))
        clock.advance(seconds: 2)
        let snapshot = try await monitor.snapshotAccountingForCPU(systemCPUPercent: 0)
        XCTAssertFalse(snapshot.processes.contains { $0.shortLivedCPUPercent != nil })
        XCTAssertEqual(snapshot.unattributedCPUPercent, 0)
    }

    /// WindowServer, fseventsd and the like: their CPU time comes from `ps`, and they stay out of reach.
    func testOtherUsersProcessesAreMeasuredFromTheirCPUTime() async throws {
        let clock = Clock()
        let output = OSAllocatedUnfairLock<String?>(initialState: "1 10:00.00\n")
        let monitor = monitor(clock) { output.withLock { $0 } }
        _ = try await monitor.snapshotAccountingForCPU(systemCPUPercent: 50)
        clock.advance(seconds: 4)
        output.withLock { $0 = "1 10:02.00\n" }
        var snapshot = try await monitor.snapshotAccountingForCPU(systemCPUPercent: 50)
        var launchd = try XCTUnwrap(snapshot.otherUserProcesses.first { $0.pid == 1 })
        XCTAssertTrue(launchd.cpuSampleAvailable)
        XCTAssertEqual(launchd.cpuPercent, 50, accuracy: 5, "2 s of work in 4 s")
        XCTAssertFalse(snapshot.otherUserProcesses.contains(where: \.canTerminate))
        let daemon = try XCTUnwrap(snapshot.otherUserProcesses.first { $0.pid > 1 })
        do {
            try await monitor.terminate(entry: daemon)
            XCTFail("another user's process must stay out of reach")
        } catch {
            XCTAssertEqual(error as? ProcessMonitorError, .processNotObserved(daemon.pid))
        }

        // `ps` fails once: no value, and the next one covers both intervals.
        clock.advance(seconds: 4)
        output.withLock { $0 = nil }
        snapshot = try await monitor.snapshotAccountingForCPU(systemCPUPercent: 50)
        launchd = try XCTUnwrap(snapshot.otherUserProcesses.first { $0.pid == 1 })
        XCTAssertFalse(launchd.cpuSampleAvailable)
        clock.advance(seconds: 4)
        output.withLock { $0 = "1 10:04.00\n" }
        snapshot = try await monitor.snapshotAccountingForCPU(systemCPUPercent: 50)
        launchd = try XCTUnwrap(snapshot.otherUserProcesses.first { $0.pid == 1 })
        XCTAssertEqual(launchd.cpuPercent, 25, accuracy: 3, "2 s of work in 8 s")
    }

    /// A refresh right after a tick repeats the values and does not run `ps` again.
    func testASampleTooSoonAfterTheLastRepeatsItWithoutRunningPS() async throws {
        let clock = Clock()
        let runs = OSAllocatedUnfairLock(initialState: 0)
        let monitor = monitor(clock) { runs.withLock { $0 += 1; return "1 10:0\($0).00\n" } }
        _ = try await monitor.snapshotAccountingForCPU(systemCPUPercent: 50)
        clock.advance(seconds: 4)
        let first = try await monitor.snapshotAccountingForCPU(systemCPUPercent: 50)
        let second = try await monitor.snapshotAccountingForCPU(systemCPUPercent: 50)
        XCTAssertEqual(runs.withLock { $0 }, 2)
        let before = try XCTUnwrap(first.otherUserProcesses.first { $0.pid == 1 })
        XCTAssertGreaterThan(before.cpuPercent, 0)
        XCTAssertEqual(second.otherUserProcesses.first { $0.pid == 1 }?.cpuPercent, before.cpuPercent)
    }

    /// The guard for forgotten processes, uninstalling and command notifications judge a process by its own work alone.
    func testThePlainSnapshotRunsNoPSAndAddsNothingToAProcess() async throws {
        let clock = Clock()
        let runs = OSAllocatedUnfairLock(initialState: 0)
        let monitor = monitor(clock) { runs.withLock { $0 += 1 }; return "" }
        let parent = try perl("$| = 1; while (1) { system($^X, '-e', '1'); print '.' }")
        _ = try line(from: parent)
        _ = try await monitor.snapshot()
        clock.advance(seconds: 2)
        let started = try perl("print 'up'; sleep 30")
        let snapshot = try await monitor.snapshot()
        XCTAssertEqual(runs.withLock { $0 }, 0)
        XCTAssertTrue(snapshot.otherUserProcesses.isEmpty)
        XCTAssertNil(snapshot.unattributedCPUPercent)
        XCTAssertFalse(snapshot.processes.contains { $0.shortLivedCPUPercent != nil })
        XCTAssertEqual(snapshot.processes.first { $0.pid == started.processIdentifier }?.cpuSampleAvailable, false,
                       "a process without a baseline still waits for its second sample")
    }
}
