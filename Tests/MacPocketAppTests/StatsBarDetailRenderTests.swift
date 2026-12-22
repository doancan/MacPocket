import SwiftUI
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore

/// Writes images of the Stats Bar's Power, Network and Disk popovers from made-up readings, in both appearances at 1x, with the
/// popover's own reads replaced by fixed values. Opt-in (`MACPOCKET_RENDER_DIR`).
@MainActor
final class StatsBarDetailRenderTests: XCTestCase {
    private static let readers = MenuBarDetailReaders(
        batteryHealth: { BatteryHealthSummary(maximumCapacityPercent: 76, cycleCount: 812, designCycleCount: 1000) },
        wifiLink: {
            WiFiLink(interfaceName: "en0", powerOn: true, ssid: "Ev Ağı", bssid: nil, rssi: -52, noise: -94, transmitRate: 1_201,
                     channel: 36, band: .ghz5, widthMHz: 80, standard: "802.11ax", security: nil, countryCode: nil, hardwareAddress: nil)
        },
        publicIP: PublicIPService(fetch: { "203.0.113.7" }),
        diskActivity: { _ in
            ProcessDiskActivity(measured: true, rates: [
                101: .init(readBytesPerSecond: 48_000_000, writeBytesPerSecond: 6_500_000),
                102: .init(readBytesPerSecond: 0, writeBytesPerSecond: 12_400_000),
                103: .init(readBytesPerSecond: 2_100_000, writeBytesPerSecond: 350_000),
            ])
        })

    func testPowerPopoverRenders() throws {
        try render(.power, height: 760)
    }

    func testNetworkPopoverRenders() throws {
        let store = MenuBarSettingsStore.shared
        let saved = store.preferences
        addTeardownBlock { @MainActor in store.preferences = saved }
        store.settings(.network).wrappedValue.showPublicIP = false
        try render(.network, height: 860, name: "stats-bar-network-default")
        store.settings(.network).wrappedValue.showPublicIP = true
        try render(.network, height: 860)
        let directory = try PageRenderHarness.outputDirectory(for: self)
        let model = PocketModel(sleepController: RecordingSleepController(), startMonitoring: false)
        let provider = MenuBarImageProvider(model: model, preferences: store.preferences, history: .shared, aiUsage: .shared)
        for dark in [false, true] {
            let variant = PageRenderHarness.Variant(name: dark ? "dark" : "light", width: 620, height: 1_500, dark: dark, scale: 1)
            try PageRenderHarness.render(ScrollView {
                MenuBarModuleInspector(model: model, module: .network, provider: provider, surface: MenuBarSurface(dark: dark),
                                       store: store).padding()
            }, name: "stats-bar-network-inspector", into: directory, variants: [variant])
        }
    }

    func testDiskPopoverRenders() throws {
        try render(.disk, height: 900, processes: [
            Self.process(101, "Photos", "/System/Applications/Photos.app/Contents/MacOS/Photos"),
            Self.process(102, "Xcode", "/Applications/Xcode.app/Contents/MacOS/Xcode"),
            Self.process(103, "mdworker_shared", "/System/Library/Frameworks/CoreServices.framework/Frameworks/Metadata.framework/Versions/A/Support/mdworker_shared"),
            Self.process(104, "Safari", "/Applications/Safari.app/Contents/MacOS/Safari"),
        ])
    }

    /// Paused monitoring with no process sample yet: the list says so instead of measuring forever.
    /// The Health popover with nothing wrong and with memory pressure, and Overview's summary of it.
    func testHealthPopoverRenders() throws {
        try render(.health, height: 420)
        try render(.health, height: 420, name: "stats-bar-health-pressure", memoryPressureLevel: 4)
        try render(.overview, height: 760, memoryPressureLevel: 2)
    }

    func testPausedCPUPopoverRenders() throws {
        try render(.cpu, height: 760, name: "stats-bar-cpu-paused", paused: true)
    }

    /// Settings › Monitoring, where the high temperature alert sits with the other alerts.
    func testMonitoringSettingsRender() throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        let model = PocketModel(sleepController: RecordingSleepController(), startMonitoring: false)
        for dark in [false, true] {
            let variant = PageRenderHarness.Variant(name: dark ? "dark" : "light", width: 640, height: 1_250, dark: dark, scale: 1)
            try PageRenderHarness.render(PocketMonitoringSettings(model: model), name: "settings-monitoring", into: directory,
                                         variants: [variant])
        }
    }

    private static func process(_ pid: Int32, _ name: String, _ path: String) -> ProcessEntry {
        let identity = ProcessIdentity(pid: pid, startSeconds: 1_799_000_000, startMicroseconds: 0, effectiveUserID: getuid(),
                                       realUserID: getuid(), executablePath: path)
        return ProcessEntry(pid: pid, name: name, user: "user", state: "running", cpuPercent: 0, cpuSampleAvailable: true,
                            residentBytes: 0, memorySampleAvailable: true, threadCount: 1, parentPID: 1, command: path,
                            identity: identity, canTerminate: true)
    }

    /// The model reads only the fixtures: opening a page that lists processes refreshes it, which must not
    /// bring this Mac's own readings into the image.
    private func render(_ module: MenuBarModule, height: CGFloat, processes: [ProcessEntry] = [], name: String? = nil,
                        paused: Bool = false, memoryPressureLevel: Int? = nil) throws {
        let directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        var reading = SiteScreenshotTests.snapshot(step: 3)
        if let memoryPressureLevel { reading.memoryPressureLevel = memoryPressureLevel }
        let snapshot = reading
        let model = PocketModel(sleepController: RecordingSleepController(), startMonitoring: false,
                                readSystemSnapshot: { snapshot },
                                readProcessSnapshot: {
                                    ProcessSnapshot(capturedAt: snapshot.capturedAt, processes: processes,
                                                    listedProcessCount: processes.count, unreadableProcessCount: 0)
                                },
                                readSleepHolders: { [] },
                                historyStore: PowerHistoryStore(url: FileManager.default.temporaryDirectory
                                    .appendingPathComponent("stats-bar-shots-\(UUID().uuidString).json")))
        model.suppressResourceAlerts = true
        model.system = snapshot
        model.processes = processes
        model.paused = paused
        for dark in [false, true] {
            let variant = PageRenderHarness.Variant(name: dark ? "dark" : "light", width: PocketMenuBarView.width, height: height,
                                                    dark: dark, scale: 1)
            try PageRenderHarness.render(PocketMenuBarView(model: model, history: MenuBarHistory.shared, content: .module(module))
                                            .environment(\.menuBarDetailReaders, Self.readers),
                                         name: name ?? "stats-bar-\(module.rawValue)", into: directory, variants: [variant])
        }
    }
}
