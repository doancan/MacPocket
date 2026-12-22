import Charts
import MacPocketAIUsage
import MacPocketUI
import UsageCore
import MacPocketBenchmark
import MacPocketTestSupport
import SwiftUI
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore

/// Draws feature pages and tight component views for the public site from made-up data (see
/// `SiteScreenshotTests` and docs/development/website.md): neutral names, documentation addresses, round
/// numbers. Opt-in (`MACPOCKET_RENDER_DIR`); one language per run (`MACPOCKET_SITE_LANGUAGE`, with
/// `-AppleLanguages` and `-AppleLocale` to match), files `<feature>-<language>-<light|dark>.png`.
@MainActor
class SiteFeatureShotCase: XCTestCase {
    /// Pixels per point of every image the site gets.
    nonisolated static let scale: CGFloat = 3
    private(set) var directory: URL!
    private(set) var language = "tr"

    override func setUp() async throws {
        try await super.setUp()
        directory = try PageRenderHarness.outputDirectory(for: self)
        PageRenderHarness.withPlainChrome(self)
        language = ProcessInfo.processInfo.environment["MACPOCKET_SITE_LANGUAGE"] ?? "tr"
        try SiteLanguage.use(language, in: self)
    }

    /// One view in light and dark. `height` nil fits the content (for views without a scroll view or spacer).
    func shoot<Content: View>(_ name: String, width: CGFloat, height: CGFloat? = nil, tint: Color = PocketTheme.brand,
                              inset: CGFloat = 24, @ViewBuilder _ content: () -> Content) throws {
        let framed = content()
            .padding(inset)
            .environment(\.pocketTint, tint)
            .buttonStyle(.pocketSecondary)
            .background { PocketBackdrop(tint: tint) }
        let fitted = height ?? NSHostingView(rootView: framed.frame(width: width).fixedSize(horizontal: false, vertical: true)).fittingSize.height.rounded(.up)
        for dark in [false, true] {
            let variant = PageRenderHarness.Variant(name: "\(language)-\(dark ? "dark" : "light")", width: width, height: fitted, dark: dark,
                                                    scale: Self.scale)
            try PageRenderHarness.render(framed, name: name, into: directory, variants: [variant])
        }
    }

    /// A page as the window shows it, without the sidebar: heading, tabs and body at the window's width.
    func page<Content: View>(_ name: String, page: PocketPage, width: CGFloat = 1_100, height: CGFloat = 760,
                             @ViewBuilder _ content: () -> Content) throws {
        try shoot(name, width: width, height: height, tint: page.tint, inset: 0) {
            content().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    /// A neutral stand-in for an app icon: a rounded colored square with a symbol, so lists do not show the generic icon
    /// of an application that does not exist.
    func appIcon(_ symbol: String, _ color: NSColor, size: CGFloat = 128) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            color.setFill()
            NSBezierPath(roundedRect: rect.insetBy(dx: size * 0.04, dy: size * 0.04), xRadius: size * 0.22, yRadius: size * 0.22).fill()
            let configuration = NSImage.SymbolConfiguration(pointSize: size * 0.5, weight: .semibold).applying(.init(paletteColors: [.white]))
            if let glyph = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(configuration) {
                glyph.draw(in: NSRect(x: (size - glyph.size.width) / 2, y: (size - glyph.size.height) / 2, width: glyph.size.width, height: glyph.size.height))
            }
            return true
        }
    }

    func fakeModel() async -> PocketModel {
        let store = PowerHistoryStore(url: FileManager.default.temporaryDirectory.appendingPathComponent("site-shots-\(UUID().uuidString).json"))
        let counter = StepCounter()
        let model = PocketModel(startMonitoring: false, readSystemSnapshot: {
            var snapshot = SiteScreenshotTests.snapshot(step: counter.next())
            snapshot.temperatures = [TemperatureReading(name: "CPU performance cores", celsius: 52), TemperatureReading(name: "CPU efficiency cores", celsius: 44),
                                     TemperatureReading(name: "GPU", celsius: 47), TemperatureReading(name: "SSD", celsius: 38)]
            snapshot.systemPowerWatts = 11.4
            let phase = Double(snapshot.capturedAt.timeIntervalSince1970.truncatingRemainder(dividingBy: 1_000))
            snapshot.cpuCorePercents = (0..<12).map { 8 + Double(($0 * 29 + Int(phase)) % 46) }
            snapshot.gpu = GPUSnapshot(utilizationPercent: 34, rendererPercent: 28, tilerPercent: 12, memoryInUseBytes: 2 << 30, model: "Apple M4 Pro",
                                       coreCount: 16, allocatedMemoryBytes: 4 << 30, parameterBufferBytes: 120_000_000, tiledSceneBytes: 1_500_000,
                                       splitSceneCount: 4, recoveryCount: 0)
            return snapshot
        }, readProcessSnapshot: nil, readSleepHolders: { [] }, historyStore: store)
        model.suppressResourceAlerts = true
        for _ in 0..<60 { await model.refresh(includeProcesses: false) }
        return model
    }

    func pageHeading(_ page: PocketPage, subtitle: LocalizedStringKey) -> some View {
        PocketPageHeading(title: "\(page.localizedTitle)", subtitle: subtitle, icon: page.icon)
    }
}

// MARK: - Network

@MainActor
final class SiteNetworkShotTests: SiteFeatureShotCase {
    private let healthy = ConnectionMeasurement(
        hasLink: true, gateway: "192.0.2.1", router: ConnectionProbe(milliseconds: 3, loss: 0),
        internet: ConnectionProbe(milliseconds: 14, loss: 0), dns: ConnectionProbe(milliseconds: 22, loss: 0), wifiRSSI: -48)

    /// The verdict and path cards of Ağ Yönetimi › Genel Durum, drawn from a fixed measurement.
    func testConnectionDiagnosis() throws {
        let measurement = healthy
        XCTAssertEqual(ConnectionDiagnosis.verdict(measurement), .healthy)
        try shoot("diagnosis", width: 880, tint: PocketPage.network.tint) {
            VStack(alignment: .leading, spacing: PocketSpacing.l) {
                ConnectionVerdictCard(measurement: measurement, measuredAt: Date(timeIntervalSince1970: 1_800_000_000), running: false)
                ConnectionPathCard(measurement: measurement, running: false)
            }
        }
    }

