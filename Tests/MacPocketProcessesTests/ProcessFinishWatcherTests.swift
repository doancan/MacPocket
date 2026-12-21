import XCTest
@testable import MacPocketCore
@testable import MacPocketProcesses

@MainActor
final class ProcessFinishWatcherTests: XCTestCase {
    private var posted: [(title: String, body: String)] = []

    private func watcher(allowed: Bool = true, now: @escaping () -> Date = Date.init) -> ProcessFinishWatcher {
        ProcessFinishWatcher(now: now, allowed: { allowed }, post: { [weak self] title, body, _ in self?.posted.append((title, body)) })
    }

    /// A process MacPocket didn't start (here reparented to launchd by the shell) is announced when it exits.
    func testAProcessThatIsNotOurChildIsAnnouncedWhenItExits() async throws {
        let shell = Process(), output = Pipe()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = ["-c", "/bin/sleep 2 >/dev/null 2>&1 & echo $!"]
        shell.standardOutput = output
        try shell.run()
        shell.waitUntilExit()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let pid = try XCTUnwrap(Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)))
        defer { kill(pid, SIGKILL) }
        let snapshot = try await ProcessMonitor().snapshot()
        let entry = try XCTUnwrap(snapshot.processes.first { $0.pid == pid })
        XCTAssertNotEqual(entry.parentPID, getpid())

        let watcher = watcher()
        let refusal = await watcher.watch(entry)
        XCTAssertNil(refusal)
        XCTAssertTrue(watcher.isWatching(entry))
        let deadline = Date().addingTimeInterval(10)
        while posted.isEmpty, Date() < deadline { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(posted.map(\.title), [String(localized: "\(entry.name) bitti")])
        XCTAssertFalse(watcher.isWatching(entry))
    }

    func testNothingIsWatchedWhenNotificationsAreOff() async throws {
        let snapshot = try await ProcessMonitor().snapshot()
        let me = try XCTUnwrap(snapshot.processes.first { $0.pid == getpid() })
        let watcher = watcher(allowed: false)
        let refusal = await watcher.watch(me)
        XCTAssertEqual(refusal, .notificationsOff)
        XCTAssertFalse(watcher.isWatching(me))
    }

    func testAProcessThatAlreadyEndedIsRefused() async throws {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        try child.run()
        let snapshot = try await ProcessMonitor().snapshot()
        child.waitUntilExit()
        let entry = try XCTUnwrap(snapshot.processes.first { $0.pid == getpid() })
        let gone = ProcessIdentity(pid: child.processIdentifier, startSeconds: entry.identity.startSeconds,
                                   startMicroseconds: entry.identity.startMicroseconds, effectiveUserID: entry.identity.effectiveUserID,
                                   realUserID: entry.identity.realUserID, executablePath: "/usr/bin/true")
        let stale = ProcessEntry(pid: gone.pid, name: "true", user: entry.user, state: "running", cpuPercent: 0, cpuSampleAvailable: false,
                                 residentBytes: 0, memorySampleAvailable: false, threadCount: nil, parentPID: getpid(),
                                 command: "/usr/bin/true", identity: gone, canTerminate: true)
        let refusal = await watcher().watch(stale)
        XCTAssertEqual(refusal, .processGone)
    }

    func testTheNoticeSaysHowLongItRan() {
        let notice = ProcessFinishNotice(name: "xcodebuild", runningFor: 432)
        XCTAssertEqual(notice.title, String(localized: "xcodebuild bitti"))
        let duration = Duration.seconds(432).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2))
        XCTAssertEqual(notice.body, String(localized: "\(duration) çalıştı."))
    }
}
