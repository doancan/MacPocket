import Foundation
import MacPocketTestSupport
import XCTest
@testable import MacPocketCore

/// The save destination that replaced the save-to-folder switch, and what happens after each capture.
final class ScreenshotAfterCaptureTests: XCTestCase {
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        defaults = temporaryDefaults()
    }

    // MARK: Settings from earlier versions

    /// Settings exactly as 1.5.9 stored them: a save-to-folder switch, no destination and no quick copy.
    private func legacyJSON(saveToFolder: Bool) -> Data {
        Data("""
        {"format":"jpg","quality":0.8,"saveToFolder":\(saveToFolder),"copyToClipboard":false,"showOverlay":true,
         "closeOverlayAfterDrag":true,"playSound":false,"tidyDesktop":false,"tidyAgeDays":7,"tidyAction":"moveToFolder",
         "shortcuts":{}}
        """.utf8)
    }

    func testAnEarlierVersionThatSavedToTheFolderKeepsSavingThere() {
        defaults.set(legacyJSON(saveToFolder: true), forKey: ScreenshotSettings.storageKey)

        let settings = ScreenshotSettings.load(from: defaults)

        XCTAssertEqual(settings.saveDestination, .folder)
        XCTAssertFalse(settings.quickCopy)
        XCTAssertEqual(settings.format, .jpg, "the other stored values are kept")
        XCTAssertFalse(settings.copyToClipboard)
        XCTAssertFalse(settings.playSound)
    }

    func testAnEarlierVersionThatDidNotSaveKeepsNotSaving() {
        defaults.set(legacyJSON(saveToFolder: false), forKey: ScreenshotSettings.storageKey)

        let settings = ScreenshotSettings.load(from: defaults)

        XCTAssertEqual(settings.saveDestination, .none)
        XCTAssertEqual(settings.format, .jpg)
    }

    func testAnOldBackupImportedThroughSettingsKeepsItsSaveChoice() throws {
        let store = temporaryDefaultsStore()
        let backup: [String: Any] = ["format": SettingsTransfer.format, "version": SettingsTransfer.version,
                                     "values": [ScreenshotSettings.storageKey: ["$data": legacyJSON(saveToFolder: false).base64EncodedString()]]]
        let archive = try JSONSerialization.data(withJSONObject: backup)
        let policy = SettingsTransferPolicy(localStateKeys: [], validators: [:])

        try SettingsTransfer.importAndApply(archive, to: store.defaults, domain: store.suiteName, policy: policy)

        XCTAssertEqual(ScreenshotSettings.load(from: try store.reopen()).saveDestination, .none)
    }

    func testADestinationFromANewerVersionFallsBackToTheFolder() throws {
        var stored = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(ScreenshotSettings())) as? [String: Any])
        stored["saveDestination"] = "cloud"
        stored["saveToFolder"] = false
        stored["format"] = "heic"
        defaults.set(try JSONSerialization.data(withJSONObject: stored), forKey: ScreenshotSettings.storageKey)

        let settings = ScreenshotSettings.load(from: defaults)

        XCTAssertEqual(settings.saveDestination, .folder)
        XCTAssertEqual(settings.format, .heic, "the other stored values are kept")
    }

    func testEachDestinationSurvivesSavingAndLoading() {
        for destination in ScreenshotSaveDestination.allCases {
            var settings = ScreenshotSettings()
            settings.saveDestination = destination
            settings.quickCopy = true
            settings.save(to: defaults)

            XCTAssertEqual(ScreenshotSettings.load(from: defaults), settings, "\(destination)")
        }
    }

    // MARK: Capture delay

    func testCaptureDelayIsOffByDefaultAndEachChoiceSurvivesSavingAndLoading() {
        XCTAssertEqual(ScreenshotSettings().captureDelay, .off)
        XCTAssertNil(ScreenshotDelay.off.seconds)
        for delay in ScreenshotDelay.allCases {
            var settings = ScreenshotSettings()
            settings.captureDelay = delay
            settings.save(to: defaults)

            XCTAssertEqual(ScreenshotSettings.load(from: defaults).captureDelay, delay, "\(delay)")
        }
        XCTAssertEqual(ScreenshotDelay.allCases.compactMap(\.seconds), [3, 5, 10])
    }

    func testSettingsStoredBeforeTheDelayExistedLoadWithItOff() throws {
        var stored = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(ScreenshotSettings())) as? [String: Any])
        stored.removeValue(forKey: "captureDelay")
        stored["format"] = "jpg"
        defaults.set(try JSONSerialization.data(withJSONObject: stored), forKey: ScreenshotSettings.storageKey)

        let settings = ScreenshotSettings.load(from: defaults)

        XCTAssertEqual(settings.captureDelay, .off)
        XCTAssertEqual(settings.format, .jpg, "the other stored values are kept")
    }

    func testADelayFromANewerVersionFallsBackToOffAndKeepsTheRest() throws {
        var stored = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(ScreenshotSettings())) as? [String: Any])
        stored["captureDelay"] = 30
        stored["format"] = "heic"
        defaults.set(try JSONSerialization.data(withJSONObject: stored), forKey: ScreenshotSettings.storageKey)

        let settings = ScreenshotSettings.load(from: defaults)

        XCTAssertEqual(settings.captureDelay, .off)
        XCTAssertEqual(settings.format, .heic)
    }

    func testTheDelayTravelsThroughSettingsExportAndImport() throws {
        var settings = ScreenshotSettings()
        settings.captureDelay = .seconds5
        settings.save(to: defaults)
        let policy = SettingsTransferPolicy(localStateKeys: [], validators: [:])
        let stored = try XCTUnwrap(defaults.data(forKey: ScreenshotSettings.storageKey))
        let archive = try SettingsTransfer.exportData(from: [ScreenshotSettings.storageKey: stored], policy: policy)

        let store = temporaryDefaultsStore()
        try SettingsTransfer.importAndApply(archive, to: store.defaults, domain: store.suiteName, policy: policy)

        XCTAssertEqual(ScreenshotSettings.load(from: try store.reopen()).captureDelay, .seconds5)
    }

    // MARK: After a capture

    private func plan(quickCopy: Bool, destination: ScreenshotSaveDestination, copy: Bool, card: Bool = true) -> ScreenshotAfterCapture {
        var settings = ScreenshotSettings()
        settings.quickCopy = quickCopy
        settings.saveDestination = destination
        settings.copyToClipboard = copy
        settings.showOverlay = card
        return ScreenshotAfterCapture(settings)
    }

    func testEveryCombinationOfQuickCopyDestinationAndCopy() {
        for quickCopy in [false, true] {
            for destination in ScreenshotSaveDestination.allCases {
                for copy in [false, true] {
                    let plan = plan(quickCopy: quickCopy, destination: destination, copy: copy)
                    let label = "quick \(quickCopy), \(destination), copy \(copy)"
                    XCTAssertEqual(plan.copiesToClipboard, quickCopy || copy, label)
                    XCTAssertEqual(plan.destination, destination, label)
                    XCTAssertEqual(plan.preview, quickCopy ? .thumbnail : .card, label)
                }
            }
        }
    }

    func testQuickCopyCopiesEvenWithCopyingTurnedOff() {
        XCTAssertTrue(plan(quickCopy: true, destination: .none, copy: false).copiesToClipboard)
    }

    func testQuickCopyShowsTheThumbnailEvenWithThePreviewCardOff() {
        XCTAssertEqual(plan(quickCopy: true, destination: .folder, copy: true, card: false).preview, .thumbnail)
        XCTAssertEqual(plan(quickCopy: false, destination: .folder, copy: true, card: false).preview, .none)
    }

    func testCancellingTheSavePanelSavesNothingButKeepsTheCopy() {
        let outcome = plan(quickCopy: false, destination: .ask, copy: true).outcome(savedFile: nil)

        XCTAssertTrue(outcome.copied)
        XCTAssertNil(outcome.savedFile)
        XCTAssertTrue(outcome.keptInMemory, "Pin last capture still has it")
    }

    func testCancellingTheSavePanelInQuickCopyStillCopies() {
        let outcome = plan(quickCopy: true, destination: .ask, copy: false).outcome(savedFile: nil)

        XCTAssertTrue(outcome.copied)
        XCTAssertTrue(outcome.keptInMemory)
    }

    func testASavedCaptureIsReadFromItsFile() {
        let file = URL(fileURLWithPath: "/tmp/Ekran Resmi.png")
        for destination in [ScreenshotSaveDestination.folder, .ask] {
            let outcome = plan(quickCopy: false, destination: destination, copy: false).outcome(savedFile: file)
            XCTAssertEqual(outcome.savedFile, file)
            XCTAssertFalse(outcome.keptInMemory)
            XCTAssertFalse(outcome.copied)
        }
    }

    func testNotSavingNeverReportsAFile() {
        let outcome = plan(quickCopy: false, destination: .none, copy: true).outcome(savedFile: URL(fileURLWithPath: "/tmp/x.png"))
        XCTAssertNil(outcome.savedFile)
        XCTAssertTrue(outcome.keptInMemory)
    }
}
