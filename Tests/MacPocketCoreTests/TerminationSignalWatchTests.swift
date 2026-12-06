import XCTest
@testable import MacPocketCore

/// SIGUSR2 stands in for SIGTERM: its default action also ends a process, and nothing else in the test run uses it.
@MainActor
final class TerminationSignalWatchTests: XCTestCase {
    func testTheHandlerRunsInsteadOfTheDefaultAction() async {
        let received = expectation(description: "handler ran")
        let watch = TerminationSignalWatch(signals: [SIGUSR2]) { number in
            XCTAssertEqual(number, SIGUSR2)
            received.fulfill()
        }
        defer { watch.cancel() }
        kill(getpid(), SIGUSR2)
        await fulfillment(of: [received], timeout: 5)
    }

    func testProgramsStartedMeanwhileStillStopOnTheSignal() throws {
        // An ignored signal stays ignored across exec. Foundation's Process resets signals for its child, but a
        // plain posix_spawn (or anything else that starts a program) does not, and a tool that ignores SIGTERM
        // runs on until BoundedProcess's SIGKILL.
        let watch = TerminationSignalWatch(signals: [SIGUSR2]) { _ in }
        defer { watch.cancel() }
        var pid: pid_t = 0
        let arguments: [UnsafeMutablePointer<CChar>?] = [strdup("/bin/sleep"), strdup("30"), nil]
        defer { arguments.forEach { free($0) } }
        XCTAssertEqual(posix_spawn(&pid, "/bin/sleep", nil, nil, arguments, environ), 0)
        defer { if kill(pid, SIGKILL) == 0 { waitpid(pid, nil, 0) } }
        Thread.sleep(forTimeInterval: 0.1)
        kill(pid, SIGUSR2)
        var status: Int32 = 0
        let deadline = Date().addingTimeInterval(5)
        var reaped: pid_t = 0
        while reaped == 0, Date() < deadline {
            reaped = waitpid(pid, &status, WNOHANG)
            if reaped == 0 { Thread.sleep(forTimeInterval: 0.05) }
        }
        XCTAssertEqual(reaped, pid, "the child ended on the signal")
        XCTAssertEqual(status & 0x7f, SIGUSR2, "killed by SIGUSR2, not still running")
    }

    func testCancelGivesTheSignalItsDefaultActionBack() {
        let watch = TerminationSignalWatch(signals: [SIGUSR2]) { _ in }
        XCTAssertTrue(watch.isActive)
        watch.cancel()
        XCTAssertFalse(watch.isActive)
        var action = sigaction()
        sigaction(SIGUSR2, nil, &action)
        XCTAssertEqual(unsafeBitCast(action.__sigaction_u.__sa_handler, to: Int.self), unsafeBitCast(SIG_DFL, to: Int.self))
    }
}
