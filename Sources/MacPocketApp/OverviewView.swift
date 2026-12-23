import AppKit
import MacPocketClipboard
import MacPocketCore
import MacPocketProcesses
import MacPocketShared
import MacPocketUI
import SwiftUI
import SystemConfiguration

/// Genel Bakış: a dashboard of twelve equal tiles, eight live readings first and then four with small controls.
/// Twelve divides evenly into 2, 3 and 4 columns; when a module's tile is absent, the last tile spans the free
/// columns, so no row ends in a hole (`OverviewGrid`).
struct OverviewView: View {
    @ObservedObject private var modules = PocketModuleRuntime.shared
    var model: PocketModel
    var applications: ApplicationWorkspaceModel
    let navigation: PocketNavigation
    /// Shown under the heading. Injectable so images for the public site can use a neutral name.
    var computerName: String = OverviewView.computerName
    /// Replaces the live health report; for images and previews only.
    var healthReport: HealthReport?
    /// Replaces the modules that are on, for the tiles; for images and previews only.
    var availableModules: Set<PocketModule>?
    /// Which cores are performance and efficiency cores. Injectable so images for the public site match their made-up readings.
    var cpuTopology: CPUTopology = .current
    @State private var width: CGFloat = 0
    /// Injectable for images; the app uses the shared model.
    var whatsNew = WhatsNewModel.shared
    @Environment(\.openWindow) private var openWindow

    /// The computer name only changes from System Settings; reading it per render is wasted IPC.
    private static let computerName = SCDynamicStoreCopyComputerName(nil, nil) as String? ?? String(localized: "Mac’in")
    private static let osVersion: String = {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "macOS \(version.majorVersion).\(version.minorVersion)" + (version.patchVersion > 0 ? ".\(version.patchVersion)" : "")
    }()

    private var columnCount: Int { width >= 1180 ? 4 : width >= 840 ? 3 : 2 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PocketSpacing.l) {
                PocketPageHeading(title: "Genel Bakış", subtitle: "\(computerName) · \(Self.osVersion)", icon: PocketPage.overview.icon) {
                    OverviewHealthBadge(model: model, navigation: navigation, report: healthReport)
                }
                // Re-evaluated every few seconds so readings that stop arriving show up without waiting for a redraw.
                TimelineView(.periodic(from: .now, by: 5)) { timeline in
                    switch OverviewBanner.make(paused: model.paused, error: model.error, lastUpdate: model.lastUpdate,
                                               refreshSeconds: model.refreshSeconds, now: timeline.date) {
                    case .none: EmptyView()
                    case .error(let message): PocketMessage(message, tone: .critical)
                    case .paused: PocketMessage("Canlı ölçüm duraklatıldı; değerler güncel değil.", tone: .warning)
                    case .stale: PocketMessage("Ölçümler güncellenmiyor; değerler eski olabilir.", tone: .warning)
                    }
                }
                if let card = whatsNew.visibleCard() {
                    WhatsNewOverviewCard(card: card, show: { showWhatsNew(since: card.since, openWindow: openWindow) },
                                         dismiss: { whatsNew.dismissCard() })
                }
                if modules.available.contains(.forgottenProcesses) {
                    ForgottenOverviewCard(service: .shared, open: { navigation.open(PerformanceTab.processes) })
                }
                if modules.available.contains(.developer) {
                    DeveloperStorageSuggestionCard(service: .shared, model: model,
                                                   open: { navigation.open(DeveloperTab.storageLocation) })
                }
                let tiles = visibleTiles
                VStack(alignment: .leading, spacing: PocketSpacing.l) {
                    ForEach(Array(OverviewGrid.rows(count: tiles.count, columns: columnCount).enumerated()), id: \.offset) { _, row in
                        HStack(alignment: .top, spacing: PocketSpacing.l) {
                            // Identified by the tile, so a tile keeps its state when another one comes or goes.
                            ForEach(row.map { (tile: tiles[$0.index], span: $0.span) }, id: \.tile) { cell in
                                tile(cell.tile).frame(width: OverviewGrid.width(span: cell.span, columns: columnCount, total: width,
                                                                                spacing: PocketSpacing.l))
                            }
                        }
                    }
                }
            }
            .padding(PocketSpacing.page)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background {
                GeometryReader { proxy in
                    Color.clear
                        .onAppear { width = proxy.size.width - PocketSpacing.page * 2 }
                        .onChange(of: proxy.size.width) { _, value in width = value - PocketSpacing.page * 2 }
                }
            }
        }
        .task { if !applications.loaded { await applications.load() } }
    }

    private var visibleTiles: [OverviewTile] {
        let available = availableModules ?? modules.available
        return OverviewTile.allCases.filter { $0 != .clipboard || available.contains(.clipboard) }
    }

    @ViewBuilder private func tile(_ tile: OverviewTile) -> some View {
        switch tile {
        case .cpu: CPUTile(model: model, navigation: navigation, hostTopology: cpuTopology)
        case .gpu: GPUTile(model: model, navigation: navigation)
        case .memory: MemoryTile(model: model, navigation: navigation)
        case .disk: DiskTile(model: model, navigation: navigation)
        case .network: NetworkTile(model: model, navigation: navigation)
        case .connection: ConnectionTile(model: model, navigation: navigation)
        case .power: PowerTile(model: model, navigation: navigation)
        case .system: SystemTile(model: model, navigation: navigation)
        case .keepAwake: KeepAwakeTile(model: model, navigation: navigation)
        case .clipboard: ClipboardTile(navigation: navigation)
        case .applications:
            ApplicationsTile(applications: applications, navigation: navigation,
                             openUpdates: { applications.section = .updates; navigation.select(.applications) })
        case .quickSettings: QuickSettingsTile(navigation: navigation)
        }
    }

}

/// One glanceable verdict instead of a wall of numbers, from the shared health report. A view of its own: it is the
/// only part of the page header that reads each sample, so a sample redraws the badge and not the whole page.
private struct OverviewHealthBadge: View {
    var model: PocketModel
    let navigation: PocketNavigation
    /// Replaces the live health report; for images and previews only.
    var report: HealthReport?

