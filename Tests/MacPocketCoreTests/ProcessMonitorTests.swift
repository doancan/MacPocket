import Darwin
import Foundation
import os
import XCTest
@testable import MacPocketCore

final class ProcessMonitorTests: XCTestCase, @unchecked Sendable {
    /// The kernel name stops at 31 bytes, so long names were shown cut with no ellipsis and two processes sharing
    /// the first 31 bytes looked the same.
    func testAClippedKernelNameIsReplacedByTheExecutableName() {
        let path = "/System/Library/Frameworks/Virtualization.framework/Versions/A/XPCServices/com.apple.Virtualization.VirtualMachine.xpc/Contents/MacOS/com.apple.Virtualization.VirtualMachine"
        XCTAssertEqual(ProcessMonitor.displayName(kernelName: "com.apple.Virtualization.Virtua", executablePath: path, pid: 7),
                       "com.apple.Virtualization.VirtualMachine")
        XCTAssertEqual(ProcessMonitor.displayName(kernelName: "Safari", executablePath: "/Applications/Safari.app/Contents/MacOS/Safari", pid: 7),
                       "Safari")
        // A name the process chose itself stays, even when the executable is called something else.
        XCTAssertEqual(ProcessMonitor.displayName(kernelName: "a-very-long-name-set-by-the-app1", executablePath: "/usr/bin/python3", pid: 7),
                       "a-very-long-name-set-by-the-app1")
        XCTAssertEqual(ProcessMonitor.displayName(kernelName: "", executablePath: "", pid: 7), "PID 7")
    }

    /// The Sistem scope was always empty: every process of another user (root's launchd, WindowServer, logd) failed
    /// the task and BSD reads and was only counted as unreadable. The kernel's process table still names them.
    func testOtherUsersProcessesAreListedAndCannotBeEnded() async throws {
        let snapshot = try await ProcessMonitor().snapshotAccountingForCPU(systemCPUPercent: nil)
        let launchd = try XCTUnwrap(snapshot.otherUserProcesses.first { $0.pid == 1 })
        XCTAssertEqual(launchd.name, "launchd")
        XCTAssertEqual(launchd.identity.effectiveUserID, 0)
        XCTAssertEqual(launchd.user, "root")
        XCTAssertFalse(launchd.memorySampleAvailable)
        XCTAssertFalse(launchd.cpuSampleAvailable, "one sample is no interval")
        XCTAssertFalse(launchd.canTerminate)
        XCTAssertNil(launchd.threadCount)
        XCTAssertGreaterThan(launchd.identity.startSeconds, 0, "the identity carries the start time")
        XCTAssertFalse(snapshot.processes.contains { $0.pid == 1 }, "other users' rows stay out of the own-process list")
        XCTAssertLessThan(snapshot.unreadableProcessCount, snapshot.otherUserProcesses.count,
                          "a listed process is no longer counted as unreadable")
        // The plain snapshot stays as every other reader expects it.
        let plain = try await ProcessMonitor().snapshot()
        XCTAssertTrue(plain.otherUserProcesses.isEmpty)
    }

    func testAProcessTableNameCutAtSixteenBytesIsCompletedFromThePath() {
        XCTAssertEqual(ProcessMonitor.displayName(kernelName: "com.apple.Mobile", executablePath: "/usr/libexec/com.apple.MobileSoftwareUpdate",
                                                  pid: 7, capacity: ProcessMonitor.processTableNameCapacity),
                       "com.apple.MobileSoftwareUpdate")
    }

