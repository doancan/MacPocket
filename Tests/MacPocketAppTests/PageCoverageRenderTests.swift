import MacPocketTestSupport
import MacPocketUI
import SwiftUI
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore
@testable import MacPocketSSH

/// Images of the pages that need made-up data to be drawn: the local network, the SSH pages, the power schedule and
/// the Settings pages, light and dark, at the smallest and a usual window width. Opt-in (`MACPOCKET_RENDER_DIR`).
/// Nothing is scanned, pinged or scheduled, and SSH reads a temporary home.
@MainActor
final class PageCoverageRenderTests: XCTestCase {
    /// The page at the main window's smallest width (960 points) beside the sidebar, and at a usual one.
    private func pageVariants(height: CGFloat = 900) -> [PageRenderHarness.Variant] {
        [.init(name: "narrow", width: 720, height: height, dark: false), .init(name: "narrow-dark", width: 720, height: height, dark: true),
         .init(name: "medium", width: 1_000, height: height, dark: false), .init(name: "medium-dark", width: 1_000, height: height, dark: true)]
    }

    func testLocalNetworkRenders() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let scan = try Self.scan()
        let model = LANScannerModel(defaults: temporaryDefaults(), results: [scan], fresh: ["a4:77:33:00:00:03"])
        try PageRenderHarness.render(LANScannerView(model: model, readsNetwork: false), name: "lan-list", into: directory, variants: pageVariants())
        try PageRenderHarness.render(LANScannerView(model: model, readsNetwork: false, layout: .map), name: "lan-map", into: directory,
                                     variants: pageVariants())
        try PageRenderHarness.render(LANScannerView(model: model, readsNetwork: false, selection: "192.0.2.12"), name: "lan-details",
                                     into: directory, variants: pageVariants())
        try PageRenderHarness.render(LANScannerView(model: LANScannerModel(defaults: temporaryDefaults()), readsNetwork: false), name: "lan-empty",
                                     into: directory, variants: pageVariants())
    }

    func testPowerScheduleRenders() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let model = PowerScheduleModel(backend: MadeUpSchedule())
        model.offDays = PowerWeekdays()
        try PageRenderHarness.render(PowerScheduleView(model: model), name: "power-schedule", into: directory, variants: pageVariants())
    }

    func testSettingsPagesRender() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let model = PocketModel(startMonitoring: false)
        // The pane beside the sidebar of the fixed 880-point Settings window, tall enough to show every row.
        let variants: [PageRenderHarness.Variant] = [.init(name: "light", width: 660, height: 1_500, dark: false),
                                                     .init(name: "dark", width: 660, height: 1_500, dark: true)]
        try PageRenderHarness.render(PocketGeneralSettings(model: model, loginItem: LoginItemController()), name: "settings-general",
                                     into: directory, variants: variants)
        try PageRenderHarness.render(PocketAppearanceSettings(), name: "settings-appearance", into: directory, variants: variants)
        try PageRenderHarness.render(PocketMonitoringSettings(model: model), name: "settings-monitoring", into: directory, variants: variants)
        try PageRenderHarness.render(PocketShortcutSettings(model: model), name: "settings-shortcuts", into: directory, variants: variants)
        try PageRenderHarness.render(PocketAdvancedSettings(model: model), name: "settings-advanced", into: directory, variants: variants)
    }

    #if DEBUG
    func testSSHPagesRender() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("ssh-pages-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        let fixture = SSHRuntimeAudit.makeFixture(home: home)
        let runtime = SSHRuntime(model: fixture.model, navigationDefaults: fixture.defaults)
        for section in SSHSection.allCases {
            runtime.section = section
            try PageRenderHarness.render(SSHManagerView(runtime: runtime), name: "ssh-\(section.rawValue)", into: directory, variants: pageVariants())
        }
        runtime.section = .servers
        for (name, alias) in [("host", "demo-web"), ("proxy", "prod-db")] {
            runtime.model.selection = .host(alias: alias, occurrence: 0)
            try PageRenderHarness.render(SSHManagerView(runtime: runtime), name: "ssh-\(name)", into: directory, variants: pageVariants())
        }
        let panel: [PageRenderHarness.Variant] = [.init(name: "light", width: 420, height: 460, dark: false),
                                                  .init(name: "dark", width: 420, height: 460, dark: true)]
        try PageRenderHarness.render(SSHQuickConnectView(runtime: runtime) {}, name: "ssh-quick-connect", into: directory, variants: panel)
    }
    #endif

    private static func scan() throws -> LANScanResult {
        let network = LANNetworkInfo(interface: "en0", address: "192.0.2.10", subnet: try XCTUnwrap(LANSubnet.parse(cidr: "192.0.2.0/24")),
                                     gateway: "192.0.2.1", name: "Wi-Fi", kind: .wifi, isPrimary: true)
        func device(_ host: Int, _ name: String?, latency: TimeInterval? = 0.004, services: Set<String> = [], model: String? = nil) -> LANDevice {
            var device = LANDevice(ip: "192.0.2.\(host)", mac: String(format: "a4:77:33:00:00:%02x", host))
            device.bonjourName = name
            device.latency = latency
            device.services = services
            device.model = model
            return device
        }
        var router = device(1, nil, latency: nil)
        router.isGateway = true
        var mac = device(10, "Ada’nın MacBook Pro’su", latency: 0.0004)
        mac.isSelf = true
        let devices = [router, mac, device(3, "Salon TV", services: ["_airplay._tcp", "_raop._tcp"], model: "AppleTV14,1"),
                       device(12, "Çalışma Odası Yazıcısı", latency: 0.012, services: ["_ipp._tcp", "_http._tcp"], model: "Color LaserJet Pro MFP M479fdw"),
                       device(20, nil, latency: nil), device(31, "HomePod mini", latency: 0.081, services: ["_hap._tcp", "_raop._tcp"], model: "AudioAccessory5,1")]
        return LANScanResult(network: network, devices: devices, date: Date(timeIntervalSince1970: 1_800_000_000))
    }
}

private struct MadeUpSchedule: PowerScheduleBackend {
    func read() -> PowerScheduleSnapshot {
        PowerScheduleSnapshot(powerOn: RepeatingPowerEvent(kind: .wakeOrPowerOn, minutes: 8 * 60, days: .weekdays),
                              powerOff: RepeatingPowerEvent(kind: .sleep, minutes: 23 * 60, days: .everyDay),
                              scheduled: [ScheduledPowerEvent(kind: .shutdown, date: Date().addingTimeInterval(26 * 3_600), owner: "MacPocket")])
    }
    func apply(_ command: String) async throws {}
}
