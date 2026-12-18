import XCTest
@testable import MacPocketApp
@testable import MacPocketCore

@MainActor
final class LongCommandNotifierTests: XCTestCase {
    /// A job on a real pseudo-terminal (`script` gives it one) is handed to the watcher once and announced by its job
    /// name when it exits. The job is a stand-in (`fakeJob`).
    func testAJobInATerminalIsAnnouncedOnceByItsJobName() async throws {
        let (folder, job) = try Self.fakeJob()
        defer { try? FileManager.default.removeItem(at: folder) }

        let terminal = Process()
        terminal.executableURL = URL(fileURLWithPath: "/usr/bin/script")
        terminal.arguments = ["-q", "/dev/null", job.path, "3"]
        // `script` ends when its input does; an open pipe keeps the terminal up.
        let input = Pipe()
        terminal.standardInput = input
        terminal.standardOutput = FileHandle.nullDevice
        try terminal.run()
        defer { terminal.terminate() }

        var posted: [String] = []
        let watcher = ProcessFinishWatcher(allowed: { true }, post: { title, _, _ in posted.append(title) })
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "LongCommandNotifierTests-\(UUID().uuidString)"))
        defaults.set(true, forKey: LongCommandNotifier.enabledKey)
        let notifier = LongCommandNotifier(defaults: defaults, watcher: watcher, authorized: { true })

        // Seen as two minutes old; the second pass must not hand it over again.
        let deadline = Date().addingTimeInterval(2)
        var watched = false
        while !watched, Date() < deadline {
            await notifier.pass(now: Date().addingTimeInterval(LongCommands.minimumRuntime + 60))
            let snapshot = try await ProcessMonitor().snapshot()
            watched = snapshot.processes.contains { Self.runs(job, $0) && watcher.isWatching($0) }
            if !watched { try await Task.sleep(for: .milliseconds(100)) }
        }
        XCTAssertTrue(watched, "the job on the terminal is watched")
        await notifier.pass(now: Date().addingTimeInterval(LongCommands.minimumRuntime + 60))

        let end = Date().addingTimeInterval(10)
        while posted.isEmpty, Date() < end { try await Task.sleep(for: .milliseconds(100)) }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(posted, [String(localized: "\("xcodebuild") bitti")])
    }

    /// A copy of `sleep` named `xcodebuild`, signed again so the copy may run; nothing is built.
    private static func fakeJob() throws -> (folder: URL, job: URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let job = folder.appendingPathComponent("xcodebuild")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/bin/sleep"), to: job)
        let sign = Process()
        sign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        sign.arguments = ["--force", "--sign", "-", job.path]
        sign.standardError = FileHandle.nullDevice
        try sign.run()
        sign.waitUntilExit()
        guard sign.terminationStatus == 0 else { throw XCTSkip("codesign could not sign the stand-in job") }
        return (folder, job)
    }

    /// The kernel names the temporary folder by its `/private/var` path, `temporaryDirectory` by `/var`.
    private static func runs(_ job: URL, _ entry: ProcessEntry) -> Bool {
        entry.command.hasSuffix(job.deletingLastPathComponent().lastPathComponent + "/" + job.lastPathComponent)
    }

    /// A job that has run for less than two minutes is not watched yet.
    func testAYoungJobIsNotWatched() async throws {
        let (folder, job) = try Self.fakeJob()
        defer { try? FileManager.default.removeItem(at: folder) }
        let terminal = Process()
        terminal.executableURL = URL(fileURLWithPath: "/usr/bin/script")
        terminal.arguments = ["-q", "/dev/null", job.path, "5"]
        // `script` ends when its input does; an open pipe keeps the terminal up.
        let input = Pipe()
        terminal.standardInput = input
        terminal.standardOutput = FileHandle.nullDevice
        try terminal.run()
        defer { terminal.terminate() }
        try await Task.sleep(for: .milliseconds(500))

        let watcher = ProcessFinishWatcher(allowed: { true }, post: { _, _, _ in })
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "LongCommandNotifierTests-\(UUID().uuidString)"))
        defaults.set(true, forKey: LongCommandNotifier.enabledKey)
        await LongCommandNotifier(defaults: defaults, watcher: watcher, authorized: { true }).pass()
        let snapshot = try await ProcessMonitor().snapshot()
        let entry = try XCTUnwrap(snapshot.processes.first { Self.runs(job, $0) })
        XCTAssertFalse(watcher.isWatching(entry))
    }
}
