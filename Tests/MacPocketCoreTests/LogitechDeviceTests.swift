import MacPocketCore
import MacPocketTestSupport
import XCTest

/// Logitech controls and the thumb wheel, from byte fixtures shaped like an MX Master: ReprogControls at index 9,
/// Thumbwheel at 10, WirelessDeviceStatus at 11, DeviceName at 3.
final class LogitechDeviceTests: XCTestCase {
    /// Left click, middle, back, gesture button, scroll mode button, and a virtual gesture button.
    private static let controls: [[UInt8]] = [
        [0x00, 0x50, 0x00, 0x38, 0x01, 0, 1, 0x01, 0x00],
        [0x00, 0x52, 0x00, 0x3A, 0x31, 0, 2, 0x07, 0x01],
        [0x00, 0x53, 0x00, 0x3C, 0x31, 0, 2, 0x07, 0x01],
        [0x00, 0xC3, 0x00, 0xA9, 0x31, 0, 2, 0x07, 0x01],
        [0x00, 0xC4, 0x00, 0x9D, 0x31, 0, 2, 0x07, 0x01],
        [0x00, 0xD7, 0x00, 0xB4, 0xA0, 0, 3, 0x00, 0x03],
    ]

    private func link(kind: UInt8 = 3, diverted: Set<UInt8> = []) -> ScriptedHIDPPLink {
        var answers: [[UInt8]: [UInt8]] = [
            [0x11, 0xFF, 0x00, 0x1B]: [0x11, 0xFF, 0x00, 0x1B, 4, 5, 0x5A],
            [0x11, 0xFF, 0x00, 0x0B, 0x00, 0x01]: [0x11, 0xFF, 0x00, 0x0B, 1],
            [0x11, 0xFF, 0x01, 0x0B]: [0x11, 0xFF, 0x01, 0x0B, 11],
            [0x11, 0xFF, 0x03, 0x0B]: [0x11, 0xFF, 0x03, 0x0B, 11],
            [0x11, 0xFF, 0x03, 0x1B]: [0x11, 0xFF, 0x03, 0x1B] + Array("MX Master 4".utf8),
            [0x11, 0xFF, 0x03, 0x2B]: [0x11, 0xFF, 0x03, 0x2B, kind],
            [0x11, 0xFF, 0x09, 0x0B]: [0x11, 0xFF, 0x09, 0x0B, UInt8(Self.controls.count)],
            [0x11, 0xFF, 0x0A, 0x0B]: [0x11, 0xFF, 0x0A, 0x0B, 0, 20, 0, 120, 0, 0x08],
            [0x11, 0xFF, 0x0A, 0x1B]: [0x11, 0xFF, 0x0A, 0x1B, 0, 0],
        ]
        let features: [UInt8: UInt16] = [1: 0x0001, 2: 0x0003, 3: 0x0005, 4: 0x1D4F, 5: 0x1004, 6: 0x1814, 7: 0x2121, 8: 0x2201,
                                         9: 0x1B04, 10: 0x2150, 11: 0x1D4B]
        for (index, id) in features {
            answers[[0x11, 0xFF, 0x01, 0x1B, index]] = [0x11, 0xFF, 0x01, 0x1B, UInt8(id >> 8), UInt8(id & 0xFF), 0, 1]
        }
        for (index, control) in Self.controls.enumerated() {
            answers[[0x11, 0xFF, 0x09, 0x1B, UInt8(index)]] = [0x11, 0xFF, 0x09, 0x1B] + control
            answers[[0x11, 0xFF, 0x09, 0x2B, control[0], control[1]]] = [0x11, 0xFF, 0x09, 0x2B, control[0], control[1],
                                                                       diverted.contains(control[1]) ? 1 : 0]
        }
        return ScriptedHIDPPLink(answers)
    }

    private func profile(_ link: ScriptedHIDPPLink) throws -> LogitechDeviceProfile {
        try LogitechDeviceProfile.read(HIDPPDevice(link: link, deviceIndex: 0xFF, softwareID: HIDPP.controlsSoftwareID),
                                       productName: "Mouse", productID: 0xB042, transport: .bluetooth)
    }

    private func message(_ bytes: [UInt8]) throws -> HIDPPMessage {
        try XCTUnwrap(HIDPPMessage(report: ScriptedHIDPPLink.padded(bytes)))
    }

    // MARK: - Reading

    func testAMouseIsReadWithoutWritingAnythingToIt() throws {
        let link = link()
        let profile = try profile(link)
        XCTAssertEqual(profile.name, "MX Master 4")
        XCTAssertEqual(profile.kind, .mouse)
        XCTAssertEqual(profile.protocolVersion, "4.5")
        XCTAssertEqual(profile.controls.count, 6)
        XCTAssertEqual(profile.assignableControls.map(\.cid), [0xC3, 0xC4],
                       "middle and back reach macOS as clicks, the virtual gesture is not a button, left click cannot be diverted")
        XCTAssertEqual(profile.thumbWheel, .init(nativeResolution: 20, divertedResolution: 120, positiveIsLeft: true, reportsTap: true))
        XCTAssertEqual(profile.foundDiverted, .init())
        let writes = link.sent.filter { ($0[2] == 9 && $0[3] >> 4 == 3) || ($0[2] == 10 && $0[3] >> 4 == 2) }
        XCTAssertTrue(writes.isEmpty, "discovery is read-only")
    }

