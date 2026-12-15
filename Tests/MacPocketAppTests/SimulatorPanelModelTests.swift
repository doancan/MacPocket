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
