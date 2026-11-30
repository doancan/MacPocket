import SwiftUI
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore

/// Draws the images of the public site (macpocket.app) from made-up readings: a neutral computer name, a
/// documentation address, round numbers. A screenshot of a real Mac shows its owner's name and network. Opt-in
/// (`MACPOCKET_RENDER_DIR`), see docs/development/website.md.
@MainActor
final class SiteScreenshotTests: XCTestCase {
    private nonisolated static let gigabyte: UInt64 = 1_000_000_000

    /// A calm laptop: a little CPU load that rises and falls, half the memory used, a charged battery.
    private nonisolated static func snapshot(step: Int) -> SystemSnapshot {
        let wave = 0.5 + 0.5 * sin(Double(step) / 5)
        let user = 7 + 16 * wave, system = 3 + 7 * wave
        let total: Int64 = 994_000_000_000
        var snapshot = SystemSnapshot(
            capturedAt: Date(timeIntervalSince1970: 1_800_000_000 + Double(step) * 2), hardwareModel: "Mac16,1", logicalCPUCount: 12,
            cpuUserPercent: user, cpuSystemPercent: system, cpuIdlePercent: 100 - user - system,
            physicalMemoryBytes: 32 << 30, freeMemoryBytes: 6 * Self.gigabyte, wiredMemoryBytes: 4 * Self.gigabyte,
            compressedMemoryBytes: 2 * Self.gigabyte, appMemoryBytes: UInt64((10.5 + 2.5 * wave) * Double(1 << 30)), swapUsedBytes: 0,
            uptimeSeconds: 3 * 86_400 + 4 * 3_600, thermalState: "nominal",
            volumes: [VolumeSnapshot(name: "Macintosh HD", path: "/", totalBytes: total, availableBytes: 428_000_000_000)],
            power: PowerSnapshot(source: "Battery Power", batteryPresent: true, chargePercent: 87, isCharging: false,
                                 lowPowerMode: false, minutesRemaining: 640))
        snapshot.loadAverages = [1.9, 2.1, 2.0]
        snapshot.memoryPressureLevel = 1
        let rate = 3_400_000 + 2_600_000 * wave
        snapshot.network = NetworkSnapshot(receivedBytesPerSecond: rate, sentBytesPerSecond: 280_000 + 120_000 * wave,
                                           primaryInterface: "en0", localIPv4: "192.168.1.24",
                                           totalReceivedBytes: 1_820_000_000, totalSentBytes: 96_000_000)
        snapshot.fans = [FanSnapshot(rpm: 1_480, minimumRPM: 1_200, maximumRPM: 5_800)]
        return snapshot
    }

    func testOverviewForTheSite() async throws {
        let directory = try PageRenderHarness.outputDirectory()
        PageRenderHarness.withPlainChrome(self)
        let store = PowerHistoryStore(url: FileManager.default.temporaryDirectory.appendingPathComponent("site-shots-\(UUID().uuidString).json"))
        let counter = StepCounter()
        let model = PocketModel(startMonitoring: false, readSystemSnapshot: { Self.snapshot(step: counter.next()) },
                                readProcessSnapshot: nil, readSleepHolders: { [] }, historyStore: store)
        model.suppressResourceAlerts = true
        for _ in 0..<60 { await model.refresh(includeProcesses: false) }
        await model.applications.load()
        let report = HealthReport(score: 100, issues: [])
        let page = OverviewView(model: model, applications: model.applications, navigation: model.navigation,
                                computerName: "MacBook Pro", healthReport: report)
        let variants = [PageRenderHarness.Variant(name: "light", width: 1_400, height: 770, dark: false),
                        PageRenderHarness.Variant(name: "dark", width: 1_400, height: 770, dark: true)]
        let files = try PageRenderHarness.render(page, name: "overview", into: directory, variants: variants)
        XCTAssertEqual(files.count, 2)
        // The Tools page is a static catalog: nothing about the machine appears on it.
        let tools = try PageRenderHarness.render(ToolsHubView(model: model), name: "tools", into: directory,
                                                 variants: variants.map { PageRenderHarness.Variant(name: $0.name, width: 1_400, height: 800, dark: $0.dark) })
        XCTAssertEqual(tools.count, 2)
    }
}

private final class StepCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func next() -> Int { lock.withLock { value += 1; return value } }
}
