import AppKit
import CoreAudio
import MacPocketTestSupport
import MacPocketUI
import SwiftUI
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore
@testable import MacPocketMenuBarOrganizer

/// Feature crops of the tool pages for the public site (see `SiteFeatureShotCase`): made-up data, nothing read from
/// or changed on this Mac. Opt-in (`MACPOCKET_RENDER_DIR`).

// MARK: - Başlangıç Öğeleri

@MainActor
final class SiteStartupItemsShotTests: SiteFeatureShotCase {
    func testStartupItems() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("site-startup-" + UUID().uuidString)
        let agents = home.appendingPathComponent("Library/LaunchAgents")
        try FileManager.default.createDirectory(at: agents, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        func agent(_ name: String) throws -> URL {
            let url = agents.appendingPathComponent(name)
            try Data("<plist/>".utf8).write(to: url)
            return url
        }
        func item(_ label: String, _ url: URL, scope: StartupScope, kind: StartupClass, program: String?, owner: StartupOwner? = nil,
                  runsAtLoad: Bool = false, keepsAlive: Bool = false, state: StartupState = .enabled, leftover: Bool = false) -> StartupItem {
            StartupItem(label: label, plistURL: url, scope: scope, kind: kind, program: program, script: nil, owner: owner,
                        runsAtLoad: runsAtLoad, keepsAlive: keepsAlive, state: state, isLeftover: leftover)
        }
        let notes = StartupOwner(name: "Notes", bundleURL: URL(fileURLWithPath: "/System/Applications/Notes.app"))
        let music = StartupOwner(name: "Music", bundleURL: URL(fileURLWithPath: "/System/Applications/Music.app"))
        let items = [
            item("com.example.sync-helper", try agent("com.example.sync-helper.plist"), scope: .userAgent, kind: .direct,
                 program: "/Applications/Sync Helper.app/Contents/MacOS/sync", runsAtLoad: true),
            item("com.example.updater.wake", try agent("com.example.updater.wake.plist"), scope: .userAgent, kind: .direct,
                 program: "/Applications/Pixel Editor.app/Contents/MacOS/updater", state: .disabled),
            item("com.example.old-sync", try agent("com.example.old-sync.plist"), scope: .userAgent, kind: .direct,
                 program: "/Applications/Old Sync.app/Contents/MacOS/sync", runsAtLoad: true, leftover: true),
            item("com.example.notes.helper", URL(fileURLWithPath: "/System/Applications/Notes.app/Contents/Library/LoginItems/NotesHelper.app"),
                 scope: .appLoginItem, kind: .appManaged, program: "/System/Applications/Notes.app/Contents/MacOS/NotesHelper", owner: notes, runsAtLoad: true),
            item("com.example.music.daemon", URL(fileURLWithPath: "/System/Applications/Music.app/Contents/Library/LaunchDaemons/daemon.plist"),
                 scope: .appDaemon, kind: .appManaged, program: "/System/Applications/Music.app/Contents/MacOS/daemon", owner: music, keepsAlive: true,
                 state: .notLoaded),
            item("org.example.vpn.agent", URL(fileURLWithPath: "/Library/LaunchDaemons/org.example.vpn.agent.plist"), scope: .globalDaemon,
                 kind: .systemManaged, program: "/usr/local/sbin/vpnagent", runsAtLoad: true, keepsAlive: true, leftover: true),
        ]
        let snapshot = StartupItems.Snapshot(items: items, unreadable: [], stateKnown: true)
        let actions = StartupItemActions(home: home, uid: 501, execute: { _, _, _ in .init(status: 0, output: "", errorOutput: "") }, trash: { _ in [] })
        let model = StartupItemsModel(snapshot: snapshot, actions: actions, loader: { snapshot })
        try page("startup-items", page: .tools, width: 1_000, height: 900) { StartupItemsView(model: model) }
    }
}

// MARK: - Menü Çubuğu Düzenleyici

