import MacPocketCore
import MacPocketScreenshot
import MacPocketTestSupport
import XCTest
@testable import MacPocketApp
@testable import MacPocketHomebrew
@testable import MacPocketProcesses

/// The app's own records of this Mac stay out of Reset, export and import, and the switcher's JSON values are
/// validated before an import changes anything. The keys are frozen here as literals: an export file written by an
/// earlier build must still import the same way, so a renamed constant must not change what travels.
@MainActor
final class SettingsLocalStateTests: XCTestCase {
    private static let frozenLocalStateKeys: Set<String> = [
        "MacPocket.onboarding.completedVersion", "MacPocket.onboarding.resumeStep",
        "MacPocket.whatsNew.card", "MacPocket.whatsNew.lastSeenBuild", "MacPocket.whatsNew.lastSeenVersion",
        "MacPocket.whatsNew.relaunchedByUpdate",
        "MacPocket.speedTest.history", "MacPocket.forgottenProcesses.history",
        "MacPocket.developer.homebrew.autoUpdateState", "MacPocket.developer.homebrew.lastDoctor",
        "MacPocket.systemData.automationState", "MacPocket.systemData.lastSummary", "MacPocket.areaMap.lastSizes",
        "MacPocket.maintenance.lastRun",
        "MacPocket.power.awakeResumeRecord", "MacPocket.network.outageLog", "MacPocket.lan.known",
        "MacPocket.microphone.pendingRestore", "MacPocket.mousePointer.pendingRestore", "MacPocket.focus.pending",
        "MacPocket.windowLayout.arrangements", "MacPocket.aiUsage.settings.v1.unreadable",
        "MacPocket.freezer.frozenProcesses", "MacPocket.freezer.frozen",
        "MacPocket.screenshot.tidyLastRun", "MacPocket.screenshot.tidyKeptBack", "MacPocket.night.nightShiftSnapshot",
        "MacPocket.screenshot.askFolder",
        "MacPocket.developer.simulators.recentURLs", "MacPocket.developer.simulators.savedPushPayloads",
    ]
    private static let frozenValidatedKeys: Set<String> = ["switcher.shortcuts.v2", "switcher.actions.v1", "switcher.exceptions.v1"]