    /// A keyboard's profile is read for the device information, but its keys are not offered as mouse buttons.
    func testAKeyboardIsReadButOffersNoButtons() throws {
        let profile = try profile(link(kind: 0))
        XCTAssertEqual(profile.kind, .keyboard)
        XCTAssertEqual(profile.controls.count, 6)
        XCTAssertTrue(profile.assignableControls.isEmpty)
        XCTAssertEqual(LogitechDivertRequest.everything.diverts(for: profile, heldByOthers: .init()), .init())
    }

    func testWhatWasAlreadyDivertedIsNoted() throws {
        let profile = try profile(link(diverted: [0xC4]))
        XCTAssertEqual(profile.foundDiverted, .init(controls: [0xC4]))
        XCTAssertTrue(profile.diagnosticText.contains("already diverted"))
    }

    func testTheDeviceInformationNamesFeaturesAndControls() throws {
        let text = try profile(link()).diagnosticText
        for part in ["MX Master 4", "0xB042", "bluetooth", "kind: mouse", "HID++ 4.5", "[9] 0x1B04 ReprogControlsV4", "0x00C3 task 0x00A9 flags 0x31/0x01",
                     "Thumb wheel: 20 native / 120 diverted per turn, positive = left, tap"] {
            XCTAssertTrue(text.contains(part), "\(part) in\n\(text)")
        }
    }

    // MARK: - Diverting

    /// Only the divert bit is marked valid, so nothing else about the control changes and nothing is stored on it.
    func testDivertRequestsAreTemporaryAndTouchNothingElse() throws {
        let link = ScriptedHIDPPLink([[0x11, 0xFF, 0x09, 0x3B]: [0x11, 0xFF, 0x09, 0x3B],
                                      [0x11, 0xFF, 0x0A, 0x2B]: [0x11, 0xFF, 0x0A, 0x2B]])
        let device = HIDPPDevice(link: link, deviceIndex: 0xFF, softwareID: 0xB)
        try device.setDiverted(true, cid: 0x1A0, reprogIndex: 9)
        try device.setDiverted(false, cid: 0xC3, reprogIndex: 9)
        try device.setThumbWheelDiverted(true, index: 10)
        try device.setThumbWheelDiverted(false, index: 10)
        XCTAssertEqual(link.sent.map { Array($0.prefix(9)) }, [[0x11, 0xFF, 0x09, 0x3B, 0x01, 0xA0, 0x03, 0, 0],
                                                              [0x11, 0xFF, 0x09, 0x3B, 0x00, 0xC3, 0x02, 0, 0],
                                                              [0x11, 0xFF, 0x0A, 0x2B, 1, 0, 0, 0, 0],
                                                              [0x11, 0xFF, 0x0A, 0x2B, 0, 0, 0, 0, 0]])
    }

    func testOnlyWantedControlsTheDeviceHasAreDiverted() throws {
        let profile = try profile(link())
        let wanted = LogitechDivertRequest.only(.init(controls: [0xC3, 0x1A0, 0x53], thumbWheel: true))
        XCTAssertEqual(wanted.diverts(for: profile, heldByOthers: .init()), .init(controls: [0xC3], thumbWheel: true))
        XCTAssertEqual(wanted.diverts(for: profile, heldByOthers: .init(controls: [0xC3], thumbWheel: true)), .init())
        XCTAssertEqual(LogitechDivertRequest.everything.diverts(for: profile, heldByOthers: .init()),
                       .init(controls: [0xC3, 0xC4], thumbWheel: true))
    }

    // MARK: - Events

    func testEventsAreReadFromTheDevicesOwnReports() throws {
        let profile = try profile(link())
        func event(_ bytes: [UInt8]) throws -> LogitechDeviceEvent? { .parse(try message(bytes), profile: profile) }
        XCTAssertEqual(try event([0x11, 0xFF, 0x09, 0x00, 0x00, 0xC3, 0x00, 0xC4]), .divertedButtons([0xC3, 0xC4]))
        XCTAssertEqual(try event([0x11, 0xFF, 0x09, 0x00]), .divertedButtons([]))
        XCTAssertNil(try event([0x11, 0xFF, 0x09, 0x10, 0x00, 0xC3]), "raw movement is not a press")
        XCTAssertNil(try event([0x11, 0xFF, 0x09, 0x0B, 0x00, 0xC3]), "an answer is not an event")
        XCTAssertNil(try event([0x11, 0x02, 0x09, 0x00, 0x00, 0xC3]), "another device")
        XCTAssertEqual(try event([0x11, 0xFF, 0x0A, 0x00, 0xFF, 0xF9, 0, 0, 2]), .thumbWheel(rotation: -7, ended: false))
        XCTAssertEqual(try event([0x11, 0xFF, 0x0A, 0x00, 0, 0, 0, 0, 3]), .thumbWheel(rotation: 0, ended: true))
        XCTAssertEqual(try event([0x11, 0xFF, 0x0B, 0x00, 1, 1, 1]), .reconnected)
    }

