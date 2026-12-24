import AppKit
import MacPocketBenchmark
import MacPocketCore
import MacPocketNetworkPolicy
import MacPocketTestSupport
import XCTest
@testable import MacPocketApp
@testable import MacPocketClipboard
@testable import MacPocketHomebrew
@testable import MacPocketProcesses
@testable import MacPocketScreenshot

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

    /// The pause-ending check runs on the guard's minute timer, with no edit by the person: it must not save the
    /// settings that were there before the import.
    func testForgottenProcessesKeepImportedExemptionsWhenAPauseEnds() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var now = start
        var paused = ForgottenGuardSettings()
        paused.pausedUntil = start.addingTimeInterval(60 * 60)
        paused.save(to: defaults)
        let service = ForgottenGuardService(notifier: ForgottenFakeNotifier(), defaults: defaults, interval: 60, now: { now },
                                            showInMainWindow: {})
        var imported = paused
        imported.cpuPercent = 60
        imported.exemptions = [ForgottenExemption(target: .executablePath("/opt/homebrew/bin/ollama"), label: "ollama", addedAt: start)]
        imported.save(to: defaults)

        now = start.addingTimeInterval(2 * 60 * 60)
        service.endExpiredPause()
        let stored = ForgottenGuardSettings.load(from: defaults)
        XCTAssertEqual(stored.exemptions.map(\.label), ["ollama"], "ending the pause must not save the older copy")
        XCTAssertEqual(stored.cpuPercent, 60)
        XCTAssertNil(stored.pausedUntil)
    }

    func testMicrophoneMuteKeepsImportedSettingsAfterTheNextEdit() {
        let service = MicrophoneMuteService(defaults: defaults)
        var imported = MicrophoneMuteSettings()
        imported.shortcut = KeyCombo(keyCode: 46, modifiers: [.control, .option])
        imported.save(to: defaults)
        XCTAssertEqual(service.settings, imported)

        service.settings.showsMenuBarIndicator = false
        let stored = MicrophoneMuteSettings.load(from: defaults)
        XCTAssertEqual(stored.shortcut, KeyCombo(keyCode: 46, modifiers: [.control, .option]), "the edit must not save the older copy")
        XCTAssertFalse(stored.showsMenuBarIndicator)
    }

    func testWindowLayoutKeepsImportedSettingsAfterTheNextEdit() {
        let system = WindowLayoutSystem(accessibilityTrusted: { false }, screens: { [] }, beep: {}, focusedWindow: { nil })
        let arrangements = WindowArrangementService(defaults: temporaryDefaults(), system: WindowArrangementSystem(
            accessibilityTrusted: { false }, displays: { [] }, applications: { [] }, windows: { _ in [] }))
        let service = WindowLayoutService(defaults: defaults, system: system, arrangements: arrangements)
        var imported = WindowLayoutSettings()
        imported.gap = 12
        imported.arrangementExcludedBundleIDs = ["com.example.editor"]
        imported.save(to: defaults)
        XCTAssertEqual(service.settings, imported)

        service.settings.cycleOnRepeat = false
        let stored = WindowLayoutSettings.load(from: defaults)
        XCTAssertEqual(stored.arrangementExcludedBundleIDs, ["com.example.editor"], "the edit must not save the older copy")
        XCTAssertEqual(stored.gap, 12)
        XCTAssertFalse(stored.cycleOnRepeat)
    }

    func testVolumeMixerKeepsImportedVolumesAfterTheNextEdit() {
        let service = VolumeMixerService(defaults: defaults, observesHardware: false,
                                         readInventory: { _ in MixerInventory(apps: [], devices: [], defaultUID: nil) })
        var imported = VolumeMixerSettings()
        imported.entries["com.example.player"] = .init(volume: 0.4)
        imported.save(to: defaults)
        XCTAssertEqual(service.settings, imported)

        service.settings.entries["com.example.browser"] = .init(muted: true)
        let stored = VolumeMixerSettings.load(from: defaults)
        XCTAssertEqual(stored.entries["com.example.player"], .init(volume: 0.4), "the edit must not save the older copy")
        XCTAssertEqual(stored.entries["com.example.browser"], .init(muted: true))
    }

    func testMouseButtonsKeepImportedBindingsAfterTheNextEdit() {
        let service = MouseButtonService(defaults: defaults, usesHardware: false, tapStarter: { _ in nil })
        var imported = MouseButtonSettings()
        imported.excludedBundleIDs = ["com.example.game"]
        imported.bindings["5"] = .init(.missionControl)
        imported.save(to: defaults)
        XCTAssertEqual(service.settings, imported)

        service.settings.bindings["3"] = .init(.forward)
        let stored = MouseButtonSettings.load(from: defaults)
        XCTAssertEqual(stored.excludedBundleIDs, ["com.example.game"], "the edit must not save the older copy")
        XCTAssertEqual(stored.bindings["5"], .init(.missionControl))
        XCTAssertEqual(stored.bindings["3"], .init(.forward))
    }

    func testMouseScrollingKeepsImportedSettingsAfterTheNextEdit() {
        let service = MouseScrollService(defaults: defaults, isTrusted: { false }, tapInstaller: { _ in false }, systemNatural: { true })
        var imported = MouseScrollSettings()
        imported.linesPerNotch = 6
        imported.excludedBundleIDs = ["com.example.game"]
        imported.save(to: defaults)
        XCTAssertEqual(service.settings, imported)

        service.settings.smooth = true
        let stored = MouseScrollSettings.load(from: defaults)
        XCTAssertEqual(stored.excludedBundleIDs, ["com.example.game"], "the edit must not save the older copy")
        XCTAssertEqual(stored.linesPerNotch, 6)
        XCTAssertTrue(stored.smooth)
    }

    func testClickFilterKeepsImportedSettingsAfterTheNextEdit() {
        let service = MouseClickFilterService(defaults: defaults, isTrusted: { false }, tapStarter: { _ in nil })
        var imported = MouseClickFilterSettings()
        imported.buttons = [.left, .right]
        imported.save(to: defaults)
        XCTAssertEqual(service.settings, imported)

        service.settings.windowMilliseconds = 90
        let stored = MouseClickFilterSettings.load(from: defaults)
        XCTAssertEqual(stored.buttons, [.left, .right], "the edit must not save the older copy")
        XCTAssertEqual(stored.windowMilliseconds, 90)
    }

    func testTrackpadGesturesKeepImportedSettingsAfterTheNextEdit() {
        let service = TrackpadGestureService(defaults: defaults, usesHardware: false, frontmostApplication: { nil },
                                             systemPreferences: { [] }, secureInput: { false })
        var imported = TrackpadGestureSettings()
        imported.excludedBundleIDs = ["com.example.game"]
        imported.pinchFingers = 3
        imported.save(to: defaults)
        XCTAssertEqual(service.settings, imported)

        service.settings.invertSwipe = true
        let stored = TrackpadGestureSettings.load(from: defaults)
        XCTAssertEqual(stored.excludedBundleIDs, ["com.example.game"], "the edit must not save the older copy")
        XCTAssertEqual(stored.pinchFingers, 3)
        XCTAssertTrue(stored.invertSwipe)
    }

    func testPointerSpeedKeepsImportedSettingsAfterTheNextEdit() {
        let service = MousePointerService(defaults: defaults, access: UntouchedPointerAccess(), monitor: nil)
        var imported = PointerSettings()
        imported.speed = 2.5
        imported.save(to: defaults, key: MousePointerService.settingsKey)
        XCTAssertEqual(service.settings, imported)

        service.settings.accelerationOff = true
        let stored = PointerSettings.load(from: defaults, key: MousePointerService.settingsKey)
        XCTAssertEqual(stored.speed, 2.5, "the edit must not save the older copy")
        XCTAssertTrue(stored.accelerationOff)
    }

    func testScreenshotsKeepImportedSettingsAfterTheNextEdit() {
        let host = ScreenshotHost(notify: { _, _ in }, makeHotKey: { _, _ in UntouchedHotKey() },
                                  historyURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let service = ScreenshotService(host: host, defaults: defaults)
        var imported = ScreenshotSettings()
        imported.format = .heic
        imported.folder = "/Users/test/Captures"
        imported.save(to: defaults)
        XCTAssertEqual(service.settings, imported)

        service.settings.playSound = false
        let stored = ScreenshotSettings.load(from: defaults)
        XCTAssertEqual(stored.format, .heic, "the edit must not save the older copy")
        XCTAssertEqual(stored.folder, "/Users/test/Captures")
        XCTAssertFalse(stored.playSound)
    }

    func testScreenCleaningKeepsImportedSettingsAfterTheNextEdit() {
        let service = ScreenCleaningController(defaults: defaults)
        var imported = ScreenCleaningSettings()
        imported.color = .white
        imported.save(to: defaults)
        XCTAssertEqual(service.settings, imported)

        service.settings.locksInput = true
        let stored = ScreenCleaningSettings.load(from: defaults)
        XCTAssertEqual(stored.color, .white, "the edit must not save the older copy")
        XCTAssertTrue(stored.locksInput)
    }

    func testAudioDevicesKeepImportedSettingsAfterTheNextEdit() {
        let service = AudioOutputService(defaults: defaults)
        var imported = AudioOutputSettings()
        imported.preferredOutputs = [PreferredAudioDevice(uid: "example-headphones", name: "Kulaklık")]
        imported.save(to: defaults)
        XCTAssertEqual(service.settings, imported)

        service.settings.speakerVolumeAfterHeadphones = 0.5
        let stored = AudioOutputSettings.load(from: defaults)
        XCTAssertEqual(stored.preferredOutputs.map(\.uid), ["example-headphones"], "the edit must not save the older copy")
        XCTAssertEqual(stored.speakerVolumeAfterHeadphones, 0.5)
    }

    func testClipboardKeepsImportedSettingsAfterTheNextEdit() {
        let suite = "MacPocket.SettingsImport." + UUID().uuidString
        let board = NSPasteboard(name: .init(suite))
        addTeardownBlock { await MainActor.run { NSPasteboard(name: .init(suite)).releaseGlobally() } }
        let service = ClipboardService(host: .app, defaults: defaults,
                                       archive: ClipboardArchive(directory: FileManager.default.temporaryDirectory.appendingPathComponent(suite)),
                                       pasteboard: board)
        var imported = ClipboardSettings()
        imported.capacity = 50
        imported.excludedBundleIDs = ["com.example.vault"]
        imported.save(to: defaults)
        XCTAssertEqual(service.settings, imported)

        service.settings.cleanCopiedLinks = true
        let stored = ClipboardSettings.load(from: defaults)
        XCTAssertEqual(stored.excludedBundleIDs, ["com.example.vault"], "the edit must not save the older copy")
        XCTAssertEqual(stored.capacity, 50)
        XCTAssertTrue(stored.cleanCopiedLinks)
    }

    func testSpeedTestKeepsImportedOptionsAfterTheNextEdit() {
        let model = SpeedTestModel(defaults: defaults)
        var imported = SpeedTestOptions()
        imported.mode = .sequential
        imported.maximumSeconds = 20
        defaults.set(try? JSONEncoder().encode(imported), forKey: SpeedTestModel.optionsKey)
        XCTAssertEqual(model.options, imported)

        model.options.usePrivateRelay = true
        let stored = SpeedTestOptions.stored(in: defaults, key: SpeedTestModel.optionsKey)
        XCTAssertEqual(stored.mode, .sequential, "the edit must not save the older copy")
        XCTAssertEqual(stored.maximumSeconds, 20)
        XCTAssertTrue(stored.usePrivateRelay)
    }

    func testApplicationUpdatesKeepImportedSourcesAfterTheNextEdit() {
        let model = ApplicationWorkspaceModel(defaults: defaults)
        var imported = ApplicationUpdateSettings()
        imported.sources = [.homebrew, .sparkle]
        imported.save(to: defaults)
        XCTAssertEqual(model.updateSettings, imported)

        model.updateSettings.includePrereleases = true
        let stored = ApplicationUpdateSettings.load(from: defaults)
        XCTAssertEqual(stored.sources, [.homebrew, .sparkle], "the edit must not save the older copy")
        XCTAssertTrue(stored.includePrereleases)
    }

    func testHomebrewAutoUpdateKeepsImportedPackagesAfterTheNextEdit() {
        let updater = HomebrewAutoUpdater(defaults: defaults, makeClient: { nil }, permitted: { false }, notify: { _ in }, busy: { _ in })
        var imported = HomebrewAutoUpdateSettings()
        imported.set(.init(kind: .formula, name: "node"), chosen: true)
        imported.save(to: defaults)
        XCTAssertEqual(updater.settings, imported)

        updater.setNotifies(true)
        let stored = HomebrewAutoUpdateSettings.load(from: defaults)
        XCTAssertEqual(stored.packages, imported.packages, "the edit must not save the older copy")
        XCTAssertTrue(stored.notifies)
    }

    func testBluetoothBatteryKeepsImportedSettingsAfterTheNextEdit() {
        let service = BluetoothBatteryService(defaults: defaults)
        let keyboard = BluetoothDeviceReference(id: "aa-bb-cc", name: "Keyboard", kind: .keyboard)
        let imported = BluetoothBatterySettings(lowBatteryAlerts: false, threshold: 30, hiddenDevices: [keyboard])
        defaults.set(try? JSONEncoder().encode(imported), forKey: BluetoothBatterySettings.storageKey)
        XCTAssertEqual(service.settings, imported)

        service.settings.threshold = 15
        let stored = try? JSONDecoder().decode(BluetoothBatterySettings.self, from: defaults.data(forKey: BluetoothBatterySettings.storageKey) ?? Data())
        XCTAssertEqual(stored?.hiddenDevices, [keyboard], "the edit must not save the older copy")
        XCTAssertEqual(stored?.lowBatteryAlerts, false)
        XCTAssertEqual(stored?.threshold, 15)
    }

    func testBrightnessKeepsImportedSettingsAfterTheNextEdit() {
        let service = DisplayBrightnessService(defaults: defaults)
        var imported = DisplayBrightnessService.Settings()
        imported.target = .main
        imported.levels = ["1-2-3": 0.4]
        defaults.set(try? JSONEncoder().encode(imported), forKey: DisplayBrightnessService.Settings.storageKey)
        XCTAssertEqual(service.settings, imported)

        service.settings.showIndicator = false
        let stored = DisplayBrightnessService.Settings.stored(in: defaults, key: DisplayBrightnessService.Settings.storageKey)
        XCTAssertEqual(stored.levels, ["1-2-3": 0.4], "the edit must not save the older copy")
        XCTAssertEqual(stored.target, .main)
        XCTAssertFalse(stored.showIndicator)
    }

    func testMonitorVolumeFollowsAnImportAndAReset() {
        let store = temporaryDefaultsStore()
        let service = MonitorVolumeService(defaults: store.defaults)
        var imported = MonitorVolumeService.Settings()
        imported.keysEnabled = true
        store.defaults.set(try? JSONEncoder().encode(imported), forKey: MonitorVolumeService.Settings.storageKey)
        XCTAssertTrue(service.settings.keysEnabled, "the page shows the imported setting")

        SettingsTransfer.reset(store.defaults, domain: store.suiteName, policy: .app)
        XCTAssertFalse(service.settings.keysEnabled, "a reset turns the monitor volume keys off")
    }

    func testScreenGrabKeepsImportedShortcutsAfterTheNextEdit() {
        let service = ScreenGrabService(defaults: defaults)
        var imported = ScreenGrabService.Settings()
        imported.shortcuts = [.ruler: KeyCombo(keyCode: 15, modifiers: [.control, .option])]
        defaults.set(try? JSONEncoder().encode(imported), forKey: ScreenGrabService.Settings.storageKey)
        XCTAssertEqual(service.settings, imported)

        service.settings.colorFormat = .rgb
        let stored = ScreenGrabService.Settings.stored(in: defaults, key: ScreenGrabService.Settings.storageKey)
        XCTAssertEqual(stored.shortcuts, imported.shortcuts, "the edit must not save the older copy")
        XCTAssertEqual(stored.colorFormat, .rgb)
    }

    func testInternetControlKeepsImportedRulesAfterTheNextChange() throws {
        let model = InternetControlModel(defaults: defaults)
        let rule = AppNetworkRule(identity: AppNetworkIdentity(identifier: "com.example.updater", teamIdentifier: "TEAM123456"),
                                  name: "Updater", action: .deny)
        let imported = AppNetworkPolicy(rules: [rule])
        defaults.set(try JSONEncoder().encode(imported), forKey: "MacPocket.internetControl.policy")
        XCTAssertEqual(model.policy, imported)
        XCTAssertFalse(model.policyApplied, "the imported rules still have to be applied to the filter")

        model.setAction(.allow, for: rule.id)
        let stored = try AppNetworkPolicy.decode(try XCTUnwrap(defaults.data(forKey: "MacPocket.internetControl.policy")))
        XCTAssertEqual(stored.rules.map(\.identity), [rule.identity], "the change must not save the older rules")
        XCTAssertEqual(stored.rules.map(\.action), [.allow])
    }

    func testInternetControlDoesNotOverwriteStoredRulesItCannotRead() throws {
        let key = "MacPocket.internetControl.policy"
        let rule = AppNetworkRule(identity: AppNetworkIdentity(identifier: "com.example.updater", teamIdentifier: "TEAM123456"), name: "Updater")
        defaults.set(try JSONEncoder().encode(AppNetworkPolicy(rules: [rule])), forKey: key)
        let model = InternetControlModel(defaults: defaults)
        let unreadable = Data("not a policy".utf8)
        defaults.set(unreadable, forKey: key)
        XCTAssertEqual(model.policy.rules, [rule], "unreadable data does not empty the rules")

        model.setAction(.allow, for: rule.id)
        XCTAssertEqual(defaults.data(forKey: key), unreadable, "the stored data is kept until the person resets it")
        XCTAssertFalse(model.policyReadable)

        model.resetUnreadablePolicy()
        XCTAssertEqual(try AppNetworkPolicy.decode(try XCTUnwrap(defaults.data(forKey: key))), AppNetworkPolicy())
        XCTAssertTrue(model.policyReadable)
    }

    func testInternetControlReadsAgainWhenAnImportReplacesUnreadableRules() throws {
        let key = "MacPocket.internetControl.policy"
        defaults.set(Data("not a policy".utf8), forKey: key)
        let model = InternetControlModel(defaults: defaults)
        XCTAssertFalse(model.policyReadable)

        let rule = AppNetworkRule(identity: AppNetworkIdentity(identifier: "com.example.updater", teamIdentifier: "TEAM123456"), name: "Updater")
        defaults.set(try JSONEncoder().encode(AppNetworkPolicy(rules: [rule])), forKey: key)
        XCTAssertTrue(model.policyReadable, "valid imported rules end the unreadable state")
        XCTAssertNil(model.message)
        XCTAssertEqual(model.policy.rules, [rule])

        model.setAction(.allow, for: rule.id)
        XCTAssertEqual(try AppNetworkPolicy.decode(try XCTUnwrap(defaults.data(forKey: key))).rules.map(\.action), [.allow])

        defaults.set(Data("still not a policy".utf8), forKey: key)
        XCTAssertFalse(model.policyReadable, "unreadable data blocks edits again")
    }

    /// The filter runs outside the app with the rules it was last given; a reset only empties the list.
    func testInternetControlSaysTheFilterKeepsItsRulesAfterAReset() throws {
        let store = temporaryDefaultsStore(), key = "MacPocket.internetControl.policy"
        let rule = AppNetworkRule(identity: AppNetworkIdentity(identifier: "com.example.updater", teamIdentifier: "TEAM123456"),
                                  name: "Updater", action: .deny)
        let applied = try JSONEncoder().encode(AppNetworkPolicy(rules: [rule]))
        store.defaults.set(applied, forKey: key)
        let model = InternetControlModel(defaults: store.defaults)
        model.show(filterEnabled: true, rules: applied)
        XCTAssertFalse(model.filterKeepsOlderRules)

        SettingsTransfer.reset(store.defaults, domain: store.suiteName, policy: .app)
        XCTAssertEqual(model.policy.rules, [])
        XCTAssertTrue(model.filterKeepsOlderRules)
        let reopened = InternetControlModel(defaults: store.defaults)
        reopened.show(filterEnabled: true, rules: applied)
        XCTAssertTrue(reopened.filterKeepsOlderRules, "also when the page is opened later")
    }

    func testLANScannerFollowsAnImportAndAReset() {
        let store = temporaryDefaultsStore()
        store.defaults.set(true, forKey: "MacPocket.lan.watch")
        let model = LANScannerModel(defaults: store.defaults)
        XCTAssertTrue(model.watch)
        store.defaults.set(["10.0.20.0/24"], forKey: LANScannerModel.selectedKey)
        XCTAssertEqual(model.selected, ["10.0.20.0/24"], "the next choice must not save the older networks")

        SettingsTransfer.reset(store.defaults, domain: store.suiteName, policy: .app)
        XCTAssertFalse(model.watch, "a reset ends the new-device watch")
        XCTAssertEqual(model.selected, [])
        XCTAssertNil(store.defaults.object(forKey: "MacPocket.lan.watch"), "the default is not stored as a choice")
    }

    func testTheMusicLaunchGuardFollowsAReset() {
        let store = temporaryDefaultsStore()
        store.defaults.set(true, forKey: MusicLaunchGuardService.enabledKey)
        let service = MusicLaunchGuardService(defaults: store.defaults)
        XCTAssertTrue(service.enabled)
        SettingsTransfer.reset(store.defaults, domain: store.suiteName, policy: .app)
        XCTAssertFalse(service.enabled, "Music is no longer quit after a reset")
        XCTAssertNil(store.defaults.object(forKey: MusicLaunchGuardService.enabledKey))
    }

    func testMaintenanceKeepsTheImportedSelectionAfterTheNextEdit() throws {
        let model = MaintenanceModel(defaults: defaults)
        let ready = model.tasks.filter { $0.support == .ready }.map(\.id)
        let imported = Set(ready.prefix(2)), added = try XCTUnwrap(model.tasks.first { $0.id == ready.last })
        XCTAssertFalse(imported.contains(added.id))
        defaults.set(imported.map(\.rawValue), forKey: "MacPocket.maintenance.selection")
        XCTAssertEqual(model.selected, imported)
        model.toggle(added)
        XCTAssertEqual(Set(defaults.stringArray(forKey: "MacPocket.maintenance.selection") ?? []),
                       Set((imported.union([added.id])).map(\.rawValue)), "the edit must not save the older selection")
    }

    func testDiskCleanerKeepsTheImportedHiddenRowsAfterTheNextHide() {
        let page = SystemDataViewModel(defaults: defaults, store: SystemDataHistoryStore(url: temporaryFile("history.json")), summaryFile: nil)
        defaults.set(["pkg.homebrew"], forKey: SystemDataViewModel.hiddenKey)
        XCTAssertEqual(page.hiddenIDs, ["pkg.homebrew"])
        page.hide(SystemDataItem(id: "logs.user", group: .logs, title: "Logs", detail: "", safety: .safe, regeneration: .notNeededAgain,
                                 paths: [], sizeBytes: 1, action: .removeContents))
        XCTAssertEqual(Set(defaults.stringArray(forKey: SystemDataViewModel.hiddenKey) ?? []), ["pkg.homebrew", "logs.user"],
                       "hiding one more row must not bring the imported ones back")
    }

    func testLANScannerKeepsImportedRangesAfterTheNextChange() throws {
        let model = LANScannerModel(defaults: defaults)
        let kept = LANScannerModel.CustomRange(cidr: "10.0.30.0/24", name: "Lab")
        let removed = LANScannerModel.CustomRange(cidr: "10.0.20.0/24", name: "Office")
        defaults.set(try JSONEncoder().encode([removed, kept]), forKey: "MacPocket.lan.customRanges")
        XCTAssertEqual(model.custom, [removed, kept])

        let subnet = try XCTUnwrap(LANSubnet.parse(cidr: removed.cidr))
        model.removeRange(LANNetworkInfo(interface: "", address: "10.0.0.2", subnet: subnet, gateway: nil, name: removed.name, kind: .custom, isLocal: false))
        let stored = try JSONDecoder().decode([LANScannerModel.CustomRange].self, from: try XCTUnwrap(defaults.data(forKey: "MacPocket.lan.customRanges")))
        XCTAssertEqual(stored, [kept], "removing one range keeps the imported ones")
    }

    func testShelfFollowsAnImportAndAReset() throws {
        let store = temporaryDefaultsStore()
        let shelf = ShelfService(defaults: store.defaults)
        let shortcut = KeyCombo(keyCode: 2, modifiers: [.control, .shift])
        let imported: [String: Any] = ["MacPocket.shelf.shortcut": try JSONEncoder().encode(shortcut), "MacPocket.shelf.shakeToOpen": true]
        SettingsTransfer.apply(imported, to: store.defaults, domain: store.suiteName, policy: .app)
        XCTAssertEqual(shelf.shortcut, shortcut)
        XCTAssertTrue(shelf.shakeToOpen)

        SettingsTransfer.reset(store.defaults, domain: store.suiteName, policy: .app)
        XCTAssertEqual(shelf.shortcut, KeyCombo(keyCode: 1, modifiers: [.control, .option]))
        XCTAssertFalse(shelf.shakeToOpen)
    }

    func testCommandBarKeepsImportedPinsAndShortcutAfterTheNextPin() throws {
        let bar = CommandBarService(defaults: defaults)
        let shortcut = KeyCombo(keyCode: 2, modifiers: [.control, .shift])
        defaults.set(["tool:clipboard"], forKey: "MacPocket.commandBar.pinned")
        defaults.set(["tool:shelf"], forKey: "MacPocket.commandBar.recent")
        defaults.set(try JSONEncoder().encode(shortcut), forKey: "MacPocket.commandBar.shortcut")
        XCTAssertEqual(bar.shortcut, shortcut)
        XCTAssertEqual(bar.recent, ["tool:shelf"])

        bar.togglePin(CommandBarService.Entry(search: .init(id: "tool:awake", title: "Awake", kind: .tool), symbol: "cup.and.saucer", target: .tool("awake")))
        XCTAssertEqual(defaults.stringArray(forKey: "MacPocket.commandBar.pinned"), ["tool:awake", "tool:clipboard"],
                       "pinning one more row must not drop the imported pins")
    }

    func testBenchmarkKeepsTheImportedPlanAfterTheNextEdit() {
        let folder = temporaryFile("benchmark")
        let model = BenchmarkModel(store: BenchmarkHistoryStore(url: folder), stressStore: StressHistoryStore(url: folder), defaults: defaults)
        defaults.set(["cpu"], forKey: "MacPocket.benchmark.categories")
        defaults.set(false, forKey: "MacPocket.stress.cpu")
        defaults.set(true, forKey: "MacPocket.stress.gpu")
        XCTAssertEqual(model.selectedCategories.map(\.rawValue), ["cpu"])

        var plan = model.stressPlan
        plan.memory = true
        plan.durationSeconds = 60
        model.stressPlan = plan
        XCTAssertEqual(model.stressPlan, plan, "saving several values at once keeps all of them")
        XCTAssertEqual(defaults.object(forKey: "MacPocket.stress.cpu") as? Bool, false, "the edit must not save the older plan")
        XCTAssertEqual(defaults.object(forKey: "MacPocket.stress.gpu") as? Bool, true)
        XCTAssertEqual(defaults.double(forKey: "MacPocket.stress.duration"), 60)
    }

    func testLauncherKeepsImportedFavoritesAfterTheNextChange() throws {
        let store = LauncherStore(defaults: defaults)
        let imported = [LauncherItem(url: URL(fileURLWithPath: "/Applications/Safari.app"))]
        defaults.set(try JSONEncoder().encode(imported), forKey: "MacPocket.menubar.launcher")
        XCTAssertEqual(store.items, imported)

        let added = URL(fileURLWithPath: "/Applications/Notes.app")
        store.add([added])
        let stored = try JSONDecoder().decode([LauncherItem].self, from: try XCTUnwrap(defaults.data(forKey: "MacPocket.menubar.launcher")))
        XCTAssertEqual(stored.map(\.url), [imported[0].url, added], "the change must not save the older favorites")
    }

    func testLauncherKeepsUnreadableStoredFavoritesUntilTheNextChange() throws {
        let store = LauncherStore(defaults: defaults)
        let first = URL(fileURLWithPath: "/Applications/Safari.app")
        store.add([first])
        defaults.set(Data("not favorites".utf8), forKey: "MacPocket.menubar.launcher")
        XCTAssertEqual(store.items.map(\.url), [first], "unreadable data does not empty the list")
    }

    func testSystemDataPageFollowsAnImportAndKeepsItAfterTheNextEdit() throws {
        let page = SystemDataViewModel(defaults: defaults, store: SystemDataHistoryStore(url: temporaryFile("history.json")),
                                       summaryFile: nil)
        let imported = #"{"tab":"history","sort":"name","expandedGroups":["logs"]}"#
        defaults.set(Data(imported.utf8), forKey: SystemDataViewModel.uiStateKey)
        XCTAssertEqual(page.tab, .history)
        XCTAssertEqual(page.sort, .name)

        page.tab = .projects
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(defaults.data(forKey: SystemDataViewModel.uiStateKey))) as? [String: Any])
        XCTAssertEqual(object["tab"] as? String, "projects")
        XCTAssertEqual(object["sort"] as? String, "name", "the edit must not save the older sort")
    }

    func testSystemDataPageReturnsToItsStartingStateAfterAReset() {
        let store = temporaryDefaultsStore()
        let page = SystemDataViewModel(defaults: store.defaults, store: SystemDataHistoryStore(url: temporaryFile("history.json")), summaryFile: nil)
        page.tab = .history
        page.sort = .idle

        SettingsTransfer.reset(store.defaults, domain: store.suiteName, policy: .app)
        XCTAssertEqual(page.tab, .items)
        XCTAssertEqual(page.sort, .size)
    }

    private func temporaryFile(_ name: String) -> URL {
        let directory = FileManager.default.temporaryDirectory.appending(path: "settings-import-\(UUID().uuidString)", directoryHint: .isDirectory)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory.appending(path: name)
    }
}

