import XCTest
@testable import MacPocketCore

final class BluetoothBatteryTests: XCTestCase {
    private let profiler = """
    {"SPBluetoothDataType":[{"controller_properties":{},
      "device_connected":[
        {"Alex’s Magic Keyboard":{"device_address":"88:4D:7C:EE:50:D6","device_minorType":"Keyboard"}},
        {"Alex's Magic Trackpad 2":{"device_address":"64:A5:C3:F1:7B:96","device_minorType":"Magic Trackpad"}},
        {"MX Master":{"device_address":"C7:79:29:95:8A:D6","device_minorType":"Mouse"}},
        {"Alex’s AirPods Pro":{"device_address":"2C:32:6A:F3:BA:1B","device_minorType":"Headphones",
           "device_batteryLevelLeft":"80%","device_batteryLevelRight":"75%","device_batteryLevelCase":"40%"}}
      ],
      "device_not_connected":[{"Office":{"device_address":"34:FD:6A:38:09:F9"}}]}]}
    """.data(using: .utf8)!

    func testParsesConnectedDevicesKindsAndAirPodsLevels() {
        let devices = BluetoothBatteryParser.connectedDevices(fromSystemProfiler: profiler)
        XCTAssertEqual(devices.map(\.name), ["Alex’s AirPods Pro", "Alex’s Magic Keyboard", "Alex's Magic Trackpad 2", "MX Master"])
        XCTAssertEqual(devices.map(\.kind), [.headphones, .keyboard, .trackpad, .mouse])
        let airPods = devices[0]
        XCTAssertEqual(airPods.levels, .init(left: 80, right: 75, batteryCase: 40))
        XCTAssertEqual(airPods.levels.lowest, 75, "The case doesn't count while the buds report")
        XCTAssertTrue(devices[3].levels.isEmpty)
        XCTAssertTrue(BluetoothBatteryParser.connectedDevices(fromSystemProfiler: Data("{}".utf8)).isEmpty)
    }