    /// The whole Genel Durum tab with a stand-in measurement: nothing is pinged (no window, so no automatic run,
    /// and the model's measurement is a fixed value).
    func testNetworkOverview() async throws {
        let model = await fakeModel()
        let measurement = healthy
        let diagnosis = ConnectionDiagnosisModel(measure: { measurement }, now: { Date(timeIntervalSince1970: 1_800_000_000) })
        await diagnosis.run()
        model.navigation.open(NetworkTab.overview)
        try page("network-overview", page: .network, height: 1_300) {
            NetworkOverviewView(model: model, diagnosis: diagnosis)
                .pocketPageSections(NetworkTab.allCases.map { GlassTab(id: $0, title: $0.tabTitle, symbol: $0.symbol) },
                                    selection: .constant(NetworkTab.overview), label: "Ağ aracı")
        }
    }

    /// The Connection and Live Traffic cards of Genel Durum with what the page reads only while the window is on
    /// screen: the Wi-Fi link and the resolvers (documentation addresses). The public address stays behind Göster.
    func testNetworkOverviewCards() async throws {
        let model = await fakeModel()
        let history = MenuBarHistory()
        for step in 0..<60 { history.record(SiteScreenshotTests.snapshot(step: step)) }
        let wifi = WiFiLink(interfaceName: "en0", powerOn: true, ssid: "Home Wi-Fi", bssid: nil, rssi: -48, noise: -92, transmitRate: 864,
                            channel: 36, band: .ghz5, widthMHz: 80, standard: "Wi-Fi 6", security: "WPA3", countryCode: nil, hardwareAddress: nil)
        try page("network-overview-cards", page: .network, height: 420) {
            HStack(alignment: .top, spacing: PocketSpacing.l) {
                NetworkLinkCard(connectivity: model.system?.connectivity, network: model.system?.network, wifi: wifi,
                                gateway: healthy.gateway, dnsServers: ["192.0.2.1", "192.0.2.53"], publicIP: .hidden, showPublicIP: {})
                NetworkThroughputCard(network: model.system?.network, history: history.samples, openTraffic: {})
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(PocketSpacing.page)
        }
    }

    /// The same hops with the router answering slowly: the weak-signal verdict.
    func testConnectionDiagnosisWeakWiFi() throws {
        var measurement = healthy
        measurement.router = ConnectionProbe(milliseconds: 46, loss: 0.1)
        measurement.wifiRSSI = -78
        let verdict = ConnectionDiagnosis.verdict(measurement)
        XCTAssertEqual(verdict, .weakWiFi)
        try shoot("diagnosis-problem", width: 880, tint: PocketPage.network.tint) {
            HStack(spacing: 0) {
                ForEach(Array(ConnectionHop.allCases.enumerated()), id: \.element) { index, hop in
                    if index > 0 {
                        Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.tertiary).frame(maxWidth: 40)
                    }
                    HopTile(hop: hop, detail: ConnectionPath.detail(for: hop, in: measurement),
                            state: ConnectionPath.state(for: hop, in: measurement, verdict: verdict))
                }
            }
            .pocketCard()
        }
    }