    var body: some View {
        let verdict = OverviewVerdict.make(report: report ?? model.system.map { MenuBarInsights.shared.health($0, processes: model.processes) })
        Button { navigation.open(PerformanceTab.overview) } label: {
            PocketStatusBadge(text: verdict.title, systemImage: verdict.symbol, tone: verdict.tone)
                .font(.callout)
                .contentTransition(.opacity)
        }
        .buttonStyle(.plain)
        .help(verdict.details.isEmpty ? String(localized: "Sistem sağlığı ayrıntılarını aç") : verdict.details.joined(separator: "\n"))
    }
}

// MARK: - Tile colours

/// One colour per tile, so twelve tiles read as twelve things. The colours are this page's own: the shared tokens
/// (`PocketTheme.memory`, `PocketPage.network.tint`, `MenuBarModule.x.tint`) also paint the sidebar, the menu bar
/// and other pages, where four purples and two cyans are not a problem. Chosen so no two similar hues touch in the
/// 4-, 3- or 2-column grid. Memory's raspberry is the system pink pulled toward purple, apart from the upload and critical reds.
extension OverviewDestination {
    var tint: Color {
        switch self {
        case .cpu: PocketPage.performance.tint      // cyan, the System Monitor colour
        case .gpu: .yellow
        case .memory: Color.pink.mix(with: .purple, by: 0.3)   // raspberry: away from the upload and critical reds
        case .disk: PocketTheme.disk                // green
        case .network: .indigo
        case .connection: .teal
        case .power: PocketPage.power.tint          // orange
        case .system: .gray
        case .keepAwake: PocketTheme.keepAwake      // brown, the coffee cup
        case .clipboard: .purple
        case .applications: .mint
        case .quickSettings: .blue
        }
    }

    /// The tint for lines and rings on the card: pale tints (yellow, mint) are pulled toward the label colour so a
    /// graph still stands out from the card in light mode.
    var graphTint: Color {
        switch self {
        case .gpu, .applications: tint.mix(with: .primary, by: 0.3)
        default: tint
        }
    }
}

// MARK: - Tile chrome

/// The one tile layout every dashboard box uses: header, a large value, a caption and a bottom band
/// of fixed height (graph, bar or controls), all at the same size. Tiles are content, not controls: a plain
/// card, never glass.
private struct DashboardTile<Accessory: View, Value: View, Bottom: View>: View {
    let title: LocalizedStringKey
    let icon: String
    let tint: Color
    let open: () -> Void
    /// The page the tile opens, for its help text ("Sistem İzleme’yi aç").
    var destinationName: String = ""
    /// A tile that only shows a reading opens its page from the reading too; a tile with controls inside keeps the
    /// header as its one target so a click never lands on the wrong thing.
    var valueOpens = false
    @ViewBuilder var accessory: () -> Accessory
    @ViewBuilder var value: () -> Value
    @ViewBuilder var bottom: () -> Bottom
    @State private var hovering = false
    @PocketReduceMotion private var reduceMotion

    static var height: CGFloat { 196 }
    static var bottomHeight: CGFloat { 40 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: PocketSpacing.s) {
                Button(action: open) {
                    HStack(spacing: PocketSpacing.s) {
                        PocketIconTile(symbol: icon, tint: tint, size: PocketIconSize.compact)
                        Text(title).font(.headline).lineLimit(1)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                            .opacity(hovering ? 1 : 0.4)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(destinationName.isEmpty ? Text("\(Text(title)) ayrıntılarını aç") : Text("\(destinationName) sayfasını aç"))
                Spacer(minLength: PocketSpacing.s)
                accessory()
            }
            .frame(height: 28)
            Spacer(minLength: PocketSpacing.s)
            if valueOpens {
                // VoiceOver reaches the page from the header button; the reading itself stays a reading.
                value().contentShape(Rectangle()).onTapGesture(perform: open)
            } else {
                value()
            }
            Spacer(minLength: PocketSpacing.s)
            bottom()
                .frame(maxWidth: .infinity, minHeight: Self.bottomHeight, maxHeight: Self.bottomHeight, alignment: .bottomLeading)
        }
        .padding(PocketSpacing.l)
        .frame(maxWidth: .infinity, minHeight: Self.height, maxHeight: Self.height, alignment: .topLeading)
        .pocketCard(padding: 0)
        // Hover lights the tile with its own color instead of growing it: nothing moves under the pointer,
        // and the edge plus the chevron say "this opens".
        .overlay {
            let shape = RoundedRectangle(cornerRadius: PocketRadius.large, style: .continuous)
            shape.fill(tint.opacity(hovering ? 0.06 : 0))
                .overlay { shape.strokeBorder(tint.opacity(hovering ? 0.5 : 0), lineWidth: 1) }
                .allowsHitTesting(false)
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: hovering)
        .onHover { hovering = $0 }
        // The Mac's secondary click offers the same way in as the header.
        .contextMenu {
            Button(action: open) {
                destinationName.isEmpty ? Text("\(Text(title)) ayrıntılarını aç") : Text("\(destinationName) sayfasını aç")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(title))
    }
}

extension DashboardTile where Accessory == EmptyView {
    init(title: LocalizedStringKey, icon: String, tint: Color, open: @escaping () -> Void, destinationName: String = "",
         valueOpens: Bool = false, @ViewBuilder value: @escaping () -> Value, @ViewBuilder bottom: @escaping () -> Bottom) {
        self.init(title: title, icon: icon, tint: tint, open: open, destinationName: destinationName, valueOpens: valueOpens,
                  accessory: { EmptyView() }, value: value, bottom: bottom)
    }
}

/// Large number plus a one-line caption. Values that change rarely roll when they change; live readings that
/// update every refresh don't animate (measured: the rolling animation on every tick took the dashboard from
/// ~8 % to 40–55 % CPU).
private struct TileValue: View {
    let value: String
    let caption: String
    var tint: Color = .primary
    var rolls = false
    /// The full message when the caption reports a failure: shown in the warning colour, with the detail as help.
    var problem: String?
    /// Help for the reading when nothing failed.
    var help: String?
    /// Lines the caption may wrap to before it truncates; a tile with a side visual (Disk's ring) needs two.
    var captionLines = 1
    @PocketReduceMotion private var reduceMotion

