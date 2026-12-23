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

final class RecordingScopeSettingsTests: XCTestCase {
    func testTheChosenScopeIsKept() {
        let defaults = temporaryDefaults()
        var settings = ScreenRecordingSettings()
        settings.scope = .window
        settings.save(to: defaults)
        XCTAssertEqual(ScreenRecordingSettings.load(from: defaults).scope, .window)
    }

    func testOldOrUnknownScopeRecordsTheDisplay() {
        let defaults = temporaryDefaults()
        XCTAssertEqual(ScreenRecordingSettings.load(from: defaults).scope, .display)
        let old = #"{"systemAudio":false,"microphone":true,"showCursor":false,"framesPerSecond":30,"codec":"h264"}"#
        defaults.set(Data(old.utf8), forKey: ScreenRecordingSettings.storageKey)
        let loaded = ScreenRecordingSettings.load(from: defaults)
        XCTAssertEqual(loaded.scope, .display)
        XCTAssertFalse(loaded.showCursor)
        let unknown = #"{"scope":"application","framesPerSecond":30}"#
        defaults.set(Data(unknown.utf8), forKey: ScreenRecordingSettings.storageKey)
        XCTAssertEqual(ScreenRecordingSettings.load(from: defaults).scope, .display)
        XCTAssertEqual(ScreenRecordingSettings.load(from: defaults).framesPerSecond, 30)
    }
}

final class RecordingClickSettingsTests: XCTestCase {
    func testClicksAreOffUntilTurnedOnAndTheChoiceIsKept() {
        let defaults = temporaryDefaults()
        XCTAssertFalse(ScreenRecordingSettings.load(from: defaults).showClicks)
        var settings = ScreenRecordingSettings()
        settings.showClicks = true
        settings.save(to: defaults)
        XCTAssertTrue(ScreenRecordingSettings.load(from: defaults).showClicks)
    }

    func testSettingsSavedBeforeTheClickOptionLeaveItOff() {
        let defaults = temporaryDefaults()
        let old = #"{"systemAudio":true,"microphone":false,"showCursor":true,"framesPerSecond":30,"codec":"h264"}"#
        defaults.set(Data(old.utf8), forKey: ScreenRecordingSettings.storageKey)
        let loaded = ScreenRecordingSettings.load(from: defaults)
        XCTAssertFalse(loaded.showClicks)
        XCTAssertEqual(loaded.framesPerSecond, 30)
    }
}

final class RecordingOutputSettingsTests: XCTestCase {
    func testRecordingsAreVideosUntilGIFIsChosenAndTheChoiceIsKept() {
        let defaults = temporaryDefaults()
        XCTAssertEqual(ScreenRecordingSettings.load(from: defaults).output, .video)
        var settings = ScreenRecordingSettings()
        settings.output = .gif
        settings.save(to: defaults)
        XCTAssertEqual(ScreenRecordingSettings.load(from: defaults).output, .gif)
    }