    /// Ağ Yönetimi › Trafik: the totals and the per-app list, from fixed rows (the page samples `nettop`).
    func testTraffic() throws {
        func group(_ name: String, pids: [Int32], down: Double, up: Double, sessionDown: UInt64, sessionUp: UInt64) -> NetworkTrafficGroup {
            let rows = pids.map { pid in
                NetworkTrafficRow(pid: pid, name: name, downloadRate: down / Double(pids.count), uploadRate: up / Double(pids.count),
                                  sessionDownload: sessionDown / UInt64(pids.count), sessionUpload: sessionUp / UInt64(pids.count))
            }
            return NetworkTrafficGroup(id: "app:" + name, name: name, rows: rows)
        }
        let groups = [
            group("Safari", pids: [412, 418, 431], down: 2_450_000, up: 96_000, sessionDown: 640_000_000, sessionUp: 18_000_000),
            group("Backup Agent", pids: [220], down: 12_000, up: 1_180_000, sessionDown: 4_000_000, sessionUp: 410_000_000),
            group("Notes Sync", pids: [305, 306], down: 210_000, up: 64_000, sessionDown: 52_000_000, sessionUp: 9_000_000),
            group("Music", pids: [388], down: 1_320_000, up: 8_000, sessionDown: 310_000_000, sessionUp: 2_000_000),
            group("Mail", pids: [361], down: 420, up: 380, sessionDown: 6_000_000, sessionUp: 1_000_000),
            group("Calendar", pids: [372], down: 0, up: 0, sessionDown: 1_200_000, sessionUp: 300_000),
        ]
        let icons: [String: NSImage] = [
            "Safari": appIcon("safari.fill", .systemBlue), "Backup Agent": appIcon("externaldrive.fill", .systemGray), "Notes Sync": appIcon("note.text", .systemYellow),
            "Music": appIcon("music.note", .systemRed), "Mail": appIcon("envelope.fill", .systemTeal), "Calendar": appIcon("calendar", .systemOrange),
        ]
        let down = groups.reduce(0) { $0 + $1.downloadRate }, up = groups.reduce(0) { $0 + $1.uploadRate }
        let total = groups.reduce(UInt64(0)) { $0 + $1.sessionTotal }
        try shoot("traffic", width: 980, tint: PocketPage.network.tint) {
            VStack(alignment: .leading, spacing: PocketSpacing.l) {
                HStack(spacing: PocketSpacing.m) {
                    TrafficStat(title: "İndirme", value: MenuBarFormatter.rate(down, binary: false), symbol: "arrow.down", tint: .blue)
                    TrafficStat(title: "Yükleme", value: MenuBarFormatter.rate(up, binary: false), symbol: "arrow.up", tint: .orange)
                    TrafficStat(title: "Toplam", value: MenuBarFormatter.bytes(Double(total), binary: false), symbol: "sum", tint: .secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                VStack(spacing: 0) {
                    TrafficHeaderRow()
                    Divider()
                    ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                        if index > 0 { Divider() }
                        TrafficGroupRow(group: group, icon: icons[group.name], canQuit: index != 0, isExpanded: false, toggle: {}, quit: {})
                    }
                }
                .padding(.horizontal, PocketSpacing.l).padding(.vertical, PocketSpacing.s)
                .pocketCard(padding: 0)
            }
        }
    }

    /// Ağ Yönetimi › Wi-Fi Analizi: the channel chart and the list of nearby networks, from a fixed scan.
    func testWiFiAnalysis() throws {
        func network(_ ssid: String?, _ suffix: Int, _ rssi: Int, _ channel: Int, _ band: WiFiBand, _ width: Int,
                     _ security: String, _ standard: String) -> WiFiScannedNetwork {
            let bssid = String(format: "02:00:5e:00:53:%02x", suffix)
            return WiFiScannedNetwork(id: bssid, observation: WiFiNetworkObservation(ssid: ssid, bssid: bssid, rssi: rssi, channel: channel,
                                                                                       band: band, widthMHz: width),
                                      security: security, standard: standard)
        }
        let networks = [
            network("Home Wi-Fi", 0x10, -48, 36, .ghz5, 80, "WPA3", "Wi-Fi 6"),
            network("Home Wi-Fi 2.4", 0x11, -52, 6, .ghz2_4, 20, "WPA2", "Wi-Fi 6"),
            network("Home Wi-Fi Guest", 0x12, -53, 36, .ghz5, 80, "WPA2", "Wi-Fi 6"),
            network("Cafe Guest", 0x21, -67, 44, .ghz5, 40, "WPA2", "Wi-Fi 5"),
            network("Neighbor 24", 0x22, -71, 6, .ghz2_4, 20, "WPA2", "Wi-Fi 4"),
            network("Studio 5G", 0x23, -74, 149, .ghz5, 80, "WPA3", "Wi-Fi 6"),
            network(nil, 0x24, -82, 11, .ghz2_4, 20, "WPA2", "Wi-Fi 4"),
        ]
        let loads = WiFiAnalysis.channelLoads(networks.map(\.observation), band: .ghz5)
        let ssid = "Home Wi-Fi"
        try shoot("wifi-nearby", width: 980, tint: PocketPage.network.tint) {
            VStack(alignment: .leading, spacing: PocketSpacing.l) {
                VStack(alignment: .leading, spacing: PocketSpacing.m) {
                    PocketSectionHeader("Kanal yoğunluğu", icon: "chart.bar")
                    Chart(loads) { load in
                        BarMark(x: .value(Text("Kanal"), String(load.channel)), y: .value(Text("Yoğunluk"), load.load))
                            .foregroundStyle(load.channel == 36 ? Color.accentColor : Color.secondary.opacity(0.5))
                            .annotation(position: .top) {
                                if load.networks > 0 { Text(verbatim: "\(load.networks)").font(.caption2).foregroundStyle(.secondary) }
                            }
                    }
                    .chartYAxis(.hidden)
                    .frame(height: 140)
                }
                .pocketCard()
                VStack(alignment: .leading, spacing: PocketSpacing.m) {
                    PocketSectionHeader("Çevredeki ağlar", icon: "antenna.radiowaves.left.and.right")
                    VStack(spacing: 0) {
                        WiFiNetworkHeader()
                        Divider()
                        ForEach(Array(networks.enumerated()), id: \.element.id) { index, network in
                            if index > 0 { Divider() }
                            WiFiNetworkRow(network: network, relation: network.observation.ssid == ssid ? .connected
                                           : network.observation.ssid?.hasPrefix(ssid) == true ? .sameRouter : nil)
                        }
                    }
                }
                .pocketCard()
            }
        }
    }
}

// MARK: - Disk Yöneticisi

@MainActor
final class SiteDiskShotTests: SiteFeatureShotCase {
    private static let gigabyte: Int64 = 1_000_000_000

    /// Disk Temizleyici with rows built from the app's own catalog (real titles, texts, safety and actions) at made-up
    /// sizes, over folders that exist only in a temporary directory.
    func testCleaner() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "site-cleaner-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let sizes: [(id: String, gigabytes: Double, idleDays: Int?)] = [
            ("xcode.caches", 6.8, nil), ("simulator.caches", 1.9, nil), ("pkg.npm", 4.3, 34), ("pkg.pnpm", 9.6, 12),
            ("log.user", 1.2, nil), ("app.browsers", 3.7, nil), ("app.slack", 1.1, nil), ("android.caches", 2.4, 61),
            ("ai.lmstudio", 14.2, 90), ("tool.containerVMs", 11.5, nil),
        ]
        let probes = Dictionary(uniqueKeysWithValues: SystemDataCatalog.probes().map { ($0.id, $0) })
        let items: [SystemDataItem] = try sizes.map { entry in
            let probe = try XCTUnwrap(probes[entry.id], entry.id)
            let folder = root.appending(path: entry.id, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return SystemDataItem(id: probe.id, group: probe.group, title: probe.title, detail: probe.detail, safety: probe.safety,
                                  regeneration: probe.regeneration, paths: [folder.path],
                                  sizeBytes: Int64(entry.gigabytes * Double(Self.gigabyte)),
                                  lastActivity: entry.idleDays.map { Date().addingTimeInterval(-Double($0) * 86_400) },
                                  action: probe.action, warning: probe.warning, busyBundleIDs: [])
        }
        let store = SystemDataHistoryStore(url: root.appending(path: "history.json"))
        let report = SystemDataReport(scannedAt: Date(), items: items, totalBytes: 994 * Self.gigabyte, freeBytes: 428 * Self.gigabyte,
                                      purgeableBytes: 22 * Self.gigabyte, complete: true)
        try await store.saveLastReport(report)
        let defaults = temporaryDefaults()
        defaults.set(true, forKey: SystemDataViewModel.rememberChangesKey)
        let environment = SystemDataEnvironment(home: root, systemRoot: root.appending(path: "system"), temporaryDirectory: root,
                                                toolSearchPaths: [], run: { _, _ in nil }, capacity: { nil })
        let model = SystemDataViewModel(defaults: defaults, store: store, environment: environment,
                                        remover: SystemDataRemover(runCommand: { _, _ in (1, "unused") }),
                                        archiver: SystemDataArchiver(manifest: root.appending(path: "archives.json")),
                                        summaryFile: nil, authenticate: { _ in .approved })
        await model.restoreLastReport()
        XCTAssertEqual(model.items.count, items.count)
        model.expandedGroups = Set(items.map(\.group))
        model.selection = Set(model.items.filter { (item: SystemDataItem) in item.safety == SystemDataSafety.safe }.map(\.id))
        // The list is a tab of Disk Yöneticisi: its heading and tab bar above it.
        let selection = Binding.constant(DiskManagerTab.systemData)
        try page("disk-cleaner", page: .diskManager, height: 1_500) {
            VStack(alignment: .leading, spacing: PocketSpacing.l) {
                PocketPageHeading(title: "\(PocketPage.diskManager.localizedTitle)", subtitle: DiskManagerTab.systemData.subtitle,
                                  icon: PocketPage.diskManager.icon) { SystemDataHeadingActions(model: model) }
                    .pocketPageSections(DiskManagerTab.allCases.map { GlassTab(id: $0, title: $0.localizedTitle, symbol: $0.symbol) },
                                        selection: selection, label: "Bölüm")
                SystemDataView(model: model)
            }
            .pocketPage()
        }
    }
}

