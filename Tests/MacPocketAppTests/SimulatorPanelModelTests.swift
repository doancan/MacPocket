import Foundation
import XCTest
@testable import MacPocketApp
import MacPocketCore
import MacPocketTestSupport

/// Answers simctl from a fixture; nothing runs on this Mac.
private struct StubSimctl: SimctlRunning {
    var missing = false

    static let udid = "11111111-2222-3333-4444-555555555555"
    static let devices = """
    {"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-27-2":[
      {"udid":"\(udid)","name":"iPhone","dataPath":"/sim/\(udid)/data","dataPathSize":10,"isAvailable":true,"state":"Booted"}]}}
    """

    func run(_ arguments: [String], timeout: TimeInterval) async throws(SimulatorControlError) -> String {
        if missing { throw .toolMissing }
        switch arguments.first {
        case "list": return arguments.contains("devices") ? Self.devices : #"{"runtimes":[]}"#
        case "listapps": return #"{ "com.example.Demo" = { ApplicationType = User; CFBundleName = Demo; }; }"#
        default: return ""
        }
    }
}

@MainActor
final class SimulatorPanelModelTests: XCTestCase {
    private var defaults: UserDefaults!

    override func setUp() async throws {
        try await super.setUp()
        defaults = temporaryDefaults()
    }

    func testARemovalOfSeveralDevicesSaysWhatHappenedToEach() {
        let notice = SimulatorPanelModel.removalNotice([
            SimulatorRemovalResult(udid: "a", name: "Watch", outcome: .done),
            SimulatorRemovalResult(udid: "b", name: "iPhone Old", outcome: .skipped("yeniden kullanılabilir durumda")),
            SimulatorRemovalResult(udid: "c", name: "Watch 2", outcome: .failed("simctl işlemi tamamlayamadı: in use")),
        ])
        XCTAssertEqual(notice.text, """
        Silinen: 1 · Atlanan: 1 · Başarısız: 1
        iPhone Old atlandı: yeniden kullanılabilir durumda
        Watch 2 silinemedi: simctl işlemi tamamlayamadı: in use
        """)
        XCTAssertEqual(notice.tone, .warning)
        XCTAssertEqual(SimulatorPanelModel.removalNotice([SimulatorRemovalResult(udid: "a", name: "Watch", outcome: .done)]).tone, .success)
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
}