    /// A text style, so the value follows the system's text size like the rest of the tile.
    static let font = Font.system(.largeTitle, design: .rounded, weight: .semibold)

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: value)
                .font(Self.font)
                .monospacedDigit()
                .foregroundStyle(tint)
                .lineLimit(1).minimumScaleFactor(0.6)
                .contentTransition(rolls && !reduceMotion ? .numericText() : .identity)
                .animation(rolls && !reduceMotion ? .snappy(duration: 0.35) : nil, value: value)
            Text(verbatim: caption)
                .font(.subheadline).foregroundStyle(problem == nil ? Color.secondary : PocketTone.warning.readableTextColor)
                .lineLimit(captionLines).truncationMode(.tail)
                .fixedSize(horizontal: false, vertical: captionLines > 1)
        }
        .help(problem ?? help ?? "")
        .accessibilityElement(children: .combine)
    }
}

/// A capacity bar. It does not animate: several tiles feed it live readings, and per-tick animation is what
/// made the dashboard expensive (see `TileValue`).
private struct TileBar: View {
    let fraction: Double
    let tint: Color
    /// The bar keeps its tile's colour unless the tile passes a `StatusScale` warning or critical level.
    var level: MenuBarLevel?
    /// What the bar measures, spoken by VoiceOver together with its value.
    var label: LocalizedStringKey = ""
    /// The level in words for VoiceOver, so the colour is never the only signal.
    var note: String? = nil
    /// What VoiceOver reads instead of a percentage, for bars that are not a share of something (Wi-Fi signal).
    var spokenValue: String? = nil
    var height: CGFloat = 8

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.1))
                Capsule().fill(pocketStatusColor(level, tint: tint).gradient)
                    .frame(width: OverviewBarGeometry.fillWidth(fraction: fraction, total: proxy.size.width))
            }
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue([spokenValue ?? pocketPercent(min(1, max(0, fraction)) * 100), note ?? pocketLevelNote(level)]
            .compactMap { $0 }.joined(separator: ", "))
    }
}

/// A sparkline above a one-line footnote: the bottom band of most reading tiles.
private struct TileGraph<Graph: View>: View {
    let footnote: String
    var level: MenuBarLevel? = nil
    @ViewBuilder var graph: () -> Graph

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
            graph().frame(maxHeight: .infinity)
            TileFootnote(text: footnote, level: level)
        }
    }
}

/// One line under a graph. At a warning or critical level it gets the level's symbol and colour, so the state stands
/// apart from a tile whose own colour is close to red (Memory's pink).
private struct TileFootnote: View {
    let text: String
    var level: MenuBarLevel? = nil
    var body: some View {
        let alarm = level == .warning || level == .critical
        HStack(spacing: PocketSpacing.xs) {
            if alarm { Image(systemName: "exclamationmark.triangle.fill").accessibilityHidden(true) }
            // A blank line keeps the band's layout while there is nothing to say yet.
            Text(verbatim: text.isEmpty ? " " : text)
        }
        .font(.caption).monospacedDigit()
        .foregroundStyle(alarm ? PocketTone(status: level).readableTextColor : .secondary)
        .lineLimit(1).truncationMode(.tail)
    }
}

/// One bar per logical CPU, drawn in a single `Canvas` so 16 or 24 cores cost one view, not 24. Efficiency and
/// performance cores take the colours of System Monitor's core chart (`pocketCoreColor`); the kinds come from
/// `CPUTopology`, indexed like `cpuCorePercents`. A Mac with one kind of core draws one colour.
private struct CoreLoadStrip: View {
    let percents: [Double]
    let tint: Color
    var topology: CPUTopology = .current