// MARK: - Sistem İzleme

@MainActor
final class SiteMonitorShotTests: SiteFeatureShotCase {
    func testPerformance() async throws {
        let model = await fakeModel()
        for tab in [PerformanceTab.overview, .cpu] {
            model.navigation.open(tab)
            try page("monitor-\(tab == .overview ? "overview" : "cpu")", page: .performance, height: tab == .overview ? 900 : 1_000) {
                PerformanceView(model: model)
            }
        }
        try shoot("monitor-sensors", width: 760) { PocketSensorsCard(system: model.system) }
    }

    /// Battery health as Güç Merkezi › Pil draws it; the page itself reads this Mac's battery (serial number
    /// included), so the card is composed from the same parts with made-up readings.
    func testBatteryHealth() throws {
        try shoot("power-battery-health", width: 760, tint: PocketPage.power.tint) {
            VStack(alignment: .leading, spacing: PocketSpacing.m) {
                PocketSectionHeader("Pil sağlığı", icon: "heart.text.square")
                HStack(spacing: PocketSpacing.l) {
                    PocketRingMetric(title: "Maksimum kapasite", value: "\(pocketPercent(92))", fraction: 0.92, color: PocketTheme.disk, size: 88)
                    VStack(alignment: .leading, spacing: PocketSpacing.s) {
                        PowerFactRow(title: "Durum", value: "Normal", tone: .success)
                        PowerFactRow(title: "Döngü sayısı", value: "214 / 1000")
                        PowerFactRow(title: "Tam şarj / tasarım", value: "\(5_012) / \(5_450) mAh")
                    }
                }
                Divider()
                PowerFactRow(title: "Optimize şarj", value: "Beklemede")
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .pocketCard()
        }
    }
}

private final class StepCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func next() -> Int { lock.withLock { value += 1; return value } }
}

// MARK: - Performans

@MainActor
final class SiteBenchmarkShotTests: SiteFeatureShotCase {
    private func result(scale: Double, date: Date) -> BenchmarkResult {
        func measurement(_ test: BenchmarkTestID, _ value: Double) -> BenchmarkMeasurement { BenchmarkMeasurement(test: test, value: value * scale) }
        return BenchmarkResult(
            date: date, suiteVersion: BenchmarkSuite.version,
            device: BenchmarkDevice(modelIdentifier: "Mac16,1", chip: "Apple M4 Pro", performanceCores: 8, efficiencyCores: 4,
                                    gpuName: "Apple M4 Pro", gpuCores: 16, memoryBytes: 32 << 30, systemVersion: "27.0"),
            conditions: BenchmarkConditions(thermalStateAtStart: "nominal", thermalStateAtEnd: "nominal", lowPowerMode: false,
                                            powerSource: .adapter, memoryPressureLevel: 1),
            measurements: [measurement(.coreMarkSingle, 52_000), measurement(.coreMarkMulti, 318_000),
                           measurement(.compressionSingle, 410), measurement(.compressionMulti, 2_900),
                           measurement(.hashSingle, 2_300), measurement(.hashMulti, 14_800),
                           measurement(.gpuFP32, 9.6), measurement(.gpuFP16, 18.9), measurement(.gpuBandwidth, 182), measurement(.gpuMatrix, 11.2),
                           measurement(.memoryCopy, 168), measurement(.memoryScale, 171), measurement(.memoryAdd, 176),
                           measurement(.memoryTriad, 176), measurement(.memoryTriadSingle, 98), measurement(.memoryLatency, 92)],
            diskTarget: nil, durationSeconds: 214)
    }

    func testResults() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "site-benchmark-\(UUID().uuidString).json")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let store = BenchmarkHistoryStore(url: url)
        try await store.add(result(scale: 0.93, date: Date().addingTimeInterval(-14 * 86_400)))
        try await store.add(result(scale: 1, date: Date()))
        let benchmark = BenchmarkModel(store: store)
        benchmark.appear()
        for _ in 0..<100 where benchmark.history.count < 2 { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(benchmark.history.count, 2)
        let shown = try XCTUnwrap(benchmark.displayedResult)
        try shoot("benchmark-score", width: 900, tint: PocketPage.benchmark.tint) { BenchmarkScoreCard(benchmark: benchmark) }
        try shoot("benchmark-categories", width: 900, tint: PocketPage.benchmark.tint) {
            PocketEqualHeightGrid(minimumWidth: 420, spacing: 16) {
                ForEach([BenchmarkCategory.cpu, .gpu, .memory], id: \.self) { category in
                    CategoryResultCard(category: category, result: shown, baseline: benchmark.history.last, yardstick: .baseline)
                }
            }
        }
    }
}

// MARK: - AI kullanımı

