import Foundation
import XCTest
@testable import MacPocketApp
import MacPocketCore
import MacPocketTestSupport

/// Answers simctl from a fixture; nothing runs on this Mac.
private struct StubSimctl: SimctlRunning {
    var missing = false
    var appListFails = false
    var calls: CallLog?

    static let udid = "11111111-2222-3333-4444-555555555555"
    static let otherUDID = "11111111-2222-3333-4444-555555555556"
    static let devices = """
    {"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-27-2":[
      {"udid":"\(udid)","name":"iPhone","dataPath":"/sim/\(udid)/data","dataPathSize":10,"isAvailable":true,"state":"Booted"},
      {"udid":"\(otherUDID)","name":"iPad","dataPath":"/sim/\(otherUDID)/data","dataPathSize":10,"isAvailable":true,"state":"Booted"}]}}
    """

    func run(_ arguments: [String], timeout: TimeInterval) async throws(SimulatorControlError) -> String {
        if missing { throw .toolMissing }
        calls?.append(arguments)
        switch arguments.first {
        case "list": return arguments.contains("devices") ? Self.devices : #"{"runtimes":[]}"#
        case "listapps":
            if appListFails { throw .failed("simctl: busy") }
            return #"{ "com.example.Demo" = { ApplicationType = User; CFBundleName = Demo; }; }"#
        default: return ""
        }
    }
}

/// The simctl commands a stub received, in order.
private final class CallLog: @unchecked Sendable {
    // Guarded by `lock`.
    private let lock = NSLock()
    private var calls: [[String]] = []
    func append(_ arguments: [String]) { lock.withLock { calls.append(arguments) } }
    var all: [[String]] { lock.withLock { calls } }
}

@MainActor
final class SimulatorPanelModelTests: XCTestCase {
    private var defaults: UserDefaults!

    override func setUp() async throws {
        try await super.setUp()
        defaults = temporaryDefaults()
    }

    func testLoadingReadsDevicesAndTheAppsOfBootedOnes() async throws {
        let model = SimulatorPanelModel(controller: SimulatorController(runner: StubSimctl(), lastUsedFallback: { _ in nil }), defaults: defaults)
        await model.load()
        XCTAssertEqual(model.phase, .loaded)
        let device = try XCTUnwrap(model.inventory.device(StubSimctl.udid))
        XCTAssertEqual(model.userApps(on: device).map(\.bundleID), ["com.example.Demo"])
    }

    func testAMissingToolSaysSo() async {
        let model = SimulatorPanelModel(controller: SimulatorController(runner: StubSimctl(missing: true)), defaults: defaults)
        await model.load()
        XCTAssertEqual(model.phase, .toolMissing)
    }

    func testOpenedLinksAreRememberedAcrossLaunches() async throws {
        let controller = SimulatorController(runner: StubSimctl(), lastUsedFallback: { _ in nil })
        let model = SimulatorPanelModel(controller: controller, defaults: defaults)
        await model.load()
        let device = try XCTUnwrap(model.inventory.device(StubSimctl.udid))
        await model.perform(.openURL("myapp://one"), on: device)
        await model.perform(.openURL("myapp://two"), on: device)
        XCTAssertEqual(model.notice?.tone, .success)
        XCTAssertEqual(SimulatorPanelModel(controller: controller, defaults: defaults).recentURLs, ["myapp://two", "myapp://one"])
    }

    func testEraseOfARunningDeviceIsRefusedWithAMessage() async throws {
        let model = SimulatorPanelModel(controller: SimulatorController(runner: StubSimctl(), lastUsedFallback: { _ in nil }), defaults: defaults)
        await model.load()
        let device = try XCTUnwrap(model.inventory.device(StubSimctl.udid))
        await model.perform(.erase, on: device)
        XCTAssertEqual(model.notice?.tone, .warning)
        XCTAssertEqual(model.notice?.text, SimulatorControlError.deviceBooted.localizedDescription)
    }

    func testAnAppListThatCannotBeReadSaysSo() async {
        let model = SimulatorPanelModel(controller: SimulatorController(runner: StubSimctl(appListFails: true), lastUsedFallback: { _ in nil }),
                                        defaults: defaults)
        await model.load()
        XCTAssertEqual(model.phase, .loaded)
        XCTAssertEqual(model.notice?.tone, .warning)
        XCTAssertTrue(model.notice?.text.contains("iPhone") == true)
        XCTAssertFalse(model.refreshing)
    }