    func testAnUnknownOutputRecordsAVideoAndKeepsTheOtherSettings() {
        let defaults = temporaryDefaults()
        defaults.set(Data(#"{"output":"webm","framesPerSecond":30,"showClicks":true}"#.utf8), forKey: ScreenRecordingSettings.storageKey)
        let loaded = ScreenRecordingSettings.load(from: defaults)
        XCTAssertEqual(loaded.output, .video)
        XCTAssertEqual(loaded.framesPerSecond, 30)
        XCTAssertTrue(loaded.showClicks)
    }

    func testAGIFRecordsNoSoundEvenWhenSoundIsOn() {
        var settings = ScreenRecordingSettings()
        settings.systemAudio = true
        settings.microphone = true
        XCTAssertTrue(settings.recordsSystemAudio)
        XCTAssertTrue(settings.recordsMicrophone)
        settings.output = .gif
        XCTAssertFalse(settings.recordsSystemAudio)
        XCTAssertFalse(settings.recordsMicrophone)
        // The sound choices stay as they were for the next video.
        XCTAssertTrue(settings.systemAudio)
        XCTAssertTrue(settings.microphone)
    }

    func testAGIFIsNamedLikeAVideoWithItsOwnExtension() {
        let folder = URL(fileURLWithPath: "/tmp/Kayıtlar")
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let taken: Set<String> = ["Ekran Kaydı 2027-01-15 \(Self.clock(date)).gif"]
        let gif = ScreenRecordingFiles.url(in: folder, at: date, prefix: "Ekran Kaydı",
                                           fileExtension: ScreenRecordingSettings.Output.gif.fileExtension) { taken.contains($0.lastPathComponent) }
        XCTAssertEqual(gif.lastPathComponent, "Ekran Kaydı 2027-01-15 \(Self.clock(date)) (2).gif")
        XCTAssertEqual(ScreenRecordingFiles.unused("Ekran Kaydı", in: folder, fileExtension: "mov") { _ in false }.lastPathComponent,
                       "Ekran Kaydı.mov")
    }

    private static func clock(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH.mm.ss"
        return formatter.string(from: date)
    }
}

final class RecordingBitRateTests: XCTestCase {
    func testHEVCNeedsFewerBitsThanH264AndSmallAreasStillGetEnough() {
        let hevc = ScreenRecordingSettings.Codec.hevc.averageBitRate(width: 2_880, height: 1_800, framesPerSecond: 60)
        let h264 = ScreenRecordingSettings.Codec.h264.averageBitRate(width: 2_880, height: 1_800, framesPerSecond: 60)
        XCTAssertEqual(hevc, 15_552_000)
        XCTAssertEqual(h264, 24_883_200)
        XCTAssertEqual(ScreenRecordingSettings.Codec.hevc.averageBitRate(width: 128, height: 128, framesPerSecond: 30), 2_000_000)
    }
}

final class RecordingStreamGeometryTests: XCTestCase {
    private let display = CGSize(width: 1512, height: 982)

    func testRetinaAreaRecordsItsPixelsOneToOne() throws {
        let geometry = try XCTUnwrap(RecordingStreamGeometry.area(CGRect(x: 100, y: 50, width: 400, height: 300), displaySize: display, scale: 2))
        XCTAssertEqual(geometry, RecordingStreamGeometry(sourceRect: CGRect(x: 100, y: 50, width: 400, height: 300), width: 800, height: 600))
    }

    func testOddPixelSizesShrinkToEven() throws {
        let geometry = try XCTUnwrap(RecordingStreamGeometry.area(CGRect(x: 10, y: 10, width: 201, height: 151), displaySize: display, scale: 1))
        XCTAssertEqual(geometry.width, 200)
        XCTAssertEqual(geometry.height, 150)
        XCTAssertEqual(geometry.sourceRect, CGRect(x: 10, y: 10, width: 200, height: 150))
    }

    func testFractionalPointsSnapToWholePixels() throws {
        let geometry = try XCTUnwrap(RecordingStreamGeometry.area(CGRect(x: 10.3, y: 20.6, width: 100.4, height: 80.2), displaySize: display, scale: 2))
        XCTAssertEqual(geometry.width, 200)
        XCTAssertEqual(geometry.height, 160)
        XCTAssertEqual(geometry.sourceRect, CGRect(x: 10.5, y: 20.5, width: 100, height: 80))
        XCTAssertEqual(geometry.width % 2, 0)
        XCTAssertEqual(geometry.height % 2, 0)
    }

    func testAnAreaPastTheDisplayEdgeIsClippedToTheStartDisplay() throws {
        // A drag that ran onto the display on the right: only the part on the start display is recorded.
        let geometry = try XCTUnwrap(RecordingStreamGeometry.area(CGRect(x: 1400, y: -40, width: 500, height: 200), displaySize: display, scale: 2))
        XCTAssertEqual(geometry, RecordingStreamGeometry(sourceRect: CGRect(x: 1400, y: 0, width: 112, height: 160), width: 224, height: 320))
    }

    func testTinyAreasAreRefused() {
        XCTAssertNil(RecordingStreamGeometry.area(CGRect(x: 0, y: 0, width: 63, height: 400), displaySize: display, scale: 1))
        XCTAssertNotNil(RecordingStreamGeometry.area(CGRect(x: 0, y: 0, width: 32, height: 32), displaySize: display, scale: 2))
        XCTAssertNil(RecordingStreamGeometry.area(CGRect(x: 1500, y: 0, width: 400, height: 400), displaySize: display, scale: 2))
        XCTAssertNil(RecordingStreamGeometry.area(CGRect(x: 2000, y: 0, width: 400, height: 400), displaySize: display, scale: 2))
        XCTAssertNil(RecordingStreamGeometry.area(CGRect(x: 0, y: 0, width: 400, height: 400), displaySize: display, scale: 0))
    }

    func testWindowPixelsAreEvenAtEveryScale() {
        XCTAssertEqual(RecordingStreamGeometry.windowPixels(size: CGSize(width: 801, height: 601), scale: 1).width, 800)
        let retina = RecordingStreamGeometry.windowPixels(size: CGSize(width: 800.5, height: 600.25), scale: 2)
        XCTAssertEqual(retina.width, 1600)
        XCTAssertEqual(retina.height, 1200)
        XCTAssertEqual(RecordingStreamGeometry.windowPixels(size: .zero, scale: 2).width, 2)
    }
}

final class RecordingCapturePlanTests: XCTestCase {
    private let builtIn: CGDirectDisplayID = 1
    private func metrics(_ display: CGDirectDisplayID) -> (size: CGSize, scale: CGFloat)? {
        display == builtIn ? (CGSize(width: 1512, height: 982), 2) : nil
    }

    func testEachTargetGetsItsOwnFilter() {
        XCTAssertEqual(RecordingCapturePlan.plan(for: .display(builtIn), displayMetrics: metrics), .success(.display(builtIn)))
        XCTAssertEqual(RecordingCapturePlan.plan(for: .window(42), displayMetrics: metrics), .success(.window(42)))
        let area = RecordingCapturePlan.plan(for: .area(display: builtIn, rect: CGRect(x: 0, y: 0, width: 200, height: 100)), displayMetrics: metrics)
        XCTAssertEqual(area, .success(.area(builtIn, RecordingStreamGeometry(sourceRect: CGRect(x: 0, y: 0, width: 200, height: 100), width: 400, height: 200))))
    }

    func testAnAreaNeedsItsDisplayAndASensibleSize() {
        XCTAssertEqual(RecordingCapturePlan.plan(for: .area(display: 9, rect: CGRect(x: 0, y: 0, width: 200, height: 100)), displayMetrics: metrics),
                       .failure(.noDisplay))
        XCTAssertEqual(RecordingCapturePlan.plan(for: .area(display: builtIn, rect: CGRect(x: 0, y: 0, width: 20, height: 100)), displayMetrics: metrics),
                       .failure(.areaTooSmall))
    }
}
