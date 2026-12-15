import Foundation
@testable import MacPocketCore
import Testing

@Suite struct SimulatorRecordingFileTests {
    @Test func theFileIsNamedForTheDeviceAndTheTime() throws {
        let date = try #require(ISO8601DateFormatter().date(from: "2026-12-15T14:05:09Z"))
        let utc = try #require(TimeZone(identifier: "UTC"))
        #expect(SimulatorRecordingFile.path(in: "/Users/me/Desktop", deviceName: "iPhone 18 Pro", kind: "mov", date: date, timeZone: utc)
            == "/Users/me/Desktop/Simulator iPhone 18 Pro 2026-12-15 at 14.05.09.mov")
        #expect(SimulatorRecordingFile.path(in: "/d", deviceName: "A/B:C", kind: "png", date: date, timeZone: utc)
            == "/d/Simulator A-B-C 2026-12-15 at 14.05.09.png")
    }

    @Test func recordingArgumentsEndWithTheFile() {
        #expect(SimulatorRecordingFile.arguments(udid: "U", outputPath: "/d/a.mov") == ["io", "U", "recordVideo", "--codec=h264", "--force", "/d/a.mov"])
        #expect(SimulatorRecordingFile.isValidOutputPath("/d/a.mov"))
        #expect(!SimulatorRecordingFile.isValidOutputPath("a.mov"))
        #expect(!SimulatorRecordingFile.isValidOutputPath("/d/a.txt"))
    }

    @Test func aStarterRefusesAnInvalidDeviceOrPathBeforeRunningAnything() {
        let starter = SimctlRecordingStarter(simctl: "/nonexistent/simctl")
        #expect(throws: SimulatorControlError.invalidInput) {
            _ = try starter.start(udid: "all", outputPath: "/d/a.mov", maximumDuration: 1, onExit: {})
        }
        #expect(throws: SimulatorControlError.invalidInput) {
            _ = try starter.start(udid: "11111111-2222-3333-4444-555555555555", outputPath: "-o.mov", maximumDuration: 1, onExit: {})
        }
    }
}

/// Real processes standing in for simctl: one ends on SIGINT as simctl does, one ignores it.
@Suite struct SimctlRecordingStopTests {
    private func launch(_ script: String) throws -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script]
        try process.run()
        return process
    }

    @Test func stoppingSendsAnInterruptAndWaitsForTheProcess() async throws {
        let process = try launch("trap 'exit 0' INT; while :; do sleep 0.05; done")
        try await Task.sleep(for: .milliseconds(200))
        let recording = SimctlRecording(process: process, outputPath: "/d/a.mov", maximumDuration: 60)
        #expect(await recording.stop(grace: 5))
        #expect(!process.isRunning)
        #expect(process.terminationStatus == 0)
    }

    @Test func aProcessThatIgnoresTheInterruptIsEndedAfterTheGrace() async throws {
        let process = try launch("trap '' INT; while :; do sleep 0.05; done")
        try await Task.sleep(for: .milliseconds(200))
        let recording = SimctlRecording(process: process, outputPath: "/d/a.mov", maximumDuration: 60)
        #expect(await recording.stop(grace: 0.3) == false)
        for _ in 0..<50 where process.isRunning { try await Task.sleep(for: .milliseconds(100)) }
        #expect(!process.isRunning)
    }

    @Test func theMaximumLengthInterruptsTheRecording() async throws {
        let process = try launch("trap 'exit 0' INT; while :; do sleep 0.05; done")
        try await Task.sleep(for: .milliseconds(200))
        let recording = SimctlRecording(process: process, outputPath: "/d/a.mov", maximumDuration: 0.2)
        for _ in 0..<50 where process.isRunning { try await Task.sleep(for: .milliseconds(100)) }
        #expect(!recording.isRunning)
        #expect(recording.stopNow(grace: 0.1))
    }
}