    func testALongRunningProcessIsListedWithItsFullName() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let executable = folder.appendingPathComponent("com.example.a-process-name-longer-than-the-kernel-keeps")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/bin/sleep"), to: executable)
        let child = Process()
        child.executableURL = executable
        child.arguments = ["30"]
        try child.run()
        defer { child.terminate() }
        let snapshot = try await ProcessMonitor().snapshot()
        let entry = try XCTUnwrap(snapshot.processes.first { $0.pid == child.processIdentifier })
        XCTAssertEqual(entry.name, executable.lastPathComponent)
    }

    /// A process that replaces itself with `exec` keeps its pid and start time. The monitor kept the path it saw
    /// first, so the row named the old program and every End failed as "a different process". The new program here
    /// even has the same file name as the script that starts it, as a version manager's shim does.
    func testAProcessThatExecsIsListedAndEndedAsItsNewProgram() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let real = URL(fileURLWithPath: "/bin/sleep"), shim = folder.appendingPathComponent("sleep")
        let gate = folder.appendingPathComponent("go")
        try "#!/bin/sh\nwhile [ ! -e '\(gate.path)' ]; do /bin/sleep 0.05; done\nexec '\(real.path)' 30\n"
            .write(to: shim, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: shim.path)
        let child = Process()
        child.executableURL = shim
        try child.run()
        defer { if child.isRunning { child.terminate() } }
        let monitor = ProcessMonitor()
        let before = try await monitor.snapshot()
        let first = try XCTUnwrap(before.processes.first { $0.pid == child.processIdentifier })
        XCTAssertNotEqual(first.command, real.path, "the shim has not replaced itself yet")
        FileManager.default.createFile(atPath: gate.path, contents: nil)
        var entry: ProcessEntry?
        for _ in 0..<100 {
            entry = try await monitor.snapshot().processes.first { $0.pid == child.processIdentifier }
            if entry?.command == real.path { break }
            try await Task.sleep(for: .milliseconds(30))
        }
        let replaced = try XCTUnwrap(entry)
        XCTAssertEqual(replaced.command, real.path)
        try await monitor.terminate(entry: replaced)
    }

    /// The Window Switcher skips Accessibility reads for a paused (SIGSTOP) app, which can never answer them.
    func testAStoppedProcessIsReportedStoppedUntilItContinues() async throws {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sleep")
        child.arguments = ["30"]
        try child.run()
        let pid = child.processIdentifier
        defer { kill(pid, SIGCONT); child.terminate(); child.waitUntilExit() }
        XCTAssertFalse(ProcessMonitor.isStopped(pid: pid))
        XCTAssertEqual(kill(pid, SIGSTOP), 0)
        try await waitUntil { ProcessMonitor.isStopped(pid: pid) }
        XCTAssertEqual(kill(pid, SIGCONT), 0)
        try await waitUntil { !ProcessMonitor.isStopped(pid: pid) }
        child.terminate()
        child.waitUntilExit()
        XCTAssertFalse(ProcessMonitor.isStopped(pid: pid), "A process that is gone is not stopped")
    }

    private func waitUntil(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0..<100 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(condition(), file: file, line: line)
    }

    /// The list showed RSS, which leaves out compressed and swapped pages and so disagrees with the memory macOS
    /// charges to the process (`phys_footprint`, what the Memory card follows).
    func testTheListShowsThePhysicalFootprint() async throws {
        let block = UnsafeMutableRawPointer.allocate(byteCount: 64 << 20, alignment: 16)
        defer { block.deallocate() }
        memset(block, 1, 64 << 20)
        let snapshot = try await ProcessMonitor().snapshot()
        let entry = try XCTUnwrap(snapshot.processes.first { $0.pid == getpid() })
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        XCTAssertEqual(result, KERN_SUCCESS)
        XCTAssertNotNil(entry.footprintBytes)
        XCTAssertFalse(entry.memoryIsResidentSize)
        let expected = Double(info.phys_footprint)
        XCTAssertEqual(Double(entry.memoryBytes), expected, accuracy: expected * 0.1)
    }

    func testARowWithoutAFootprintFallsBackToTheResidentSizeAndSaysSo() {
        let identity = ProcessIdentity(pid: 42, startSeconds: 1, startMicroseconds: 0, effectiveUserID: 501, realUserID: 501,
                                       executablePath: "/bin/sleep")
        let entry = ProcessEntry(pid: 42, name: "sleep", user: "me", state: "running", cpuPercent: 0, cpuSampleAvailable: true,
                                 residentBytes: 1_000, memorySampleAvailable: true, threadCount: 1, parentPID: 1,
                                 command: "/bin/sleep", identity: identity, canTerminate: true)
        XCTAssertEqual(entry.memoryBytes, 1_000)
        XCTAssertTrue(entry.memoryIsResidentSize)
    }

    func testCPUSamplingUsesIntervalsAndPermitsMultipleCores() {
        XCTAssertEqual(ProcessMonitor.cpuPercentage(
            previousCounter: 100, currentCounter: 600,
            previousClock: 1000, currentClock: 1250
        ), 200)
        XCTAssertNil(ProcessMonitor.cpuPercentage(
            previousCounter: 100, currentCounter: 99,
            previousClock: 1000, currentClock: 1250
        ))
        XCTAssertNil(ProcessMonitor.cpuPercentage(
            previousCounter: 100, currentCounter: 110,
            previousClock: 1000, currentClock: 1000
        ))
    }

    // Processes are only sampled while the Task Manager or the menu popover is open. The first sample after
    // a closed gap divided the CPU used over the whole gap by the whole gap, so a busy minute read as ~0 %.
    func testASampleAfterALongGapHasNoBaseline() {
        let identity = mach_timebase_info_data_t(numer: 1, denom: 1) // one tick is one nanosecond
        let second: UInt64 = 1_000_000_000
        XCTAssertFalse(ProcessMonitor.isStale(previousClock: 0, currentClock: 2 * second, maximumSeconds: 30, timebase: identity))
        XCTAssertFalse(ProcessMonitor.isStale(previousClock: 0, currentClock: 30 * second, maximumSeconds: 30, timebase: identity),
                       "exactly the limit is still a usable interval")
        XCTAssertTrue(ProcessMonitor.isStale(previousClock: 0, currentClock: 31 * second, maximumSeconds: 30, timebase: identity))
    }

    func testStalenessUsesTheMachTimebaseOfAppleSilicon() {
        // Apple Silicon: 125/3 ns per tick, so 24 million ticks are one second.
        let appleSilicon = mach_timebase_info_data_t(numer: 125, denom: 3)
        XCTAssertFalse(ProcessMonitor.isStale(previousClock: 0, currentClock: 24_000_000 * 29, maximumSeconds: 30, timebase: appleSilicon))
        XCTAssertTrue(ProcessMonitor.isStale(previousClock: 0, currentClock: 24_000_000 * 31, maximumSeconds: 30, timebase: appleSilicon))
    }

    func testAClockThatWentBackwardsIsNotStaleItIsNotMeasurable() {
        let identity = mach_timebase_info_data_t(numer: 1, denom: 1)
        XCTAssertFalse(ProcessMonitor.isStale(previousClock: 100, currentClock: 50, maximumSeconds: 30, timebase: identity))
    }

    /// The monitor's Mach clock, moved by the test instead of by waiting.
    private final class TickClock: Sendable {
        private let ticks = OSAllocatedUnfairLock(initialState: mach_absolute_time())
        private let ticksPerSecond: Double = {
            var timebase = mach_timebase_info_data_t()
            mach_timebase_info(&timebase)
            return 1_000_000_000 * Double(timebase.denom) / Double(timebase.numer)
        }()

        var read: @Sendable () -> UInt64 { { [ticks] in ticks.withLock { $0 } } }
        func advance(seconds: Double) { ticks.withLock { $0 += UInt64(seconds * ticksPerSecond) } }
    }

    func testAnOldBaselineIsNotUsedByTheMonitor() async throws {
        let clock = TickClock()
        let monitor = ProcessMonitor(maximumSampleGap: 30, clock: clock.read)
        _ = try await monitor.snapshot()
        clock.advance(seconds: 31)
        let late = try await monitor.snapshot()
        let own = try XCTUnwrap(late.processes.first { $0.pid == getpid() })
        XCTAssertFalse(own.cpuSampleAvailable, "the gap was longer than the limit, so there is no usable baseline")
    }

    func testAFreshBaselineStillMeasures() async throws {
        let clock = TickClock()
        let monitor = ProcessMonitor(maximumSampleGap: 30, clock: clock.read)
        _ = try await monitor.snapshot()
        clock.advance(seconds: SampleInterval.minimum)
        let second = try await monitor.snapshot()
        let own = try XCTUnwrap(second.processes.first { $0.pid == getpid() })
        XCTAssertTrue(own.cpuSampleAvailable, "exactly the minimum interval is long enough to measure")
    }

    // A refresh right after a tick (the pending retry, Refresh Now) divided a few milliseconds of CPU time by a
    // few milliseconds of clock, so busy processes jumped to absurd percentages.
    func testASampleSoonerThanTheMinimumIntervalRepeatsTheLastPercentage() async throws {
        let clock = TickClock()
        let monitor = ProcessMonitor(maximumSampleGap: 30, clock: clock.read)
        _ = try await monitor.snapshot()
        clock.advance(seconds: 1)
        let measuredSnapshot = try await monitor.snapshot()
        let measured = try XCTUnwrap(measuredSnapshot.processes.first { $0.pid == getpid() })
        XCTAssertTrue(measured.cpuSampleAvailable)
        clock.advance(seconds: 0.01)
        let soonSnapshot = try await monitor.snapshot()
        let soon = try XCTUnwrap(soonSnapshot.processes.first { $0.pid == getpid() })
        XCTAssertTrue(soon.cpuSampleAvailable)
        XCTAssertEqual(soon.cpuPercent, measured.cpuPercent, "a read inside the minimum interval repeats the last rate")
        XCTAssertTrue(soon.memorySampleAvailable, "the rest of the row is read fresh")
    }

    func testTheBaselineKeptThroughAnEarlyReadMeasuresTheNextFullInterval() {
        let identity = mach_timebase_info_data_t(numer: 1, denom: 1)
        let second: UInt64 = 1_000_000_000
        XCTAssertTrue(ProcessMonitor.isTooSoon(previousClock: 0, currentClock: second / 100, timebase: identity))
        XCTAssertFalse(ProcessMonitor.isTooSoon(previousClock: 0, currentClock: second / 2, timebase: identity),
                       "exactly the minimum interval is measured")
        XCTAssertFalse(ProcessMonitor.isTooSoon(previousClock: 0, currentClock: 2 * second, timebase: identity))
        XCTAssertFalse(ProcessMonitor.isTooSoon(previousClock: 100, currentClock: 50, timebase: identity),
                       "a clock that went back starts over rather than waiting")
    }

    func testFirstSnapshotMarksCPUUnavailableAndSecondMeasures() async throws {
        let clock = TickClock()
        let monitor = ProcessMonitor(maximumSampleGap: 30, clock: clock.read)
        let first = try await monitor.snapshot()
        let own = try XCTUnwrap(first.processes.first { $0.pid == getpid() })
        XCTAssertFalse(own.cpuSampleAvailable)
        XCTAssertTrue(own.memorySampleAvailable)
        XCTAssertGreaterThan(own.residentBytes, 0)
        XCTAssertFalse(own.canTerminate)
        XCTAssertEqual(own.identity.effectiveUserID, getuid())
        XCTAssertFalse(own.command.isEmpty)
        clock.advance(seconds: 1)
        let second = try await monitor.snapshot()
        let measured = try XCTUnwrap(second.processes.first { $0.pid == getpid() })
        XCTAssertTrue(measured.cpuSampleAvailable)
        XCTAssertGreaterThanOrEqual(measured.cpuPercent, 0)
        XCTAssertEqual(own.identity, measured.identity)
    }

    func testProtectedPIDsAreRejectedBeforeAnySignal() async throws {
        let monitor = ProcessMonitor()
        for pid: Int32 in [-1, 0, 1, getpid(), getppid()] {
            do {
                try await monitor.terminate(pid: pid)
                XCTFail("Protected PID \(pid) was accepted")
            } catch let error as ProcessMonitorError {
                XCTAssertEqual(error, .protectedProcess(pid))
            }
        }
    }

    func testTerminationRequiresAnObservedProcess() async throws {
        let child = try startSleep()
        defer { cleanUp(child) }
        do {
            try await ProcessMonitor().terminate(pid: child.processIdentifier)
            XCTFail("Unobserved PID was accepted")
        } catch let error as ProcessMonitorError {
            XCTAssertEqual(error, .processNotObserved(child.processIdentifier))
        }
        XCTAssertTrue(try child.isRunning)
    }

    func testGracefulTerminationOnlyOfOwnedFixture() async throws {
        let child = try startSleep()
        defer { cleanUp(child) }
        let monitor = ProcessMonitor()
        let snapshot = try await monitor.snapshot()
        let entry = try XCTUnwrap(snapshot.processes.first { $0.pid == child.processIdentifier })
        XCTAssertTrue(entry.canTerminate)
        try await monitor.terminate(entry: entry)
        let status = try await waitForExit(child)
        XCTAssertEqual(status & 0x7f, SIGTERM)
    }

    func testForceTerminationOnlyOfOwnedFixture() async throws {
        let child = try startSleep()
        defer { cleanUp(child) }
        let monitor = ProcessMonitor()
        _ = try await monitor.snapshot()
        try await monitor.terminate(pid: child.processIdentifier, force: true)
        let status = try await waitForExit(child)
        XCTAssertEqual(status & 0x7f, SIGKILL)
    }

    func testAnApplicationIsAskedToQuitAndOtherProcessesGetSignals() {
        XCTAssertEqual(ProcessTerminationRoute.choose(force: false, isApplication: true), .quitRequest)
        XCTAssertEqual(ProcessTerminationRoute.choose(force: false, isApplication: false), .signal(SIGTERM))
        XCTAssertEqual(ProcessTerminationRoute.choose(force: true, isApplication: true), .signal(SIGKILL), "force never waits for the app")
        XCTAssertEqual(ProcessTerminationRoute.choose(force: true, isApplication: false), .signal(SIGKILL))
    }

    // An application asked to quit can show its own "Save?" sheet; a signal would end it with the document unsaved.
    func testQuitRequestGoesToTheApplicationAndSendsNoSignal() async throws {
        let child = try startSleep()
        defer { cleanUp(child) }
        let monitor = ProcessMonitor()
        let snapshot = try await monitor.snapshot()
        let entry = try XCTUnwrap(snapshot.processes.first { $0.pid == child.processIdentifier })
        let asked = QuitRecorder()
        try await monitor.requestQuit(entry: entry) { pid in await asked.record(pid) }
        let pids = await asked.pids
        XCTAssertEqual(pids, [child.processIdentifier])
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(try child.isRunning, "no signal was sent")
    }

    func testQuitRequestChecksTheIdentityFirst() async throws {
        let child = try startSleep()
        defer { cleanUp(child) }
        let monitor = ProcessMonitor()
        let asked = QuitRecorder()
        do {
            let unobserved = ProcessMonitor()
            let snapshot = try await monitor.snapshot()
            let entry = try XCTUnwrap(snapshot.processes.first { $0.pid == child.processIdentifier })
            try await unobserved.requestQuit(entry: entry) { pid in await asked.record(pid) }
            XCTFail("An unobserved process was asked to quit")
        } catch let error as ProcessMonitorError {
            XCTAssertEqual(error, .processNotObserved(child.processIdentifier))
        }
        let pids = await asked.pids
        XCTAssertEqual(pids, [])
    }

    func testARefusedQuitRequestIsReported() async throws {
        let child = try startSleep()
        defer { cleanUp(child) }
        let monitor = ProcessMonitor()
        let snapshot = try await monitor.snapshot()
        let entry = try XCTUnwrap(snapshot.processes.first { $0.pid == child.processIdentifier })
        do {
            try await monitor.requestQuit(entry: entry) { _ in false }
            XCTFail("A refused request was reported as sent")
        } catch let error as ProcessMonitorError {
            XCTAssertEqual(error, .quitRequestFailed(child.processIdentifier))
        }
    }

    private actor QuitRecorder {
        private(set) var pids: [Int32] = []
        func record(_ pid: Int32) -> Bool { pids.append(pid); return true }
    }

    func testStaleSelectionIdentityIsRejected() async throws {
        let child = try startSleep()
        defer { cleanUp(child) }
        let monitor = ProcessMonitor()
        let snapshot = try await monitor.snapshot()
        let entry = try XCTUnwrap(snapshot.processes.first { $0.pid == child.processIdentifier })
        let wrongIdentity = ProcessIdentity(
            pid: entry.pid, startSeconds: entry.identity.startSeconds + 1,
            startMicroseconds: entry.identity.startMicroseconds,
            effectiveUserID: entry.identity.effectiveUserID,
            realUserID: entry.identity.realUserID,
            executablePath: entry.identity.executablePath
        )
        let stale = ProcessEntry(
            pid: entry.pid, name: entry.name, user: entry.user, state: entry.state,
            cpuPercent: entry.cpuPercent, cpuSampleAvailable: entry.cpuSampleAvailable,
            residentBytes: entry.residentBytes, memorySampleAvailable: entry.memorySampleAvailable,
            threadCount: entry.threadCount, parentPID: entry.parentPID, command: entry.command,
            identity: wrongIdentity, canTerminate: entry.canTerminate
        )
        do {
            try await monitor.terminate(entry: stale)
            XCTFail("Stale selection was accepted")
        } catch let error as ProcessMonitorError {
            XCTAssertEqual(error, .identityChanged(entry.pid))
        }
        XCTAssertTrue(try child.isRunning)
    }

    private func startSleep() throws -> OwnedSleep {
        try OwnedSleep()
    }

    private func waitForExit(_ process: OwnedSleep) async throws -> Int32 {
        for _ in 0..<100 {
            if let status = try process.pollExit() { return status }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw FixtureError.exitDeadline
    }

    private func cleanUp(_ process: OwnedSleep) {
        do {
            try process.cleanUp()
        } catch {
            XCTFail("Owned fixture cleanup failed: \(error)")
        }
    }

    private enum FixtureError: Error {
        case exitDeadline
        case cleanupDeadline
    }

    /// Foundation's Process.waitUntilExit can enter an unbounded run-loop wait
    /// from an XCTest cooperative executor. This fixture instead owns spawning
    /// and reaping itself; every waitpid call is nonblocking and deadline bound.
    private final class OwnedSleep: @unchecked Sendable {
        let processIdentifier: Int32
        private var exitStatus: Int32?
        private let lock = NSLock()

        init() throws {
            var pid: pid_t = 0
            var attributes: posix_spawnattr_t?
            let initialization = posix_spawnattr_init(&attributes)
            guard initialization == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: initialization) ?? .EIO)
            }
            defer { posix_spawnattr_destroy(&attributes) }
            // A test runner can block or ignore SIGTERM. Establish the fixture's
            // own signal contract instead of inheriting runner-specific state.
            var defaults = sigset_t()
            var mask = sigset_t()
            sigemptyset(&defaults)
            sigemptyset(&mask)
            for signal in [SIGTERM, SIGINT, SIGHUP, SIGQUIT] { sigaddset(&defaults, signal) }
            for result in [
                posix_spawnattr_setsigdefault(&attributes, &defaults),
                posix_spawnattr_setsigmask(&attributes, &mask),
                posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK)),
            ] where result != 0 {
                throw POSIXError(POSIXErrorCode(rawValue: result) ?? .EIO)
            }
            let executable = strdup("/bin/sleep")!
            let duration = strdup("30")!
            defer {
                free(executable)
                free(duration)
            }
            var arguments: [UnsafeMutablePointer<CChar>?] = [executable, duration, nil]
            var environment: [UnsafeMutablePointer<CChar>?] = [nil]
            let result = arguments.withUnsafeMutableBufferPointer { argv in
                environment.withUnsafeMutableBufferPointer { envp in
                    posix_spawn(&pid, "/bin/sleep", nil, &attributes, argv.baseAddress!, envp.baseAddress!)
                }
            }
            guard result == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: result) ?? .EIO)
            }
            processIdentifier = pid
        }

        var isRunning: Bool {
            get throws { try pollExit() == nil }
        }

        func pollExit() throws -> Int32? {
            try lock.withLock {
                if let exitStatus { return exitStatus }
                var status: Int32 = 0
                let result = waitpid(processIdentifier, &status, WNOHANG)
                if result == processIdentifier {
                    exitStatus = status
                    return status
                }
                if result == 0 || (result == -1 && errno == EINTR) { return nil }
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .ECHILD)
            }
        }

        func cleanUp() throws {
            guard try pollExit() == nil else { return }
            // No other reaper owns this child. Until waitpid observes and reaps
            // exit, the PID remains reserved even if the child exits meanwhile.
            if kill(processIdentifier, SIGKILL) != 0 && errno != ESRCH {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            let start = DispatchTime.now().uptimeNanoseconds
            repeat {
                if try pollExit() != nil { return }
                usleep(1_000)
            } while DispatchTime.now().uptimeNanoseconds - start < 1_000_000_000
            throw FixtureError.cleanupDeadline
        }
    }
}

final class ProcessKindTests: XCTestCase {
    private func entry(uid: UInt32) -> ProcessEntry {
        let identity = ProcessIdentity(pid: 42, startSeconds: 1, startMicroseconds: 0, effectiveUserID: uid, realUserID: uid,
                                       executablePath: "/bin/sleep")
        return ProcessEntry(pid: 42, name: "sleep", user: "u", state: "running", cpuPercent: 0, cpuSampleAvailable: false,
                            residentBytes: 0, memorySampleAvailable: false, threadCount: nil, parentPID: 1,
                            command: "/bin/sleep", identity: identity, canTerminate: false)
    }

    func testTheKindFollowsTheOwnerAndWhetherTheProcessIsAnApplication() {
        XCTAssertEqual(ProcessKind.of(entry(uid: 501), isApplication: true, userID: 501), .application)
        XCTAssertEqual(ProcessKind.of(entry(uid: 501), isApplication: false, userID: 501), .background)
        XCTAssertEqual(ProcessKind.of(entry(uid: 0), isApplication: false, userID: 501), .system)
        XCTAssertEqual(ProcessKind.of(entry(uid: 0), isApplication: true, userID: 501), .system)
    }
}