@MainActor
final class SiteMenuBarOrganizerShotTests: SiteFeatureShotCase {
    func testOrganizer() async throws {
        let own = "app.macpocket.SiteShots"
        let apps: [(String, String, String)] = [
            ("org.example.Notes", "Note Garden", "/System/Applications/Notes.app"),
            ("org.example.Music", "Sound Lab", "/System/Applications/Music.app"),
            ("org.example.Weather", "Sky Watch", "/System/Applications/Weather.app"),
            ("org.example.Clock", "World Clock", "/System/Applications/Clock.app"),
            ("com.apple.controlcenter", "Control Center", "/System/Library/CoreServices/ControlCenter.app"),
        ]
        let running = apps.enumerated().map {
            MenuBarRunningApplication(pid: Int32(2_000 + $0.offset), name: $0.element.1, url: URL(fileURLWithPath: $0.element.2), launchedAt: nil, bundleID: $0.element.0)
        }
        let scanned: [ManagedMenuBarItem] = running.enumerated().map { index, app in
            ManagedMenuBarItem(id: "\(app.pid)-0", application: app.name, bundleID: app.bundleID, processID: app.pid, launchedAt: nil,
                               title: app.name, applicationURL: app.url, element: AXUIElementCreateApplication(getpid()),
                               frame: CGRect(x: 800 + CGFloat(index) * 34, y: 0, width: 30, height: 24))
        }
        var environment = MenuBarOrganizerEnvironment.live(host: .app)
        environment.visibility = InertMenuBarVisibility()
        environment.ownBundleID = own
        environment.runningApplications = { running }
        environment.runningBundleIDs = { Set(running.map(\.bundleID)) }
        environment.stillRunning = { _ in true }
        environment.schedule = { _, _ in InertMenuBarWork() }
        environment.host.makeHotKey = { _ in InertMenuBarHotKey() }
        environment.accessibilityTrusted = { true }
        environment.scanItems = { _ in MenuBarItemScan(items: scanned) }
        environment.mover = MenuBarItemMover(poster: InertMenuBarEventPoster()) { _ in }
        let defaults = temporaryDefaults()
        defaults.set(true, forKey: MenuBarOrganizerService.enabledKey)
        var settings = MenuBarOrganizerSettings()
        settings.showsControl = false
        settings.setGroup(.hidden, for: "org.example.Music", ownBundleID: own)
        settings.setGroup(.alwaysHidden, for: "org.example.Weather", ownBundleID: own)
        settings.collapsed = true
        settings.save(to: defaults)
        let service = MenuBarOrganizerService(defaults: defaults, autosavePrefix: "MacPocket.SiteShots." + UUID().uuidString, environment: environment)
        service.start()
        await service.refresh()
        addTeardownBlock { @MainActor in service.stopForModule() }
        try page("menu-bar-organizer", page: .menuBar, width: 1_000, height: 900) { MenuBarOrganizerView(service: service) }
    }
}

// MARK: - Bluetooth pilleri

@MainActor
final class SiteBluetoothShotTests: SiteFeatureShotCase {
    func testBatteriesPanel() throws {
        let service = BluetoothBatteryService.shared
        let savedSettings = service.settings
        addTeardownBlock { @MainActor in
            service.settings = savedSettings
            service.showForRendering([], logitechNeedsPermission: false, updatedAt: nil)
        }
        let devices = [
            BluetoothBatteryDevice(address: "A1", name: "Studio Earbuds", kind: .headphones, levels: .init(left: 82, right: 31, batteryCase: 12)),
            BluetoothBatteryDevice(address: "T1", name: "Trackpad", kind: .trackpad, levels: .init(main: 14)),
            BluetoothBatteryDevice(address: "M1", name: "Wireless Mouse", kind: .mouse, levels: .init(main: 57), charging: true),
            BluetoothBatteryDevice(address: "K1", name: "Keyboard", kind: .keyboard, levels: .init(main: 73)),
        ]
        service.showForRendering(devices, logitechNeedsPermission: false, updatedAt: Date(timeIntervalSince1970: 1_800_000_000))
        service.settings = BluetoothBatterySettings()
        let model = PocketModel(sleepController: RecordingSleepController(), startMonitoring: false)
        try shoot("bluetooth-batteries", width: 368, height: 340, tint: PocketPage.menuBar.tint, inset: 0) {
            PocketMenuBarView(model: model, history: MenuBarHistory.shared, content: .module(.bluetooth))
        }
    }
}

