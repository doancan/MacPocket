import XCTest
@testable import MacPocketCore
import MacPocketTestSupport

extension SettingsTransferPolicy {
    /// A policy that names no feature: one local key per prefix and one checked value, so these tests exercise the
    /// transfer itself. The app's own policy is checked in `SettingsLocalStateTests`.
    static let test = SettingsTransferPolicy(localStateKeys: ["MacPocket.local", "switcher.local"],
                                             validators: ["switcher.checked": { $0 as? String == "ok" }])
}

final class SettingsTransferIntegrityTests: XCTestCase {
    private func defaults() -> (UserDefaults,String) {
        let store = temporaryDefaultsStore()
        return (store.defaults,store.suiteName)
    }
    private func file(_ values: [String:Any],version: Any = 1) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["format": SettingsTransfer.format,"version": version,"values": values])
    }
    private func rejectWithoutChanges(_ data: Data) throws {
        let (d,name) = defaults()
        d.set("dark",forKey: "MacPocket.appearance")
        d.set(false,forKey: "switcher.globalEnabled")
        d.set(["en"],forKey: "AppleLanguages")
        let original = d.persistentDomain(forName: name)!
        XCTAssertThrowsError(try SettingsTransfer.importAndApply(data,to: d,domain: name,policy: .test))
        XCTAssertTrue(NSDictionary(dictionary: original).isEqual(to: d.persistentDomain(forName: name)!))
    }
    /// The policy's local-state keys are neither reset nor carried to another Mac.
    func testResetExportAndImportLeaveThePolicysLocalStateAlone() throws {
        let local: [String: Any] = ["MacPocket.local": "1.5.4", "switcher.local": Data([4])]
        let (d,name) = defaults()
        for (key,value) in local { d.set(value,forKey: key) }
        d.set("dark",forKey: "MacPocket.appearance")

        let exported = try SettingsTransfer.exportData(from: SettingsTransfer.currentValues(d,domain: name,policy: .test),policy: .test)
        let values = try SettingsTransfer.importValues(from: exported,policy: .test)
        XCTAssertEqual(Set(values.keys),["MacPocket.appearance"])

        SettingsTransfer.reset(d,domain: name,policy: .test)
        XCTAssertNil(d.object(forKey: "MacPocket.appearance"))
        for key in local.keys { XCTAssertNotNil(d.object(forKey: key),"reset removed \(key)") }

        let otherMac: [String: Any] = ["MacPocket.local": "1.0.0", "switcher.local": "x", "MacPocket.appearance": "light"]
        try SettingsTransfer.importAndApply(try file(otherMac),to: d,domain: name,policy: .test)
        XCTAssertEqual(d.string(forKey: "MacPocket.appearance"),"light")
        XCTAssertEqual(d.string(forKey: "MacPocket.local"),"1.5.4")
        XCTAssertEqual(d.data(forKey: "switcher.local"),Data([4]))
    }
    /// A validator sees the decoded value; one that fails rejects the whole file, and keys without one pass as they are.
    func testAFailedValidatorRejectsTheWholeImport() throws {
        let values = try SettingsTransfer.importValues(from: file(["switcher.checked": "ok","switcher.unchecked": "anything"]),policy: .test)
        XCTAssertEqual(values["switcher.checked"] as? String,"ok")
        XCTAssertEqual(values["switcher.unchecked"] as? String,"anything")
        let (d,name) = defaults()
        XCTAssertThrowsError(try SettingsTransfer.importAndApply(file(["switcher.checked": "bad","MacPocket.appearance": "light"]),to: d,domain: name,policy: .test)) {
            XCTAssertEqual($0 as? SettingsTransferError,.invalidValue("switcher.checked"))
        }
        try rejectWithoutChanges(file(["switcher.checked": "bad","MacPocket.appearance": "light"]))
    }

    func testCorruptDataWrapperCannotSilentlyDeleteOtherSettings() throws {
        try rejectWithoutChanges(file(["MacPocket.appearance": "light","switcher.shortcuts.v2": ["$data": "%%%"]]))
        try rejectWithoutChanges(file(["MacPocket.appearance": "light","MacPocket.payload": ["$data": 123]]))
    }
    func testNullOrNestedInvalidValueRejectsWholeImport() throws {
        for bad: Any in [NSNull(),["valid",NSNull()],["a": 1,"b": NSNull()]] {
            try rejectWithoutChanges(file(["MacPocket.appearance": "light","MacPocket.bad": bad]))
        }
    }
    func testBooleanFractionalAndFutureFormatVersionsDoNotApply() throws {
        for version: Any in [true,1.5,9] { try rejectWithoutChanges(file(["MacPocket.appearance": "light"],version: version)) }
    }
    func testImportFileReadingIsBoundedBeforeJSONParsing() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        let valid = try file(["MacPocket.appearance": "dark"])
        try valid.write(to: url)
        XCTAssertEqual(try SettingsTransfer.readImportData(from: url),valid)
        try Data(repeating: 32,count: SettingsTransfer.maximumFileBytes+1).write(to: url)
        XCTAssertThrowsError(try SettingsTransfer.readImportData(from: url)) { XCTAssertEqual($0 as? SettingsTransferError,.tooLarge) }
        XCTAssertThrowsError(try SettingsTransfer.importValues(from: Data(repeating: 32,count: SettingsTransfer.maximumFileBytes+1),policy: .test)) { XCTAssertEqual($0 as? SettingsTransferError,.tooLarge) }
    }
    func testForeignInvalidValuesAreIgnoredAndUnrelatedDomainValuesSurviveReplacement() throws {
        let (d,name) = defaults()
        d.set("keep",forKey: "NSWindow Frame main")
        d.set(["en"],forKey: "AppleLanguages")
        d.set(1,forKey: "MacPocket.old")
        let data = try file(["switcher.style": "icons","MacPocket.appearance": "dark","OtherApp.bad": ["$data": "%%%"]])
        try SettingsTransfer.importAndApply(data,to: d,domain: name,policy: .test)
        XCTAssertEqual(d.string(forKey: "switcher.style"),"icons")
        XCTAssertNil(d.object(forKey: "MacPocket.old"))
        XCTAssertEqual(d.string(forKey: "NSWindow Frame main"),"keep")
        XCTAssertEqual(d.stringArray(forKey: "AppleLanguages"),["en"])
        XCTAssertNil(d.object(forKey: "OtherApp.bad"))
    }
    func testMouseAndTrackpadSettingsTravelWithTheExportAndReset() throws {
        let (source,sourceName) = defaults()
        var trackpad = TrackpadGestureSettings()
        trackpad.enabled = true
        trackpad.set(.init(.closeTab),for: .pinchClose,application: nil)
        trackpad.set(.init(.native),for: .threeFingerTap,application: "com.example.browser")
        trackpad.blockSystemZoom = true
        trackpad.save(to: source)
        var buttons = MouseButtonSettings()
        buttons.enabled = true
        buttons.set(.init(.nextTab),for: try XCTUnwrap(MouseButtonInput(rawValue: 4)),application: "com.example.browser")
        buttons.save(to: source)
        var scrolling = MouseScrollSettings()
        scrolling.excludedBundleIDs = ["com.example.game"]
        scrolling.profiles["com.example.browser"] = .init()
        scrolling.profiles["com.example.browser"]?.verticalSpeed = 2
        scrolling.save(to: source)

        let data = try SettingsTransfer.exportData(from: SettingsTransfer.currentValues(source,domain: sourceName,policy: .test),policy: .test)
        let (target,targetName) = defaults()
        try SettingsTransfer.importAndApply(data,to: target,domain: targetName,policy: .test)
        XCTAssertEqual(TrackpadGestureSettings.load(from: target),trackpad)
        XCTAssertEqual(MouseButtonSettings.load(from: target),buttons)
        XCTAssertEqual(MouseScrollSettings.load(from: target),scrolling)

        SettingsTransfer.reset(source,domain: sourceName,policy: .test)
        XCTAssertEqual(TrackpadGestureSettings.load(from: source),TrackpadGestureSettings())
        XCTAssertEqual(MouseButtonSettings.load(from: source),MouseButtonSettings())
        XCTAssertEqual(MouseScrollSettings.load(from: source),MouseScrollSettings())
    }
    func testDisabledGlobalShortcutSurvivesMissingOrFalseFirstRunMarker() throws {
        for marker: Bool? in [nil,false] {
            let (d,name) = defaults()
            var values: [String:Any] = ["switcher.globalEnabled": false]
            if let marker { values["switcher.cardOverlayConfigured"] = marker }
            try SettingsTransfer.importAndApply(file(values),to: d,domain: name,policy: .test)
            XCTAssertFalse(d.bool(forKey: "switcher.globalEnabled"))
            XCTAssertTrue(d.bool(forKey: "switcher.cardOverlayConfigured"))
        }
    }
    func testDateAndBinaryValuesRoundTripButMalformedDatesReject() throws {
        let date = Date(timeIntervalSince1970: 1234.5),raw = Data([0,255,1])
        let values = try SettingsTransfer.importValues(from: SettingsTransfer.exportData(from: ["MacPocket.date": date,"MacPocket.array": [date,raw]],policy: .test),policy: .test)
        XCTAssertEqual(values["MacPocket.date"] as? Date,date)
        let array = try XCTUnwrap(values["MacPocket.array"] as? [Any])
        XCTAssertEqual(array[0] as? Date,date)
        XCTAssertEqual(array[1] as? Data,raw)
        try rejectWithoutChanges(file(["MacPocket.date": ["$date": true]]))
    }
}
