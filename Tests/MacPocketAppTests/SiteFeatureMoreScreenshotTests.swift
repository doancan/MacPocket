import MacPocketTestSupport
import MacPocketUI
import SwiftUI
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore
@testable import MacPocketProcesses

/// More feature crops for the public site, drawn like `SiteFeatureScreenshotTests` (made-up data, one language per
/// run, `<feature>-<language>-<light|dark>.png`). Opt-in (`MACPOCKET_RENDER_DIR`).

// MARK: - Sistem İzleme › Görev Yöneticisi

@MainActor
final class SiteProcessesShotTests: SiteFeatureShotCase {
    /// The table shows a share of the whole Mac; these figures are per core, so scale them to read like a busy machine.
    private static let coreScale = 8.0

    private func process(_ pid: Int32, _ name: String, _ path: String, cpu: Double, megabytes: UInt64, threads: Int32) -> ProcessEntry {
        let identity = ProcessIdentity(pid: pid, startSeconds: 1_799_000_000 + UInt64(pid), startMicroseconds: 0, effectiveUserID: getuid(),
                                       realUserID: getuid(), executablePath: path)
        return ProcessEntry(pid: pid, name: name, user: "user", state: "running", cpuPercent: cpu * Self.coreScale, cpuSampleAvailable: true,
                            residentBytes: megabytes * 1_048_576, memorySampleAvailable: true, threadCount: threads, parentPID: 1,
                            command: path, identity: identity, canTerminate: true)
    }

    /// One finding of the forgotten-process guard: a build an AI coding agent started in a terminal tab nobody has typed in.
    private func serviceWithOneFinding() async -> ForgottenGuardService {
        let world = ForgottenFakeWorld()
        let clock = ForgottenFakeClock()
        clock.now = Date()
        let now = UInt64(clock.now.timeIntervalSince1970)
        world.add(1, parent: 0, path: "/sbin/launchd", uid: 0)
        world.add(400, parent: 1, path: "/Applications/Ghostty.app/Contents/MacOS/ghostty")
        world.add(402, parent: 400, path: "/bin/zsh")
        world.add(410, parent: 402, path: "/opt/homebrew/bin/claude", cpu: 2)
        world.add(411, parent: 410, path: "/bin/zsh")
        world.add(412, parent: 411, path: "/usr/bin/swift-build", cpu: 12, start: now - 2_400)
        for pid: Int32 in 413...420 { world.add(pid, parent: 412, path: "/usr/bin/swift-frontend", cpu: 45, start: now - 600) }
        let sampler = ForgottenFakeSampler(world: world, clock: clock)
        sampler.apps = [400: "Ghostty"]
        sampler.terminals = [402: 3, 410: 3]
        sampler.terminalInput = [3: clock.now - 2 * 3_600]
        let defaults = temporaryDefaults()
        var settings = ForgottenGuardSettings()
        settings.sustainedMinutes = 5
        settings.save(to: defaults)
        let service = ForgottenGuardService(sampler: sampler, notifier: ForgottenFakeNotifier(), defaults: defaults, interval: 60,
                                            now: { clock.now }, showInMainWindow: {})
        for _ in 0..<5 {
            await service.tick()
            clock.advance(60)
        }
        return service
    }

