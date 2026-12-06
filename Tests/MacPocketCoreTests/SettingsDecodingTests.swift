import Foundation
import XCTest
@testable import MacPocketCore

/// Settings saved by an earlier version must survive an update that adds, renames or retypes an option.
final class SettingsDecodingTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "SettingsDecodingTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    func testAMissingKeyKeepsTheOtherStoredValues() throws {
        // A 1.3.0 screenshot setting without the key a later version added.
        var stored = try storedObject(ScreenshotSettings())
        stored["format"] = "jpg"
        stored["quality"] = 0.5
        stored["playSound"] = false
        stored.removeValue(forKey: "closeOverlayAfterDrag")
        defaults.set(try JSONSerialization.data(withJSONObject: stored), forKey: ScreenshotSettings.storageKey)

        let settings = ScreenshotSettings.load(from: defaults)

        XCTAssertEqual(settings.format, .jpg)
        XCTAssertEqual(settings.quality, 0.5)
        XCTAssertFalse(settings.playSound)
        XCTAssertEqual(settings.closeOverlayAfterDrag, ScreenshotSettings().closeOverlayAfterDrag)
    }

    func testAnUnreadableKeyFallsBackAloneAndTheRestIsKept() throws {
        var stored = try storedObject(ScreenshotSettings())
        stored["format"] = "bmp" // a case this version does not know
        stored["quality"] = 0.4
        stored["copyToClipboard"] = false
        defaults.set(try JSONSerialization.data(withJSONObject: stored), forKey: ScreenshotSettings.storageKey)

        let settings = ScreenshotSettings.load(from: defaults)

        XCTAssertEqual(settings.format, ScreenshotSettings().format)
        XCTAssertEqual(settings.quality, 0.4)
        XCTAssertFalse(settings.copyToClipboard)
    }

    func testAClearedOptionalStaysClearedWhileAnotherKeyIsRepaired() throws {
        // The person removed the recording shortcut (nil is stored as an absent key), and the version that saved it
        // did not have `codec` yet.
        var stored = try storedObject(ScreenRecordingSettings())
        stored.removeValue(forKey: "shortcut")
        stored.removeValue(forKey: "codec")
        stored["framesPerSecond"] = 30
        defaults.set(try JSONSerialization.data(withJSONObject: stored), forKey: ScreenRecordingSettings.storageKey)

        let settings = ScreenRecordingSettings.load(from: defaults)

        XCTAssertNil(settings.shortcut)
        XCTAssertEqual(settings.framesPerSecond, 30)
        XCTAssertEqual(settings.codec, ScreenRecordingSettings().codec)
    }

    func testUnknownKeysFromANewerVersionAreIgnored() throws {
        var stored = try storedObject(QuitGuardSettings())
        stored["quitMode"] = "hold"
        stored["optionFromTheFuture"] = 42
        defaults.set(try JSONSerialization.data(withJSONObject: stored), forKey: QuitGuardSettings.storageKey)

        XCTAssertEqual(QuitGuardSettings.load(from: defaults).quitMode, .hold)
    }

    func testNothingOrGarbageStoredGivesTheDefaults() {
        XCTAssertEqual(AudioOutputSettings.load(from: defaults), AudioOutputSettings())
        defaults.set(Data("not json".utf8), forKey: AudioOutputSettings.storageKey)
        XCTAssertEqual(AudioOutputSettings.load(from: defaults), AudioOutputSettings())
    }

    /// Every tool setting decodes with any single key missing, so the next added option cannot reset it.
    func testEveryToolSettingToleratesEachMissingKey() throws {
        try assertToleratesMissingKeys(ScreenshotSettings.self)
        try assertToleratesMissingKeys(ScreenRecordingSettings.self)
        try assertToleratesMissingKeys(ScreenCleaningSettings.self)
        try assertToleratesMissingKeys(AudioOutputSettings.self)
        try assertToleratesMissingKeys(QuitGuardSettings.self)
        try assertToleratesMissingKeys(AppFreezerSettings.self)
        try assertToleratesMissingKeys(PointerSettings.self)
        try assertToleratesMissingKeys(TrackpadGestureSettings.self)
        try assertToleratesMissingKeys(IdleDisplayOffSettings.self)
        try assertToleratesMissingKeys(AwakeAutomationSettings.self)
        try assertToleratesMissingKeys(ApplicationUpdateSettings.self)
        try assertToleratesMissingKeys(SystemDataAutomationSettings.self)
    }

    private func assertToleratesMissingKeys<Value: DefaultedSettings & Equatable>(_ type: Value.Type,
                                                                                   file: StaticString = #filePath,
                                                                                   line: UInt = #line) throws {
        let full = try storedObject(Value())
        for key in full.keys {
            var partial = full
            partial.removeValue(forKey: key)
            let data = try JSONSerialization.data(withJSONObject: partial)
            // An absent optional reads as nil (that is how a cleared value is stored); any other key takes its default.
            let expected = (try? JSONDecoder().decode(Value.self, from: data)) ?? Value()
            XCTAssertEqual(Value.decodeKeepingStoredValues(from: data), expected,
                           "\(Value.self) without \(key)", file: file, line: line)
        }
    }

    private func storedObject<Value: Encodable>(_ value: Value) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
    }
}