    func testReadsWhetherBluetoothIsTurnedOff() {
        func profiler(_ state: String) -> Data {
            Data(#"{"SPBluetoothDataType":[{"controller_properties":{"controller_state":"\#(state)"}}]}"#.utf8)
        }
        XCTAssertTrue(BluetoothBatteryParser.isTurnedOff(fromSystemProfiler: profiler("attrib_off")))
        XCTAssertFalse(BluetoothBatteryParser.isTurnedOff(fromSystemProfiler: profiler("attrib_on")))
        XCTAssertFalse(BluetoothBatteryParser.isTurnedOff(fromSystemProfiler: self.profiler), "no state reported: not off")
        XCTAssertFalse(BluetoothBatteryParser.isTurnedOff(fromSystemProfiler: Data("{}".utf8)))
    }

    func testParsesPairedDevicesThatAreNotConnected() {
        let paired = BluetoothBatteryParser.pairedDevices(fromSystemProfiler: profiler)
        XCTAssertEqual(paired, [BluetoothPairedDevice(address: BluetoothBatteryParser.normalize("34:FD:6A:38:09:F9"), name: "Office", kind: .other)])
        let speaker = #"{"SPBluetoothDataType":[{"device_not_connected":[{"Mutfak":{"device_address":"AA-BB-CC-DD-EE-FF","device_minorType":"Headphones"}},{"Adsız":{}}]}]}"#
        XCTAssertEqual(BluetoothBatteryParser.pairedDevices(fromSystemProfiler: Data(speaker.utf8)).map(\.kind), [.headphones],
                       "an entry without an address is skipped")
        XCTAssertTrue(BluetoothBatteryParser.pairedDevices(fromSystemProfiler: Data("{}".utf8)).isEmpty)
    }

    func testRegistryLevelsAreMatchedByNormalizedAddress() {
        XCTAssertEqual(BluetoothBatteryParser.normalize("64-a5-c3-f1-7b-96"), "64:A5:C3:F1:7B:96")
        let merged = BluetoothBatteryParser.merge(BluetoothBatteryParser.connectedDevices(fromSystemProfiler: profiler), registry: [
            BluetoothBatteryParser.normalize("64-a5-c3-f1-7b-96"): RegistryBattery(level: 4, productID: 0x0265, wired: false),
            "88:4D:7C:EE:50:D6": RegistryBattery(level: 65, productID: 0x029F, wired: false),
        ])
        XCTAssertEqual(merged.first { $0.kind == .trackpad }?.levels.main, 4)
        XCTAssertEqual(merged.first { $0.kind == .keyboard }?.levels.lowest, 65)
        XCTAssertNil(merged.first { $0.kind == .mouse }?.levels.lowest)
    }

    /// Charging over its cable, the trackpad is a USB device that the Bluetooth list doesn't show as
    /// connected.
    func testCabledAccessoryStaysListedAsCharging() {
        let keyboardOnly = BluetoothBatteryParser.connectedDevices(fromSystemProfiler: profiler).filter { $0.kind == .keyboard }
        let merged = BluetoothBatteryParser.merge(keyboardOnly, registry: [
            "64:A5:C3:F1:7B:96": RegistryBattery(level: 13, productID: 0x0265, wired: true),
            "88:4D:7C:EE:50:D6": RegistryBattery(level: 65, productID: 0x029F, wired: false),
        ])
        let trackpad = merged.first { $0.address == "64:A5:C3:F1:7B:96" }
        XCTAssertEqual(trackpad?.name, "Magic Trackpad")
        XCTAssertEqual(trackpad?.kind, .trackpad)
        XCTAssertEqual(trackpad?.levels.main, 13)
        XCTAssertEqual(trackpad?.charging, true)
        XCTAssertEqual(merged.count, 2)
    }

    /// On its cable a Magic Keyboard is a USB device: the profiler lists it only as not connected, under the name
    /// the user gave it, and a full battery is no longer charging.
    func testCabledAccessoryKeepsItsOwnNameAndShowsNoChargingWhenFull() {
        let profiler = """
        {"SPBluetoothDataType":[{"device_not_connected":[
          {"Alex’s Magic Keyboard":{"device_address":"F0:B3:EC:12:34:56","device_minorType":"Keyboard"}}]}]}
        """.data(using: .utf8)!
        let paired = BluetoothBatteryParser.pairedNames(fromSystemProfiler: profiler)
        let full = BluetoothBatteryParser.merge([], registry: ["F0:B3:EC:12:34:56": RegistryBattery(level: 100, productID: 0x029F, wired: true)],
                                                pairedNames: paired)
        XCTAssertEqual(full.first?.name, "Alex’s Magic Keyboard")
        XCTAssertEqual(full.first?.kind, .keyboard)
        XCTAssertEqual(full.first?.wired, true)
        XCTAssertEqual(full.first?.charging, false, "a full battery on its cable is not charging")
        let charging = BluetoothBatteryParser.merge([], registry: ["F0:B3:EC:12:34:56": RegistryBattery(level: 60, productID: 0x029F, wired: true)],
                                                    pairedNames: paired)
        XCTAssertEqual(charging.first?.charging, true)
    }

    func testLogitechLevelsAreMatchedByName() {
        let devices = BluetoothBatteryParser.connectedDevices(fromSystemProfiler: profiler)
        let merged = BluetoothBatteryParser.merge(devices, logitech: [
            (name: "MX Master", kind: .mouse, reading: .init(percent: 50, charging: false)),
            (name: "MX Keys", kind: .keyboard, reading: .init(percent: 80, charging: true)),
        ])
        XCTAssertEqual(merged.first { $0.name == "MX Master" }?.levels.main, 50)
        let keys = merged.first { $0.name == "MX Keys" }
        XCTAssertEqual(keys?.levels.main, 80)
        XCTAssertEqual(keys?.charging, true)
        XCTAssertEqual(merged.count, devices.count + 1)
    }

    func testLowBatteryNotifiesOnceUntilCharged() {
        var alerts = LowBatteryAlerts()
        let settings = BluetoothBatterySettings() // threshold 20, re-armed at 30
        func device(_ level: Int) -> BluetoothBatteryDevice {
            BluetoothBatteryDevice(address: "A", name: "Trackpad", kind: .trackpad, levels: .init(main: level))
        }
        XCTAssertTrue(alerts.evaluate([device(50)], settings: settings).isEmpty)
        XCTAssertEqual(alerts.evaluate([device(19)], settings: settings).map(\.name), ["Trackpad"])
        XCTAssertTrue(alerts.evaluate([device(10)], settings: settings).isEmpty, "Already told")
        XCTAssertTrue(alerts.evaluate([device(25)], settings: settings).isEmpty, "Not charged enough to re-arm")
        XCTAssertTrue(alerts.evaluate([device(18)], settings: settings).isEmpty)
        XCTAssertTrue(alerts.evaluate([device(35)], settings: settings).isEmpty)
        XCTAssertEqual(alerts.evaluate([device(20)], settings: settings).count, 1, "Charged, then low again")
    }

    /// Changing the threshold used to rebuild the alert state, so a device already reported was reported again.
    func testChangingTheThresholdDoesNotRepeatAnAlert() {
        var alerts = LowBatteryAlerts()
        var settings = BluetoothBatterySettings()
        let trackpad = BluetoothBatteryDevice(address: "A", name: "Trackpad", kind: .trackpad, levels: .init(main: 12))
        XCTAssertEqual(alerts.evaluate([trackpad], settings: settings).count, 1)
        settings.threshold = 15
        XCTAssertTrue(alerts.evaluate([trackpad], settings: settings).isEmpty)
        settings.threshold = 30
        XCTAssertTrue(alerts.evaluate([trackpad], settings: settings).isEmpty)
    }

    func testRaisingTheThresholdReportsADeviceNowUnderIt() {
        var alerts = LowBatteryAlerts()
        var settings = BluetoothBatterySettings()
        let keyboard = BluetoothBatteryDevice(address: "K", name: "Keyboard", kind: .keyboard, levels: .init(main: 25))
        XCTAssertTrue(alerts.evaluate([keyboard], settings: settings).isEmpty)
        settings.threshold = 30
        XCTAssertEqual(alerts.evaluate([keyboard], settings: settings).count, 1)
    }

    func testHiddenAndChargingDevicesAreNotReported() {
        var alerts = LowBatteryAlerts()
        var settings = BluetoothBatterySettings()
        let hidden = BluetoothBatteryDevice(address: "H", name: "Old Mouse", kind: .mouse, levels: .init(main: 5))
        let charging = BluetoothBatteryDevice(address: "C", name: "Trackpad", kind: .trackpad, levels: .init(main: 8), charging: true)
        settings.setHidden(true, BluetoothDeviceReference(hidden))
        XCTAssertTrue(alerts.evaluate([hidden, charging], settings: settings).isEmpty)
        var unplugged = charging
        unplugged.charging = false
        XCTAssertEqual(alerts.evaluate([hidden, unplugged], settings: settings).map(\.address), ["C"], "reported once it runs on battery")
    }

    /// Hidden, charged, shown again, drained: the device must be reported again.
    func testAHiddenDeviceStillReArmsWhenCharged() {
        var alerts = LowBatteryAlerts()
        var settings = BluetoothBatterySettings()
        func trackpad(_ level: Int) -> BluetoothBatteryDevice {
            BluetoothBatteryDevice(address: "T", name: "Trackpad", kind: .trackpad, levels: .init(main: level))
        }
        XCTAssertEqual(alerts.evaluate([trackpad(10)], settings: settings).count, 1)
        settings.setHidden(true, BluetoothDeviceReference(trackpad(10)))
        XCTAssertTrue(alerts.evaluate([trackpad(90)], settings: settings).isEmpty)
        settings.setHidden(false, BluetoothDeviceReference(trackpad(90)))
        XCTAssertEqual(alerts.evaluate([trackpad(15)], settings: settings).count, 1)
    }

    /// The registry only covers Apple's Magic accessories; AirPods and Logitech devices come from the profiler,
    /// so it is read more often while one is listed, and on demand when someone looks at the list.
    func testProfilerIsReadSoonerForAccessoriesTheRegistryMisses() {
        let now = Date()
        func due(age: TimeInterval?, unregistered: Bool = false, onDemand: Bool = false, changed: Bool = false) -> Bool {
            BluetoothRefreshSchedule.profilerDue(lastProfile: age.map { now.addingTimeInterval(-$0) }, now: now,
                                                 addressesChanged: changed, forced: false,
                                                 hasUnregisteredDevices: unregistered, onDemand: onDemand)
        }
        XCTAssertTrue(due(age: nil))
        XCTAssertTrue(due(age: 30, changed: true))
        XCTAssertFalse(due(age: 300))
        XCTAssertTrue(due(age: 601))
        XCTAssertFalse(due(age: 100, unregistered: true))
        XCTAssertTrue(due(age: 181, unregistered: true))
        XCTAssertFalse(due(age: 30, onDemand: true))
        XCTAssertTrue(due(age: 61, onDemand: true))
    }

    func testSameNameDevicesAreTrackedApart() {
        var alerts = LowBatteryAlerts()
        let settings = BluetoothBatterySettings()
        let first = BluetoothBatteryDevice(address: "1", name: "Doğan’ın Klavyesi", kind: .keyboard, levels: .init(main: 10))
        let second = BluetoothBatteryDevice(address: "2", name: "Doğan’ın Klavyesi", kind: .keyboard, levels: .init(main: 15))
        XCTAssertEqual(alerts.evaluate([first, second], settings: settings).map(\.address), ["1", "2"])
        XCTAssertTrue(alerts.evaluate([second], settings: settings).isEmpty, "a device that left keeps its state")
        XCTAssertTrue(alerts.evaluate([first, second], settings: settings).isEmpty)
    }

    /// A Logitech device the Bluetooth list doesn't show yet gets a "logitech:" ID until the list catches up;
    /// the service re-reads the list as soon as such a name appears, so the ID settles in one pass.
    func testUnmatchedLogitechNamesAreTheOnesTheProfilerMissed() {
        let profiled = [BluetoothBatteryDevice(address: "AA", name: "MX Master 3S", kind: .mouse, levels: .init())]
        let reading = HIDPPBattery.Reading(percent: 50, charging: false)
        let unmatched = BluetoothBatteryParser.unmatchedLogitechNames(in: profiled, logitech: [
            (name: "MX Master", kind: .mouse, reading: reading),
            (name: "MX Keys", kind: .keyboard, reading: reading),
        ])
        XCTAssertEqual(unmatched, ["MX Keys"])
        let merged = BluetoothBatteryParser.merge(profiled, logitech: [(name: "MX Master", kind: .mouse, reading: reading)])
        XCTAssertEqual(merged.map(\.id), ["AA"], "the same rule decides the merge")
    }

    func testTwoLogitechDevicesWithTheSameNameKeepTheirOwnLevels() {
        let profiled = [BluetoothBatteryDevice(address: "AA", name: "MX Master 3", kind: .mouse, levels: .init()),
                        BluetoothBatteryDevice(address: "BB", name: "MX Master 3", kind: .mouse, levels: .init())]
        let merged = BluetoothBatteryParser.merge(profiled, logitech: [
            (name: "MX Master 3", kind: .mouse, reading: .init(percent: 40, charging: false)),
            (name: "MX Master 3", kind: .mouse, reading: .init(percent: 90, charging: false)),
        ])
        XCTAssertEqual(merged.map(\.levels.main), [40, 90])
        let unlisted = BluetoothBatteryParser.merge([], logitech: [
            (name: "MX Master 3", kind: .mouse, reading: .init(percent: 40, charging: false)),
            (name: "MX Master 3", kind: .mouse, reading: .init(percent: 90, charging: false)),
        ])
        XCTAssertEqual(Set(unlisted.map(\.id)).count, 2, "Two devices the list doesn't show still get their own IDs")
    }

    func testALogitechDeviceThatMissedItsReplyKeepsItsLastLevel() {
        let previous: [LogitechReading] = [(name: "MX Master 3", kind: .mouse, reading: .init(percent: 55, charging: false)),
                                           (name: "MX Keys", kind: .keyboard, reading: .init(percent: 70, charging: false))]
        let kept = BluetoothBatteryParser.keepingLastReadings([
            (name: "MX Master 3", kind: .mouse, reading: nil),
            (name: "MX Keys", kind: .keyboard, reading: .init(percent: 69, charging: true)),
            (name: "MX Anywhere", kind: .mouse, reading: nil),
        ], previous: previous)
        XCTAssertEqual(kept.map(\.name), ["MX Master 3", "MX Keys"], "A device never read has nothing to keep")
        XCTAssertEqual(kept.map(\.reading.percent), [55, 69])
    }

    func testARefreshAskedForWhileOneRunsKeepsWhatItAskedFor() {
        var pending = BluetoothPendingRefresh()
        XCTAssertNil(pending.take())
        pending.add(forceProfile: false, onDemand: true)
        XCTAssertEqual(pending.take(), .init(forceProfile: false, onDemand: true), "Opening the list asks for a fresh read")
        XCTAssertNil(pending.take())
        pending.add(forceProfile: true, onDemand: false)
        pending.add(forceProfile: false, onDemand: true)
        XCTAssertEqual(pending.take(), .init(forceProfile: true, onDemand: true))
        pending.add(forceProfile: false, onDemand: false)
        XCTAssertNil(pending.take(), "A plain timer tick has nothing to add to the one running")
    }

    func testProfilerLevelsAreClampedToAPercent() {
        let json = #"{"SPBluetoothDataType":[{"device_connected":[{"Pods":{"device_address":"aa-bb","device_batteryLevelLeft":"150%","device_batteryLevelRight":"-3%","device_minorType":"Headphones"}}]}]}"#
        let levels = BluetoothBatteryParser.connectedDevices(fromSystemProfiler: Data(json.utf8)).first?.levels
        XCTAssertEqual(levels?.left, 100)
        XCTAssertEqual(levels?.right, 0)
    }

    /// macOS writes the level in the user's number format: "%85" in Turkish, "85 %" with a (narrow) no-break space
    /// in French or German.
    func testProfilerLevelsAreReadInEveryPercentFormat() {
        for (text, expected) in [("%100", 100), ("100%", 100), ("100\u{00A0}%", 100), ("85\u{202F}%", 85), (" 85 % ", 85),
                                 ("%\u{00A0}42", 42), ("-3%", 0)] {
            XCTAssertEqual(BluetoothBatteryParser.percent(text), expected, text)
        }
        XCTAssertNil(BluetoothBatteryParser.percent("—"))
        XCTAssertEqual(BluetoothBatteryParser.percent(NSNumber(value: 77)), 77)
    }

    /// Without Input Monitoring the reader stops before opening any device, so it is asked again every refresh:
    /// a permission granted in System Settings shows up within a minute, not after the five-minute cache.
    func testLogitechIsAskedAgainWhilePermissionIsMissing() {
        let now = Date()
        let justRead = now.addingTimeInterval(-60)
        XCTAssertFalse(BluetoothRefreshSchedule.logitechDue(lastRead: justRead, needsPermission: false, forced: false, now: now))
        XCTAssertTrue(BluetoothRefreshSchedule.logitechDue(lastRead: justRead, needsPermission: true, forced: false, now: now))
        XCTAssertTrue(BluetoothRefreshSchedule.logitechDue(lastRead: now.addingTimeInterval(-301), needsPermission: false, forced: false, now: now))
        XCTAssertTrue(BluetoothRefreshSchedule.logitechDue(lastRead: nil, needsPermission: false, forced: false, now: now))
        XCTAssertTrue(BluetoothRefreshSchedule.logitechDue(lastRead: justRead, needsPermission: false, forced: true, now: now))
    }
}

final class HIDPPBatteryTests: XCTestCase {
    func testRequestsAreTwentyByteLongReportsToTheDirectDevice() {
        let request = HIDPPBattery.featureRequest(.batteryStatus)
        XCTAssertEqual(request.count, 20)
        XCTAssertEqual(Array(request.prefix(6)), [0x11, 0xFF, 0x00, 0x01, 0x10, 0x00])
        XCTAssertEqual(Array(HIDPPBattery.levelRequest(.unifiedBattery, index: 8).prefix(4)), [0x11, 0xFF, 0x08, 0x11])
        XCTAssertEqual(Array(HIDPPBattery.levelRequest(.batteryStatus, index: 6).prefix(4)), [0x11, 0xFF, 0x06, 0x01])
    }

