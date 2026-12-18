import XCTest
@testable import MacPocketCore

final class MaintenanceTasksTests: XCTestCase {
    func testAdministratorProcessPreservesCancellationAndShellErrorCodes() {
        XCTAssertNil(AdministratorShell.processFailure(.init(status: 0, output: "ok", errorOutput: "")))
        XCTAssertEqual(AdministratorShell.processFailure(.init(status: 1, output: "", errorOutput: "execution error: User canceled. (-128)\n")), .cancelled)
        XCTAssertEqual(AdministratorShell.processFailure(.init(status: 1, output: "", errorOutput: "execution error: route failed (17)\n")),
                       .failed(code: 17, message: "execution error: route failed (17)"))
        XCTAssertEqual(AdministratorShell.processFailure(.init(status: 2, output: "", errorOutput: "syntax error")),
                       .failed(code: 2, message: "syntax error"))
    }

    private struct Call: Equatable { let path: String; let arguments: [String] }

    private final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private(set) var calls: [Call] = []
        private(set) var scripts: [String] = []
        private(set) var events: [(MaintenanceTaskID, MaintenanceProgress)] = []
        func add(_ call: Call) { lock.withLock { calls.append(call) } }
        func add(script: String) { lock.withLock { scripts.append(script) } }
        func add(event: (MaintenanceTaskID, MaintenanceProgress)) { lock.withLock { events.append(event) } }
    }

    private func catalog(missing: Set<String> = [], only ids: Set<MaintenanceTaskID>? = nil) -> [MaintenanceTask] {
        MaintenanceCatalog.tasks(isExecutable: { !missing.contains($0) }).filter { ids?.contains($0.id) ?? true }
    }

    private func outcome(_ results: [MaintenanceResult], _ id: MaintenanceTaskID) -> MaintenanceOutcome? {
        results.first { $0.task.id == id }?.outcome
    }

    private let ok: MaintenanceRunner.Execute = { _, _, _ in BoundedProcess.Result(status: 0, output: "", errorOutput: "") }

    func testCatalogIsBuiltFromMacOSToolsAndRecommendsOnlySafeTasks() {
        let tasks = catalog()
        XCTAssertEqual(tasks.map(\.id), MaintenanceTaskID.allCases)
        XCTAssertEqual(Set(tasks.filter(\.recommended).map(\.id)), [.quickLook, .launchServices, .flushDNS, .verifyDisk])
        XCTAssertTrue(tasks.filter { !$0.recommended }.allSatisfy { $0.caution != nil }, "Opt-in tasks explain their side effect")
        XCTAssertEqual(Set(tasks.filter(\.requiresAdministrator).map(\.id)), [.flushDNS, .purgeMemory, .spotlight])
        XCTAssertTrue(tasks.allSatisfy { !$0.steps.isEmpty })
    }

    func testUserTasksRunInOrderAndAdministratorTasksShareOnePrompt() async {
        let recorder = Recorder()
        let results = await MaintenanceRunner.run(catalog(), execute: { path, arguments, _ in
            recorder.add(Call(path: path, arguments: arguments))
            return BoundedProcess.Result(status: 0, output: path == "/usr/sbin/diskutil" ? Self.verifiedOutput : "", errorOutput: "")
        }, administrator: { script in
            recorder.add(script: script)
            return "MACPOCKET-STATUS:flushDNS:0\rMACPOCKET-STATUS:purgeMemory:0\rMACPOCKET-STATUS:spotlight:1\r"
        })
        XCTAssertEqual(recorder.calls.first, Call(path: "/usr/bin/qlmanage", arguments: ["-r", "cache"]))
        XCTAssertEqual(recorder.calls.filter { $0.path == "/usr/bin/killall" }.map(\.arguments), [["Dock"], ["Finder"], ["SystemUIServer"]])
        XCTAssertFalse(recorder.calls.contains { $0.path == "/usr/sbin/purge" }, "Administrator tasks never run unprivileged")
        XCTAssertEqual(recorder.scripts.count, 1, "One password prompt for every administrator task")
        XCTAssertTrue(recorder.scripts[0].contains("{ /usr/bin/dscacheutil -flushcache >>$o 2>&1 & c=$!; wait $c; s=$?; [ $s -eq 0 ]; rc=$?; c=none; }"), recorder.scripts[0])
        XCTAssertTrue(recorder.scripts[0].contains("[ $rc -eq 0 ] && { /usr/bin/killall -HUP mDNSResponder >>$o 2>&1 &"), recorder.scripts[0])
        XCTAssertTrue(recorder.scripts[0].contains("echo MACPOCKET-STATUS:flushDNS:$rc"), recorder.scripts[0])
        guard case .ran = outcome(results, .flushDNS) else { return XCTFail("DNS ran as root") }
        XCTAssertEqual(outcome(results, .spotlight), .failed("Çıkış kodu 1."))
        guard case let .ran(_, note) = outcome(results, .verifyDisk) else { return XCTFail() }
        XCTAssertNotNil(note)
        XCTAssertEqual(results.count, MaintenanceTaskID.allCases.count)
    }

    func testCancelledPromptSkipsOnlyAdministratorTasks() async {
        let results = await MaintenanceRunner.run(catalog(only: [.quickLook, .flushDNS]), execute: ok,
                                                  administrator: { _ in throw MaintenanceAdministratorError.cancelled })
        guard case .ran = outcome(results, .quickLook) else { return XCTFail() }
        guard case .skipped(let reason) = outcome(results, .flushDNS) else { return XCTFail() }
        XCTAssertFalse(reason.isEmpty)
    }

    func testMissingToolIsSkippedWithAReason() async {
        let results = await MaintenanceRunner.run(catalog(missing: ["/usr/sbin/purge"], only: [.purgeMemory]), execute: ok,
                                                  administrator: { _ in XCTFail("nothing to run"); return "" })
        guard case .skipped(let reason) = outcome(results, .purgeMemory) else { return XCTFail() }
        XCTAssertFalse(reason.isEmpty)
    }

    func testFailuresDoNotStopTheRunAndReportTheirCause() async {
        let results = await MaintenanceRunner.run(catalog(only: [.quickLook, .launchServices, .verifyDisk]), execute: { path, _, _ in
            if path.hasSuffix("qlmanage") { return BoundedProcess.Result(status: 3, output: "", errorOutput: "boom\nsecond line") }
            if path.hasSuffix("diskutil") { return BoundedProcess.Result(status: 1, output: "Checking…\nThe volume was found corrupt\n", errorOutput: "") }
            throw BoundedProcess.Failure.timedOut
        })
        XCTAssertEqual(outcome(results, .quickLook), .failed("boom"), "First line of stderr")
        XCTAssertEqual(outcome(results, .verifyDisk), .failed("The volume was found corrupt"), "Last line of stdout when stderr is empty")
        guard case .failed(let message) = outcome(results, .launchServices) else { return XCTFail("a throw is a failure") }
        XCTAssertFalse(message.isEmpty)
    }

    func testMultiStepTaskStopsAtTheFirstFailingStep() async {
        let recorder = Recorder()
        let results = await MaintenanceRunner.run(catalog(only: [.restartInterface]), execute: { path, arguments, _ in
            recorder.add(Call(path: path, arguments: arguments))
            return BoundedProcess.Result(status: arguments == ["Finder"] ? 2 : 0, output: "", errorOutput: "")
        })
        XCTAssertEqual(recorder.calls.map(\.arguments), [["Dock"], ["Finder"]])
        XCTAssertEqual(outcome(results, .restartInterface), .failed("Çıkış kodu 2."))
    }

    func testAdministratorCommandAcceptsTheSameExitCodesAsTheUserRunner() throws {
        let task = try XCTUnwrap(catalog(only: [.restartInterface]).first)
        let command = try MaintenanceRunner.administratorCommand(for: [task])
        XCTAssertTrue(command.contains("{ /usr/bin/killall Finder >>$o 2>&1 & c=$!; wait $c; s=$?; [ $s -eq 0 ] || [ $s -eq 1 ]; rc=$?; c=none; }"), command)
    }

    /// Finder can be quit (Hidden Settings offers it); `killall` then exits 1, and there is nothing to restart.
    func testRestartingAProcessThatIsNotRunningIsNotAFailure() async {
        let recorder = Recorder()
        let results = await MaintenanceRunner.run(catalog(only: [.restartInterface]), execute: { _, arguments, _ in
            recorder.add(Call(path: "", arguments: arguments))
            return arguments == ["Finder"]
                ? BoundedProcess.Result(status: 1, output: "", errorOutput: "No matching processes belonging to you were found")
                : BoundedProcess.Result(status: 0, output: "", errorOutput: "")
        })
        XCTAssertEqual(recorder.calls.map(\.arguments), [["Dock"], ["Finder"], ["SystemUIServer"]])
        guard case .ran? = outcome(results, .restartInterface) else { return XCTFail("the other restarts still run") }
    }

    func testProgressIsReportedPerTask() async {
        let recorder = Recorder()
        _ = await MaintenanceRunner.run(catalog(only: [.quickLook]), execute: ok, progress: { id, state in recorder.add(event: (id, state)) })
        XCTAssertEqual(recorder.events.count, 3)
        XCTAssertEqual(recorder.events.prefix(2).map(\.1), [.waiting, .running])
        guard case .finished(.ran)? = recorder.events.last?.1 else { return XCTFail("ends finished") }
    }

    func testCancellationSkipsTheRemainingTasks() async {
        let recorder = Recorder()
        let tasks = catalog(only: [.quickLook, .launchServices, .flushDNS])
        let task = Task {
            await MaintenanceRunner.run(tasks, execute: { path, arguments, _ in
                recorder.add(Call(path: path, arguments: arguments))
                withUnsafeCurrentTask { $0?.cancel() }
                return BoundedProcess.Result(status: 0, output: "", errorOutput: "")
            }, administrator: { script in recorder.add(script: script)
            return "" })
        }
        let results = await task.value
        XCTAssertEqual(recorder.calls.count, 1, "The second task never started")
        XCTAssertTrue(recorder.scripts.isEmpty, "No password prompt after cancelling")
        guard case .skipped = outcome(results, .launchServices), case .skipped = outcome(results, .flushDNS) else { return XCTFail() }
    }

    func testAdministratorCommandRejectsUnsafeWordsAndParsesStatuses() throws {
        let unsafe = MaintenanceTask(id: .purgeMemory, group: .system, title: "", detail: "", symbol: "",
                                     steps: [.init("/usr/sbin/purge", ["; rm -rf /"])], requiresAdministrator: true,
                                     recommended: false, caution: nil, timeout: 1, support: .ready)
        XCTAssertThrowsError(try MaintenanceRunner.administratorCommand(for: [unsafe]))
        XCTAssertEqual(MaintenanceRunner.parseAdministratorStatuses("noise\nMACPOCKET-STATUS:flushDNS:0\nMACPOCKET-STATUS:bogus:0\nMACPOCKET-STATUS:spotlight:x"),
                       [.flushDNS: 0])
    }

    static let verifiedOutput = """
    Started file system verification on disk3s3 (Macintosh HD - Data)
    Using live mode
    The volume /dev/rdisk3s3 with UUID A2D2EF81-1678-4DE6-A2F7-01E5846599ED appears to be OK
    File system check exit code is 0
    Finished file system verification on disk3s3 (Macintosh HD - Data)
    """

    /// `/` is the sealed system snapshot; the user's files live on the Data volume.
    func testVerifyingTheStartupDiskChecksTheDataVolume() throws {
        let task = try XCTUnwrap(catalog(only: [.verifyDisk]).first)
        XCTAssertEqual(task.steps.map(\.arguments), [["verifyVolume", "/System/Volumes/Data"]])
    }

    /// diskutil's text follows the system language; the note must not depend on it.
    static let verifiedOutputTurkish = """
    disk3s3 (Macintosh HD - Veri) üzerinde dosya sistemi doğrulaması başlatıldı
    Canlı mod kullanılıyor
    UUID’si A2D2EF81-1678-4DE6-A2F7-01E5846599ED olan /dev/rdisk3s3 bölümü sorunsuz gözüküyor
    disk3s3 (Macintosh HD - Veri) üzerinde dosya sistemi doğrulaması bitti
    """

    func testAPassingVerificationSaysNoErrorsInAnyLanguage() async {
        for output in [Self.verifiedOutput, Self.verifiedOutputTurkish] {
            let results = await MaintenanceRunner.run(catalog(only: [.verifyDisk]), execute: { _, _, _ in
                BoundedProcess.Result(status: 0, output: output, errorOutput: "")
            })
            guard case let .ran(_, note)? = outcome(results, .verifyDisk) else { return XCTFail("ran") }
            XCTAssertNotNil(note)
        }
        let failed = await MaintenanceRunner.run(catalog(only: [.verifyDisk]), execute: { _, _, _ in
            BoundedProcess.Result(status: 1, output: "error: the volume was found corrupt", errorOutput: "")
        })
        guard case .failed? = outcome(failed, .verifyDisk) else { return XCTFail("a non-zero exit is a failure, with no note") }
    }

    /// Durdur during a long task is a stop, not a failure: the last-run label must not say "failed".
    func testStoppingARunningTaskIsRecordedAsStoppedNotFailed() async {
        let tasks = catalog(only: [.verifyDisk])
        let task = Task {
            await MaintenanceRunner.run(tasks, execute: { _, _, _ in
                withUnsafeCurrentTask { $0?.cancel() }
                throw BoundedProcess.Failure.cancelled
            })
        }
        let results = await task.value
        XCTAssertEqual(outcome(results, .verifyDisk), .skipped("Durduruldu."))
    }

    func testStoppingWhileThePasswordPromptIsOpenIsRecordedAsStopped() async {
        let tasks = catalog(only: [.flushDNS])
        let task = Task {
            await MaintenanceRunner.run(tasks, administrator: { _ in
                withUnsafeCurrentTask { $0?.cancel() }
                throw CancellationError()
            })
        }
        let results = await task.value
        XCTAssertEqual(outcome(results, .flushDNS), .skipped("Durduruldu."))
    }

    /// A failed administrator task says what went wrong, not only its exit code.
    func testAFailedAdministratorTaskShowsItsLastOutputLine() async throws {
        let command = try MaintenanceRunner.administratorCommand(for: catalog(only: [.flushDNS]))
        XCTAssertFalse(command.contains("\""))
        XCTAssertFalse(command.contains("\\"))
        let results = await MaintenanceRunner.run(catalog(only: [.flushDNS]), administrator: { _ in
            "MACPOCKET-OUTPUT:flushDNS:killall: permission denied\nMACPOCKET-STATUS:flushDNS:1\n"
        })
        XCTAssertEqual(outcome(results, .flushDNS), .failed("killall: permission denied"))
    }

    /// The real shell line: each task's last output line comes back tagged, before its status.
    func testTheAdministratorCommandReportsTheLastOutputLineOfAFailingTask() async throws {
        let failing = MaintenanceTask(id: .purgeMemory, group: .system, title: "", detail: "", symbol: "",
                                      steps: [.init("/bin/ls", ["/nonexistent-macpocket-folder"])], requiresAdministrator: true,
                                      recommended: false, caution: nil, timeout: 5, support: .ready)
        let command = try MaintenanceRunner.administratorCommand(for: [failing])
        let result = try await BoundedProcess.run("/bin/sh", ["-c", command], timeout: 10)
        XCTAssertEqual(MaintenanceRunner.parseAdministratorStatuses(result.output), [.purgeMemory: 1], result.output)
        XCTAssertTrue(MaintenanceRunner.parseAdministratorOutput(result.output)[.purgeMemory]?.contains("No such file") == true, result.output)
    }

    /// Stop reaches the root steps: sudo passes the signal to the shell, whose trap ends the running step. A
    /// stand-in for sudo runs the line as this user.
    func testStoppingTheAdministratorBatchEndsTheRunningStep() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "fake-sudo-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let fakeSudo = folder.appending(path: "sudo")
        try Data("#!/bin/sh\nshift\nexec \"$@\"\n".utf8).write(to: fakeSudo)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeSudo.path)
        let marker = "31.\(Int.random(in: 1000...9999))"
        let long = MaintenanceTask(id: .purgeMemory, group: .system, title: "", detail: "", symbol: "",
                                   steps: [.init("/bin/sleep", [marker])], requiresAdministrator: true,
                                   recommended: false, caution: nil, timeout: 60, support: .ready)
        let run = Task { await MaintenanceRunner.run([long], administrator: MaintenanceRunner.sudo(environment: [:], sudoPath: fakeSudo.path)) }
        try await Task.sleep(for: .seconds(1))
        let runningCount = try await pgrep(marker)
        XCTAssertEqual(runningCount, 1, "the step is running")
        let started = ContinuousClock.now
        run.cancel()
        let results = await run.value
        XCTAssertLessThan(ContinuousClock.now - started, .seconds(5), "the stop does not wait for the step")
        XCTAssertEqual(outcome(results, .purgeMemory), .skipped("Durduruldu."))
        try await Task.sleep(for: .milliseconds(300))
        let leftCount = try await pgrep(marker)
        XCTAssertEqual(leftCount, 0, "the step itself was ended")
    }

    /// A refused or missing password leaves no step report; sudo's own last line says why.
    func testARefusedPasswordShowsSudosReason() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "fake-sudo-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let fakeSudo = folder.appending(path: "sudo")
        try Data("#!/bin/sh\necho 'sudo: 3 incorrect password attempts' >&2\nexit 1\n".utf8).write(to: fakeSudo)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeSudo.path)
        let results = await MaintenanceRunner.run(catalog(only: [.flushDNS]), administrator: MaintenanceRunner.sudo(environment: [:], sudoPath: fakeSudo.path))
        XCTAssertEqual(outcome(results, .flushDNS), .failed("sudo: 3 incorrect password attempts"))
    }

    private func pgrep(_ marker: String) async throws -> Int {
        let result = try await BoundedProcess.run("/usr/bin/pgrep", ["-f", "^/bin/sleep \(marker)$"], timeout: 5)
        return result.output.split(whereSeparator: \.isNewline).count
    }
}