    private func file(_ values: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["format": SettingsTransfer.format, "version": 1, "values": values])
    }

    func testTheAppsLocalStateKeysAreListed() {
        let keys = [
            WhatsNewModel.Key.card, WhatsNewModel.Key.lastSeenBuild, WhatsNewModel.Key.lastSeenVersion,
            WhatsNewModel.Key.relaunchedByUpdate, ForgottenHistoryEntry.storageKey, HomebrewModel.doctorKey,
            AreaMapModel.lastSizesKey, MaintenanceModel.lastRunKey, MicrophoneMuteService.restoreMarkerKey,
            MousePointerService.restoreMarkerKey, RemovedFeatureRecovery.focusPendingKey,
            ConnectionWatchService.logKey, LANScannerModel.knownKey, WindowArrangementStore.storageKey,
            DesktopTidyService.lastRunKey, DesktopTidyService.keptBackKey, NightModeService.nightShiftSnapshotKey,
            ScreenshotService.askFolderKey,
        ]
        for key in keys {
            XCTAssertTrue(SettingsTransferPolicy.app.localStateKeys.contains(key), key)
            XCTAssertFalse(SettingsTransfer.isTransferable(key, policy: .app), key)
        }
    }

    /// The Reset and Import dialogs name this data as deleted or replaced, and tell the person to export it first.
    func testTheDataTheResetDialogNamesTravelsWithTheSettings() {
        for key in ["MacPocket.aiUsage.settings.v1", "MacPocket.internetControl.policy", "MacPocket.lan.customRanges"] {
            XCTAssertTrue(SettingsTransfer.isTransferable(key, policy: .app), key)
        }
    }

    /// Links and push payloads can hold tokens, so a settings file never carries them; one an older build wrote does
    /// not replace this Mac's, and Reset keeps them, as its dialog says.
    func testSimulatorLinksAndPayloadsStayOnThisMac() throws {
        let store = temporaryDefaultsStore()
        let own: [String: [String]] = ["MacPocket.developer.simulators.recentURLs": ["app://login?token=secret"],
                                       "MacPocket.developer.simulators.savedPushPayloads": [#"{"token":"secret"}"#]]
        for (key, value) in own { store.defaults.set(value, forKey: key) }
        let exported = try SettingsTransfer.exportData(from: SettingsTransfer.currentValues(store.defaults, domain: store.suiteName, policy: .app),
                                                       policy: .app)
        XCTAssertFalse(String(decoding: exported, as: UTF8.self).contains("secret"))

        try SettingsTransfer.importAndApply(file(own.mapValues { _ in ["other"] }), to: store.defaults, domain: store.suiteName, policy: .app)
        for (key, value) in own { XCTAssertEqual(store.defaults.stringArray(forKey: key), value, "import: \(key)") }
        SettingsTransfer.reset(store.defaults, domain: store.suiteName, policy: .app)
        for (key, value) in own { XCTAssertEqual(store.defaults.stringArray(forKey: key), value, "reset: \(key)") }
    }

    func testTheLocalStateKeysAreUnchanged() {
        XCTAssertEqual(SettingsTransferPolicy.app.localStateKeys, Self.frozenLocalStateKeys)
    }

    /// Unreadable JSON under a validated key rejects the import; under any other key it is kept as it is.
    func testTheValidatedKeysAreUnchanged() throws {
        XCTAssertEqual(Set(SettingsTransferPolicy.app.validators.keys), Self.frozenValidatedKeys)
        let notJSON: [String: Any] = ["$data": Data("not json".utf8).base64EncodedString()]
        for key in Self.frozenValidatedKeys {
            XCTAssertThrowsError(try SettingsTransfer.importValues(from: file([key: notJSON]), policy: .app), key) {
                XCTAssertEqual($0 as? SettingsTransferError, .invalidValue(key))
            }
        }
        let values = try SettingsTransfer.importValues(from: file(["switcher.shortcuts.v1": notJSON, "switcher.future": notJSON]), policy: .app)
        XCTAssertEqual(Set(values.keys), ["switcher.shortcuts.v1", "switcher.future"])
    }

    func testTheExportedFileIsUnchanged() throws {
        let values: [String: Any] = [
            "MacPocket.appearance": "dark", "MacPocket.refreshSeconds": 5.0, "switcher.globalEnabled": false,
            "switcher.excludedPaths": ["/Applications/A.app"], "switcher.shortcut": Data([1, 2, 3]),
            "MacPocket.date": Date(timeIntervalSince1970: 1_700_000_000.5), "MacPocket.nested": ["b": 1, "a": "x"],
            "MacPocket.speedTest.history": Data([9]), "MacPocket.onboarding.completedVersion": 1,
            "AppleLanguages": ["en"], "MacPocket.": 1,
        ]
        let exported = try SettingsTransfer.exportData(from: values, policy: .app)
        XCTAssertEqual(String(decoding: exported, as: UTF8.self), #"""
        {
          "format" : "MacPocket.settings",
          "keyPrefixes" : [
            "MacPocket.",
            "switcher.",
            "manager."
          ],
          "values" : {
            "MacPocket.appearance" : "dark",
            "MacPocket.date" : {
              "$date" : 1700000000.5
            },
            "MacPocket.nested" : {
              "a" : "x",
              "b" : 1
            },
            "MacPocket.refreshSeconds" : 5,
            "switcher.excludedPaths" : [
              "\/Applications\/A.app"
            ],
            "switcher.globalEnabled" : false,
            "switcher.shortcut" : {
              "$data" : "AQID"
            }
          },
          "version" : 1
        }
        """#)
    }

    /// Export from one Mac, import on another: settings travel, each Mac keeps its own records, and keys outside
    /// MacPocket's prefixes are left alone.
    func testExportThenImportCarriesSettingsAndKeepsEachMacsOwnState() throws {
        let shortcuts = try JSONEncoder().encode([SwitcherShortcut.defaultOptionTab])
        let source = temporaryDefaultsStore()
        let sourceValues: [String: Any] = [
            "MacPocket.appearance": "dark", "MacPocket.refreshSeconds": 5.0, "switcher.globalEnabled": false,
            "switcher.shortcuts.v2": shortcuts, "MacPocket.onboarding.completedVersion": 1,
            "MacPocket.speedTest.history": Data([1]), "MacPocket.windowLayout.arrangements": Data([2]),
            "MacPocket.developer.homebrew.lastDoctor": Data([3]),
        ]
        for (key, value) in sourceValues { source.defaults.set(value, forKey: key) }
        let exported = try SettingsTransfer.exportData(from: SettingsTransfer.currentValues(source.defaults, domain: source.suiteName, policy: .app), policy: .app)

        let target = temporaryDefaultsStore()
        let targetValues: [String: Any] = [
            "MacPocket.appearance": "light", "MacPocket.stale": true, "MacPocket.speedTest.history": Data([7]),
            "MacPocket.power.awakeResumeRecord": Data([8]), "AppleLanguages": ["tr"], "Unrelated.key": "keep",
        ]
        for (key, value) in targetValues { target.defaults.set(value, forKey: key) }
        try SettingsTransfer.importAndApply(SettingsTransfer.readImportData(from: write(exported)), to: target.defaults, domain: target.suiteName, policy: .app)

        let expected: [String: Any] = [
            "MacPocket.appearance": "dark", "MacPocket.refreshSeconds": 5, "switcher.globalEnabled": false,
            "switcher.shortcuts.v2": shortcuts, "switcher.cardOverlayConfigured": true,
            "MacPocket.speedTest.history": Data([7]), "MacPocket.power.awakeResumeRecord": Data([8]),
            "AppleLanguages": ["tr"], "Unrelated.key": "keep",
        ]
        XCTAssertEqual(NSDictionary(dictionary: try XCTUnwrap(target.defaults.persistentDomain(forName: target.suiteName))),
                       NSDictionary(dictionary: expected))

        SettingsTransfer.reset(target.defaults, domain: target.suiteName, policy: .app)
        XCTAssertEqual(NSDictionary(dictionary: try XCTUnwrap(target.defaults.persistentDomain(forName: target.suiteName))),
                       NSDictionary(dictionary: ["MacPocket.speedTest.history": Data([7]), "MacPocket.power.awakeResumeRecord": Data([8]),
                                                 "AppleLanguages": ["tr"], "Unrelated.key": "keep"]))
    }

    /// A readable file with an invalid switcher value changes nothing, not even the valid values next to it.
    func testAnInvalidSwitcherValueRejectsTheWholeImport() throws {
        var bindings = SwitcherActionBinding.defaults
        bindings.append(bindings[0])
        let invalid: [String: Data] = [
            "switcher.shortcuts.v2": try JSONEncoder().encode([SwitcherShortcut]()),
            "switcher.actions.v1": try JSONEncoder().encode(bindings),
            "switcher.exceptions.v1": try JSONEncoder().encode([SwitcherExceptionRule(target: .applicationPath, value: "relative.app",
                                                                                      visibility: .alwaysHide)]),
        ]
        XCTAssertEqual(Set(invalid.keys), Self.frozenValidatedKeys)
        let target = temporaryDefaultsStore()
        target.defaults.set("light", forKey: "MacPocket.appearance")
        target.defaults.set(true, forKey: "switcher.globalEnabled")
        let before = try XCTUnwrap(target.defaults.persistentDomain(forName: target.suiteName))
        for (key, value) in invalid {
            let data = try SettingsTransfer.exportData(from: [key: value, "MacPocket.appearance": "dark"], policy: .app)
            XCTAssertThrowsError(try SettingsTransfer.importAndApply(data, to: target.defaults, domain: target.suiteName, policy: .app), key) {
                XCTAssertEqual($0 as? SettingsTransferError, .invalidValue(key))
            }
            XCTAssertEqual(NSDictionary(dictionary: try XCTUnwrap(target.defaults.persistentDomain(forName: target.suiteName))),
                           NSDictionary(dictionary: before), key)
        }
    }

    private func write(_ data: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        try data.write(to: url)
        return url
    }

    /// Settings › Reset removes every stored choice; the items shown afterwards are the ones a fresh install shows.
    func testResetShowsTheItemsOfAFreshInstall() {
        let store = temporaryDefaultsStore()
        var chosen = MenuBarPreferences()
        chosen.enabled = [.cpu]
        chosen.save(to: store.defaults)
        XCTAssertFalse(MenuBarPreferences.load(from: store.defaults).enabled.contains(.weather))

        SettingsTransfer.reset(store.defaults, domain: store.suiteName, policy: .app)
        let afterReset = MenuBarPreferences.load(from: store.defaults).enabled
        XCTAssertEqual(afterReset, MenuBarPreferences().enabled, "the declared defaults")
        XCTAssertTrue(afterReset.contains(.weather), "a fresh install shows the weather item")
    }

    /// App Freezer's record names this Mac's frozen processes; recovery after a crash resumes them from it. Reset must
    /// keep it while apps are stopped, and another Mac's record must neither travel nor replace it.
    func testTheFrozenAppsRecordStaysOnThisMac() throws {
        let store = temporaryDefaultsStore()
        let record = Data("[{\"pid\":412}]".utf8)
        store.defaults.set(record, forKey: AppFreezerController.recordKey)
        store.defaults.set("412:com.example.editor", forKey: AppFreezerController.legacyRecordKey)
        AppFreezerSettings().save(to: store.defaults)
        for key in [AppFreezerController.recordKey, AppFreezerController.legacyRecordKey] {
            XCTAssertFalse(SettingsTransfer.isTransferable(key, policy: .app), key)
        }
        XCTAssertTrue(SettingsTransfer.isTransferable(AppFreezerSettings.storageKey, policy: .app), "the freezer's rules still travel")

        let exported = try SettingsTransfer.exportData(from: SettingsTransfer.currentValues(store.defaults, domain: store.suiteName, policy: .app),
                                                       policy: .app)
        let carried = try SettingsTransfer.importValues(from: exported, policy: .app)
        XCTAssertNil(carried[AppFreezerController.recordKey])
        XCTAssertNil(carried[AppFreezerController.legacyRecordKey])

        try SettingsTransfer.importAndApply(file([AppFreezerController.recordKey: ["$data": Data([1]).base64EncodedString()]]),
                                            to: store.defaults, domain: store.suiteName, policy: .app)
        XCTAssertEqual(store.defaults.data(forKey: AppFreezerController.recordKey), record, "another Mac's record must not replace it")

        SettingsTransfer.reset(store.defaults, domain: store.suiteName, policy: .app)
        XCTAssertEqual(store.defaults.data(forKey: AppFreezerController.recordKey), record, "reset keeps the record of stopped apps")
        XCTAssertEqual(store.defaults.string(forKey: AppFreezerController.legacyRecordKey), "412:com.example.editor")
    }
}
