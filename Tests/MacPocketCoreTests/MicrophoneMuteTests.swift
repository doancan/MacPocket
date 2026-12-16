import XCTest
@testable import MacPocketCore

/// A Core Audio stand-in: devices by UID, each with an optional mute control and per-element volumes.
private final class FakeInputs: MicrophoneInputAccess {
    struct Device {
        var mute: Bool?
        var volumes: [UInt32: Float] = [:]
        var refusesWrites = false
    }

    var devices: [String: Device] = [:]
    var defaultUID: String?

    func defaultInputUID() -> String? { defaultUID }
    func isPresent(_ uid: String) -> Bool { devices[uid] != nil }
    func mute(of uid: String) -> Bool? { devices[uid]?.mute }
    func setMute(_ muted: Bool, of uid: String) -> Bool {
        guard let device = devices[uid], device.mute != nil, !device.refusesWrites else { return false }
        devices[uid]?.mute = muted
        return true
    }
    func volumes(of uid: String) -> [UInt32: Float] { devices[uid]?.volumes ?? [:] }
    func setVolume(_ value: Float, element: UInt32, of uid: String) -> Bool {
        guard let device = devices[uid], device.volumes[element] != nil, !device.refusesWrites else { return false }
        devices[uid]?.volumes[element] = value
        return true
    }
}

