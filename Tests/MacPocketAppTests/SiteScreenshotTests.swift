import ObjectiveC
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
    nonisolated static func snapshot(step: Int) -> SystemSnapshot {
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
        // 4 efficiency then 8 performance cores, in the order macOS reports them (see `CPUTopology`).
        snapshot.cpuCorePercents = (0..<12).map { core in core < 4 ? 22 + 10 * wave : [18, 34, 9, 52, 27, 14, 41, 6][core - 4] * (0.8 + 0.4 * wave) }
        snapshot.memoryPressureLevel = 1
        let rate = 3_400_000 + 2_600_000 * wave
        snapshot.network = NetworkSnapshot(receivedBytesPerSecond: rate, sentBytesPerSecond: 280_000 + 120_000 * wave,
                                           primaryInterface: "en0", localIPv4: "192.0.2.24",
                                           totalReceivedBytes: 1_820_000_000, totalSentBytes: 96_000_000)
        snapshot.fans = [FanSnapshot(rpm: 1_480, minimumRPM: 1_200, maximumRPM: 5_800)]
        snapshot.diskIO = DiskIOSnapshot(readBytesPerSecond: 18_000_000 + 14_000_000 * wave, writeBytesPerSecond: 4_000_000 + 3_000_000 * (1 - wave))
        snapshot.temperatures = [TemperatureReading(name: "PMU tdie1", celsius: 46 + 6 * wave),
                                 TemperatureReading(name: "PMU tdie2", celsius: 44 + 5 * wave),
                                 TemperatureReading(name: "NAND CH0 temp", celsius: 38)]
        snapshot.gpu = GPUSnapshot(utilizationPercent: 18 + 12 * wave, rendererPercent: 15 + 10 * wave, tilerPercent: 4,
                                   memoryInUseBytes: 1_600_000_000, model: "Apple M4 Pro", coreCount: 16)
        snapshot.connectivity = ConnectivitySnapshot(online: true, link: .wifi, wifiRSSI: -52)
        snapshot.systemPowerWatts = 14.5 + 6 * wave
        return snapshot
    }

    /// One interface language (`MACPOCKET_SITE_LANGUAGE`, `tr` or `en`) in light and dark, written as
    /// `<page>-<language>-<appearance>.png`: the English page shows the English app and the Turkish page the
    /// Turkish one. Numbers follow the process locale, so run it once per language with matching arguments
    /// (`-AppleLanguages "(en)" -AppleLocale en_US`), as `scripts/site/render-images.sh` does.
    func testWindowForTheSite() async throws {
        let directory = try PageRenderHarness.outputDirectory()
        PageRenderHarness.withPlainChrome(self)
        let store = PowerHistoryStore(url: FileManager.default.temporaryDirectory.appendingPathComponent("site-shots-\(UUID().uuidString).json"))
        let counter = StepCounter()
        let model = PocketModel(startMonitoring: false, readSystemSnapshot: { Self.snapshot(step: counter.next()) },
                                readProcessSnapshot: nil, readSleepHolders: { [] }, historyStore: store)
        model.suppressResourceAlerts = true
        // The status item controller feeds the menu bar history in the app; the Overview's graphs read it.
        for _ in 0..<60 {
            await model.refresh(includeProcesses: false)
            if let snapshot = model.system { MenuBarHistory.shared.record(snapshot) }
        }
        await model.applications.load()
        let report = HealthReport(score: 100, issues: [])
        let overview = OverviewView(model: model, applications: model.applications, navigation: model.navigation,
                                    computerName: "MacBook Pro", healthReport: report,
                                    cpuTopology: CPUTopology(kinds: Array(repeating: .efficiency, count: 4) + Array(repeating: .performance, count: 8)))
        let tools = ToolsHubView(model: model)

        var written = 0
        let language = ProcessInfo.processInfo.environment["MACPOCKET_SITE_LANGUAGE"] ?? "tr"
        try SiteLanguage.use(language, in: self)
        do {
            for dark in [false, true] {
                let variant = { (name: String, height: CGFloat) in
                    PageRenderHarness.Variant(name: "\(language)-\(dark ? "dark" : "light")", width: 1_500, height: height, dark: dark)
                }
                written += try PageRenderHarness.render(SiteWindow(selected: .overview, page: overview), name: "overview", into: directory,
                                                        variants: [variant("", 800)]).count
                written += try PageRenderHarness.render(SiteWindow(selected: .tools, page: tools), name: "tools", into: directory,
                                                        variants: [variant("", 800)]).count
            }
        }
        XCTAssertEqual(written, 4)
    }
}

