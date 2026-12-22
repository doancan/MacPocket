import XCTest
@testable import MacPocketCore
@testable import MacPocketProcesses

@MainActor
final class ProcessExitObserverTests: XCTestCase {
    private func start(_ seconds: String = "60") throws -> (Process, ProcessIdentity) {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sleep")
        child.arguments = [seconds]
        try child.run()
        let started = try XCTUnwrap(ProcessMonitor.startTime(of: child.processIdentifier))
        let identity = ProcessIdentity(pid: child.processIdentifier, startSeconds: started.seconds, startMicroseconds: started.microseconds,
                                       effectiveUserID: getuid(), realUserID: getuid(), executablePath: "/bin/sleep")
        return (child, identity)
    }

    func testTheCallbackRunsOnceWhenTheProcessEnds() throws {
        let (child, identity) = try start()
        defer { child.terminate() }
        let observer = ProcessExitObserver()
        let exited = expectation(description: "exit observed")
        XCTAssertTrue(observer.observe(identity) { exited.fulfill() })
        XCTAssertTrue(observer.isObserving(identity))
        child.terminate()
        wait(for: [exited], timeout: 10)
        XCTAssertFalse(observer.isObserving(identity))
    }

    func testAProcessThatAlreadyEndedIsRefused() throws {
        let (child, identity) = try start("0")
        child.waitUntilExit()
        let observer = ProcessExitObserver()
        XCTAssertFalse(observer.observe(identity) { XCTFail("nothing to wait for") })
        XCTAssertFalse(observer.isObserving(identity))
    }

    func testAPidThatChangedHandsIsRefused() throws {
        let (child, identity) = try start()
        defer { child.terminate() }
        let reused = ProcessIdentity(pid: identity.pid, startSeconds: identity.startSeconds, startMicroseconds: identity.startMicroseconds &+ 1,
                                     effectiveUserID: identity.effectiveUserID, realUserID: identity.realUserID, executablePath: identity.executablePath)
        let observer = ProcessExitObserver()
        XCTAssertFalse(observer.observe(reused) { XCTFail("another process owns this PID now") })
        XCTAssertFalse(observer.isObserving(reused))
    }

    func testCancelStopsObserving() throws {
        let (child, identity) = try start()
        defer { child.terminate() }
        let observer = ProcessExitObserver()
        XCTAssertTrue(observer.observe(identity) { XCTFail("cancelled") })
        observer.cancel(identity)
        XCTAssertFalse(observer.isObserving(identity))
    }
}