    var body: some View {
        Canvas { context, size in
            guard !percents.isEmpty else { return }
            let gap: CGFloat = percents.count > 24 ? 1 : 2
            let width = max(1, (size.width - gap * CGFloat(percents.count - 1)) / CGFloat(percents.count))
            for (index, percent) in percents.enumerated() {
                let x = CGFloat(index) * (width + gap)
                context.fill(Path(roundedRect: CGRect(x: x, y: 0, width: width, height: size.height), cornerRadius: 1.5),
                             with: .color(.primary.opacity(0.1)))
                let filled = size.height * CGFloat(min(1, max(0, percent / 100)))
                guard filled >= 0.5 else { continue }
                context.fill(Path(roundedRect: CGRect(x: x, y: size.height - filled, width: width, height: filled), cornerRadius: 1.5),
                             with: .color(pocketCoreColor(topology.kind(at: index), performance: tint)))
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Çekirdek başına yük")
        .accessibilityValue(OverviewText.spokenCores(percents, kinds: topology.hasEfficiencyCores ? topology.kinds : nil))
    }
}

/// "P 12 · E 4" beside the strip, with the strip's colours, so the colour is not the only thing telling the kinds
/// apart. Nothing on a Mac with one kind of core.
private struct CoreKindLegend: View {
    let tint: Color
    var topology: CPUTopology = .current

    var body: some View {
        if topology.hasEfficiencyCores {
            HStack(spacing: PocketSpacing.s) {
                item("P \(topology.performanceCount)", color: pocketCoreColor(.performance, performance: tint))
                item("E \(topology.efficiencyCount)", color: pocketCoreColor(.efficiency, performance: tint))
            }
            .font(.caption.weight(.medium)).monospacedDigit()
            .foregroundStyle(.secondary)
            .fixedSize()
            .help(Text("P: \(topology.performanceCount) performans çekirdeği · E: \(topology.efficiencyCount) verimlilik çekirdeği"))
            .accessibilityHidden(true)
        }
    }

    private func item(_ text: String, color: Color) -> some View {
        HStack(spacing: 3) {
            RoundedRectangle(cornerRadius: 1.5).fill(color).frame(width: 4, height: 9)
            Text(verbatim: text)
        }
    }
}

/// The hottest sensor over the menu bar history (about three minutes), on a scale that fits its own range.
@MainActor private func temperatureSparkline(_ history: MenuBarHistory, color: Color) -> PocketSparkline {
    let values = history.samples.suffix(60).compactMap(\.temperature)
    let low = values.min() ?? 0, high = values.max() ?? 0
    return PocketSparkline(values: values, color: color, ceiling: max(high + 5, low + 15), floor: max(0, low - 5))
}

// MARK: - Monitoring tiles

private struct CPUTile: View {
    var model: PocketModel
    let navigation: PocketNavigation
    let hostTopology: CPUTopology
    private var open: () -> Void { { OverviewDestination.cpu.open(in: navigation) } }
    private var destinationName: String { OverviewDestination.cpu.pageName }

    var body: some View {
        let system = model.system
        let caption = OverviewText.cpuCaption(user: system?.cpuUserPercent, system: system?.cpuSystemPercent,
                                              coreCount: system?.logicalCPUCount)
        let tint = OverviewDestination.cpu.tint
        DashboardTile(title: "İşlemci", icon: "cpu", tint: tint, open: open, destinationName: destinationName, valueOpens: true) {
            TileValue(value: model.cpuLabel, caption: caption)
        } bottom: {
            VStack(spacing: PocketSpacing.xs) {
                PocketSparkline(values: model.samples.suffix(60).map(\.cpuTotal), color: tint).frame(maxHeight: .infinity)
                let percents = system?.cpuCorePercents ?? []
                // Kinds are only trusted when they describe exactly the cores measured; a wrong P/E label is worse
                // than one colour. No legend before the first per-core reading.
                let topology = hostTopology.kinds.count == percents.count
                    ? hostTopology : CPUTopology(kinds: Array(repeating: .performance, count: percents.count))
                HStack(spacing: PocketSpacing.s) {
                    CoreLoadStrip(percents: percents, tint: tint, topology: topology).frame(height: 12)
                    if !percents.isEmpty { CoreKindLegend(tint: tint, topology: topology) }
                }
            }
        }
    }
}

private struct GPUTile: View {
    var model: PocketModel
    @ObservedObject private var history = MenuBarHistory.shared
    let navigation: PocketNavigation
    private var open: () -> Void { { OverviewDestination.gpu.open(in: navigation) } }
    private var destinationName: String { OverviewDestination.gpu.pageName }

    var body: some View {
        let gpu = model.system?.gpu
        let caption: String = if let gpu {
            [gpu.model, gpu.coreCount.map { String(localized: "\($0) çekirdek") }].compactMap { $0 }.joined(separator: " · ")
        } else {
            model.system == nil ? String(localized: "Ölçülüyor…") : String(localized: "Bu Mac GPU ölçümü yayınlamıyor")
        }
        DashboardTile(title: "GPU", icon: "square.stack.3d.up.fill", tint: OverviewDestination.gpu.tint, open: open, destinationName: destinationName,
                      valueOpens: true) {
            TileValue(value: gpu.map { pocketPercent($0.utilizationPercent) } ?? "—", caption: caption)
        } bottom: {
            TileGraph(footnote: gpu.map(Self.footnote) ?? "") {
                PocketSparkline(values: history.samples.suffix(60).compactMap(\.gpu), color: OverviewDestination.gpu.graphTint)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private static func footnote(_ gpu: GPUSnapshot) -> String {
        [gpu.rendererPercent.map { String(localized: "Görüntü \(pocketPercent($0))") },
         gpu.tilerPercent.map { String(localized: "Geometri \(pocketPercent($0))") },
         gpu.memoryInUseBytes.map { String(localized: "Bellek \(pocketBytes($0))") }]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

private struct MemoryTile: View {
    var model: PocketModel
    let navigation: PocketNavigation
    private var open: () -> Void { { OverviewDestination.memory.open(in: navigation) } }
    private var destinationName: String { OverviewDestination.memory.pageName }

    var body: some View {
        let system = model.system
        let used = system?.usedMemoryBytes
        let fraction = used.map { Double($0) / Double(max(1, system?.physicalMemoryBytes ?? 1)) }
        DashboardTile(title: "Bellek", icon: "memorychip", tint: OverviewDestination.memory.tint, open: open, destinationName: destinationName, valueOpens: true) {
            TileValue(value: fraction.map { pocketPercent($0 * 100) } ?? "—",
                      caption: used.map { String(localized: "\(pocketBytes($0)) / \(pocketBytes(system?.physicalMemoryBytes ?? 0)) kullanılıyor") }
                          ?? String(localized: "Ölçülüyor…"))
        } bottom: {
            TileGraph(footnote: OverviewText.memoryDetail(pressureLevel: system?.memoryPressureLevel, swapUsedBytes: system?.swapUsedBytes,
                                                          bytes: { pocketBytes($0) }),
                      level: StatusScale.memoryPressure(system?.memoryPressureLevel)) {
                PocketSparkline(values: model.samples.suffix(60).compactMap { $0.memoryUsedFraction.map { $0 * 100 } },
                                color: OverviewDestination.memory.tint)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

private struct DiskTile: View {
    var model: PocketModel
    let navigation: PocketNavigation
    private var open: () -> Void { { OverviewDestination.disk.open(in: navigation) } }
    private var destinationName: String { OverviewDestination.disk.pageName }

    var body: some View {
        let volume = model.system?.volumes.first { $0.path == "/" } ?? model.system?.volumes.first
        let used = volume.map { Double(max(0, $0.totalBytes - $0.availableBytes)) / Double(max(1, $0.totalBytes)) }
        // The health verdict's own level, so the ring and the header never disagree.
        let level = volume.map { SystemHealth.diskLevel(availableBytes: $0.availableBytes, totalBytes: $0.totalBytes) }
        let developer = DeveloperStorageService.shared.status
        let away = developer.needsAttention
        DashboardTile(title: "Disk", icon: "internaldrive", tint: OverviewDestination.disk.tint, open: open, destinationName: destinationName,
                      valueOpens: true) {
            if let line = developer.line {
                Image(systemName: away ? "externaldrive.badge.xmark" : "externaldrive")
                    .foregroundStyle(away ? PocketTone.warning.readableTextColor : .secondary)
                    .help(line)
                    .accessibilityLabel(line)
            }
        } value: {
            HStack(alignment: .center, spacing: PocketSpacing.m) {
                VStack(alignment: .leading, spacing: PocketSpacing.xs) {
                    // A developer disk that is away matters more than the volume's name: builds now fill this disk.
                    TileValue(value: volume.map { pocketDiskBytes($0.availableBytes) } ?? "—",
                              caption: away ? (developer.line ?? "")
                                  : volume.map { String(localized: "\($0.name) · \(pocketDiskBytes($0.totalBytes)) içinde boş") } ?? String(localized: "Okunuyor…"),
                              problem: away ? developer.line : nil,
                              help: String(localized: "Finder’daki gibi, boşaltılabilir alan dahil. df ve diskutil daha az gösterir."),
                              captionLines: 2)
                    if let note = pocketDiskLevelNote(level) {
                        Label(note, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(PocketTone(status: level).readableTextColor)
                            .accessibilityHidden(true)
                    }
                }
                Spacer(minLength: 0)
                DiskFullnessRing(fraction: used, level: level, tint: OverviewDestination.disk.tint)
                    .frame(width: 64, height: 64)
            }
        } bottom: {
            let io = model.system?.diskIO
            let read = MenuBarFormatter.rate(io?.readBytesPerSecond, binary: pocketBinaryUnits)
            let write = MenuBarFormatter.rate(io?.writeBytesPerSecond, binary: pocketBinaryUnits)
            HStack(spacing: PocketSpacing.l) {
                Label { Text("Okuma \(read)") } icon: { Image(systemName: "arrow.down.doc") }
                Label { Text("Yazma \(write)") } icon: { Image(systemName: "arrow.up.doc") }
            }
            .font(.callout).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(OverviewText.spokenDisk(read: read, write: write))
            .help("Tüm disklerin anlık okuma ve yazma hızı")
        }
    }
}

/// How full the startup disk is, as a ring in the spirit of Activity's rings: the tile's green while there is room,
/// then the `StatusScale` warning and critical colours the health badge uses. The percentage is written inside (VoiceOver
/// hears "% full" and the level), and the level word sits beside the ring, so neither the colour nor the arc is the
/// only signal. Nothing animates.
private struct DiskFullnessRing: View {
    let fraction: Double?
    let level: MenuBarLevel?
    let tint: Color
    private static let lineWidth: CGFloat = 8

    var body: some View {
        let color = pocketStatusColor(level, tint: tint)
        ZStack {
            Circle().stroke(Color.primary.opacity(0.1), lineWidth: Self.lineWidth)
            if let fraction {
                RingArc(fraction: min(1, max(0, fraction)))
                    .stroke(color.gradient, style: StrokeStyle(lineWidth: Self.lineWidth, lineCap: .round))
            }
            Text(verbatim: fraction.map { pocketPercent($0 * 100) } ?? "—")
                .font(.subheadline.weight(.semibold)).monospacedDigit()
        }
        .padding(Self.lineWidth / 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Disk doluluğu")
        .accessibilityValue([fraction.map { String(localized: "\(pocketPercent($0 * 100)) dolu") }, pocketDiskLevelNote(level)].compactMap { $0 }.joined(separator: ", "))
    }
}

/// Download and upload as two equal readings, each with its arrow, label and colour (green down, red up), and the
/// session totals underneath. No graph: the System Monitor and the menu bar keep the history.
private struct NetworkTile: View {
    var model: PocketModel
    let navigation: PocketNavigation
    private var open: () -> Void { { OverviewDestination.network.open(in: navigation) } }
    private var destinationName: String { OverviewDestination.network.pageName }

    var body: some View {
        let network = model.system?.network
        let down = MenuBarFormatter.rate(network?.receivedBytesPerSecond, binary: pocketBinaryUnits)
        let up = MenuBarFormatter.rate(network?.sentBytesPerSecond, binary: pocketBinaryUnits)
        DashboardTile(title: "Ağ", icon: "arrow.up.arrow.down", tint: OverviewDestination.network.tint, open: open,
                      destinationName: destinationName, valueOpens: true) {
            HStack(alignment: .top, spacing: PocketSpacing.l) {
                reading("İndirme", symbol: "arrow.down", value: down, color: PocketTheme.download)
                reading("Yükleme", symbol: "arrow.up", value: up, color: PocketTheme.upload)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(OverviewText.spokenNetwork(down: down, up: up))
        } bottom: {
            TileFootnote(text: network.map { String(localized: "Bu oturumda ↓ \(pocketBytes($0.totalReceivedBytes)) · ↑ \(pocketBytes($0.totalSentBytes))") } ?? "")
        }
    }

    private func reading(_ title: LocalizedStringKey, symbol: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
            Label { Text(title) } icon: { Image(systemName: symbol).fontWeight(.bold).foregroundStyle(color.readableText) }
                .font(.subheadline).foregroundStyle(.secondary)
            Text(verbatim: value)
                .font(.system(.title, design: .rounded, weight: .semibold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// How the Mac reaches the network: the link, the internet, a VPN and the Wi-Fi signal. Every value comes from the
/// connectivity reading the monitor takes anyway; the ping stays off unless the menu bar shows it.
private struct ConnectionTile: View {
    var model: PocketModel
    let navigation: PocketNavigation
    private var open: () -> Void { { OverviewDestination.connection.open(in: navigation) } }
    private var destinationName: String { OverviewDestination.connection.pageName }

    var body: some View {
        let connectivity = model.system?.connectivity
        let network = model.system?.network
        let offline = connectivity?.online == false
        let address = [network?.primaryInterface, network?.localIPv4].compactMap { $0 }.joined(separator: " · ")
        DashboardTile(title: "Bağlantı", icon: connectivity?.link == .ethernet ? "cable.connector" : "wifi",
                      tint: OverviewDestination.connection.tint, open: open, destinationName: destinationName, valueOpens: true) {
            if connectivity?.vpnActive == true {
                Label("VPN", systemImage: "lock.shield").font(.callout.weight(.medium)).foregroundStyle(.secondary)
                    .help("Trafiği bir VPN ya da tünel taşıyor")
                    .accessibilityLabel("VPN açık")
            }
        } value: {
            TileValue(value: OverviewText.connectionValue(connectivity),
                      caption: OverviewText.connectionCaption(online: connectivity?.online, vpnActive: connectivity?.vpnActive == true),
                      tint: offline ? PocketTone.critical.readableTextColor : .primary)
        } bottom: {
            VStack(alignment: .leading, spacing: PocketSpacing.xs) {
                if let rssi = connectivity?.wifiRSSI {
                    let level = StatusScale.wifiRSSI.level(Double(rssi))
                    let quality = WiFiSignalQuality(rssi: rssi).title
                    HStack(spacing: PocketSpacing.s) {
                        TileBar(fraction: OverviewText.wifiFraction(rssi: rssi), tint: OverviewDestination.connection.tint, level: level,
                                label: "Wi-Fi sinyali", note: quality, spokenValue: "\(rssi) dBm", height: 6)
                        Text(verbatim: "\(rssi) dBm · \(quality)")
                            .font(.caption).monospacedDigit().fixedSize()
                            .foregroundStyle(level == .normal ? Color.secondary : PocketTone(status: level).readableTextColor)
                            .accessibilityHidden(true)
                    }
                }
                TileFootnote(text: address)
            }
        }
    }
}

/// Power and heat: the hottest sensor with its recent curve, then the fans and the battery or the power draw.
private struct PowerTile: View {
    var model: PocketModel
    @ObservedObject private var history = MenuBarHistory.shared
    @ObservedObject private var fanControl = FanControlService.shared
    let navigation: PocketNavigation
    private var open: () -> Void { { OverviewDestination.power.open(in: navigation) } }
    private var destinationName: String { OverviewDestination.power.pageName }

    var body: some View {
        let system = model.system
        let power = system?.power
        let battery = power?.batteryPresent == true
        let fastest = system?.fans?.max { $0.rpm < $1.rpm }
        let thermal = pocketThermalTitle(system?.thermalState)
        // The hottest sensor, as the history curve and Güç Merkezi's sensor card follow it (the menu bar item can be
        // pinned to another sensor in its own settings).
        let hottest = system?.temperatures.flatMap(TemperatureSummary.hottest)
        let level = hottest.map { StatusScale.temperatureCelsius.level($0.celsius) }
        let rpm = fastest.map { MenuBarFormatter.number($0.rpm, fractionDigits: 0) + " " + MenuBarFormatter.rpmUnit }
        let value: String = hottest.map { pocketCelsius($0.celsius) }
            ?? (battery ? power?.chargePercent.map { pocketPercent($0) } : nil) ?? rpm ?? pocketPowerSourceTitle(power?.source)
        let caption: String = hottest != nil
            ? [String(localized: "En sıcak sensör · ısı \(thermal)"), pocketLevelNote(level)].compactMap { $0 }.joined(separator: " · ")
            : battery ? String(localized: "Pil · ısı \(thermal)")
            : fastest != nil ? String(localized: "En hızlı fan · ısı \(thermal)") : String(localized: "Isı \(thermal)")
        DashboardTile(title: "Güç ve Isı", icon: "bolt.fill", tint: OverviewDestination.power.tint, open: open, destinationName: destinationName, valueOpens: true) {
            TileValue(value: value, caption: caption,
                      tint: level == nil || level == .normal ? .primary : PocketTone(status: level).readableTextColor)
        } bottom: {
            TileGraph(footnote: footnote(system, battery: battery, rpm: hottest != nil ? rpm : nil)) {
                if hottest != nil {
                    temperatureSparkline(history, color: pocketStatusColor(level, tint: OverviewDestination.power.tint))
                } else {
                    PocketSparkline(values: history.samples.suffix(60).compactMap { battery ? $0.battery : $0.fan.map { $0 * 100 } },
                                    color: OverviewDestination.power.tint)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    /// What the big value does not already say: the fan (when the value is a temperature), the battery and the draw.
    private func footnote(_ system: SystemSnapshot?, battery: Bool, rpm: String?) -> String {
        let charge = system?.power.chargePercent
        let chargeLevel = charge.map { StatusScale.batteryPercent.level($0) }
        let batteryText = battery ? charge.map { [String(localized: "Pil \(pocketPercent($0))"), pocketLevelNote(chargeLevel)].compactMap { $0 }.joined(separator: " ") } : nil
        let manualFans = FanControlService.manualSummary(fanControl.profile).map { String(localized: "Fanlar elle ayarlı · \($0)") }
        return [manualFans, rpm.map { String(localized: "Fan \($0)") }, batteryText,
                system?.systemPowerWatts.map { String(localized: "Sistem \(powerWatts($0))") }]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

private struct SystemTile: View {
    var model: PocketModel
    let navigation: PocketNavigation
    private var open: () -> Void { { OverviewDestination.system.open(in: navigation) } }
    private var destinationName: String { OverviewDestination.system.pageName }

    var body: some View {
        let system = model.system
        DashboardTile(title: "Sistem", icon: "desktopcomputer", tint: OverviewDestination.system.tint, open: open, destinationName: destinationName, valueOpens: true) {
            TileValue(value: system.map { pocketDuration($0.uptimeSeconds) } ?? "—",
                      caption: [system?.hardwareModel, system.map { String(localized: "\($0.logicalCPUCount) çekirdek · \(pocketBytes($0.physicalMemoryBytes))") }]
                          .compactMap { $0 }.joined(separator: " · "),
                      help: String(localized: "Mac’in son yeniden başlatmadan beri açık kalma süresi"))
        } bottom: {
            VStack(spacing: PocketSpacing.xs) {
                row("Yük ortalaması", OverviewText.loadAverages(system?.loadAverages))
                    .help("Son 1, 5 ve 15 dakikada çalışmayı bekleyen iş sayısı")
                // Minute precision: the start moment itself does not move, only the sampling time does.
                row("Son açılış", system.map { ($0.capturedAt - $0.uptimeSeconds)
                        .formatted(.dateTime.day().month(.abbreviated).hour().minute().locale(AppLocale.twentyFourHour)) } ?? "—")
            }
        }
    }

    private func row(_ title: LocalizedStringKey, _ value: String) -> some View {
        HStack(spacing: PocketSpacing.s) {
            Text(title).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: PocketSpacing.s)
            Text(verbatim: value).fontWeight(.medium).monospacedDigit().lineLimit(1)
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Control tiles

private struct KeepAwakeTile: View {
    var model: PocketModel
    let navigation: PocketNavigation
    private var open: () -> Void { { OverviewDestination.keepAwake.open(in: navigation) } }
    private var destinationName: String { OverviewDestination.keepAwake.pageName }

    var body: some View {
        let session = model.awakeSession?.active == true ? model.awakeSession : nil
        DashboardTile(title: "Uyanık Tut", icon: "cup.and.saucer.fill", tint: OverviewDestination.keepAwake.tint, open: open, destinationName: destinationName) {
            if let session {
                VStack(alignment: .leading, spacing: 2) {
                    if let end = session.endsAt {
                        Text(timerInterval: Date()...max(Date(), end), countsDown: true)
                            .font(TileValue.font).monospacedDigit()
                    } else {
                        Text("Süresiz").font(TileValue.font)
                    }
                    Group {
                        if let binding = model.awakeProcessBinding {
                            Text("“\(binding.name)” bitene kadar").lineLimit(1).truncationMode(.middle)
                        } else {
                            Text(session.keepDisplayAwake ? "Mac ve ekran uyanık" : "Mac uyanık tutuluyor")
                        }
                    }
                    .font(.subheadline).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            } else {
                TileValue(value: String(localized: "Kapalı"), caption: AwakeCaption.make(holders: model.sleepHolders, error: model.awakeError),
                          problem: model.awakeError)
            }
        } bottom: {
            if session != nil {
                HStack(spacing: PocketSpacing.xs) {
                    AwakeExtendButtons(model: model, fill: true)
                    Button(role: .destructive) { Task { await model.stopAwake() } } label: { Text("Durdur").frame(maxWidth: .infinity) }
                }
                .controlSize(.regular)
            } else {
                HStack(spacing: PocketSpacing.xs) {
                    awake("30 dk", 1800)
                    awake("1 sa", 3600)
                    awake("2 sa", 7200)
                    awake("∞", nil)
                }
            }
        }
    }

    private func awake(_ title: LocalizedStringKey, _ seconds: Double?) -> some View {
        Button { Task { await model.startAwake(duration: seconds) } } label: { Text(title).frame(maxWidth: .infinity) }
            .controlSize(.regular)
            .accessibilityLabel(OverviewText.spokenDuration(seconds: seconds))
            .help(seconds == nil ? Text("Durdurana kadar uyanık tut") : Text("\(Text(title)) uyanık tut"))
    }
}

private struct ClipboardTile: View {
    @ObservedObject private var service = ClipboardService.shared
    @State private var confirmClear = false
    let navigation: PocketNavigation
    private var open: () -> Void { { OverviewDestination.clipboard.open(in: navigation) } }
    private var destinationName: String { OverviewDestination.clipboard.pageName }

    var body: some View {
        DashboardTile(title: "Pano Geçmişi", icon: "doc.on.clipboard", tint: OverviewDestination.clipboard.tint, open: open, destinationName: destinationName) {
            Toggle("Pano geçmişi", isOn: $service.settings.enabled).pocketSwitch().labelsHidden().controlSize(.small)
        } value: {
            TileValue(value: service.settings.enabled ? String(localized: "\(service.history.items.count) öğe") : String(localized: "Kapalı"),
                      caption: service.lastError != nil ? String(localized: "Pano hatası")
                          : service.settings.enabled ? String(localized: "\(service.settings.shortcut.displayName) ile panel")
                                                     : String(localized: "Kopyaladıkların kaydedilmiyor"), rolls: true,
                      problem: service.lastError)
        } bottom: {
            HStack(spacing: PocketSpacing.s) {
                Button { service.togglePanel() } label: { Label("Paneli aç", systemImage: "rectangle.and.text.magnifyingglass").frame(maxWidth: .infinity) }
                    .disabled(!service.settings.enabled)
                    .help(service.settings.enabled ? Text("Pano geçmişi panelini aç") : Text("Pano geçmişi kapalı"))
                Button {
                    if ClipboardService.clearNeedsConfirmation(historyEnabled: service.settings.enabled) { confirmClear = true }
                    else { service.clearSystemClipboard() }
                } label: { Image(systemName: "xmark.bin") }
                    .help(service.settings.enabled ? Text("Sistem panosunu boşalt; kopyalanan içerik genellikle geçmişte kalır (parolalar kaydedilmez)") : Text("Sistem panosunu boşalt"))
                    .accessibilityLabel("Sistem panosunu boşalt")
                    .pocketConfirmation(Text("Sistem panosu boşaltılsın mı?"), isPresented: $confirmClear, skip: .clearClipboard) {
                        Button("Boşalt", role: .destructive) { service.clearSystemClipboard() }
                        Button("Vazgeç", role: .cancel) {}
                    } message: {
                        Text("Pano geçmişi kapalı olduğu için şu an panoda olan içerik geri getirilemez.")
                    }
            }
        }
    }
}

private struct ApplicationsTile: View {
    var applications: ApplicationWorkspaceModel
    let navigation: PocketNavigation
    private var open: () -> Void { { OverviewDestination.applications.open(in: navigation) } }
    private var destinationName: String { OverviewDestination.applications.pageName }
    let openUpdates: () -> Void

    var body: some View {
        DashboardTile(title: "Uygulamalar", icon: "app.badge", tint: OverviewDestination.applications.tint, open: open, destinationName: destinationName) {
            let text = ApplicationsTileText.make(loaded: applications.loaded, failed: applications.failure != nil,
                                                 count: applications.listedApplications.count,
                                                 updatesChecked: applications.updatesCheckedAt != nil,
                                                 updateCount: applications.availableUpdateCount)
            TileValue(value: text.value, caption: text.caption, rolls: true, problem: text.isProblem ? applications.failure : nil)
        } bottom: {
            HStack(spacing: PocketSpacing.s) {
                Button { Task { await applications.checkUpdates() } } label: {
                    if applications.checkingUpdates {
                        ProgressView().controlSize(.small).frame(maxWidth: .infinity)
                            .accessibilityLabel("Güncellemeler denetleniyor")
                    } else {
                        Label("Denetle", systemImage: "arrow.triangle.2.circlepath").frame(maxWidth: .infinity)
                    }
                }
                .disabled(applications.checkingUpdates || applications.busy || applications.updatingToken != nil || applications.updateSettings.sources.isEmpty)
                .help(applications.updateSettings.sources.isEmpty ? Text("Güncelleme kaynağı seçilmedi") : Text("Güncellemeleri denetle"))
                Button("Güncellemeler", action: openUpdates)
            }
        }
    }
}

/// The stats bar at a glance: which monitoring modules sit in the menu bar, switched in place with the same
/// setting İstatistik Çubuğu uses. The menu below keeps the switches people flip often (hidden files, window
/// layout) and the quick actions.
private struct QuickSettingsTile: View {
    @ObservedObject private var modules = PocketModuleRuntime.shared
    @ObservedObject private var menuBar = MenuBarSettingsStore.shared
    @ObservedObject private var quickActions = QuickActionService.shared
    /// Created once on appear: as an initial value it would be built (and read the preference) on every sample,
    /// because the dashboard re-creates this tile each time a reading arrives.
    @State private var hiddenFiles: HiddenFilesToggle?
    let navigation: PocketNavigation
    private var open: () -> Void { { OverviewDestination.quickSettings.open(in: navigation) } }
    private var destinationName: String { OverviewDestination.quickSettings.pageName }

    /// The monitoring modules, in the order of the tiles above.
    static let statModules: [MenuBarModule] = [.cpu, .gpu, .memory, .disk, .network, .power]

    var body: some View {
        let visible = menuBar.preferences.visible
        DashboardTile(title: "Hızlı Ayarlar", icon: "switch.2", tint: OverviewDestination.quickSettings.tint, open: open, destinationName: destinationName) {
            Toggle("Menü çubuğu simgesi", isOn: $menuBar.preferences.visible)
                .pocketSwitch().labelsHidden().controlSize(.small)
                .help("MacPocket’i menü çubuğunda göster")
        } value: {
            VStack(alignment: .leading, spacing: PocketSpacing.xs) {
                Text(visible ? "İstatistik çubuğunda" : "Menü çubuğu simgesi kapalı")
                    .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                Grid(alignment: .leading, horizontalSpacing: PocketSpacing.s, verticalSpacing: PocketSpacing.xs) {
                    GridRow { ForEach(Self.statModules.prefix(3)) { chip($0) } }
                    GridRow { ForEach(Self.statModules.suffix(3)) { chip($0) } }
                }
                .disabled(!visible)
            }
        } bottom: {
            Menu {
                if let hiddenFiles {
                    Toggle("Gizli dosya ve klasörler", isOn: Binding(get: { hiddenFiles.isOn }, set: { on in
                        Task {
                            await hiddenFiles.set(on)
                            if let failure = hiddenFiles.failure { PocketToast.show(failure, symbol: "exclamationmark.triangle") }
                        }
                    }))
                    .disabled(hiddenFiles.applying)
                    .help("Gizli dosyaları ve Kitaplık gibi gizli klasörleri Finder’da gösterir; Finder yeniden başlar.")
                }
                if modules.available.contains(.windowLayout) {
                    DashboardWindowLayoutToggle()
                }
                Divider()
                // Actions that ask first open Hızlı İşlemler, which shows the question and the result.
                ForEach(QuickAction.allCases) { action in
                    Button {
                        let asks = quickActions.request(action) { outcome in
                            if let outcome { PocketToast.show(outcome.text, symbol: "info.circle") }
                        }
                        if asks { navigation.open(.quickActions) }
                    } label: {
                        Label(QuickActionService.asksFirst(action) ? action.title + "…" : action.title, systemImage: action.symbol)
                    }
                }
                Divider()
                Button("Tüm hızlı işlemler…") { navigation.open(.quickActions) }
            } label: {
                Label("Hızlı işlemler", systemImage: "bolt.circle")
            }
            .menuStyle(.borderedButton)
            .fixedSize()
        }
        .onAppear {
            if let hiddenFiles { hiddenFiles.reload() }
            else { hiddenFiles = HiddenSetting.setting(id: "finder.AppleShowAllFiles").map { HiddenFilesToggle(setting: $0) } }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in hiddenFiles?.reload() }
    }

    /// A standard checkbox: the box itself, not a colour, says whether the module is shown, in any window state.
    private func chip(_ module: MenuBarModule) -> some View {
        Toggle(isOn: menuBar.enabled(module)) {
            Text(verbatim: module.overviewChipTitle).lineLimit(1)
        }
        .toggleStyle(.checkbox)
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(Text("\(module.title): menü çubuğunda göster"))
        .accessibilityLabel(Text("\(module.title), menü çubuğunda"))
    }
}

private extension MenuBarModule {
    /// The short name that fits a chip a third of a tile wide.
    var overviewChipTitle: String { self == .power ? String(localized: "Güç") : title }
}

private struct DashboardWindowLayoutToggle: View {
    @ObservedObject private var service = WindowLayoutService.shared
    var body: some View {
        Toggle("Pencere yerleşimi", isOn: $service.settings.enabled)
    }
}
