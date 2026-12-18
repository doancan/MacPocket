import Darwin
import XCTest
import MacPocketCore
@testable import MacPocketApp

private actor CountingSystemReader {
    private(set) var reads = 0
    func read() throws -> SystemSnapshot {
        reads += 1
        return try JSONDecoder().decode(SystemSnapshot.self, from: Data(#"{"capturedAt":0,"hardwareModel":"Fixture","logicalCPUCount":1,"physicalMemoryBytes":1024,"freeMemoryBytes":768,"wiredMemoryBytes":100,"compressedMemoryBytes":0,"uptimeSeconds":100,"thermalState":"nominal","volumes":[],"power":{"source":"AC","batteryPresent":false,"lowPowerMode":false}}"#.utf8))
    }
}

/// Answers "still running" a set number of times, then "exited".
private final class ExitAfterChecks: @unchecked Sendable {
    private let lock = NSLock()
    private var remaining: Int
    private(set) var checks = 0
    init(runningChecks: Int) { remaining = runningChecks }
    func isRunning(_ identity: ProcessIdentity) -> Bool {
        lock.withLock {
            checks += 1
            remaining -= 1
            return remaining >= 0
        }
    }
}

@MainActor final class ProcessTerminationTests: XCTestCase {
    private func model(reader: CountingSystemReader, exit: ExitAfterChecks) -> PocketModel {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("MacPocket.TerminationTests." + UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return PocketModel(startMonitoring: false, readSystemSnapshot: { try await reader.read() },
                           historyStore: PowerHistoryStore(url: directory.appendingPathComponent("history.json")),
                           processIsRunning: { exit.isRunning($0) })
    }

    // Waiting for the process used to take a full sample four times a second, which pushed extra points into every
    // chart and the alerts. Only the process is checked now, and the model refreshes once at the end.
    func testWaitingForExitChecksTheProcessAndRefreshesOnce() async throws {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sleep")
        child.arguments = ["30"]
        try child.run()
        defer { if child.isRunning { kill(child.processIdentifier, SIGKILL) } }
        let reader = CountingSystemReader()
        let exit = ExitAfterChecks(runningChecks: 2)
        let model = model(reader: reader, exit: exit)
        let snapshot = try await model.processMonitor.snapshot()
        let entry = try XCTUnwrap(snapshot.processes.first { $0.pid == child.processIdentifier })

        let status = await model.terminate(entry, force: true)

        XCTAssertEqual(exit.checks, 3)
        let reads = await reader.reads
        XCTAssertEqual(reads, 1, "one refresh after the process exited")
        XCTAssertEqual(status, String(localized: "\(entry.name) · PID \(String(entry.pid)) sonlandı."))
        XCTAssertNil(model.terminatingPID)
    }

    // The outcome goes back to the tool that asked; nothing is left on the model for another tool to show.
    func testTheOutcomeIsReturnedToTheCaller() async throws {
        let model = model(reader: CountingSystemReader(), exit: ExitAfterChecks(runningChecks: 0))
        let entry = try JSONDecoder().decode(ProcessEntry.self, from: Data(#"{"canTerminate":true,"command":"/bin/x","cpuPercent":0,"cpuSampleAvailable":true,"identity":{"effectiveUserID":1,"executablePath":"/bin/x","pid":99999,"realUserID":1,"startMicroseconds":1,"startSeconds":1},"memorySampleAvailable":true,"name":"x","parentPID":1,"pid":99999,"residentBytes":1,"state":"running","threadCount":1,"user":"u"}"#.utf8))
        let status = await model.terminate(entry, force: false)
        XCTAssertEqual(status, ProcessMonitorError.processNotObserved(99999).localizedDescription)
    }
}