    func testAReceiverAnnouncesAReconnectedDevice() throws {
        var profile = try profile(link())
        profile.deviceIndex = 2
        XCTAssertEqual(LogitechDeviceEvent.parse(try message([0x10, 0x02, 0x41, 0x10, 0x22, 0x42, 0xB0]), profile: profile), .reconnected)
        XCTAssertNil(LogitechDeviceEvent.parse(try message([0x10, 0x02, 0x41, 0x10, 0x62, 0x42, 0xB0]), profile: profile), "link lost")
        XCTAssertNil(LogitechDeviceEvent.parse(try message([0x10, 0x03, 0x41, 0x10, 0x22, 0x42, 0xB0]), profile: profile), "another slot")
    }

    func testPressesAndReleasesComeFromTheHeldList() {
        var tracker = LogitechPressTracker()
        var change = tracker.update([0xC3])
        XCTAssertEqual(change.pressed, [0xC3])
        change = tracker.update([0xC3, 0xC4])
        XCTAssertEqual(change.pressed, [0xC4], "a held button is not pressed again")
        change = tracker.update([])
        XCTAssertTrue(change.pressed.isEmpty)
        XCTAssertEqual(change.released, [0xC3, 0xC4])
        _ = tracker.update([0xC3])
        tracker.forget(0xC3)
        change = tracker.update([0xC3])
        XCTAssertEqual(change.pressed, [0xC3], "its release went by unseen while it was not diverted")
    }

    // MARK: - Thumb wheel

    func testTheThumbWheelCountsNotchesNotTouches() {
        let wheel = LogitechThumbWheel(nativeResolution: 20, divertedResolution: 120, positiveIsLeft: true, reportsTap: false)
        XCTAssertEqual(wheel.incrementsPerNotch, 6)
        var tracker = LogitechThumbWheelTracker()
        XCTAssertNil(tracker.turned(rotation: 2, ended: false, wheel: wheel))
        XCTAssertNil(tracker.turned(rotation: 0, ended: true, wheel: wheel))
        XCTAssertNil(tracker.turned(rotation: 5, ended: false, wheel: wheel), "the last touch was forgotten")
        XCTAssertEqual(tracker.turned(rotation: 1, ended: false, wheel: wheel), true)
        XCTAssertNil(tracker.turned(rotation: -5, ended: false, wheel: wheel), "turning back starts over")
        XCTAssertEqual(tracker.turned(rotation: -8, ended: false, wheel: wheel), false)
        XCTAssertNil(tracker.turned(rotation: -4, ended: false, wheel: wheel))
        XCTAssertEqual(tracker.turned(rotation: -1, ended: false, wheel: wheel), false, "the remainder is kept")
        let unknown = LogitechThumbWheel(nativeResolution: 0, divertedResolution: 0, positiveIsLeft: false, reportsTap: false)
        var plain = LogitechThumbWheelTracker()
        XCTAssertEqual(plain.turned(rotation: 1, ended: false, wheel: unknown), false)
    }

    func testAThumbWheelTurnMatchesItsOrdinaryScrollDirection() {
        XCTAssertEqual(MouseButtonInput.thumbWheel(left: true, naturalScrolling: false)?.rawValue, 100)
        XCTAssertEqual(MouseButtonInput.thumbWheel(left: true, naturalScrolling: true)?.rawValue, 101)
        XCTAssertEqual(MouseButtonInput.thumbWheel(left: false, naturalScrolling: true)?.rawValue, 100)
    }

    // MARK: - Assignments

    func testAControlIsAnInputThatSurvivesSaving() throws {
        let gesture = try XCTUnwrap(MouseButtonInput(logitechControl: 0xC3))
        XCTAssertEqual(gesture.key, "65731", "stored: must never change")
        XCTAssertEqual(gesture.logitechControl, 0xC3)
        XCTAssertFalse(gesture.isWheel)
        XCTAssertTrue(try XCTUnwrap(MouseButtonInput(logitechControl: 0x1234)).localizedTitle.contains("0x1234"), "an unknown control")
        XCTAssertNil(MouseButtonInput(logitechControl: 0))
        XCTAssertNil(MouseButtonInput(rawValue: 0x10000))
        XCTAssertNil(MouseButtonInput(rawValue: 0x20000))
        XCTAssertNil(MouseButtonInput(rawValue: 3)?.logitechControl)
        let defaults = temporaryDefaults()
        var settings = MouseButtonSettings()
        settings.enabled = true
        settings.set(.init(.missionControl), for: gesture, application: nil)
        settings.set(.init(.copy), for: gesture, application: "com.apple.Safari")
        settings.save(to: defaults)
        let loaded = MouseButtonSettings.load(from: defaults)
        XCTAssertEqual(loaded.binding(for: gesture, application: nil).action, .missionControl)
        XCTAssertEqual(loaded.binding(for: gesture, application: "com.apple.Safari").action, .copy)
    }
}
