import MacPocketTestSupport
import XCTest
@testable import MacPocketCore
@testable import MacPocketApp
@testable import MacPocketProcesses

/// A process-exit source the test fires by hand.
@MainActor
private final class FakeExitObserver: ProcessExitObserving {
    var running = true
    /// Flips `running` off while arming, as a process that ends between the check and the watch does.
    var endsWhileArming = false
    private(set) var handlers: [ProcessIdentity: @MainActor () -> Void] = [:]

    func isRunning(_ identity: ProcessIdentity) -> Bool { running }
    func isObserving(_ identity: ProcessIdentity) -> Bool { handlers[identity] != nil }
    func observe(_ identity: ProcessIdentity, onExit: @escaping @MainActor () -> Void) -> Bool {
        if endsWhileArming { running = false }
        guard running else { return false }
        handlers[identity] = onExit
        return true
    }
    func cancel(_ identity: ProcessIdentity) { handlers[identity] = nil }
    func fire(_ identity: ProcessIdentity) { handlers.removeValue(forKey: identity)?() }
}

@MainActor final class KeepAwakeUntilExitTests: XCTestCase {
    private var store: TemporaryDefaults!
    private var preferences: UserDefaults { store.defaults }

    override func setUp() async throws { store = try TemporaryDefaults() }
    override func tearDown() async throws { try store.remove() }

    private func entry(pid: Int32, name: String) -> ProcessEntry {
        let identity = ProcessIdentity(pid: pid, startSeconds: 100, startMicroseconds: 5, effectiveUserID: getuid(), realUserID: getuid(),
                                       executablePath: "/usr/bin/\(name)")
        return ProcessEntry(pid: pid, name: name, user: "me", state: "running", cpuPercent: 0, cpuSampleAvailable: false,
                            residentBytes: 0, memorySampleAvailable: false, threadCount: nil, parentPID: 1,
                            command: "/usr/bin/\(name)", identity: identity, canTerminate: true)
    }

    private func makeModel(_ controller: RecordingSleepController, _ observer: FakeExitObserver) -> PocketModel {
        PocketModel(sleepController: controller, startMonitoring: false, awakePreferences: preferences, exitObserver: observer)
    }

    func testStartingBindsAnUntimedSessionToTheProcessAndWritesNoResumeRecord() async throws {
        preferences.set(true, forKey: AwakeResume.enabledKey)
        let observer = FakeExitObserver()
        let model = makeModel(RecordingSleepController(), observer)
        let build = entry(pid: 4242, name: "swift-build")
        let outcome = await model.keepAwakeUntilExit(of: build)
        XCTAssertEqual(outcome, .started(replacedName: nil))
        let session = try XCTUnwrap(model.awakeSession)
        XCTAssertNil(session.endsAt)
        XCTAssertEqual(model.awakeProcessBinding?.sessionID, session.id)
        XCTAssertTrue(model.isKeepingAwake(until: build.identity))
        XCTAssertTrue(observer.isObserving(build.identity))
        XCTAssertEqual(AwakeResume.decision(from: preferences), .skip, "a PID means nothing after a relaunch")
        XCTAssertEqual(model.awakeQuickDuration, PocketModel.awakeQuickDurationDefault, "the quick toggle keeps its duration")
    }

    func testExitStopsTheBoundSession() async throws {
        let observer = FakeExitObserver()
        let controller = RecordingSleepController()
        let model = makeModel(controller, observer)
        let build = entry(pid: 4242, name: "swift-build")
        _ = await model.keepAwakeUntilExit(of: build)
        let finished = expectation(description: "session stopped")
        observer.fire(build.identity)
        Task { while model.awakeSession != nil { await Task.yield() }; finished.fulfill() }
        await fulfillment(of: [finished], timeout: 10)
        let status = await controller.status()
        XCTAssertNil(status)
        XCTAssertNil(model.awakeProcessBinding)
    }

    func testExitDoesNotStopASessionThePersonReplaced() async throws {
        let observer = FakeExitObserver()
        let controller = RecordingSleepController()
        let model = makeModel(controller, observer)
        let build = entry(pid: 4242, name: "swift-build")
        _ = await model.keepAwakeUntilExit(of: build)
        let created = await model.startAwake(duration: 3_600, display: false)
        let replacement = try XCTUnwrap(created)
        XCTAssertNil(model.awakeProcessBinding, "a new session ends the tie")
        XCTAssertFalse(observer.isObserving(build.identity), "and the watch is released")
        observer.fire(build.identity)
        let status = await controller.status()
        XCTAssertEqual(status?.id, replacement.id)
        XCTAssertEqual(model.awakeSession?.id, replacement.id)
    }

    func testStoppingByHandReleasesTheWatch() async throws {
        let observer = FakeExitObserver()
        let model = makeModel(RecordingSleepController(), observer)
        let build = entry(pid: 4242, name: "swift-build")
        _ = await model.keepAwakeUntilExit(of: build)
        await model.stopKeepAwake()
        XCTAssertNil(model.awakeSession)
        XCTAssertNil(model.awakeProcessBinding)
        XCTAssertFalse(observer.isObserving(build.identity))
    }

    func testAProcessThatIsAlreadyGoneStartsNothing() async throws {
        let observer = FakeExitObserver()
        observer.running = false
        let controller = RecordingSleepController()
        let model = makeModel(controller, observer)
        let outcome = await model.keepAwakeUntilExit(of: entry(pid: 4242, name: "swift-build"))
        XCTAssertEqual(outcome, .processGone)
        let starts = await controller.starts
        XCTAssertEqual(starts, 0)
        XCTAssertNil(model.awakeSession)
    }

    func testAProcessThatEndsWhileArmingLeavesNoSessionBehind() async throws {
        let observer = FakeExitObserver()
        observer.endsWhileArming = true
        let controller = RecordingSleepController()
        let model = makeModel(controller, observer)
        let outcome = await model.keepAwakeUntilExit(of: entry(pid: 4242, name: "swift-build"))
        XCTAssertEqual(outcome, .processGone)
        let status = await controller.status()
        XCTAssertNil(status)
        XCTAssertNil(model.awakeSession)
        XCTAssertNil(model.awakeProcessBinding)
    }

    func testTheLastProcessChosenTakesOver() async throws {
        let observer = FakeExitObserver()
        let model = makeModel(RecordingSleepController(), observer)
        let first = entry(pid: 4242, name: "swift-build")
        let second = entry(pid: 4343, name: "brew")
        _ = await model.keepAwakeUntilExit(of: first)
        let outcome = await model.keepAwakeUntilExit(of: second)
        XCTAssertEqual(outcome, .started(replacedName: "swift-build"))
        XCTAssertFalse(observer.isObserving(first.identity))
        XCTAssertTrue(model.isKeepingAwake(until: second.identity))
        XCTAssertFalse(model.isKeepingAwake(until: first.identity))
    }
}
