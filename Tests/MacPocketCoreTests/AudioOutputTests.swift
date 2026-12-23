import XCTest
@testable import MacPocketCore

final class AudioOutputRulesTests: XCTestCase {
    private let speakers = AudioOutputDevice(objectID: 1, uid: "speakers", name: "Hoparlör", kind: .builtIn)
    private let airPods = AudioOutputDevice(objectID: 2, uid: "airpods", name: "AirPods", kind: .bluetooth)
    private let monitor = AudioOutputDevice(objectID: 3, uid: "lg", name: "LG", kind: .display)

    func testCyclesThroughConnectedDevicesInTheChosenOrder() {
        let devices = [speakers, airPods, monitor]
        XCTAssertEqual(AudioOutputRules.next(after: "speakers", devices: devices, cycle: []), airPods)
        XCTAssertEqual(AudioOutputRules.next(after: "lg", devices: devices, cycle: []), speakers, "wraps around")
        XCTAssertEqual(AudioOutputRules.next(after: "speakers", devices: devices, cycle: ["lg", "speakers"]), monitor)
        XCTAssertEqual(AudioOutputRules.next(after: "airpods", devices: devices, cycle: ["lg", "speakers"]), monitor,
                       "the current device isn't in the cycle: start at its first device")
    }

    func testDisconnectedCycleDevicesAreSkipped() {
        XCTAssertEqual(AudioOutputRules.next(after: "speakers", devices: [speakers], cycle: ["airpods", "speakers"]), speakers)
        XCTAssertNil(AudioOutputRules.next(after: nil, devices: [], cycle: []))
    }

    func testVolumeDropsOnlyWhenPersonalAudioFallsBackToSpeakers() {
        let settings = AudioOutputSettings()
        XCTAssertEqual(AudioOutputRules.volumeAfterSwitch(from: airPods, to: speakers, volume: 0.6, settings: settings), 0.25)
        XCTAssertNil(AudioOutputRules.volumeAfterSwitch(from: speakers, to: airPods, volume: 0.6, settings: settings))
        XCTAssertNil(AudioOutputRules.volumeAfterSwitch(from: monitor, to: speakers, volume: 0.6, settings: settings))
        var off = settings
        off.speakerVolumeAfterHeadphones = nil
        XCTAssertNil(AudioOutputRules.volumeAfterSwitch(from: airPods, to: speakers, volume: 0.6, settings: off))
    }

    func testSpeakersThatAreAlreadyQuieterAreNotTurnedUp() {
        let settings = AudioOutputSettings()
        XCTAssertNil(AudioOutputRules.volumeAfterSwitch(from: airPods, to: speakers, volume: 0.1, settings: settings))
        XCTAssertNil(AudioOutputRules.volumeAfterSwitch(from: airPods, to: speakers, volume: 0, settings: settings))
        XCTAssertEqual(AudioOutputRules.volumeAfterSwitch(from: airPods, to: speakers, volume: nil, settings: settings), 0.25, "unknown")
    }
}

final class AudioDevicePriorityTests: XCTestCase {
    func testTheHighestConnectedPreferredDeviceWins() {
        let preferred = ["studio", "airpods", "speakers"]
        XCTAssertEqual(AudioDevicePriority.choice(preferred: preferred, connected: ["speakers", "airpods"], current: "speakers"), "airpods")
        XCTAssertEqual(AudioDevicePriority.choice(preferred: preferred, connected: ["speakers", "airpods", "studio"], current: "airpods"), "studio")
        XCTAssertNil(AudioDevicePriority.choice(preferred: preferred, connected: ["speakers", "airpods"], current: "airpods"), "already there")
    }

    func testNoPreferredDeviceConnectedLeavesTheChoiceToMacOS() {
        XCTAssertNil(AudioDevicePriority.choice(preferred: ["studio"], connected: ["speakers", "monitor"], current: "monitor"))
        XCTAssertNil(AudioDevicePriority.choice(preferred: [], connected: ["speakers"], current: nil))
    }

    /// AirPods' microphone drops their sound to call quality: an excluded input is never chosen and is left when it
    /// becomes the default.
    func testAnExcludedMicrophoneIsNeverUsed() {
        let excluded: Set = ["airpods-mic"]
        XCTAssertEqual(AudioDevicePriority.choice(preferred: ["airpods-mic", "built-in"], excluded: excluded,
                                                  connected: ["built-in", "airpods-mic"], current: "airpods-mic"), "built-in")
        XCTAssertEqual(AudioDevicePriority.choice(preferred: [], excluded: excluded,
                                                  connected: ["airpods-mic", "usb-mic"], current: "airpods-mic"), "usb-mic")
        XCTAssertNil(AudioDevicePriority.choice(preferred: [], excluded: excluded, connected: ["airpods-mic"], current: "airpods-mic"),
                     "nothing else to use")
    }

    func testOlderSettingsKeepTheirValuesAndStartWithTheFeatureOff() throws {
        let stored = Data(#"{"cycle":["lg"],"speakerVolumeAfterHeadphones":0.4}"#.utf8)
        let settings = try XCTUnwrap(AudioOutputSettings.decodeKeepingStoredValues(from: stored))
        XCTAssertEqual(settings.cycle, ["lg"])
        XCTAssertEqual(settings.speakerVolumeAfterHeadphones, 0.4)
        XCTAssertFalse(settings.followsPreferredDevices)
        XCTAssertTrue(settings.preferredOutputs.isEmpty)
        var changed = settings
        changed.followsPreferredDevices = true
        changed.preferredInputs = [PreferredAudioDevice(uid: "usb-mic", name: "USB Mikrofon")]
        changed.excludedInputs = [PreferredAudioDevice(uid: "airpods-mic", name: "AirPods")]
        XCTAssertEqual(AudioOutputSettings.decodeKeepingStoredValues(from: try JSONEncoder().encode(changed)), changed)
    }
}