@MainActor
final class SiteAIUsageShotTests: SiteFeatureShotCase {
    func testQuotaCards() throws {
        func account(_ name: String, _ source: AIUsageSource) -> AIUsageAccount { AIUsageAccount(name: name, source: source) }
        func snapshot(_ account: AIUsageAccount, session: Double, weekly: Double) -> UsageSnapshot {
            UsageSnapshot(provider: account.provider.providerID, fetchedAt: Date().addingTimeInterval(-90), limits: [
                UsageLimit(id: "session", label: "Session", percentUsed: session, resetsAt: Date().addingTimeInterval(2 * 3_600 + 14 * 60), severity: .normal),
                UsageLimit(id: "weekly_all", label: "Weekly", percentUsed: weekly, resetsAt: Date().addingTimeInterval(3 * 86_400), severity: .normal),
            ], status: .ok)
        }
        let accounts = [account("Personal", .claudeProfile(directory: "/tmp/site-fixture/personal", service: nil)),
                        account("Work", .claudeProfile(directory: "/tmp/site-fixture/work", service: nil)),
                        account("Dev", .codexFile(path: "/tmp/site-fixture/codex/auth.json"))]
        let values: [(Double, Double)] = [(72, 41), (91, 63), (18, 9)]
        let settings = AIUsageSettings()
        try shoot("ai-usage", width: 520) {
            VStack(spacing: 12) {
                ForEach(Array(accounts.enumerated()), id: \.element.id) { index, account in
                    if index > 0 { Divider() }
                    AIUsageAccountQuotaView(account: account, snapshot: snapshot(account, session: values[index].0, weekly: values[index].1),
                                            settings: settings, dense: true)
                }
            }
            .padding(PocketSpacing.l)
            .background(.background.opacity(0.65), in: RoundedRectangle(cornerRadius: 12))
        }
    }
}

// MARK: - Geliştirici

private struct SiteSimctl: SimctlRunning {
    static let devices = """
    {"devices":{
      "com.apple.CoreSimulator.SimRuntime.iOS-27-2":[
        {"udid":"11111111-2222-3333-4444-555555555555","name":"iPhone 18 Pro","dataPath":"/sim/a/data","dataPathSize":3319951360,
         "isAvailable":true,"state":"Booted","lastUsedAt":"2026-12-08T09:00:00Z","deviceTypeIdentifier":"com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro"},
        {"udid":"11111111-2222-3333-4444-555555555556","name":"iPad Air 11-inch (M3)","dataPath":"/sim/b/data","dataPathSize":1200000000,
         "isAvailable":true,"state":"Shutdown","lastUsedAt":"2026-11-20T09:00:00Z","deviceTypeIdentifier":"com.apple.CoreSimulator.SimDeviceType.iPad-Air-11-inch-M3"},
        {"udid":"11111111-2222-3333-4444-555555555557","name":"iPhone 17e","dataPath":"/sim/c/data","dataPathSize":18337792,
         "isAvailable":true,"state":"Shutdown","deviceTypeIdentifier":"com.apple.CoreSimulator.SimDeviceType.iPhone-17e"}],
      "com.apple.CoreSimulator.SimRuntime.watchOS-12-0":[
        {"udid":"11111111-2222-3333-4444-555555555558","name":"Apple Watch Series 11 (46mm)","dataPath":"/sim/d/data","dataPathSize":800000000,
         "isAvailable":true,"state":"Shutdown","lastUsedAt":"2026-10-01T09:00:00Z","deviceTypeIdentifier":"com.apple.CoreSimulator.SimDeviceType.Apple-Watch-Series-11-46mm"}]
    }}
    """

    func run(_ arguments: [String], timeout: TimeInterval) async throws(SimulatorControlError) -> String {
        switch arguments.first {
        case "list": arguments.contains("devices") ? Self.devices
            : #"{"runtimes":[{"identifier":"com.apple.CoreSimulator.SimRuntime.iOS-27-2","name":"iOS 27.2"}]}"#
        case "listapps": #"{ "com.example.Demo" = { ApplicationType = User; CFBundleName = Demo; }; }"#
        default: ""
        }
    }
}

/// A screen recording that is never started: the row only needs to know one runs.
private final class SiteRecording: SimulatorRecordingHandle, @unchecked Sendable {
    let outputPath = "/tmp/site-fixture/recording.mov"
    var isRunning: Bool { true }
    func stop(grace: TimeInterval) async -> Bool { true }
    func stopNow(grace: TimeInterval) -> Bool { true }
    func interrupt() {}
}

private struct SiteRecordingStarter: SimulatorRecordingStarting {
    func start(udid: String, outputPath: String, maximumDuration: TimeInterval,
               onExit: @escaping @Sendable (Int32) -> Void) throws(SimulatorControlError) -> any SimulatorRecordingHandle {
        SiteRecording()
    }
}

private struct SiteGit: GitRunning {
    func refusal(for repository: String) async -> SafeGit.Refusal? { nil }

    func run(_ arguments: [String], in repository: String, timeout: TimeInterval) async throws(GitCommandError) -> String {
        let name = (repository as NSString).lastPathComponent
        switch arguments.first {
        case "status":
            return name == "atlas"
                ? "# branch.head feature/checkout-redesign\n# branch.upstream origin/feature/checkout-redesign\n# branch.ab +3 -1\n1 .M x\n1 M. y\n? z\n"
                : "# branch.head main\n# branch.upstream origin/main\n# branch.ab +0 -0\n"
        case "for-each-ref":
            if arguments.contains("refs/remotes") { return "refs/remotes/origin/main\n" }
            if arguments.contains(where: { $0.hasPrefix("--merged") }) { return "refs/heads/main\nrefs/heads/fix/login\n" }
            var refs = "refs/heads/main\u{0}origin/main\u{0}\u{0}1796700000\u{0}c1\n"
            if name == "notes-app" { refs += "refs/heads/spike\u{0}\u{0}\u{0}1796600000\u{0}c2\nrefs/stash\u{0}\u{0}\u{0}1796600000\u{0}c3\n" }
            return refs
        case "worktree": return "worktree \(repository)\nbranch refs/heads/main\n\n"
        case "symbolic-ref": return "origin/main\n"
        case "rev-list": return "c2\n"
        case "config": return "user.email\ndev@example.com\u{0}commit.gpgsign\n\(name == "atlas")\u{0}"
        default: return ""
        }
    }
}

