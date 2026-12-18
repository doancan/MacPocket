import Foundation
import XCTest
@testable import MacPocketCore

/// Records simctl calls; answers the appearance query and the device list, and can fail one screenshot.
private actor RecordingSimctl: SimctlRunning {
    let appearance: String
    let failingScreenshot: String?
    private(set) var calls: [[String]] = []

    init(appearance: String, failingScreenshot: String? = nil) {
        self.appearance = appearance
        self.failingScreenshot = failingScreenshot
    }

    nonisolated func run(_ arguments: [String], timeout: TimeInterval) async throws(SimulatorControlError) -> String {
        try await record(arguments)
    }

    private func record(_ arguments: [String]) throws(SimulatorControlError) -> String {
        calls.append(arguments)
        if arguments.starts(with: ["list", "devices"]) {
            return #"{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-26-0":[{"udid":"\#(SimulatorAppearancePairTests.udid)","name":"iPhone","state":"Booted","isAvailable":true,"dataPath":"/tmp/x/data","logPath":"/tmp/x"}]}}"#
        }
        if arguments == ["ui", SimulatorAppearancePairTests.udid, "appearance"] { return appearance + "\n" }
        if let failingScreenshot, arguments.last == failingScreenshot { throw .failed("screenshot failed") }
        return ""
    }
}

final class SimulatorAppearancePairTests: XCTestCase {
    static let udid = "6A1B2C3D-4E5F-4A6B-8C7D-9E0F1A2B3C4D"
    private let light = "/tmp/Simulator iPhone light.png", dark = "/tmp/Simulator iPhone dark.png"

    private func changes(_ calls: [[String]]) -> [String] {
        calls.compactMap { call in
            if call.count == 4, call[0] == "ui", call[2] == "appearance" { return call[3] }
            if call.count == 5, call[1] == Self.udid, call[2] == "screenshot" { return call[4] == light ? "shot light" : "shot dark" }
            return nil
        }
    }

    func testTheCurrentAppearanceIsShotFirstAndPutBackLast() async throws {
        let simctl = RecordingSimctl(appearance: "dark")
        try await SimulatorController(runner: simctl).screenshotsInBothAppearances(on: Self.udid, lightPath: light, darkPath: dark, settle: .zero)
        let calls = await simctl.calls
        XCTAssertEqual(changes(calls), ["dark", "shot dark", "light", "shot light", "dark"])
    }

    func testALightDeviceEndsLight() async throws {
        let simctl = RecordingSimctl(appearance: "light")
        try await SimulatorController(runner: simctl).screenshotsInBothAppearances(on: Self.udid, lightPath: light, darkPath: dark, settle: .zero)
        let calls = await simctl.calls
        XCTAssertEqual(changes(calls), ["light", "shot light", "dark", "shot dark", "light"])
    }

    func testTheAppearanceIsPutBackWhenAScreenshotFails() async {
        let simctl = RecordingSimctl(appearance: "light", failingScreenshot: dark)
        do {
            try await SimulatorController(runner: simctl).screenshotsInBothAppearances(on: Self.udid, lightPath: light, darkPath: dark, settle: .zero)
            XCTFail("the failed screenshot is reported")
        } catch {
            XCTAssertEqual(error, .failed("screenshot failed"))
        }
        let calls = await simctl.calls
        XCTAssertEqual(changes(calls).last, "light")
    }

    func testADeviceWithoutAppearancesIsRefusedBeforeAnythingChanges() async {
        let simctl = RecordingSimctl(appearance: "unsupported")
        do {
            try await SimulatorController(runner: simctl).screenshotsInBothAppearances(on: Self.udid, lightPath: light, darkPath: dark, settle: .zero)
            XCTFail("a watch without appearances is refused")
        } catch {
            XCTAssertEqual(error, .appearanceUnsupported)
        }
        let calls = await simctl.calls
        XCTAssertEqual(changes(calls), [])
    }

    func testBadPathsAreRefused() async {
        let simctl = RecordingSimctl(appearance: "light")
        do {
            try await SimulatorController(runner: simctl).screenshotsInBothAppearances(on: Self.udid, lightPath: "-o", darkPath: dark, settle: .zero)
            XCTFail("an option-like path is refused")
        } catch {
            XCTAssertEqual(error, .invalidInput)
        }
        let calls = await simctl.calls
        XCTAssertTrue(calls.isEmpty)
    }
}