    /// Replies captured from an MX Master (BLE) on this Mac: 0x1000 at index 6, level 50 %, discharging.
    func testParsesRealMXMasterReplies() {
        let supported: [UInt8] = [0x11, 0xFF, 0x00, 0x01, 0x06, 0, 0] + [UInt8](repeating: 0, count: 13)
        let unsupported: [UInt8] = [0x11, 0xFF, 0x00, 0x01, 0x00, 0, 0] + [UInt8](repeating: 0, count: 13)
        XCTAssertEqual(HIDPPBattery.featureIndex(from: supported), 6)
        XCTAssertNil(HIDPPBattery.featureIndex(from: unsupported))
        let level: [UInt8] = [0x11, 0xFF, 0x06, 0x01, 0x32, 0x14, 0x00] + [UInt8](repeating: 0, count: 13)
        XCTAssertEqual(HIDPPBattery.reading(from: level, feature: .batteryStatus, index: 6), .init(percent: 50, charging: false))
        XCTAssertNil(HIDPPBattery.reading(from: level, feature: .batteryStatus, index: 7), "Another feature's reply")
        let mouseReport: [UInt8] = [0x02, 0x00, 0x00, 0x00, 0x20, 0x00, 0x00, 0x00]
        XCTAssertNil(HIDPPBattery.featureIndex(from: mouseReport))
    }