@MainActor
final class SiteDeveloperShotTests: SiteFeatureShotCase {
    private func developerPage<Content: View, Actions: View>(_ tab: DeveloperTab, @ViewBuilder actions: () -> Actions,
                                                              @ViewBuilder body: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: PocketSpacing.l) {
            PocketPageHeading(title: "\(PocketPage.developer.localizedTitle)", subtitle: tab.subtitle, icon: PocketPage.developer.icon, accessory: actions)
                .pocketPageSections(DeveloperTab.allCases.map { GlassTab(id: $0, title: $0.localizedTitle, symbol: $0.symbol) },
                                    selection: .constant(tab), label: "Bölüm")
            body()
        }
        .pocketPage()
    }

    func testSimulators() async throws {
        let recordings = SimulatorRecordings(makeStarter: { SiteRecordingStarter() }, busy: { _ in }, fileExists: { _ in true })
        let model = SimulatorPanelModel(controller: SimulatorController(runner: SiteSimctl(), lastUsedFallback: { _ in nil }),
                                        defaults: temporaryDefaults(), recordings: recordings,
                                        outputFolder: { FileManager.default.temporaryDirectory.path }, reveal: { _ in })
        await model.load()
        // The booted iPhone with a clean status bar and a screen recording running for 12 seconds.
        let booted = try XCTUnwrap(model.inventory.devices.first(where: \.isBooted))
        _ = await model.perform(.overrideStatusBar, on: booted)
        _ = try await recordings.start(booted, folder: FileManager.default.temporaryDirectory.path, now: Date().addingTimeInterval(-12))
        model.notice = nil
        try page("developer-simulators", page: .developer, height: 600) {
            developerPage(.simulators, actions: { DeveloperSimulatorsActions(model: model) }) { DeveloperSimulatorsView(model: model) }
        }
    }

    func testProjects() async throws {
        let home = NSHomeDirectory()
        let paths = ["atlas", "notes-app", "api-server", "web-client"].map { home + "/Projects/" + $0 }
        let footprints = [SystemDataProjectFootprint(path: paths[0], name: "", items: [], bytes: 1_840_000_000, idleDays: 0, isDeleted: false)]
        let servers = [
            LocalServer(owner: PortOwner(pid: 41, command: "node", sockets: [ListeningSocket(transport: .tcp, address: "*", port: 5173, isIPv6: false)]),
                        workingDirectory: paths[0], kind: .vite),
            LocalServer(owner: PortOwner(pid: 42, command: "ollama", sockets: [ListeningSocket(transport: .tcp, address: "127.0.0.1", port: 11434, isIPv6: false)]),
                        workingDirectory: nil, kind: .ollama),
        ]
        let model = ProjectsBoardModel(scanner: GitProjectScanner(runner: SiteGit()), findRepositories: { _ in GitRepositorySearchResult(repositories: paths) }, footprints: { footprints },
                                       scanServers: { LocalServerScan(servers: servers, lanAddress: "192.0.2.24") })
        await model.load()
        try page("developer-projects", page: .developer, height: 600) {
            developerPage(.projects, actions: { DeveloperProjectsActions(model: model) }) { DeveloperProjectsView(model: model) { _ in (.gone, nil) } }
        }
    }

    /// Geliştirici › Araç Zinciri from a fixed report: one installed Xcode, the selected toolchain, a PATH with a
    /// duplicate and a missing folder, where three commands resolve, and two version managers. Only the Xcode icon
    /// comes from this Mac (an Xcode that is not installed would show a blank document icon).
    func testToolchain() async throws {
        let home = "/Users/me"
        let texts = ["/etc/paths": "/usr/local/bin\n/usr/bin\n/bin\n/usr/sbin\n/sbin\n",
                     home + "/.zprofile": "eval \"$(/opt/homebrew/bin/brew shellenv)\"\n",
                     home + "/.zshrc": "export PATH=\"$HOME/.cargo/bin:/usr/bin:$PATH\"\neval \"$(mise activate zsh)\"\n"]
        let files = ShellPath.Files(read: { texts[$0] }, directoryContents: { _ in [] }, isDirectory: { !$0.hasPrefix(home + "/.cargo") })
        let report = ToolchainReport(
            xcodes: [XcodeInstallation(path: "/Applications/Xcode.app", version: "27.2", build: "19C52")],
            selectedDeveloperDirectory: "/Applications/Xcode.app/Contents/Developer",
            commandLineTools: CommandLineTools(version: "27.2.0.0.1.1764812424"),
            swift: .success(SwiftCompilerVersion(version: "6.3.1", build: "swiftlang-6.3.1.2.5", target: "arm64-apple-macosx27.0")),
            path: ShellPath.analyze(home: home, shell: .zsh, files: files),
            commands: [CommandResolution(command: "swift", path: "/usr/bin/swift", target: nil),
                       CommandResolution(command: "git", path: "/opt/homebrew/bin/git", target: "/opt/homebrew/Cellar/git/2.53.0/bin/git"),
                       CommandResolution(command: "node", path: nil, target: nil)],
            managers: [VersionManager(kind: .homebrew, location: "/opt/homebrew/bin/brew", isInPath: true),
                       VersionManager(kind: .mise, location: home + "/.local/bin/mise", isInPath: false)])
        let sizes: [String: Int64] = ["/Applications/Xcode.app": 12_400_000_000]
        let model = ToolchainModel(inspect: { report }, measure: { path in sizes[path].map { .known($0) } })
        await model.load()
        for _ in 0..<40 where model.xcodeSizes.count < sizes.count { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(model.xcodeSizes.count, sizes.count, "the Xcode row is drawn with its size")
        try page("developer-toolchain", page: .developer, height: 1_400) {
            developerPage(.toolchain, actions: { DeveloperToolchainActions(model: model) }) { DeveloperToolchainView(model: model) }
        }
    }
}

// MARK: - Port Yöneticisi