@MainActor
final class MicrophoneMuteControllerTests: XCTestCase {
    private let key = "test.microphone.pendingRestore"
    private var defaults: UserDefaults!
    private var inputs: FakeInputs!

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: "MicrophoneMuteControllerTests-\(UUID().uuidString)")
        inputs = FakeInputs()
        inputs.devices = ["builtin": .init(mute: false), "usb": .init(mute: nil, volumes: [1: 0.62, 2: 0.48])]
        inputs.defaultUID = "builtin"
    }

    private func controller() -> MicrophoneMuteController {
        MicrophoneMuteController(access: inputs, defaults: defaults, markerKey: key)
    }

    func testMutesThroughTheMuteControlAndRestoresIt() {
        let mute = controller()
        XCTAssertEqual(mute.engage(), .muted(uid: "builtin"))
        XCTAssertEqual(inputs.devices["builtin"]?.mute, true)
        XCTAssertNotNil(defaults.data(forKey: key), "recorded for crash recovery")
        XCTAssertEqual(mute.release(), .unmuted)
        XCTAssertEqual(inputs.devices["builtin"]?.mute, false)
        XCTAssertNil(defaults.data(forKey: key))
    }

    func testDeviceWithoutMuteFallsBackToVolumeAndRestoresTheExactLevels() {
        inputs.defaultUID = "usb"
        let mute = controller()
        XCTAssertEqual(mute.engage(), .muted(uid: "usb"))
        XCTAssertEqual(inputs.devices["usb"]?.volumes, [1: 0, 2: 0])
        mute.release()
        XCTAssertEqual(inputs.devices["usb"]?.volumes, [1: 0.62, 2: 0.48])
    }

    func testAlreadyMutedDeviceIsReportedAndNotHeld() {
        inputs.devices["builtin"]?.mute = true
        let mute = controller()
        XCTAssertEqual(mute.engage(), .alreadyMuted(uid: "builtin"))
        XCTAssertFalse(mute.engaged, "the page must not offer to unmute what the mute does not hold")
        XCTAssertNil(defaults.data(forKey: key))
        inputs.defaultUID = "usb"
        inputs.devices["usb"]?.volumes = [1: 0, 2: 0]
        XCTAssertEqual(mute.engage(), .alreadyMuted(uid: "usb"), "input volume already at zero")
    }

    func testReleaseSaysWhenADeviceCouldNotBePutBack() {
        let mute = controller()
        _ = mute.engage()
        inputs.devices["builtin"]?.refusesWrites = true
        XCTAssertEqual(mute.release(), .restorePending)
        XCTAssertTrue(mute.hasPendingRestore)
        inputs.devices["builtin"]?.refusesWrites = false
        mute.devicesChanged()
        XCTAssertEqual(inputs.devices["builtin"]?.mute, false)
        XCTAssertFalse(mute.hasPendingRestore)
    }

    func testNewDefaultThatIsAlreadyMutedKeepsTheMuteAndNoticesAnUnmute() {
        let mute = controller()
        _ = mute.engage()
        inputs.devices["usb"]?.volumes = [1: 0, 2: 0]
        inputs.defaultUID = "usb"
        XCTAssertEqual(mute.defaultInputChanged(), .muted(uid: "usb"))
        XCTAssertTrue(mute.engaged)
        inputs.devices["usb"]?.volumes = [1: 0.5, 2: 0.5] // raised in System Settings
        XCTAssertFalse(mute.reconcile())
    }

    func testRefusedDeviceIsReportedAndNothingIsHeld() {
        inputs.devices["builtin"]?.refusesWrites = true
        let mute = controller()
        XCTAssertEqual(mute.engage(), .failed(uid: "builtin"))
        XCTAssertFalse(mute.engaged)
        XCTAssertNil(defaults.data(forKey: key))
    }

    func testNoInputDevice() {
        inputs.defaultUID = nil
        XCTAssertEqual(controller().engage(), .noInput)
    }

    func testFollowsTheDefaultInputWhileEngaged() {
        let mute = controller()
        _ = mute.engage()
        inputs.defaultUID = "usb"
        XCTAssertEqual(mute.defaultInputChanged(), .muted(uid: "usb"))
        XCTAssertEqual(inputs.devices["builtin"]?.mute, false, "the old device is given back")
        XCTAssertEqual(inputs.devices["usb"]?.volumes, [1: 0, 2: 0])
        mute.release()
        XCTAssertEqual(inputs.devices["usb"]?.volumes, [1: 0.62, 2: 0.48])
    }

    func testDefaultInputChangeDoesNothingWhenNotEngaged() {
        let mute = controller()
        inputs.defaultUID = "usb"
        XCTAssertNil(mute.defaultInputChanged())
        XCTAssertEqual(inputs.devices["usb"]?.volumes, [1: 0.62, 2: 0.48])
    }

    func testNewDefaultThatCannotBeMutedEndsTheMute() {
        let mute = controller()
        _ = mute.engage()
        inputs.devices["usb"]?.refusesWrites = true
        inputs.defaultUID = "usb"
        XCTAssertEqual(mute.defaultInputChanged(), .failed(uid: "usb"))
        XCTAssertFalse(mute.engaged, "a live microphone must not look muted")
        XCTAssertEqual(inputs.devices["builtin"]?.mute, false)
    }

    func testUnmutedElsewhereLetsGoWithoutOverwriting() {
        let mute = controller()
        _ = mute.engage()
        inputs.devices["builtin"]?.mute = false // System Settings
        XCTAssertFalse(mute.reconcile())
        XCTAssertFalse(mute.engaged)
        XCTAssertNil(defaults.data(forKey: key))
    }

    func testValueChangedByOthersIsNotOverwrittenOnRelease() {
        inputs.defaultUID = "usb"
        let mute = controller()
        _ = mute.engage()
        inputs.devices["usb"]?.volumes = [1: 0.3, 2: 0.3]
        mute.release()
        XCTAssertEqual(inputs.devices["usb"]?.volumes, [1: 0.3, 2: 0.3])
    }

    func testDisconnectedDeviceIsRestoredWhenItReturns() {
        inputs.defaultUID = "usb"
        let mute = controller()
        _ = mute.engage()
        let unplugged = inputs.devices.removeValue(forKey: "usb")
        inputs.defaultUID = "builtin"
        XCTAssertEqual(mute.release(), .restorePending)
        XCTAssertNotNil(defaults.data(forKey: key), "kept: macOS gives a returning device its last levels")
        inputs.devices["usb"] = unplugged
        mute.devicesChanged()
        XCTAssertEqual(inputs.devices["usb"]?.volumes, [1: 0.62, 2: 0.48])
        XCTAssertNil(defaults.data(forKey: key))
    }

    func testADeviceThatStaysAwayDoesNotBlockLaterUnmutes() {
        inputs.defaultUID = "usb"
        let mute = controller()
        _ = mute.engage()
        inputs.devices.removeValue(forKey: "usb") // unplugged while muted and never plugged back in
        inputs.defaultUID = "builtin"
        XCTAssertEqual(mute.release(), .restorePending)
        XCTAssertEqual(mute.engage(), .muted(uid: "builtin"))
        XCTAssertEqual(mute.release(), .unmuted, "the microphone in use is live again")
        XCTAssertEqual(inputs.devices["builtin"]?.mute, false)
        XCTAssertTrue(mute.hasPendingRestore, "the absent device is still put back when it returns")
    }

    func testADeviceThatStaysAwayDoesNotBlockUnmutesAfterAnUnmuteElsewhere() {
        inputs.defaultUID = "usb"
        let mute = controller()
        _ = mute.engage()
        inputs.devices.removeValue(forKey: "usb")
        inputs.defaultUID = "builtin"
        XCTAssertEqual(mute.defaultInputChanged(), .muted(uid: "builtin"))
        inputs.devices["builtin"]?.mute = false // unmuted in System Settings
        XCTAssertFalse(mute.reconcile())
        XCTAssertEqual(mute.engage(), .muted(uid: "builtin"))
        XCTAssertEqual(mute.release(), .unmuted)
    }

    func testRecoversAfterACrash() {
        _ = controller().engage() // the process dies holding the mute
        XCTAssertEqual(inputs.devices["builtin"]?.mute, true)
        MicrophoneMuteController.recover(access: inputs, defaults: defaults, markerKey: key)
        XCTAssertEqual(inputs.devices["builtin"]?.mute, false)
        XCTAssertNil(defaults.data(forKey: key))
    }

    func testCorruptMarkerIsIgnored() {
        defaults.set(Data("not json".utf8), forKey: key)
        MicrophoneMuteController.recover(access: inputs, defaults: defaults, markerKey: key)
        XCTAssertEqual(inputs.devices["builtin"]?.mute, false)
    }

    func testToggle() {
        let mute = controller()
        XCTAssertEqual(mute.toggle(), .muted(uid: "builtin"))
        XCTAssertEqual(mute.toggle(), .unmuted)
        XCTAssertEqual(inputs.devices["builtin"]?.mute, false)
    }

    func testSettingsHaveNoShortcutByDefaultAndSurviveMissingKeys() throws {
        let settings = MicrophoneMuteSettings()
        XCTAssertNil(settings.shortcut, "nothing mutes until the person asks")
        XCTAssertTrue(settings.showsMenuBarIndicator, "shown only while muted")
        defaults.set(Data("{}".utf8), forKey: MicrophoneMuteSettings.storageKey)
        XCTAssertEqual(MicrophoneMuteSettings.load(from: defaults), MicrophoneMuteSettings())
    }
}