    /// "Feature not supported" (index 0) and HID++ error frames are answers too, so the reader moves on at once.
    func testUnsupportedAndErrorRepliesAnswerTheRequest() {
        let unsupported: [UInt8] = [0x11, 0xFF, 0x00, 0x01, 0x00, 0, 0] + [UInt8](repeating: 0, count: 13)
        let supported: [UInt8] = [0x11, 0xFF, 0x00, 0x01, 0x06, 0, 0] + [UInt8](repeating: 0, count: 13)
        let rootError: [UInt8] = [0x11, 0xFF, 0xFF, 0x00, 0x01, 0x05, 0] + [UInt8](repeating: 0, count: 13)
        XCTAssertEqual(HIDPPBattery.featureAnswer(from: unsupported), .refused)
        XCTAssertEqual(HIDPPBattery.featureAnswer(from: supported), .value(6))
        XCTAssertEqual(HIDPPBattery.featureAnswer(from: rootError), .refused)
        let levelError: [UInt8] = [0x11, 0xFF, 0xFF, 0x06, 0x01, 0x05, 0] + [UInt8](repeating: 0, count: 13)
        XCTAssertEqual(HIDPPBattery.levelAnswer(from: levelError, feature: .batteryStatus, index: 6), .refused)
        XCTAssertNil(HIDPPBattery.levelAnswer(from: levelError, feature: .batteryStatus, index: 7), "Another request's error")
        let level: [UInt8] = [0x11, 0xFF, 0x06, 0x01, 0x32, 0x14, 0x00] + [UInt8](repeating: 0, count: 13)
        XCTAssertEqual(HIDPPBattery.levelAnswer(from: level, feature: .batteryStatus, index: 6), .value(.init(percent: 50, charging: false)))
        XCTAssertNil(HIDPPBattery.featureAnswer(from: [0x02, 0x00, 0x00, 0x00, 0x20, 0x00, 0x00, 0x00]))
    }