@MainActor
final class SitePortsShotTests: SiteFeatureShotCase {
    func testPortList() throws {
        func socket(_ port: Int, _ address: String = "*") -> ListeningSocket { ListeningSocket(transport: .tcp, address: address, port: port, isIPv6: false) }
        let home = NSHomeDirectory()
        let servers = [
            LocalServer(owner: PortOwner(pid: 41, command: "node", sockets: [socket(5173)]), workingDirectory: home + "/Projects/atlas", kind: .vite),
            LocalServer(owner: PortOwner(pid: 77, command: "node", sockets: [socket(3000, "127.0.0.1")]), workingDirectory: home + "/Projects/notes-app", kind: .next),
            LocalServer(owner: PortOwner(pid: 42, command: "ollama", sockets: [socket(11434, "127.0.0.1")]), workingDirectory: nil, kind: .ollama),
            LocalServer(owner: PortOwner(pid: 310, command: "postgres", sockets: [socket(5432, "127.0.0.1")]), workingDirectory: nil, kind: nil),
        ]
        try shoot("ports", width: 980, tint: PocketPage.network.tint) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(servers.enumerated()), id: \.element.id) { index, server in
                    if index > 0 { Divider() }
                    PortOwnerRow(server: server, lanAddress: "192.168.1.24", stop: {}, share: { _ in })
                }
            }
            .padding(.horizontal, PocketSpacing.l).padding(.vertical, PocketSpacing.s)
            .pocketCard(padding: 0)
        }
    }
}

// MARK: - USB ve Thunderbolt

@MainActor
final class SitePeripheralsShotTests: SiteFeatureShotCase {
    func testDependencies() async throws {
        let dock: UInt64 = 0x036AC47D4D40D800
        let nodes: [CableRegistryNode] = [
            .init(id: 10, name: "Backup SSD", kind: .thunderbolt, thunderboltUID: dock),
            .init(id: 11, parents: [10], name: "IOThunderboltPort@8"),
            .init(id: 12, name: "pci-bridge", thunderboltEntryID: 11),
            .init(id: 13, parents: [12], name: "Backup SSD Media", kind: .media),
            .init(id: 20, name: "Tablet", kind: .usb),
            .init(id: 30, name: "Ethernet", kind: .network, builtIn: true, bsdName: "en0"),
        ]
        let inventory = CableInventory(nodes: nodes, connections: CableTopology.connections(in: nodes), endpoints: [
            .init(id: "disk:backup", name: "Backup SSD", kind: .storage, registryIDs: [13], detail: "/Volumes/Backup SSD", active: true),
            .init(id: "network:en0", name: "Ethernet", kind: .network, registryIDs: [30], detail: "en0", active: true, isDefault: true),
            .init(id: "display:ext", name: "External Display", kind: .display, detail: "3440 × 1440", active: true),
        ])
        let users = [DiskUser(pid: 812, command: "Video Editor", files: ["/Volumes/Backup SSD/Projects/Trailer.project", "/Volumes/Backup SSD/Media/A001.mov"])]
        let impact = CableImpactModel(read: { inventory }, scan: { connection, inventory, extra, manual in
            CableImpactReport(connectionID: connection.id, capturedAt: .now,
                              affected: CableTopology.affected(connection: connection, inventory: inventory, additionalConnections: extra, manualEndpoints: manual),
                              diskUsers: ["disk:backup": users], sessions: [:], issues: [])
        }, stillPresent: { _ in true }, registry: { .init(nodes: nodes, complete: true) })
        let ports = [
            ThunderboltPort(id: "1", receptacle: "1", speed: .init(gigabitsPerSecond: 40, isMaximum: true), devices: []),
            ThunderboltPort(id: "2", receptacle: "2", speed: .init(gigabitsPerSecond: 40, isMaximum: true), devices: []),
            ThunderboltPort(id: "3", receptacle: "3", speed: .init(gigabitsPerSecond: 40, isMaximum: false), devices: [
                ThunderboltDevice(id: "0x036AC47D4D40D800", name: "Backup SSD", vendor: "Example Storage",
                                  speed: .init(gigabitsPerSecond: 40, isMaximum: false), depth: 0)]),
            ThunderboltPort(id: "4", receptacle: "4", speed: .init(gigabitsPerSecond: 40, isMaximum: true), devices: []),
        ]
        let usb = [USBDevice(id: 20, parentID: nil, name: "Tablet", vendor: "Example Inc.", vendorID: 0x05AC, productID: 0x12AB,
                             linkSpeed: 480_000_000, powerMilliamps: 1_600, deviceClass: 0, interfaceClasses: [6])]
        let model = PeripheralsModel(readUSB: { usb }, readThunderbolt: { ports }, hardwareChanges: { AsyncStream { $0.finish() } },
                                     impact: impact, defaults: temporaryDefaults())
        await model.reload()
        await model.select(.thunderboltDevice(uid: dock))
        for _ in 0..<100 where model.impact.report == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNotNil(model.impact.report)
        try page("usb-thunderbolt", page: .tools, height: 640) { PeripheralsView(model: model, observesHardware: false) }
    }
}

// MARK: - Uygulamalar