/// The app's window as the site shows it: the sidebar from the same section list the app uses, with the page
/// selected, beside the page itself. The real window is a split view, which does not draw off screen.
private struct SiteWindow<Page: View>: View {
    let selected: PocketPage
    let page: Page

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 232).background(Color(nsColor: .underPageBackgroundColor).opacity(0.6))
            Divider()
            page.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .buttonStyle(.pocketSecondary)
                .background { PocketBackdrop(tint: selected.tint) }
                .environment(\.pocketTint, selected.tint)
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                Text("Sayfa veya araç ara").foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(Color(nsColor: .controlBackgroundColor), in: Capsule())
            .padding(.horizontal, 10).padding(.top, 12).padding(.bottom, 8)
            ForEach(PocketSidebarSection.all) { section in
                Text(section.title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 4)
                ForEach(section.pages) { row($0) }
            }
            Spacer(minLength: 0)
            HStack(spacing: 10) {
                PocketSidebarIcon(symbol: "gearshape.fill", tint: Color(hex: 0x8E8E93), size: 22, style: .colorful)
                Text("Ayarlar")
                Spacer()
                Text("⌘,").font(.subheadline).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 18).padding(.bottom, 14)
        }
    }

    private func row(_ page: PocketPage) -> some View {
        HStack(spacing: 10) {
            PocketSidebarIcon(symbol: page.icon, tint: page.tint, size: 24, style: .colorful)
            Text(page.localizedTitle).font(.body)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(page == selected ? Color.primary.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .padding(.horizontal, 10)
    }
}

/// Makes the app's text come out in the chosen language inside the test process. The test runner's own bundle
/// carries no translations, so `Bundle.main` is replaced by a throwaway bundle holding the app's table for that
/// language (`Resources/<language>.lproj`); both SwiftUI and `String(localized:)` then read it.
enum SiteLanguage {
    private nonisolated(unsafe) static var original: IMP?

    @MainActor static func use(_ language: String, in test: XCTestCase) throws {
        let restore = try install(language)
        test.addTeardownBlock { restore() }
    }

    /// Replaces `Bundle.main` until the returned closure runs.
    @MainActor static func install(_ language: String) throws -> () -> Void {
        let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/\(language).lproj")
        let bundleURL = FileManager.default.temporaryDirectory.appendingPathComponent("site-\(language)-\(UUID().uuidString).bundle")
        let target = bundleURL.appendingPathComponent("Contents/Resources/\(language).lproj")
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: resources, to: target)
        let info: [String: Any] = ["CFBundleIdentifier": "site.\(language)", "CFBundleDevelopmentRegion": language]
        try (info as NSDictionary).write(to: bundleURL.appendingPathComponent("Contents/Info.plist"))
        let replacement = try XCTUnwrap(Bundle(url: bundleURL))

        let method = try XCTUnwrap(class_getClassMethod(Bundle.self, NSSelectorFromString("mainBundle")))
        if original == nil { original = method_getImplementation(method) }
        let block: @convention(block) (AnyObject) -> Bundle = { _ in replacement }
        method_setImplementation(method, imp_implementationWithBlock(block))
        return {
            if let original = Self.original { method_setImplementation(method, original) }
            try? FileManager.default.removeItem(at: bundleURL)
        }
    }
}

private final class StepCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func next() -> Int { lock.withLock { value += 1; return value } }
}
