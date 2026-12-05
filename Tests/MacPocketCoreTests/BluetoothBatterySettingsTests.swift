import Foundation
import XCTest
@testable import MacPocketCore

/// The Bluetooth module's stored choices: the alert, the threshold and the hidden accessories.
final class BluetoothBatterySettingsTests: XCTestCase {
    private func decode(_ json: String) throws -> BluetoothBatterySettings {
        try JSONDecoder().decode(BluetoothBatterySettings.self, from: Data(json.utf8))
    }

    func testOldPayloadKeepsTheUsersChoices() throws {
        let settings = try decode(#"{"lowBatteryAlerts":false,"threshold":30,"showInMenuBar":true}"#)
        XCTAssertFalse(settings.lowBatteryAlerts)
        XCTAssertEqual(settings.threshold, 30)
        XCTAssertTrue(settings.hiddenDevices.isEmpty)
    }

    func testMissingAndMalformedFieldsFallBackToDefaults() throws {
        XCTAssertEqual(try decode("{}"), BluetoothBatterySettings())
        let wrongTypes = try decode(#"{"lowBatteryAlerts":"yes","threshold":"twenty","hiddenDevices":7}"#)
        XCTAssertEqual(wrongTypes, BluetoothBatterySettings())
    }

    func testThresholdSnapsToTheOfferedChoices() throws {
        XCTAssertEqual(try decode(#"{"threshold":0}"#).threshold, 10)
        XCTAssertEqual(try decode(#"{"threshold":-5}"#).threshold, 10)
        XCTAssertEqual(try decode(#"{"threshold":1000}"#).threshold, 30)
        XCTAssertEqual(try decode(#"{"threshold":100}"#).threshold, 30)
        XCTAssertEqual(try decode(#"{"threshold":17}"#).threshold, 15)
        XCTAssertEqual(try decode(#"{"threshold":18}"#).threshold, 20)
        XCTAssertEqual(try decode(#"{"threshold":22.5}"#).threshold, 20, "a non-integer number is not a choice")
        var settings = BluetoothBatterySettings()
        settings.threshold = 99
        XCTAssertEqual(settings.threshold, 30, "the setter validates too")
    }

    func testHiddenDevicesRoundTripAndAreValidated() throws {
        var settings = BluetoothBatterySettings()
        let keyboard = BluetoothDeviceReference(id: "64:A5:C3:F1:7B:96", name: "Doğan’ın Klavyesi", kind: .keyboard)
        settings.setHidden(true, keyboard)
        settings.setHidden(true, keyboard)
        XCTAssertEqual(settings.hiddenDevices, [keyboard], "hiding twice keeps one entry")
        let decoded = try JSONDecoder().decode(BluetoothBatterySettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(decoded, settings)
        XCTAssertTrue(decoded.isHidden("64:A5:C3:F1:7B:96"))
        settings.setHidden(false, keyboard)
        XCTAssertFalse(settings.isHidden(keyboard.id))

        let messy = try decode(#"{"hiddenDevices":[{"id":"","name":"x","kind":"mouse"},{"id":"A","name":"Mouse","kind":"mouse"},{"id":"A","name":"Mouse","kind":"mouse"},{"id":"B","name":"Pen","kind":"stylus"}]}"#)
        XCTAssertEqual(messy.hiddenDevices.map(\.id), ["A", "B"], "empty ids and duplicates dropped")
        XCTAssertEqual(messy.hiddenDevices.last?.kind, .other, "an unknown kind does not lose the entry")

        let many = (0..<500).map { #"{"id":"\#($0)","name":"D","kind":"other"}"# }.joined(separator: ",")
        XCTAssertEqual(try decode(#"{"hiddenDevices":[\#(many)]}"#).hiddenDevices.count, BluetoothBatterySettings.maximumHiddenDevices)
    }

    func testModuleSettingsWithoutTheNewFieldsDecodeWithDefaults() throws {
        let old = try JSONDecoder().decode(MenuBarModuleSettings.self, from: Data(#"{"value":"bluetoothLowest","colorMode":"thresholds"}"#.utf8))
        XCTAssertEqual(old.deviceID, "")
        XCTAssertTrue(old.showCharging)
        var pinned = MenuBarModuleSettings.defaults(for: .bluetooth)
        pinned.deviceID = "64:A5:C3:F1:7B:96"
        pinned.deviceName = "Magic Keyboard"
        pinned.showCharging = false
        XCTAssertEqual(try JSONDecoder().decode(MenuBarModuleSettings.self, from: JSONEncoder().encode(pinned)), pinned)
    }

    func testLevelColorsFollowTheThreshold() {
        let settings = BluetoothBatterySettings() // 20
        XCTAssertEqual(settings.level(for: 20), .critical)
        XCTAssertEqual(settings.level(for: 21), .warning)
        XCTAssertEqual(settings.level(for: 35), .warning)
        XCTAssertEqual(settings.level(for: 36), .normal)
    }
}

/// Which accessory the menu bar shows and which ones count.
final class BluetoothBatterySelectionTests: XCTestCase {
    private let keyboard = BluetoothBatteryDevice(address: "K", name: "Magic Keyboard", kind: .keyboard, levels: .init(main: 64))
    private let pods = BluetoothBatteryDevice(address: "P", name: "AirPods", kind: .headphones,
                                              levels: .init(left: 80, right: 18, batteryCase: 5))
    private let mouse = BluetoothBatteryDevice(address: "M", name: "MX Master", kind: .mouse, levels: .init(main: 40), charging: true)
    private let unknown = BluetoothBatteryDevice(address: "U", name: "Pen", kind: .other, levels: .init())

    private func hiding(_ devices: BluetoothBatteryDevice...) -> BluetoothBatterySettings {
        var settings = BluetoothBatterySettings()
        for device in devices { settings.setHidden(true, BluetoothDeviceReference(device)) }
        return settings
    }

    func testLowestVisibleDeviceByDefault() {
        let reading = MenuBarFormatter.bluetoothReading([keyboard, pods, mouse])
        XCTAssertEqual(reading.lines, [MenuBarFormatter.percent(18, decimals: false)])
        XCTAssertEqual(reading.symbol, "airpodspro")
        XCTAssertTrue(reading.accessibility.contains("AirPods"))
    }

    func testHiddenDeviceIsLeftOutOfTheLowest() {
        let reading = MenuBarFormatter.bluetoothReading([keyboard, pods, mouse], settings: hiding(pods))
        XCTAssertEqual(reading.thresholdValue, 40)
        XCTAssertFalse(reading.accessibility.contains("AirPods"))
        XCTAssertEqual(BluetoothBatterySelection.visible([keyboard, pods, mouse], settings: hiding(pods)).map(\.address), ["K", "M"])
    }

    func testPinnedDeviceWinsWhileConnected() {
        let reading = MenuBarFormatter.bluetoothReading([keyboard, pods, mouse], pinnedID: "K")
        XCTAssertEqual(reading.thresholdValue, 64)
        XCTAssertEqual(reading.symbol, "keyboard")
        XCTAssertFalse(reading.accessibility.contains(String(localized: "En düşük")), "a pinned device is not the lowest")
    }

    func testPinnedDeviceFallsBackToLowestWhenAbsentOrHidden() {
        XCTAssertEqual(MenuBarFormatter.bluetoothReading([keyboard, pods], pinnedID: "gone").thresholdValue, 18)
        XCTAssertEqual(MenuBarFormatter.bluetoothReading([keyboard, pods], settings: hiding(keyboard), pinnedID: "K").thresholdValue, 18)
    }

    func testPinnedDeviceWithoutALevelSaysSo() {
        let reading = MenuBarFormatter.bluetoothReading([keyboard, unknown], pinnedID: "U")
        XCTAssertEqual(reading.lines, ["—"])
        XCTAssertNil(reading.thresholdValue)
        XCTAssertTrue(reading.accessibility.contains("Pen"))
    }

    func testChargingBoltFollowsTheSetting() {
        let pinned = MenuBarFormatter.bluetoothReading([mouse], showCharging: true)
        XCTAssertEqual(pinned.badge, "bolt.fill")
        XCTAssertTrue(pinned.accessibility.contains(String(localized: "şarj oluyor")))
        XCTAssertNil(MenuBarFormatter.bluetoothReading([mouse], showCharging: false).badge)
        XCTAssertNil(MenuBarFormatter.bluetoothReading([keyboard]).badge, "not charging")
    }

    /// Whole sentences per variant, so a translation can order the words; never ", şarj oluyor" glued on.
    func testSpokenReadingIsOneSentencePerVariant() {
        let percent40 = MenuBarFormatter.percent(40, decimals: false)
        XCTAssertEqual(MenuBarFormatter.bluetoothReading([mouse]).accessibility,
                       String(localized: "En düşük Bluetooth pili: \(mouse.name) \(percent40), şarj oluyor"))
        XCTAssertEqual(MenuBarFormatter.bluetoothReading([mouse, keyboard], pinnedID: "M").accessibility,
                       String(localized: "Bluetooth pili: \(mouse.name) \(percent40), şarj oluyor"))
        let lowest = MenuBarFormatter.bluetoothReading([keyboard, pods])
        XCTAssertEqual(lowest.accessibility, String(localized: "En düşük Bluetooth pili: \(pods.name) \(MenuBarFormatter.percent(18, decimals: false))")
                       + " " + String(localized: "Pili okunan aygıt: \(2)"))
    }

    func testBatteryLevelsNeverShowDecimals() {
        // Levels are whole percents: a decimal place would only add a false ",0".
        XCTAssertEqual(MenuBarFormatter.bluetoothReading([keyboard]).lines, [MenuBarFormatter.percent(64, decimals: false)])
    }

    func testEmptyStatesAreSpokenApart() {
        XCTAssertEqual(MenuBarFormatter.bluetoothReading([]).accessibility, String(localized: "Bağlı Bluetooth aygıtı yok"))
        XCTAssertEqual(MenuBarFormatter.bluetoothReading([keyboard], settings: hiding(keyboard)).accessibility,
                       String(localized: "Bütün Bluetooth aygıtları gizli"))
        XCTAssertEqual(MenuBarFormatter.bluetoothReading([unknown]).accessibility, String(localized: "Bluetooth pil bilgisi alınamıyor"))
        XCTAssertEqual(MenuBarFormatter.bluetoothReading([unknown]).lines, ["—"])
    }

    func testPartsListAirPodsSidesAndCase() {
        XCTAssertEqual(pods.levels.parts.map(\.part), [.left, .right, .batteryCase])
        XCTAssertEqual(keyboard.levels.parts.map(\.part), [.main])
        let beats = BluetoothBatteryDevice.Levels(main: 70, batteryCase: 40)
        XCTAssertEqual(beats.parts.map(\.level), [70, 40], "a case next to a single level is not dropped")
        XCTAssertTrue(BluetoothBatteryDevice.Levels().parts.isEmpty)
    }

    func testSpokenValueCombinesLevelChargingLowAndHidden() {
        let settings = BluetoothBatterySettings()
        let low = BluetoothBatteryDevice(address: "T", name: "Trackpad", kind: .trackpad, levels: .init(main: 12), charging: true)
        XCTAssertEqual(low.spokenValue(settings: settings),
                       [MenuBarFormatter.percent(12, decimals: false), String(localized: "şarj oluyor"), String(localized: "düşük")]
                        .joined(separator: ", "))
        let spokenPods = pods.spokenValue(settings: hiding(pods))
        XCTAssertTrue(spokenPods.hasPrefix(String(localized: "Sol \(MenuBarFormatter.percent(80, decimals: false))")), spokenPods)
        XCTAssertTrue(spokenPods.hasSuffix(String(localized: "gizli")), spokenPods)
        XCTAssertEqual(unknown.spokenValue(settings: settings), String(localized: "Pil bilgisi alınamıyor"))
    }
}
