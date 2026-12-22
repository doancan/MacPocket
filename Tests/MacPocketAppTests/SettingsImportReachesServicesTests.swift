import Foundation
import MacPocketCore
import MacPocketTestSupport
import XCTest
@testable import MacPocketApp

/// Settings › Import and Reset write the stored preferences directly, without going through the services that
/// hold them. Each service follows its key, so an edit made before the relaunch keeps what was imported. No test
/// starts a module: nothing is installed, frozen or registered.
@MainActor
final class SettingsImportReachesServicesTests: XCTestCase {
    private var defaults: UserDefaults!

    override func setUp() async throws {
        try await super.setUp()
        defaults = temporaryDefaults()
    }

    func testCloseProtectionKeepsImportedAppsAfterTheNextEdit() {
        let service = QuitGuardService(defaults: defaults)
        var imported = QuitGuardSettings()
        imported.scope = .only
        imported.apps = ["com.example.editor"]
        imported.save(to: defaults)
        XCTAssertEqual(service.settings, imported, "the page shows the imported settings")

        service.settings.holdDuration = 1
        let stored = QuitGuardSettings.load(from: defaults)
        XCTAssertEqual(stored.apps, ["com.example.editor"], "the edit must not save the older copy")
        XCTAssertEqual(stored.scope, .only)
        XCTAssertEqual(stored.holdDuration, 1)
    }

    func testCloseProtectionFollowsAReset() {
        let store = temporaryDefaultsStore()
        let service = QuitGuardService(defaults: store.defaults)
        service.settings.quitMode = .hold
        XCTAssertEqual(QuitGuardSettings.load(from: store.defaults).quitMode, .hold)

        SettingsTransfer.reset(store.defaults, domain: store.suiteName, policy: .app)
        XCTAssertEqual(service.settings, QuitGuardSettings(), "⌘Q is no longer guarded after a reset")
    }

    /// The service's own save is read back by its observer; a value the stored form normalizes settles once.
    func testCloseProtectionOwnSaveSettlesOnTheStoredValue() {
        let service = QuitGuardService(defaults: defaults)
        service.settings.holdDuration = 5
        XCTAssertEqual(service.settings, QuitGuardSettings.load(from: defaults))
        XCTAssertEqual(service.settings.holdDuration, QuitGuardSettings.holdRange.upperBound)
    }

    func testLastWindowQuitKeepsImportedAppsAfterTheNextEdit() {
        let service = LastWindowQuitService(defaults: defaults)
        var imported = LastWindowQuitSettings()
        imported.apps = ["com.example.editor"]
        imported.save(to: defaults)
        XCTAssertEqual(service.settings, imported)

        service.settings.enabled = true
        let stored = LastWindowQuitSettings.load(from: defaults)
        XCTAssertEqual(stored.apps, ["com.example.editor"], "the edit must not save the older copy")
        XCTAssertTrue(stored.enabled)
    }

    func testAppFreezerKeepsImportedRulesAfterTheNextEdit() {
        let service = AppFreezerService(defaults: defaults)
        var imported = AppFreezerSettings()
        imported.rules = [AppFreezeRule(bundleID: "com.example.editor", delayMinutes: 15)]
        imported.save(to: defaults)
        XCTAssertEqual(service.settings, imported)

        service.settings.enabled = true
        let stored = AppFreezerSettings.load(from: defaults)
        XCTAssertEqual(stored.rules, [AppFreezeRule(bundleID: "com.example.editor", delayMinutes: 15)], "the edit must not save the older copy")
        XCTAssertTrue(stored.enabled)
    }

    func testScreenRecordingKeepsImportedSettingsAfterTheNextEdit() {
        let service = ScreenRecorderService(defaults: defaults)
        var imported = ScreenRecordingSettings()
        imported.framesPerSecond = 30
        imported.codec = .h264
        imported.scope = .window
        imported.save(to: defaults)
        XCTAssertEqual(service.settings, imported)
        XCTAssertEqual(service.settings.scope, .window, "an imported recording mode reaches the shortcut")

        service.settings.showCursor = false
        let stored = ScreenRecordingSettings.load(from: defaults)
        XCTAssertEqual(stored.framesPerSecond, 30, "the edit must not save the older copy")
        XCTAssertEqual(stored.codec, .h264)
        XCTAssertFalse(stored.showCursor)
    }

    func testKeepAwakeAutomationKeepsImportedSettingsAfterTheNextEdit() {
        let service = AwakeAutomationService(controller: IdleSleepControllerStub(), defaults: defaults)
        var imported = AwakeAutomationSettings()
        imported.conditions = [.externalDisplay]
        imported.maximumMinutes = 30
        imported.save(to: defaults)
        XCTAssertEqual(service.settings, imported)

        service.settings.keepDisplayAwake = true
        let stored = AwakeAutomationSettings.load(from: defaults)
        XCTAssertEqual(stored.conditions, [.externalDisplay], "the edit must not save the older copy")
        XCTAssertEqual(stored.maximumMinutes, 30)
        XCTAssertTrue(stored.keepDisplayAwake)
    }
}

/// Never holds a session; the automation stays off in these tests, so it is not asked to start one.
private struct IdleSleepControllerStub: IdleSleepControlling {
    func status() async -> AwakeSession? { nil }
    func startIfIdle(sessionID: UUID, durationSeconds: Double, keepDisplayAwake: Bool) async throws -> AwakeSession? { nil }
    func stop(sessionID: UUID) async throws -> Bool { false }
}
