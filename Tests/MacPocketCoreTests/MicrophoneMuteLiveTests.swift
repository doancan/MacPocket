import XCTest
@testable import MacPocketCore

/// Mutes this Mac's default input through Core Audio for a moment, reads it back and restores it. Opt-in: it
/// changes a real device.
@MainActor
final class MicrophoneMuteLiveTests: XCTestCase {
    func testMutesAndRestoresTheRealDefaultInput() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["MACPOCKET_TEST_MICROPHONE"] == "1",
                          "Set MACPOCKET_TEST_MICROPHONE=1 on a Mac with an audio input.")
        let system = MicrophoneInputSystem()
        guard let uid = system.defaultInputUID() else { throw XCTSkip("This Mac has no audio input.") }
        let muteBefore = system.mute(of: uid)
        let volumesBefore = system.volumes(of: uid)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "MicrophoneMuteLiveTests-\(UUID().uuidString)"))
        let controller = MicrophoneMuteController(access: system, defaults: defaults, markerKey: "marker")
        XCTAssertEqual(controller.engage(), .muted(uid: uid))
        if muteBefore != nil {
            XCTAssertEqual(system.mute(of: uid), true)
        } else {
            XCTAssertTrue(system.volumes(of: uid).values.allSatisfy { $0 <= 0.0001 })
        }
        controller.release()
        XCTAssertEqual(system.mute(of: uid), muteBefore)
        for (element, level) in volumesBefore {
            XCTAssertEqual(try XCTUnwrap(system.volumes(of: uid)[element]), level, accuracy: 0.01)
        }
        XCTAssertNil(defaults.data(forKey: "marker"))
    }
}