    func testTaskManager() async throws {
        let notes = "/System/Applications/Notes.app/Contents/MacOS/Notes"
        let mail = "/System/Applications/Mail.app/Contents/MacOS/Mail"
        let music = "/System/Applications/Music.app/Contents/MacOS/Music"
        let calendar = "/System/Applications/Calendar.app/Contents/MacOS/Calendar"
        let processes = [
            process(310, "Mail", mail, cpu: 9.4, megabytes: 480, threads: 38),
            process(311, "Mail Networking", "/System/Applications/Mail.app/Contents/XPCServices/MailNetworking.xpc/Contents/MacOS/MailNetworking",
                    cpu: 6.1, megabytes: 190, threads: 14),
            process(312, "Mail Content", "/System/Applications/Mail.app/Contents/XPCServices/MailContent.xpc/Contents/MacOS/MailContent",
                    cpu: 3.2, megabytes: 260, threads: 12),
            process(320, "Music", music, cpu: 12.8, megabytes: 640, threads: 46),
            process(321, "Music Artwork", "/System/Applications/Music.app/Contents/XPCServices/Artwork.xpc/Contents/MacOS/Artwork",
                    cpu: 1.4, megabytes: 120, threads: 8),
            process(330, "Notes", notes, cpu: 2.2, megabytes: 310, threads: 22),
            process(331, "Notes Widget", "/System/Applications/Notes.app/Contents/XPCServices/Widget.xpc/Contents/MacOS/Widget",
                    cpu: 0.4, megabytes: 74, threads: 6),
            process(340, "Calendar", calendar, cpu: 0.8, megabytes: 220, threads: 15),
            process(100, "WindowServer", "/System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer", cpu: 14.6, megabytes: 520,
                    threads: 11),
            process(120, "swift-frontend", "/usr/bin/swift-frontend", cpu: 88.5, megabytes: 1_480, threads: 9),
            process(121, "swift-frontend", "/usr/bin/swift-frontend", cpu: 71.2, megabytes: 1_120, threads: 9),
            process(130, "mds_stores", "/System/Library/Frameworks/CoreServices.framework/Frameworks/Metadata.framework/Support/mds_stores",
                    cpu: 4.7, megabytes: 410, threads: 7),
            process(140, "bluetoothd", "/usr/sbin/bluetoothd", cpu: 0.3, megabytes: 18, threads: 4),
            process(150, "cfprefsd", "/usr/sbin/cfprefsd", cpu: 0.1, megabytes: 9, threads: 3),
        ]
        let model = PocketModel(startMonitoring: false, readSystemSnapshot: { SiteScreenshotTests.snapshot(step: 0) },
                                readProcessSnapshot: {
                                    ProcessSnapshot(capturedAt: Date(), processes: processes, listedProcessCount: processes.count, unreadableProcessCount: 0)
                                }, readSleepHolders: { [] },
                                historyStore: PowerHistoryStore(url: FileManager.default.temporaryDirectory.appendingPathComponent("site-shots-\(UUID().uuidString).json")))
        model.suppressResourceAlerts = true
        await model.refresh(includeProcesses: true)
        model.appPIDs = [310, 320, 330, 340]
        XCTAssertEqual(model.processes.count, processes.count)
        let service = await serviceWithOneFinding()
        XCTAssertEqual(service.findings.count, 1)
        let state = ProcessListState()
        try page("monitor-processes", page: .performance, height: 640) {
            VStack(alignment: .leading, spacing: PocketSpacing.l) {
                PocketPageHeading(title: "Sistem İzleme", subtitle: "İşlemci, GPU, bellek, süreçler ve termal durumun canlı ölçümü.",
                                  icon: PocketPage.performance.icon)
                    .pocketPageSections(PerformanceTab.allCases.map { GlassTab(id: $0, title: $0.localizedTitle, symbol: $0.symbol) },
                                        selection: .constant(PerformanceTab.processes), label: "Bölüm")
                ForgottenFindingsSection(service: service)
                ProcessesView(model: model, state: state, focusSearch: .constant(false),
                              forgottenGuard: PocketModuleRuntime.shared.available.contains(.forgottenProcesses) ? .shared : nil,
                              finishWatcher: .shared)
            }
            .pocketPage()
        }
    }
}

// MARK: - Güç Merkezi