/// Fails a test that reaches the pointer: no module is started, so nothing may be read or written.
@MainActor private final class UntouchedPointerAccess: PointerPropertyAccess {
    func pointerServices() -> [PointerService] { XCTFail("the pointer was read"); return [] }
    func value(forKey key: String, service: UInt64) -> Int? { XCTFail("the pointer was read"); return nil }
    func setValue(_ value: Int, forKey key: String, service: UInt64) -> Bool { XCTFail("the pointer was changed"); return false }
    func systemValue(forKey key: String) -> Int? { XCTFail("the pointer was read"); return nil }
}

/// Fails a test that registers a screenshot shortcut: the module is not started.
@MainActor private final class UntouchedHotKey: ScreenshotHotKeyRegistering {
    func register(_ combo: KeyCombo) -> Bool { XCTFail("a shortcut was registered"); return false }
    func unregister() {}
}

/// Never holds a session; the automation stays off in these tests, so it is not asked to start one.
private struct IdleSleepControllerStub: IdleSleepControlling {
    func status() async -> AwakeSession? { nil }
    func startIfIdle(sessionID: UUID, durationSeconds: Double, keepDisplayAwake: Bool) async throws -> AwakeSession? { nil }
    func stop(sessionID: UUID) async throws -> Bool { false }
}
