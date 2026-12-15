import Foundation
@testable import MacPocketCore
import Testing

@Suite struct SimulatorLocationTests {
    @Test func coordinatesAreReadInTheWaysPeopleWriteThem() throws {
        let expected = try #require(SimulatorLocation(latitude: 41.0082, longitude: 28.9784))
        for text in ["41.0082,28.9784", "41.0082, 28.9784", " 41.0082 28.9784 ", "41,0082 28,9784", "41,0082; 28,9784", "41.0082 , 28.9784"] {
            #expect(SimulatorLocation.parse(text) == expected, "\(text)")
        }
        #expect(SimulatorLocation.parse("-33.8688, 151.2093") == SimulatorLocation(latitude: -33.8688, longitude: 151.2093))
        #expect(SimulatorLocation.parse("+0, -0.5") == SimulatorLocation(latitude: 0, longitude: -0.5))
    }

    @Test func anythingElseIsRefused() {
        for text in ["", "41.0082", "91, 0", "0, 181", "-90.1,0", "1,2,3", "41.0082,28.9784,0", "abc, def", "1e3, 2", "nan, 0",
                     "inf, 0", "41.0082 28.9784 10", "--set 1,2", String(repeating: "1", count: 80) + ",1"] {
            #expect(SimulatorLocation.parse(text) == nil, "\(text)")
        }
    }

    @Test func theArgumentAlwaysUsesADotAndNoGrouping() throws {
        let location = try #require(SimulatorLocation(latitude: 41.00823456, longitude: -122.5))
        #expect(location.argument == "41.008235,-122.5")
        #expect(SimulatorLocation(latitude: 90, longitude: -180)?.argument == "90,-180")
    }
}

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
            _ = try starter.start(udid: "all", outputPath: "/d/a.mov", maximumDuration: 1, onExit: { _ in })
        }
        #expect(throws: SimulatorControlError.invalidInput) {
            _ = try starter.start(udid: "11111111-2222-3333-4444-555555555555", outputPath: "-o.mov", maximumDuration: 1, onExit: { _ in })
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

    @Test func aProcessThatIgnoresInterruptAndTerminateIsKilledBeforeStopNowReturns() throws {
        let process = try launch("trap '' INT TERM; while :; do sleep 0.05; done")
        usleep(200_000)
        let recording = SimctlRecording(process: process, outputPath: "/d/a.mov", maximumDuration: 60)
        #expect(recording.stopNow(grace: 0.2) == false)
        for _ in 0..<40 where process.isRunning { usleep(50_000) }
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
