import XCTest
@testable import MacPocketCore
import MacPocketTestSupport

final class ScreenRecordingFilesTests: XCTestCase {
    private let folder = URL(fileURLWithPath: "/tmp/Kayıtlar")
    private let date = Date(timeIntervalSince1970: 1_800_000_000)

    func testNamesNeverOverwrite() {
        var taken: Set<String> = []
        let first = ScreenRecordingFiles.url(in: folder, at: date, prefix: "Ekran Kaydı") { taken.contains($0.lastPathComponent) }
        taken.insert(first.lastPathComponent)
        let second = ScreenRecordingFiles.url(in: folder, at: date, prefix: "Ekran Kaydı") { taken.contains($0.lastPathComponent) }
        XCTAssertTrue(first.lastPathComponent.hasPrefix("Ekran Kaydı 2027-01-15 "))
        XCTAssertEqual(first.pathExtension, "mov")
        XCTAssertEqual(second.lastPathComponent, first.deletingPathExtension().lastPathComponent + " (2).mov")
        XCTAssertEqual(first.deletingLastPathComponent().path, folder.path)
    }

    func testDurationText() {
        XCTAssertEqual(ScreenRecordingFiles.duration(65), "1:05")
        XCTAssertEqual(ScreenRecordingFiles.duration(720), "12:00")
        XCTAssertEqual(ScreenRecordingFiles.duration(3723), "1:02:03")
        XCTAssertEqual(ScreenRecordingFiles.duration(-5), "0:00")
    }

    func testSettingsFixUnknownFrameRate() {
        let defaults = temporaryDefaults()
        var settings = ScreenRecordingSettings()
        settings.framesPerSecond = 144
        settings.save(to: defaults)
        XCTAssertEqual(ScreenRecordingSettings.load(from: defaults).framesPerSecond, 60)
    }
}

final class RecordingMicrophoneTests: XCTestCase {
    private let builtIn = RecordingMicrophone(id: "BuiltInMicrophoneDevice", name: "MacBook Pro Mikrofonu")
    private let usb = RecordingMicrophone(id: "AppleUSBAudioEngine:Blue:Yeti:1", name: "Yeti")

    func testNoChoiceUsesTheSystemDefault() {
        XCTAssertEqual(RecordingMicrophone.resolve(chosen: nil, available: [builtIn, usb]), .systemDefault)
    }

    func testConnectedChoiceIsUsed() {
        XCTAssertEqual(RecordingMicrophone.resolve(chosen: usb.id, available: [builtIn, usb]), .device(usb.id))
    }

    func testUnpluggedChoiceFallsBackToTheSystemDefault() {
        XCTAssertEqual(RecordingMicrophone.resolve(chosen: usb.id, available: [builtIn]), .missing)
        XCTAssertNil(RecordingMicrophone.Resolution.missing.deviceID)
        XCTAssertEqual(RecordingMicrophone.Resolution.device(usb.id).deviceID, usb.id)
    }

    func testOldSettingsWithoutAMicrophoneChoiceStillLoad() throws {
        let defaults = temporaryDefaults()
        let old = #"{"systemAudio":false,"microphone":true,"showCursor":true,"framesPerSecond":30,"codec":"h264"}"#
        defaults.set(Data(old.utf8), forKey: ScreenRecordingSettings.storageKey)
        let settings = ScreenRecordingSettings.load(from: defaults)
        XCTAssertTrue(settings.microphone)
        XCTAssertFalse(settings.systemAudio)
        XCTAssertEqual(settings.framesPerSecond, 30)
        XCTAssertNil(settings.microphoneID)
    }

    func testChoiceIsKept() {
        let defaults = temporaryDefaults()
        var settings = ScreenRecordingSettings()
        settings.microphoneID = usb.id
        settings.save(to: defaults)
        XCTAssertEqual(ScreenRecordingSettings.load(from: defaults).microphoneID, usb.id)
    }

    func testStartWithoutMicrophoneNeverAsks() {
        for access in [RecordingMicrophoneAccess.granted, .notDetermined, .denied] {
            XCTAssertEqual(RecordingMicrophoneAccess.step(wantsMicrophone: false, access: access), .record)
        }
    }

    func testStartWithMicrophoneAsksOnceThenRecordsOrStops() {
        XCTAssertEqual(RecordingMicrophoneAccess.step(wantsMicrophone: true, access: .granted), .record)
        XCTAssertEqual(RecordingMicrophoneAccess.step(wantsMicrophone: true, access: .notDetermined), .ask)
        XCTAssertEqual(RecordingMicrophoneAccess.step(wantsMicrophone: true, access: .denied), .blocked)
    }
}