    func testAnActionReadsTheAppsOfItsOwnDeviceOnly() async throws {
        let log = CallLog()
        let model = SimulatorPanelModel(controller: SimulatorController(runner: StubSimctl(calls: log), lastUsedFallback: { _ in nil }),
                                        defaults: defaults)
        await model.load()
        let device = try XCTUnwrap(model.inventory.device(StubSimctl.udid))
        XCTAssertEqual(Set(log.all.filter { $0.first == "listapps" }.map { $0[1] }), [StubSimctl.udid, StubSimctl.otherUDID])
        let before = log.all.count
        await model.perform(.openURL("myapp://one"), on: device)
        XCTAssertEqual(log.all.dropFirst(before).filter { $0.first == "listapps" }, [["listapps", StubSimctl.udid]],
                       "the other booted device keeps the list read before")
        XCTAssertNotNil(model.apps[StubSimctl.otherUDID])
    }
}

/// A recording that only remembers how it was stopped.
private final class FakeRecording: SimulatorRecordingHandle, @unchecked Sendable {
    // Written on the main actor in the tests only.
    let outputPath: String
    var finishes = true
    private(set) var stops = 0
    init(outputPath: String) { self.outputPath = outputPath }
    var isRunning: Bool { stops == 0 }
    func stop(grace: TimeInterval) async -> Bool { stops += 1; return finishes }
    func stopNow(grace: TimeInterval) -> Bool { stops += 1; return finishes }
    private(set) var interrupts = 0
    func interrupt() { interrupts += 1 }
}

private final class FakeRecordingStarter: SimulatorRecordingStarting, @unchecked Sendable {
    // Written on the main actor in the tests only.
    private(set) var started: [FakeRecording] = []
    private(set) var exits: [@Sendable (Int32) -> Void] = []
    func start(udid: String, outputPath: String, maximumDuration: TimeInterval,
               onExit: @escaping @Sendable (Int32) -> Void) throws(SimulatorControlError) -> any SimulatorRecordingHandle {
        let recording = FakeRecording(outputPath: outputPath)
        started.append(recording)
        exits.append(onExit)
        return recording
    }
}

@MainActor
final class SimulatorScreenTests: XCTestCase {
    private var defaults: UserDefaults!
    private var busy: [Bool] = []
    private var revealed: [String] = []
    private var missingFiles: Set<String> = []

    override func setUp() async throws {
        try await super.setUp()
        defaults = temporaryDefaults()
        busy = []
        revealed = []
    }

    private func model(log: CallLog = CallLog(), starter: FakeRecordingStarter? = FakeRecordingStarter()) -> SimulatorPanelModel {
        let recordings = SimulatorRecordings(makeStarter: { starter }, busy: { [weak self] in self?.busy.append($0) },
                                             fileExists: { [weak self] in self?.missingFiles.contains($0) != true })
        return SimulatorPanelModel(controller: SimulatorController(runner: StubSimctl(calls: log), lastUsedFallback: { _ in nil }),
                                   defaults: defaults, recordings: recordings, outputFolder: { "/Users/me/Desktop" },
                                   reveal: { [weak self] in self?.revealed.append($0) })
    }

    func testAScreenshotGoesToTheDesktopAndIsShown() async throws {
        let log = CallLog()
        let model = model(log: log)
        await model.load()
        let device = try XCTUnwrap(model.inventory.device(StubSimctl.udid))
        await model.takeScreenshot(of: device)
        let call = try XCTUnwrap(log.all.first { $0.first == "io" })
        XCTAssertEqual(call.prefix(4), ["io", StubSimctl.udid, "screenshot", "--type=png"])
        XCTAssertTrue(call[4].hasPrefix("/Users/me/Desktop/Simulator iPhone ") && call[4].hasSuffix(".png"))
        XCTAssertEqual(revealed, [call[4]])
        XCTAssertEqual(model.notice?.tone, .success)
    }

    func testAnInvalidLocationIsNotSent() async throws {
        let log = CallLog()
        let model = model(log: log)
        await model.load()
        let device = try XCTUnwrap(model.inventory.device(StubSimctl.udid))
        await model.setLocation("100, 0", on: device)
        XCTAssertEqual(model.notice?.tone, .warning)
        XCTAssertFalse(log.all.contains { $0.first == "location" })
        await model.setLocation("41,0082 28,9784", on: device)
        XCTAssertTrue(log.all.contains(["location", StubSimctl.udid, "set", "41.0082,28.9784"]))
    }