@MainActor
final class SitePowerShotTests: SiteFeatureShotCase {
    /// The Keep Awake card with a session running for an hour, as Güç Merkezi draws it.
    func testKeepAwake() async throws {
        for key in [PocketModel.awakeDisplayKey, PocketModel.awakeLastDurationKey] {
            let saved = UserDefaults.standard.object(forKey: key)
            addTeardownBlock {
                if let saved { UserDefaults.standard.set(saved, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
            }
        }
        let model = PocketModel(sleepController: RecordingSleepController(), startMonitoring: false)
        _ = await model.startAwake(duration: 3_600, display: true)
        XCTAssertEqual(model.awakeSession?.active, true)
        try shoot("power-keep-awake", width: 560, tint: PocketPage.power.tint) { PowerKeepAwakeCard(model: model) }
        await model.stopAwake()
    }
}

// MARK: - İstatistik Çubuğu

@MainActor
final class SiteStatsBarEditorShotTests: SiteFeatureShotCase {
    /// The page with the CPU module's options open: preview, module list and the module editor.
    func testModuleEditor() async throws {
        let store = MenuBarSettingsStore.shared
        let saved = store.preferences
        addTeardownBlock { @MainActor in store.preferences = saved }
        let modules: [MenuBarModule] = [.cpu, .memory, .network, .disk, .power]
        store.preferences = MenuBarPreferences(layout: .separate, order: modules, enabled: Set(modules), ownItems: Set(modules))
        let model = await fakeModel()
        model.navigation.menuBarModule = .cpu
        let history = MenuBarHistory.shared
        for step in 0..<60 { history.record(SiteScreenshotTests.snapshot(step: step)) }
        try page("stats-bar-editor", page: .menuBar, width: 1_100, height: 1_100) { MenuBarStudioView(model: model) }
    }
}

// MARK: - Uygulamalar › Güncellemeler

@MainActor
final class SiteUpdaterShotTests: SiteFeatureShotCase {
    private func fakeApplication(_ name: String, bundleID: String, version: String, symbol: String, color: NSColor) throws -> InstalledApplication {
        let bundle = FileManager.default.temporaryDirectory.appending(path: "site-updates-\(UUID().uuidString)/\(name).app", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: bundle.appending(path: "Contents/MacOS"), withIntermediateDirectories: true)
        try (["CFBundleIdentifier": bundleID, "CFBundleName": name, "CFBundlePackageType": "APPL", "CFBundleExecutable": "app"] as NSDictionary)
            .write(to: bundle.appending(path: "Contents/Info.plist"))
        try Data().write(to: bundle.appending(path: "Contents/MacOS/app"))
        addTeardownBlock { try? FileManager.default.removeItem(at: bundle.deletingLastPathComponent()) }
        NSWorkspace.shared.setIcon(appIcon(symbol, color), forFile: bundle.path)
        return InstalledApplication(url: bundle, name: name, bundleID: bundleID, version: version, build: "1", channel: .unknown,
                                    identity: try FileIdentity.read(bundle), sipProtected: false)
    }

    func testUpdaterList() async throws {
        let apps = [
            try fakeApplication("Pixel Editor", bundleID: "com.example.PixelEditor", version: "4.2.1", symbol: "paintbrush.pointed.fill", color: .systemPink),
            try fakeApplication("Sound Lab", bundleID: "com.example.SoundLab", version: "2.9.0", symbol: "waveform", color: .systemIndigo),
            try fakeApplication("Note Garden", bundleID: "com.example.NoteGarden", version: "1.14", symbol: "leaf.fill", color: .systemGreen),
            try fakeApplication("Port Scout", bundleID: "com.example.PortScout", version: "0.8.3", symbol: "network", color: .systemOrange),
        ]
        func cask(_ token: String, _ name: String, _ app: String, from: String, to: String, pinned: Bool = false) -> HomebrewCask {
            HomebrewCask(token: token, name: name, installedVersion: from, currentVersion: to, applicationNames: ["\(app).app"], outdated: true, pinned: pinned)
        }
        let updates = [
            cask("pixel-editor", "Pixel Editor", "Pixel Editor", from: "4.2.1", to: "4.3.0"),
            cask("sound-lab", "Sound Lab", "Sound Lab", from: "2.9.0", to: "3.0.2"),
            cask("note-garden", "Note Garden", "Note Garden", from: "1.14", to: "1.15.1", pinned: true),
            cask("port-scout", "Port Scout", "Port Scout", from: "0.8.3", to: "0.9.0"),
        ]
        let model = ApplicationWorkspaceModel()
        model.applications = apps
        model.casks = updates
        model.updates = updates
        model.updatesCheckedAt = Date(timeIntervalSince1970: 1_800_000_000)
        model.loaded = true
        model.installerState = .loaded
        model.section = .updates
        XCTAssertEqual(model.availableUpdateCount, 4)
        try page("applications-updates", page: .applications, width: 1_000, height: 820) { ApplicationsView(model: model) }
    }
}

// MARK: - Alan Haritası › Kopyalar

@MainActor
final class SiteDuplicatesShotTests: SiteFeatureShotCase {
    func testDuplicates() async throws {
        let root = URL(fileURLWithPath: "/Users/Shared/Archive", isDirectory: true)
        try XCTSkipIf(FileManager.default.fileExists(atPath: root.path), "\(root.path) exists; not touching it")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let canonical = try canonicalFileURL(root)
        // Same byte value, same size: the files that share one are copies of each other.
        let files: [(String, Double, UInt8)] = [
            ("Videos/holiday-clip.mov", 96, 1), ("Videos/holiday-clip copy.mov", 96, 1), ("Downloads/holiday-clip.mov", 96, 1),
            ("Photos/2025/archive.zip", 56, 7), ("Downloads/archive.zip", 56, 7),
            ("Music/album.flac", 40, 11), ("Music/Backup/album.flac", 40, 11),
            ("Projects/atlas/build/atlas.app", 72, 3), ("Projects/api-server/data.db", 24, 5), ("Videos/interview.mov", 64, 2),
            ("Photos/2026/trip.heic", 32, 6), ("Downloads/installer.dmg", 52, 9),
        ]
        for (path, megabytes, byte) in files {
            let url = canonical.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: byte, count: Int(megabytes * 1_048_576)).write(to: url)
        }
        let model = AreaMapModel(defaults: temporaryDefaults())
        model.scan(canonical)
        await model.waitUntilIdle()
        model.mode = .duplicates
        model.findDuplicates()
        await model.waitUntilIdle()
        XCTAssertEqual(model.duplicateGroups.count, 3)
        try page("space-map-duplicates", page: .diskManager, height: 760) {
            VStack(alignment: .leading, spacing: PocketSpacing.l) {
                PocketPageHeading(title: "\(PocketPage.diskManager.localizedTitle)", subtitle: DiskManagerTab.lens.subtitle,
                                  icon: PocketPage.diskManager.icon) { AreaMapHeadingActions(model: model) }
                    .pocketPageSections(DiskManagerTab.allCases.map { GlassTab(id: $0, title: $0.localizedTitle, symbol: $0.symbol) },
                                        selection: .constant(DiskManagerTab.lens), label: "Bölüm")
                AreaMapView(model: model)
            }
            .pocketPage()
        }
    }
}