// MARK: - Ses Mikseri

private final class StubMixerPath: MixerAudioPath, Sendable {
    let gain: AudioRenderGain
    var needsRebuild: Bool { false }
    var progress: (capture: UInt64, output: UInt64)? { (1, 1) }
    init(_ gain: AudioRenderGain) { self.gain = gain }
    func invalidate() {}
}

@MainActor
final class SiteVolumeMixerShotTests: SiteFeatureShotCase {
    func testMixer() async throws {
        func device(_ object: AudioObjectID, _ uid: String, _ name: String, _ kind: AudioOutputDevice.Kind) -> MixerDeviceState {
            MixerDeviceState(device: AudioOutputDevice(objectID: object, uid: uid, name: name, kind: kind), sampleRate: 48_000, channels: 2, formats: [])
        }
        let speakers = device(10, "site.speakers", "Studio Speakers", .builtIn)
        let headset = device(20, "site.headset", "Headphones", .bluetooth)
        // Real bundle IDs only for their icons; the names and numbers are made up.
        let apps = [
            AudioApp(bundleID: "com.apple.Music", name: "Sound Lab", processes: [.init(object: 100, pid: 9_001)], launchTime: 1, playing: true, sourceDevices: [10]),
            AudioApp(bundleID: "com.apple.podcasts", name: "Podcast Player", processes: [.init(object: 101, pid: 9_002)], launchTime: 2, playing: true, sourceDevices: [10]),
            AudioApp(bundleID: "com.apple.FaceTime", name: "Video Call", processes: [.init(object: 102, pid: 9_003)], launchTime: 3, playing: true, sourceDevices: [10]),
            AudioApp(bundleID: "com.apple.QuickTimePlayerX", name: "Media Viewer", processes: [.init(object: 103, pid: 9_004)], launchTime: 4, playing: false, sourceDevices: []),
        ]
        let inventory = MixerInventory(apps: apps, devices: [speakers, headset], defaultUID: speakers.device.uid)
        let defaults = temporaryDefaults()
        var settings = VolumeMixerSettings()
        settings.entries["com.apple.Music"] = .init(volume: 0.65)
        settings.entries["com.apple.podcasts"] = .init(volume: 1.3, outputUID: headset.device.uid, outputName: headset.device.name)
        settings.entries["com.apple.FaceTime"] = .init(volume: 1, muted: true)
        settings.save(to: defaults)
        let service = VolumeMixerService(defaults: defaults, observesHardware: false, readInventory: { _ in inventory },
                                         buildPath: { _, gain, _ in StubMixerPath(gain) })
        service.start()
        addTeardownBlock { @MainActor in service.stopForModule() }
        for _ in 0..<200 where service.apps.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(service.apps.count, 4)
        try page("volume-mixer", page: .tools, width: 900, height: 760) { VolumeMixerView(service: service, showsMonitor: false) }
    }
}

// MARK: - Araçlar

@MainActor
final class SiteToolsHubShotTests: SiteFeatureShotCase {
    func testToolsHub() async throws {
        let favorites = "MacPocket.tools.favorites"
        let saved = UserDefaults.standard.object(forKey: favorites)
        addTeardownBlock {
            if let saved { UserDefaults.standard.set(saved, forKey: favorites) } else { UserDefaults.standard.removeObject(forKey: favorites) }
        }
        UserDefaults.standard.removeObject(forKey: favorites)
        let model = await fakeModel()
        try page("tools-hub", page: .tools, width: 1_100, height: 900) { ToolsHubView(model: model) }
    }
}

