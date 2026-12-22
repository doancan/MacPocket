import AppKit
import SwiftUI
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore
@testable import MacPocketMenuBarOrganizer
import MacPocketTestSupport

/// Images of the organizer page, its settings and the compact list with made-up items, for review. Opt-in
/// (`MACPOCKET_RENDER_DIR`); nothing touches the real menu bar.
@MainActor final class MenuBarOrganizerRenderTests: XCTestCase {
    private let own = "app.macpocket.Tests"

    private func organizer(trusted: Bool = true, items: Bool = true, unanswered: Set<pid_t> = []) async -> MenuBarOrganizerService {
        let apps: [(String, String, String)] = [
            ("org.example.Notes", "Notlar Pro", "/System/Applications/Notes.app"),
            ("org.example.Music", "Müzik Kontrol", "/System/Applications/Music.app"),
            ("org.example.Weather", "Hava Durumu", "/System/Applications/Weather.app"),
            ("org.example.Clock", "Dünya Saati", "/System/Applications/Clock.app"),
            ("com.apple.controlcenter", "Denetim Merkezi", "/System/Library/CoreServices/ControlCenter.app"),
        ]
        let running = apps.enumerated().map {
            MenuBarRunningApplication(pid: Int32(2_000 + $0.offset), name: $0.element.1, url: URL(fileURLWithPath: $0.element.2), launchedAt: nil, bundleID: $0.element.0)
        }
        let scanned: [ManagedMenuBarItem] = items ? running.enumerated().flatMap { index, app -> [ManagedMenuBarItem] in
            let count = index == 1 ? 2 : 1
            return (0..<count).map {
                ManagedMenuBarItem(id: "\(app.pid)-\($0)", application: app.name, bundleID: app.bundleID, processID: app.pid, launchedAt: nil,
                                   title: $0 == 0 ? app.name : "\(app.name) Mini", applicationURL: app.url, element: AXUIElementCreateApplication(getpid()),
                                   frame: CGRect(x: 800 + CGFloat(index * 2 + $0) * 34, y: 0, width: 30, height: 24))
            }
        } : []
        var environment = MenuBarOrganizerEnvironment.live(host: .app)
        environment.visibility = InertMenuBarVisibility()
        environment.ownBundleID = own
        environment.runningApplications = { running }
        environment.runningBundleIDs = { Set(running.map(\.bundleID)) }
        environment.stillRunning = { _ in true }
        environment.schedule = { _, _ in InertMenuBarWork() }
        environment.host.makeHotKey = { _ in InertMenuBarHotKey() }
        environment.accessibilityTrusted = { trusted }
        let scan = MenuBarScanResults()
        scan.items = scanned
        environment.scanItems = { _ in MenuBarItemScan(items: scan.items, unanswered: scan.unanswered) }
        environment.mover = MenuBarItemMover(poster: InertMenuBarEventPoster()) { _ in }
        let defaults = temporaryDefaults()
        defaults.set(true, forKey: MenuBarOrganizerService.enabledKey)
        var settings = MenuBarOrganizerSettings()
        settings.showsControl = false
        settings.setGroup(.hidden, for: "org.example.Music", ownBundleID: own)
        settings.setGroup(.alwaysHidden, for: "org.example.Weather", ownBundleID: own)
        settings.collapsed = true
        settings.save(to: defaults)
        let service = MenuBarOrganizerService(defaults: defaults, autosavePrefix: "MacPocket.RenderTests." + UUID().uuidString, environment: environment)
        service.start()
        await service.refresh()
        if !unanswered.isEmpty {
            // A second scan in which these apps stall: their rows stay from the first one.
            scan.items = scanned.filter { !unanswered.contains($0.processID) }
            scan.unanswered = unanswered
            await service.refresh()
        }
        addTeardownBlock { @MainActor in service.stopForModule() }
        return service
    }

    func testItemsTab() async throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let service = await organizer()
        try PageRenderHarness.render(MenuBarOrganizerView(service: service), name: "organizer-items", into: directory)
    }

    func testSettingsTab() async throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let service = await organizer()
        try PageRenderHarness.render(MenuBarOrganizerView(service: service, section: .settings), name: "organizer-settings", into: directory)
    }

    func testUnansweredAppsNote() async throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let variants = [PageRenderHarness.Variant(name: "light", width: 1_000, height: 700, dark: false),
                        PageRenderHarness.Variant(name: "dark", width: 1_000, height: 700, dark: true)]
        let service = await organizer(unanswered: [2_000, 2_003])
        try PageRenderHarness.render(MenuBarOrganizerView(service: service), name: "organizer-unanswered", into: directory, variants: variants)
    }

    func testPermissionAndEmptyStates() async throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let variants = [PageRenderHarness.Variant(name: "light", width: 1_000, height: 700, dark: false),
                        PageRenderHarness.Variant(name: "dark", width: 1_000, height: 700, dark: true)]
        let locked = await organizer(trusted: false), empty = await organizer(items: false)
        try PageRenderHarness.render(MenuBarOrganizerView(service: locked), name: "organizer-permission", into: directory, variants: variants)
        try PageRenderHarness.render(MenuBarOrganizerView(service: empty), name: "organizer-empty", into: directory, variants: variants)
    }

    func testCompactList() async throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let service = await organizer()
        let variants = [PageRenderHarness.Variant(name: "light", width: 340, height: 460, dark: false),
                        PageRenderHarness.Variant(name: "dark", width: 340, height: 460, dark: true)]
        try PageRenderHarness.render(MenuBarOrganizerPopover(service: service) {}, name: "organizer-popover", into: directory, variants: variants)
        try PageRenderHarness.render(MenuBarOrganizerControlTip(dismiss: {}, openSettings: {}), name: "organizer-tip", into: directory, variants: variants)
    }
}