    func testARecordingRunsUntilStoppedAndHoldsTheQuitMeanwhile() async throws {
        let starter = FakeRecordingStarter()
        let model = model(starter: starter)
        await model.load()
        let device = try XCTUnwrap(model.inventory.device(StubSimctl.udid))
        await model.startRecording(device)
        XCTAssertTrue(model.isRecording(device))
        XCTAssertEqual(busy, [true])
        await model.startRecording(device)
        XCTAssertEqual(starter.started.count, 1, "a second start on the same device records nothing more")
        XCTAssertEqual(model.notice?.tone, .warning)
        await model.stopRecording(device)
        XCTAssertFalse(model.isRecording(device))
        XCTAssertEqual(busy, [true, false])
        XCTAssertEqual(starter.started.first?.stops, 1)
        XCTAssertEqual(revealed, starter.started.map(\.outputPath))
        XCTAssertEqual(model.notice?.tone, .success)
    }

    func testARecordingThatDoesNotFinishSaysTheFileMayBeBroken() async throws {
        let starter = FakeRecordingStarter()
        let model = model(starter: starter)
        await model.load()
        let device = try XCTUnwrap(model.inventory.device(StubSimctl.udid))
        await model.startRecording(device)
        starter.started.first?.finishes = false
        await model.stopRecording(device)
        XCTAssertEqual(model.notice?.tone, .warning)
        XCTAssertTrue(revealed.isEmpty)
    }

    func testARecordingThatEndsOnItsOwnLiftsTheQuitGuardAndSaysSo() async throws {
        let starter = FakeRecordingStarter()
        let model = model(starter: starter)
        await model.load()
        let device = try XCTUnwrap(model.inventory.device(StubSimctl.udid))
        await model.startRecording(device)
        starter.exits.first?(0)
        for _ in 0..<20 where model.isRecording(device) { await Task.yield() }
        XCTAssertFalse(model.isRecording(device))
        XCTAssertEqual(busy, [true, false])
        let ended = try XCTUnwrap(model.recordings.lastEnded)
        XCTAssertTrue(ended.saved)
        model.recordingEnded(ended)
        XCTAssertEqual(model.notice?.tone, .accent)
    }

    func testARecordingSimctlGaveUpOnSaysNoFileWasMade() async throws {
        let starter = FakeRecordingStarter()
        let model = model(starter: starter)
        await model.load()
        let device = try XCTUnwrap(model.inventory.device(StubSimctl.udid))
        await model.startRecording(device)
        starter.exits.first?(1)
        for _ in 0..<20 where model.isRecording(device) { await Task.yield() }
        let ended = try XCTUnwrap(model.recordings.lastEnded)
        XCTAssertFalse(ended.saved)
        model.recordingEnded(ended)
        XCTAssertEqual(model.notice?.tone, .warning)
    }

    func testAStoppedRecordingWithoutAFileIsNotReportedAsSaved() async throws {
        let starter = FakeRecordingStarter()
        let model = model(starter: starter)
        await model.load()
        let device = try XCTUnwrap(model.inventory.device(StubSimctl.udid))
        await model.startRecording(device)
        missingFiles = Set(starter.started.map(\.outputPath))
        await model.stopRecording(device)
        XCTAssertEqual(model.notice?.tone, .warning)
        XCTAssertTrue(revealed.isEmpty)
    }

    func testWithoutSimctlNothingRecords() async throws {
        let model = model(starter: nil)
        await model.load()
        let device = try XCTUnwrap(model.inventory.device(StubSimctl.udid))
        await model.startRecording(device)
        XCTAssertFalse(model.isRecording(device))
        XCTAssertEqual(model.notice?.tone, .warning)
        XCTAssertTrue(busy.isEmpty)
    }

    func testQuittingStopsEveryRecording() async throws {
        let starter = FakeRecordingStarter()
        let recordings = SimulatorRecordings(makeStarter: { starter }, busy: { [weak self] in self?.busy.append($0) })
        let model = SimulatorPanelModel(controller: SimulatorController(runner: StubSimctl(), lastUsedFallback: { _ in nil }),
                                        defaults: defaults, recordings: recordings, outputFolder: { "/d" }, reveal: { _ in })
        await model.load()
        for udid in [StubSimctl.udid, StubSimctl.otherUDID] {
            await model.startRecording(try XCTUnwrap(model.inventory.device(udid)))
        }
        recordings.stopAllNow()
        XCTAssertEqual(starter.started.map(\.stops), [1, 1])
        XCTAssertEqual(starter.started.map(\.interrupts), [1, 1], "every recording is interrupted before any is waited for")
        XCTAssertTrue(recordings.active.isEmpty)
        XCTAssertEqual(busy.filter { !$0 }.count, 2)
    }
}