@MainActor
final class SiteEverydayToolsShotTests: SiteFeatureShotCase {
    /// Gündelik Araçlar with the JSON formatter run over a made-up document; the workspace keeps nothing in the user's defaults.
    func testJSONFormatter() async throws {
        let workspace = PracticalWorkspace(defaults: nil)
        workspace.selected = .json
        var draft = workspace.draft(for: .json)
        draft.input = #"{"name":"sample-project","version":"1.4.2","stable":true,"targets":["macos","ios"],"owner":{"team":"tools","contact":"team@example.com"}}"#
        workspace.update(draft, for: .json)
        workspace.run(.json)
        for _ in 0..<200 where workspace.results[.json] == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNotNil(workspace.results[.json])
        try page("everyday-tools", page: .tools, width: 1_100, height: 760) { PracticalToolsView(workspace: workspace) }
    }
}

// MARK: - Hava durumu

@MainActor private final class NoWeatherKeys: WeatherCredentialStoring {
    func contains(_ source: WeatherSource) -> Bool { false }
    func read(_ source: WeatherSource) throws -> String? { nil }
    func save(_ value: String?, for source: WeatherSource) throws {}
}

@MainActor
final class SiteWeatherShotTests: SiteFeatureShotCase {
    func testWeatherPanel() async throws {
        let location = WeatherLocation(name: "Sample City", latitude: 41.0, longitude: 29.0, timeZone: "UTC")
        let start = Date(timeIntervalSince1970: 1_800_000_000 - 1_800_000_000.truncatingRemainder(dividingBy: 3_600))
        let icons: [WeatherIcon] = [.init(icon: "clear-day", name: "Clear"), .init(icon: "partly-cloudy-day", name: "Partly cloudy"),
                                    .init(icon: "cloudy", name: "Cloudy"), .init(icon: "rain", name: "Rain")]
        let hours = (0..<24).map { hour -> WeatherHour in
            var item = WeatherHour(night: nil, time: start.timeIntervalSince1970 + Double(hour) * 3_600,
                                   temperature: 14 + 6 * sin(Double(hour - 4) / 24 * 2 * .pi), icon: icons[(hour / 4) % icons.count])
            item.precipitationProbability = hour > 14 && hour < 20 ? 60 : 10
            item.humidity = 58
            item.windSpeed = 4
            return item
        }
        let days = (0..<7).map { day in
            WeatherDay(start: start.timeIntervalSince1970 + Double(day) * 86_400, end: nil, low: 9 + Double(day % 3), high: 18 + Double(day % 4), icon: icons[day % icons.count])
        }
        let snapshot = WeatherSnapshot(location: location,
                                       current: WeatherConditions(temperature: 17, apparent: 16, humidity: 58, pressure: 1_016, windSpeed: 4,
                                                                  conditions: icons[1].localizedDescription ?? "Partly cloudy", icon: icons[1]),
                                       hourly: hours, forecast: days, attributions: [], fetchedAt: start, serverTimeZone: "UTC")
        let service = WeatherService(defaults: temporaryDefaults(), credentials: NoWeatherKeys(), now: { start }, client: { _, _, _, _ in snapshot })
        // The same images whatever region the machine drawing them is set to.
        service.unitChoice = .metric
        service.select(location)
        service.setEnabled(true)
        for _ in 0..<200 where service.snapshot == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNotNil(service.snapshot)
        addTeardownBlock { @MainActor in service.setEnabled(false) }
        try shoot("weather-panel", width: 368, height: 600, tint: PocketPage.menuBar.tint, inset: 0) { WeatherDetail(service: service).padding(12) }
    }
}

// MARK: - Ağ Hız Testi

@MainActor
final class SiteSpeedTestShotTests: SiteFeatureShotCase {
    func testSpeedTest() throws {
        let defaults = UserDefaults.standard
        let saved = defaults.data(forKey: SpeedTestHistory.storageKey)
        addTeardownBlock {
            if let saved { defaults.set(saved, forKey: SpeedTestHistory.storageKey) } else { defaults.removeObject(forKey: SpeedTestHistory.storageKey) }
        }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let figures: [(down: Double, up: Double, rpm: Double, rtt: Double)] = [(412, 38, 1_240, 14), (395, 36, 980, 16), (428, 41, 1_410, 13), (301, 33, 760, 19)]
        let results = figures.enumerated().map { index, value in
            SpeedTestResult(date: now.addingTimeInterval(-Double(index) * 86_400 * 2), downloadBitsPerSecond: value.down * 1_000_000,
                            uploadBitsPerSecond: value.up * 1_000_000, responsivenessRPM: value.rpm, baseRTTMilliseconds: value.rtt,
                            interface: "en0", endpoint: "speedtest.example.net", transferredBytes: 640_000_000, mode: .parallel)
        }
        SpeedTestHistory(results: results).save(to: defaults)
        XCTAssertEqual(SpeedTestModel.shared.history.results.count, results.count, "the shared model reads the seeded history on first use")
        try page("speed-test", page: .network, width: 1_000, height: 760) { SpeedTestView() }
    }
}