@MainActor
final class SiteApplicationsShotTests: SiteFeatureShotCase {
    /// The uninstall plan of a made-up app: the app, its caches and its user data, as the planner would list them.
    func testUninstallPlan() async throws {
        let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        let library = home.appending(path: "Library", directoryHint: .isDirectory)
        func identity(_ bytes: Int64) -> FileIdentity {
            FileIdentity(device: 1, inode: UInt64(bytes), size: bytes, modifiedSeconds: 1_800_000_000, modifiedNanoseconds: 0, mode: 0o40755, links: 2)
        }
        func candidate(_ title: String, _ url: URL, root: URL, userData: Bool = false, application: Bool = false) -> UninstallCandidate {
            UninstallCandidate(title: title, containsUserData: userData,
                               request: FileTrashRequest(url: url, identity: identity(Int64(url.path.count) * 1_000_000), root: root, applicationBundle: application))
        }
        // A bundle that exists, so the plan's process check and icon have something to read; the rows below show the
        // usual /Applications path instead.
        let bundle = FileManager.default.temporaryDirectory.appending(path: "site-app-\(UUID().uuidString)/Pixel Editor.app", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: bundle.appending(path: "Contents"), withIntermediateDirectories: true)
        try (["CFBundleIdentifier": "com.example.PixelEditor", "CFBundleName": "Pixel Editor", "CFBundlePackageType": "APPL",
              "CFBundleExecutable": "PixelEditor"] as NSDictionary).write(to: bundle.appending(path: "Contents/Info.plist"))
        try FileManager.default.createDirectory(at: bundle.appending(path: "Contents/MacOS"), withIntermediateDirectories: true)
        try Data().write(to: bundle.appending(path: "Contents/MacOS/PixelEditor"))
        addTeardownBlock { try? FileManager.default.removeItem(at: bundle.deletingLastPathComponent()) }
        NSWorkspace.shared.setIcon(appIcon("paintbrush.pointed.fill", .systemPink), forFile: bundle.path)
        let installed = URL(fileURLWithPath: "/Applications/Pixel Editor.app")
        let application = InstalledApplication(url: bundle, name: "Pixel Editor",
                                               bundleID: "com.example.PixelEditor", version: "4.2.1", build: "421", channel: .sparkle,
                                               identity: try FileIdentity.read(bundle), sipProtected: false)
        let plan = UninstallPlan(application: application, candidates: [
            candidate("Pixel Editor", installed, root: URL(fileURLWithPath: "/Applications"), application: true),
            candidate("Caches", library.appending(path: "Caches/com.example.PixelEditor"), root: library),
            candidate("Logs", library.appending(path: "Logs/Pixel Editor"), root: library),
            candidate("Saved Application State", library.appending(path: "Saved Application State/com.example.PixelEditor.savedState"), root: library),
            candidate("Preferences", library.appending(path: "Preferences/com.example.PixelEditor.plist"), root: library, userData: true),
            candidate("Application Support", library.appending(path: "Application Support/Pixel Editor"), root: library, userData: true),
        ], createdAt: Date(), home: home)
        let model = ApplicationWorkspaceModel()
        let preparation = model.uninstallPreparation(for: application)
        await preparation.refresh()
        try page("applications-uninstall", page: .applications, width: 860, height: 780) {
            UninstallPlanView(plan: plan, model: model, preparation: preparation)
        }
    }
}

// MARK: - Alan Haritası

@MainActor
final class SiteSpaceMapShotTests: SiteFeatureShotCase {
    func testSpaceMap() async throws {
        // Under /Users/Shared so the path the page prints is short and personal to nobody.
        let root = URL(fileURLWithPath: "/Users/Shared/Archive", isDirectory: true)
        try XCTSkipIf(FileManager.default.fileExists(atPath: root.path), "\(root.path) exists; not touching it")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let canonical = try canonicalFileURL(root)
        let files: [(String, Double, UInt8)] = [
            ("Videos/holiday-clip.mov", 96, 1), ("Videos/holiday-clip copy.mov", 96, 1), ("Videos/interview.mov", 64, 2),
            ("Projects/atlas/build/atlas.app", 72, 3), ("Projects/notes-app/node_modules/pack.bin", 48, 4), ("Projects/api-server/data.db", 24, 5),
            ("Photos/2026/trip.heic", 40, 6), ("Photos/2025/archive.zip", 56, 7), ("Documents/report.pdf", 12, 8),
            ("Downloads/installer.dmg", 52, 9), ("Downloads/old-backup.zip", 30, 10), ("Music/album.flac", 28, 11),
        ]
        for (path, megabytes, byte) in files {
            let url = canonical.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: byte, count: Int(megabytes * 1_048_576)).write(to: url)
        }
        let model = AreaMapModel(defaults: temporaryDefaults())
        model.scan(canonical)
        await model.waitUntilIdle()
        model.mode = .map
        try page("space-map", page: .diskManager, height: 760) {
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

// MARK: - İstatistik Çubuğu

@MainActor
final class SiteMenuBarShotTests: SiteFeatureShotCase {
    func testPreview() async throws {
        let model = await fakeModel()
        let history = MenuBarHistory()
        for step in 0..<60 { history.record(SiteScreenshotTests.snapshot(step: step)) }
        let modules: [MenuBarModule] = [.cpu, .memory, .network, .disk, .power]
        let preferences = MenuBarPreferences(layout: .separate, order: modules, enabled: Set(modules), ownItems: Set(modules))
        let service = AIUsageService(defaults: temporaryDefaults(), cacheURL: nil)
        let provider = MenuBarImageProvider(model: model, preferences: preferences, history: history, aiUsage: service)
        try shoot("menubar-preview", width: 900, tint: PocketPage.menuBar.tint) {
            MenuBarPreviewCanvas(provider: provider, pane: .constant(.general))
        }
    }

    /// The AI Usage item with two Claude accounts and one Codex account: the Claude accounts are told apart by their
    /// own part of the name (the default one as Main), drawn on the preview's light or dark bar.
    func testAIUsageItem() async throws {
        let model = await fakeModel()
        let now = Date()
        let accounts = [AIUsageAccount(name: "Claude", source: .claudeProfile(directory: "/tmp/site-fixture/claude", service: nil)),
                        AIUsageAccount(name: "Claude (work)", source: .claudeProfile(directory: "/tmp/site-fixture/work", service: nil)),
                        AIUsageAccount(name: "Codex", source: .codexFile(path: "/tmp/site-fixture/codex/auth.json"))]
        let service = AIUsageService(defaults: temporaryDefaults(), cacheURL: nil)
        var settings = AIUsageSettings()
        settings.accounts = accounts
        service.setSettings(settings)
        service.setFixtureBoards(Dictionary(uniqueKeysWithValues: zip(accounts, [38.0, 72, 18]).map { account, used in
            let limit = UsageLimit(id: "session", label: "Session", percentUsed: used, resetsAt: now.addingTimeInterval(7_200), severity: .normal)
            return (account.id, UsageBoard(snapshots: [UsageSnapshot(provider: account.provider.providerID, fetchedAt: now, limits: [limit], status: .ok)]))
        }))
        let modules: [MenuBarModule] = [.cpu, .memory, .aiUsage]
        let preferences = MenuBarPreferences(layout: .separate, order: modules, enabled: Set(modules), ownItems: Set(modules))
        let history = MenuBarHistory()
        for step in 0..<60 { history.record(SiteScreenshotTests.snapshot(step: step)) }
        let provider = MenuBarImageProvider(model: model, preferences: preferences, history: history, aiUsage: service)
        try shoot("menubar-ai-usage", width: 900, tint: PocketPage.menuBar.tint) {
            MenuBarPreviewCanvas(provider: provider, pane: .constant(.general))
        }
    }
}