    func testWorkThatOutlivesItsDeadlineIsGivenUpOn() async {
        let started = Date()
        let stuck: Int? = await ThreadDeadline.run(seconds: 0.2, name: "test") { Thread.sleep(forTimeInterval: 3); return 1 }
        XCTAssertNil(stuck)
        XCTAssertLessThan(Date().timeIntervalSince(started), 1.5)
        let quick: Int? = await ThreadDeadline.run(seconds: 2, name: "test") { 7 }
        XCTAssertEqual(quick, 7)
    }

    func testUnifiedBatteryAndVoltage() {
        let unified: [UInt8] = [0x11, 0xFF, 0x08, 0x11, 87, 0x08, 0x01] + [UInt8](repeating: 0, count: 13)
        XCTAssertEqual(HIDPPBattery.reading(from: unified, feature: .unifiedBattery, index: 8), .init(percent: 87, charging: true))
        let voltage: [UInt8] = [0x11, 0xFF, 0x05, 0x01, 0x0E, 0xE3, 0x00] + [UInt8](repeating: 0, count: 13) // 3811 mV
        XCTAssertEqual(HIDPPBattery.reading(from: voltage, feature: .batteryVoltage, index: 5)?.percent, 50)
        XCTAssertEqual(HIDPPBattery.percent(millivolts: 4300), 100)
        XCTAssertEqual(HIDPPBattery.percent(millivolts: 3400), 0)
    }
}