// MARK: - Disk Temizleyici › Otomasyon

@MainActor
final class SiteCleanerAutomationShotTests: SiteFeatureShotCase {
    func testAutomationTab() async throws {
        let gigabyte: Int64 = 1_000_000_000
        let defaults = UserDefaults.standard
        let savedSettings = defaults.data(forKey: SystemDataAutomationSettings.key)
        addTeardownBlock {
            if let savedSettings { defaults.set(savedSettings, forKey: SystemDataAutomationSettings.key) } else { defaults.removeObject(forKey: SystemDataAutomationSettings.key) }
        }
        var automation = SystemDataAutomationSettings()
        automation.dailyScan = true
        automation.lowSpaceAlert = true
        automation.growthAlert = true
        automation.weeklySummary = true
        automation.save(to: defaults)
        let root = FileManager.default.temporaryDirectory.appending(path: "site-automation-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let probes = Dictionary(uniqueKeysWithValues: SystemDataCatalog.probes().map { ($0.id, $0) })
        let sizes: [(String, Double)] = [("xcode.caches", 6.8), ("pkg.npm", 4.3), ("pkg.pnpm", 9.6), ("log.user", 1.2), ("app.browsers", 3.7)]
        let items: [SystemDataItem] = try sizes.map { id, gigabytes in
            let probe = try XCTUnwrap(probes[id], id)
            let folder = root.appending(path: id, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return SystemDataItem(id: probe.id, group: probe.group, title: probe.title, detail: probe.detail, safety: probe.safety,
                                  regeneration: probe.regeneration, paths: [folder.path], sizeBytes: Int64(gigabytes * Double(gigabyte)),
                                  lastActivity: nil, action: probe.action, warning: probe.warning, busyBundleIDs: [])
        }
        let store = SystemDataHistoryStore(url: root.appending(path: "history.json"))
        try await store.saveLastReport(SystemDataReport(scannedAt: Date(), items: items, totalBytes: 994 * gigabyte, freeBytes: 428 * gigabyte,
                                                        purgeableBytes: 22 * gigabyte, complete: true))
        let environment = SystemDataEnvironment(home: root, systemRoot: root.appending(path: "system"), temporaryDirectory: root,
                                                toolSearchPaths: [], run: { _, _ in nil }, capacity: { nil })
        let model = SystemDataViewModel(defaults: temporaryDefaults(), store: store, environment: environment,
                                        remover: SystemDataRemover(runCommand: { _, _ in (1, "unused") }),
                                        archiver: SystemDataArchiver(manifest: root.appending(path: "archives.json")),
                                        summaryFile: nil, authenticate: { _ in .approved })
        await model.restoreLastReport()
        model.tab = .automation
        try page("disk-cleaner-automation", page: .diskManager, height: 780) {
            VStack(alignment: .leading, spacing: PocketSpacing.l) {
                PocketPageHeading(title: "\(PocketPage.diskManager.localizedTitle)", subtitle: DiskManagerTab.systemData.subtitle,
                                  icon: PocketPage.diskManager.icon) { SystemDataHeadingActions(model: model) }
                    .pocketPageSections(DiskManagerTab.allCases.map { GlassTab(id: $0, title: $0.localizedTitle, symbol: $0.symbol) },
                                        selection: .constant(DiskManagerTab.systemData), label: "Bölüm")
                SystemDataView(model: model)
            }
            .pocketPage()
        }
    }
}
