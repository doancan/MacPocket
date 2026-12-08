import AppKit
import MacPocketCore
import SwiftUI
import SystemConfiguration

/// Genel Bakış: a dashboard of twelve equal tiles mixing live readings with small controls.
/// Twelve divides evenly into 2, 3 and 4 columns, so every row is full at any window width.
struct OverviewView: View {
    @ObservedObject private var modules = PocketModuleRuntime.shared
    var model: PocketModel
    var applications: ApplicationWorkspaceModel
    let navigation: PocketNavigation
    /// Shown under the heading. Injectable so images for the public site can use a neutral name.
    var computerName: String = OverviewView.computerName
    /// Replaces the live health report; for images and previews only.
    var healthReport: HealthReport?
    @State private var width: CGFloat = 0
    /// Injectable for images; the app uses the shared model.
    var whatsNew = WhatsNewModel.shared
    /// Injectable for images; the app uses the shared guard.
    var forgotten = ForgottenGuardService.shared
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
                    healthBadge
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
                ForgottenOverviewCard(service: forgotten, open: { navigation.open(PerformanceTab.processes) })
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: PocketSpacing.l, alignment: .top), count: columnCount),
                          spacing: PocketSpacing.l) {
                    CPUTile(model: model, navigation: navigation)
                    MemoryTile(model: model, navigation: navigation)
                    DiskTile(model: model, navigation: navigation)
                    NetworkTile(model: model, navigation: navigation)
                    PowerTile(model: model, navigation: navigation)
                    SystemTile(model: model, navigation: navigation)
                    KeepAwakeTile(model: model, navigation: navigation)
                    if modules.available.contains(.clipboard) {
                        ClipboardTile(navigation: navigation)
                    } else {
                        DashboardTile(title: "Pano Geçmişi", icon: "doc.on.clipboard", tint: PocketTheme.brandSecondary,
                                      open: { OverviewDestination.clipboard.open(in: navigation) },
                                      destinationName: OverviewDestination.clipboard.pageName) {
                            TileValue(value: String(localized: "Modül kapalı"), caption: String(localized: "Ayarların ve geçmişin korunuyor"))
                        } bottom: {
                            Button("Modülü Aç") { modules.setAvailable(.clipboard, true) }
                        }
                    }
                    SpeedTestTile(navigation: navigation)
                    CleanupTile(cleaner: .shared, navigation: navigation)
                    ApplicationsTile(applications: applications, navigation: navigation,
                                     openUpdates: { applications.section = .updates; navigation.select(.applications) })
                    QuickSettingsTile(navigation: navigation)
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

    // MARK: Health

    /// One glanceable verdict instead of a wall of numbers, from the shared health report.
    private var verdict: OverviewVerdict {
        OverviewVerdict.make(report: healthReport ?? model.system.map { MenuBarInsights.shared.health($0, processes: model.processes) })
    }

    private var healthBadge: some View {
        let verdict = verdict
        return Button { navigation.open(PerformanceTab.overview) } label: {
            PocketStatusBadge(text: verdict.title, systemImage: verdict.symbol, tone: verdict.tone)
                .font(.callout)
                .contentTransition(.opacity)
        }
        .buttonStyle(.plain)
        .help(verdict.details.isEmpty ? String(localized: "Sistem sağlığı ayrıntılarını aç") : verdict.details.joined(separator: "\n"))
    }
}

// MARK: - Tile chrome

/// The one tile layout every dashboard box uses: header, a large value, a caption and a bottom band
/// of fixed height (graph, bar or controls), all at the same size.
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
                            .font(.caption2.weight(.bold)).foregroundStyle(.tertiary)
                            .opacity(hovering ? 1 : 0.4)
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

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: value)
                .font(.system(size: 30, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(tint)
                .lineLimit(1).minimumScaleFactor(0.6)
                .contentTransition(rolls ? .numericText() : .identity)
                .animation(rolls ? .snappy(duration: 0.35) : nil, value: value)
            Text(verbatim: caption)
                .font(.subheadline).foregroundStyle(problem == nil ? Color.secondary : PocketTone.warning.color)
                .lineLimit(1).truncationMode(.tail)
        }
        .help(problem ?? "")
        .accessibilityElement(children: .combine)
    }
}

private struct TileBar: View {
    let fraction: Double
    let tint: Color
    /// The bar keeps its tile's colour unless the tile passes a `StatusScale` warning or critical level.
    var level: MenuBarLevel?
    /// What the bar measures, spoken by VoiceOver together with its value.
    var label: LocalizedStringKey = ""
    /// The level in words for VoiceOver, so the colour is never the only signal.
    var note: String? = nil

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.08))
                Capsule().fill(color.gradient)
                    .frame(width: OverviewBarGeometry.fillWidth(fraction: fraction, total: proxy.size.width))
                    .animation(.snappy(duration: 0.4), value: fraction)
            }
        }
        .frame(height: 8)
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue([pocketPercent(min(1, max(0, fraction)) * 100), note ?? pocketLevelNote(level)].compactMap { $0 }.joined(separator: ", "))
    }

    private var color: Color { pocketStatusColor(level, tint: tint) }
}

// MARK: - Monitoring tiles

private struct CPUTile: View {
    var model: PocketModel
    let navigation: PocketNavigation
    private var open: () -> Void { { OverviewDestination.cpu.open(in: navigation) } }
    private var destinationName: String { OverviewDestination.cpu.pageName }

    var body: some View {
        let system = model.system
        let caption = OverviewText.cpuCaption(user: system?.cpuUserPercent, system: system?.cpuSystemPercent,
                                              coreCount: system?.logicalCPUCount)
        DashboardTile(title: "İşlemci", icon: "cpu", tint: PocketPage.performance.tint, open: open, destinationName: destinationName, valueOpens: true) {
            TileValue(value: model.cpuLabel, caption: caption)
        } bottom: {
            PocketSparkline(values: model.samples.suffix(60).map(\.cpuTotal), color: PocketPage.performance.tint)
        }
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
        DashboardTile(title: "Bellek", icon: "memorychip", tint: PocketTheme.memory, open: open, destinationName: destinationName, valueOpens: true) {
            TileValue(value: fraction.map { pocketPercent($0 * 100) } ?? "—",
                      caption: used.map { String(localized: "\(pocketBytes($0)) / \(pocketBytes(system?.physicalMemoryBytes ?? 0)) kullanılıyor") }
                          ?? String(localized: "Ölçülüyor…"))
        } bottom: {
            PocketSparkline(values: model.samples.suffix(60).compactMap { $0.memoryUsedFraction.map { $0 * 100 } }, color: PocketTheme.memory)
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
        DashboardTile(title: "Disk", icon: "internaldrive", tint: PocketTheme.disk, open: open, destinationName: destinationName, valueOpens: true) {
            TileValue(value: volume.map { pocketDiskBytes($0.availableBytes) } ?? "—",
                      caption: volume.map { String(localized: "\($0.name) · \(pocketDiskBytes($0.totalBytes)) içinde boş") } ?? String(localized: "Okunuyor…"))
                .help("Finder’daki gibi, boşaltılabilir alan dahil. df ve diskutil daha az gösterir.")
        } bottom: {
            VStack(alignment: .leading, spacing: PocketSpacing.xs) {
                // The health verdict's own level, so the bar and the header never disagree.
                let level = volume.map { SystemHealth.diskLevel(availableBytes: $0.availableBytes, totalBytes: $0.totalBytes) }
                TileBar(fraction: used ?? 0, tint: PocketTheme.disk, level: level, label: "Disk doluluğu", note: pocketDiskLevelNote(level))
                Text(used.map { [String(localized: "\(pocketPercent($0 * 100)) dolu"), pocketDiskLevelNote(level)].compactMap { $0 }.joined(separator: " · ") } ?? " ")
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                if let line = DeveloperStorageService.shared.status.line {
                    let away = if case .away = DeveloperStorageService.shared.status { true } else { false }
                    Label { Text(verbatim: line) } icon: {
                        Image(systemName: away ? "externaldrive.badge.xmark" : "externaldrive").foregroundStyle(away ? PocketTone.warning.color : .secondary)
                    }
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
        }
    }
}

private struct NetworkTile: View {
    var model: PocketModel
    @ObservedObject private var history = MenuBarHistory.shared
    let navigation: PocketNavigation
    private var open: () -> Void { { OverviewDestination.network.open(in: navigation) } }
    private var destinationName: String { OverviewDestination.network.pageName }

    var body: some View {
        let network = model.system?.network
        let down = MenuBarFormatter.rate(network?.receivedBytesPerSecond, binary: pocketBinaryUnits)
        let up = MenuBarFormatter.rate(network?.sentBytesPerSecond, binary: pocketBinaryUnits)
        let address = network?.localIPv4.map { " · \($0)" } ?? ""
        DashboardTile(title: "Ağ", icon: "arrow.up.arrow.down", tint: MenuBarModule.network.tint, open: open, destinationName: destinationName, valueOpens: true) {
            TileValue(value: "↓ " + down, caption: "↑ " + up + address)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(OverviewText.spokenNetwork(down: down, up: up))
        } bottom: {
            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                PocketSparkline(values: history.graph(for: .network, settings: MenuBarModuleSettings(value: .networkCombined), count: 60)
                                    .map { $0 * 100 }, color: MenuBarModule.network.tint)
                Text(network.map { String(localized: "Bu oturumda ↓ \(pocketBytes($0.totalReceivedBytes)) · ↑ \(pocketBytes($0.totalSentBytes))") } ?? " ")
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
            }
        }
    }
}

private struct PowerTile: View {
    var model: PocketModel
    let navigation: PocketNavigation
    private var open: () -> Void { { OverviewDestination.power.open(in: navigation) } }
    private var destinationName: String { OverviewDestination.power.pageName }

    var body: some View {
        let system = model.system
        let power = system?.power
        let fastest = system?.fans?.max { $0.rpm < $1.rpm }
        let value: String = power?.batteryPresent == true ? (power?.chargePercent.map { pocketPercent($0) } ?? "—")
            : fastest.map { MenuBarFormatter.number($0.rpm, fractionDigits: 0) + " " + MenuBarFormatter.rpmUnit } ?? pocketPowerSourceTitle(power?.source)
        let thermal = pocketThermalTitle(system?.thermalState)
        let caption = power?.batteryPresent == true ? String(localized: "Pil · ısı \(thermal)")
            : fastest != nil ? String(localized: "En hızlı fan · ısı \(thermal)") : String(localized: "Isı \(thermal)")
        DashboardTile(title: "Güç ve Isı", icon: "bolt.fill", tint: PocketPage.power.tint, open: open, destinationName: destinationName, valueOpens: true) {
            TileValue(value: value, caption: caption)
        } bottom: {
            VStack(alignment: .leading, spacing: PocketSpacing.xs) {
                // A fan at top speed is not a warning; a low battery is, on the same scale as the Power page.
                TileBar(fraction: power?.batteryPresent == true ? (power?.chargePercent ?? 0) / 100 : fastest?.fraction ?? 0,
                        tint: PocketPage.power.tint,
                        level: power?.batteryPresent == true ? power?.chargePercent.map { StatusScale.batteryPercent.level($0) } : nil,
                        label: power?.batteryPresent == true ? "Pil şarjı" : "Azami fan hızına oran")
                Text(power?.batteryPresent == true ? String(localized: "Şarj") : fastest != nil ? String(localized: "Azami fan hızına oran") : " ")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct SystemTile: View {
    var model: PocketModel
    let navigation: PocketNavigation
    private var open: () -> Void { { OverviewDestination.system.open(in: navigation) } }
    private var destinationName: String { OverviewDestination.system.pageName }

    var body: some View {
        let system = model.system
        DashboardTile(title: "Sistem", icon: "desktopcomputer", tint: PocketTheme.brand, open: open, destinationName: destinationName, valueOpens: true) {
            TileValue(value: system.map { pocketDuration($0.uptimeSeconds) } ?? "—",
                      caption: [system?.hardwareModel, system.map { String(localized: "\($0.logicalCPUCount) çekirdek · \(pocketBytes($0.physicalMemoryBytes))") }]
                          .compactMap { $0 }.joined(separator: " · "))
                .help("Mac’in son yeniden başlatmadan beri açık kalma süresi")
        } bottom: {
            HStack(spacing: PocketSpacing.s) {
                Text("1 dk yük ortalaması").font(.callout).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 0)
                if let load = system?.loadAverages?.first {
                    Text(MenuBarFormatter.number(load, fractionDigits: 2)).font(.callout.weight(.medium)).monospacedDigit()
                } else {
                    Text("—").foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
        }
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
        DashboardTile(title: "Uyanık Tut", icon: "cup.and.saucer.fill", tint: PocketTheme.keepAwake, open: open, destinationName: destinationName) {
            if let session {
                VStack(alignment: .leading, spacing: 2) {
                    if let end = session.endsAt {
                        Text(timerInterval: Date()...max(Date(), end), countsDown: true)
                            .font(.system(size: 30, weight: .semibold, design: .rounded)).monospacedDigit()
                    } else {
                        Text("Süresiz").font(.system(size: 30, weight: .semibold, design: .rounded))
                    }
                    Text(session.keepDisplayAwake ? "Mac ve ekran uyanık" : "Mac uyanık tutuluyor").font(.subheadline).foregroundStyle(.secondary)
                }
            } else {
                TileValue(value: String(localized: "Kapalı"), caption: AwakeCaption.make(holders: model.sleepHolders, error: model.awakeError),
                          problem: model.awakeError)
            }
        } bottom: {
            if session != nil {
                Button("Durdur", role: .destructive) { Task { await model.stopAwake() } }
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
        DashboardTile(title: "Pano Geçmişi", icon: "doc.on.clipboard", tint: PocketTheme.brandSecondary, open: open, destinationName: destinationName) {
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

private struct SpeedTestTile: View {
    @ObservedObject private var model = SpeedTestModel.shared
    let navigation: PocketNavigation
    private var open: () -> Void { { OverviewDestination.speedTest.open(in: navigation) } }
    private var destinationName: String { OverviewDestination.speedTest.pageName }

    var body: some View {
        let latest = model.latest
        DashboardTile(title: "Ağ Hızı", icon: "speedometer", tint: Color(hex: 0x00A6C8), open: open, destinationName: destinationName) {
            if model.running, let started = model.startedAt {
                VStack(alignment: .leading, spacing: 2) {
                    Text(timerInterval: started...Date.distantFuture, countsDown: false)
                        .font(.system(size: 30, weight: .semibold, design: .rounded)).monospacedDigit()
                    Text("Ölçülüyor…").font(.subheadline).foregroundStyle(.secondary)
                }
            } else {
                TileValue(value: OverviewText.speedValue(downloadBitsPerSecond: latest?.downloadBitsPerSecond),
                          caption: model.error != nil ? String(localized: "Ölçüm başarısız")
                              : latest.map { "↑ " + SpeedFormatter.bitRate($0.uploadBitsPerSecond) + ($0.responsivenessRPM.map { " · \(Int($0)) RPM" } ?? "") }
                              ?? String(localized: "Henüz ölçüm yok"), rolls: true, problem: model.error)
            }
        } bottom: {
            if model.running {
                HStack(spacing: PocketSpacing.s) {
                    ProgressView().controlSize(.small)
                    Spacer()
                    Button("İptal") { model.cancel() }
                }
            } else {
                Button { model.start() } label: { Label("Hızı ölç", systemImage: "play.fill").frame(maxWidth: .infinity) }
                    .buttonStyle(.pocketPrimary)
            }
        }
    }
}

/// Disk Temizleyici at a glance: what its one-tap button would remove now, from the same model and number.
private struct CleanupTile: View {
    var cleaner: SystemDataViewModel
    let navigation: PocketNavigation
    private var open: () -> Void { { OverviewDestination.cleanup.open(in: navigation) } }
    private var destinationName: String { OverviewDestination.cleanup.pageName }

    var body: some View {
        DashboardTile(title: "Temizlik", icon: "sparkles", tint: PocketTheme.cleanup, open: open, destinationName: destinationName) {
            if cleaner.isScanning {
                TileValue(value: cleaner.scanProgress.map { pocketDiskBytes($0.measuredBytes) } ?? "…", caption: String(localized: "Taranıyor…"), rolls: true)
            } else if let failure = cleaner.errorMessage {
                TileValue(value: "—", caption: String(localized: "Tarama başarısız"), problem: failure)
            } else if cleaner.report != nil {
                let cleanable = cleaner.cleanableNow
                TileValue(value: pocketDiskBytes(cleanable.reduce(Int64(0)) { $0 + $1.sizeBytes }),
                          caption: OverviewText.cleanupCaption(cleanableCount: cleanable.count, scannedAt: cleaner.report?.scannedAt ?? Date()), rolls: true)
            } else {
                TileValue(value: "—", caption: OverviewText.unscannedCleanupCaption, rolls: true)
            }
        } bottom: {
            HStack(spacing: PocketSpacing.s) {
                Button { cleaner.startScan() } label: {
                    Label(cleaner.report == nil ? "Tara" : "Yeniden tara", systemImage: "magnifyingglass").frame(maxWidth: .infinity)
                }
                .disabled(cleaner.isScanning || cleaner.removing)
                Button("İncele", action: open).disabled(cleaner.report == nil)
                    .help(cleaner.report == nil ? Text("Önce tara") : Text("Sonuçları incele"))
            }
        }
        .task { await cleaner.restoreLastReport() }
    }
}

private struct ApplicationsTile: View {
    var applications: ApplicationWorkspaceModel
    let navigation: PocketNavigation
    private var open: () -> Void { { OverviewDestination.applications.open(in: navigation) } }
    private var destinationName: String { OverviewDestination.applications.pageName }
    let openUpdates: () -> Void

    var body: some View {
        DashboardTile(title: "Uygulamalar", icon: "app.badge", tint: PocketPage.applications.tint, open: open, destinationName: destinationName) {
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

/// A few switches people flip often: hidden files (Finder restarts), window layout shortcuts, the menu bar
/// item.
private struct QuickSettingsTile: View {
    @ObservedObject private var modules = PocketModuleRuntime.shared
    @ObservedObject private var menuBar = MenuBarSettingsStore.shared
    @ObservedObject private var quickActions = QuickActionService.shared
    @State private var hiddenFiles = HiddenSetting.setting(id: "finder.AppleShowAllFiles").map { HiddenFilesToggle(setting: $0) }
    let navigation: PocketNavigation
    private var open: () -> Void { { OverviewDestination.quickSettings.open(in: navigation) } }
    private var destinationName: String { OverviewDestination.quickSettings.pageName }

    var body: some View {
        DashboardTile(title: "Hızlı Ayarlar", icon: "switch.2", tint: PocketPage.tools.tint, open: open, destinationName: destinationName) {
            VStack(alignment: .leading, spacing: PocketSpacing.s) {
                if let hiddenFiles {
                    row("Gizli dosya ve klasörler", icon: "eye", isOn: Binding(get: { hiddenFiles.isOn }, set: { on in Task { await hiddenFiles.set(on) } }))
                        .disabled(hiddenFiles.applying)
                        .help("Gizli dosyaları ve Kitaplık gibi gizli klasörleri Finder’da gösterir; Finder yeniden başlar.")
                    if let failure = hiddenFiles.failure {
                        Text(verbatim: failure).font(.caption).foregroundStyle(PocketTone.warning.color).lineLimit(2)
                    }
                }
                if modules.available.contains(.windowLayout) {
                    DashboardWindowLayoutToggle()
                } else {
                    Button("Pencere Yerleşimi Modülünü Aç") { modules.setAvailable(.windowLayout, true) }
                        .font(.callout)
                }
                row("Menü çubuğu simgesi", icon: "menubar.rectangle", isOn: $menuBar.preferences.visible)
            }
        } bottom: {
            Menu {
                // Actions that ask first open Hızlı İşlemler, which shows the question and the result.
                ForEach(QuickAction.allCases) { action in
                    Button {
                        let asks = quickActions.request(action) { outcome in
                            if let outcome { PocketToast.show(outcome.text, symbol: "info.circle") }
                        }
                        if asks { open() }
                    } label: {
                        Label(QuickActionService.asksFirst(action) ? action.title + "…" : action.title, systemImage: action.symbol)
                    }
                }
                Divider()
                Button("Tüm hızlı işlemler…", action: open)
            } label: {
                Label("Hızlı işlemler", systemImage: "bolt.circle")
            }
            .menuStyle(.borderedButton)
            .fixedSize()
        }
        .onAppear { hiddenFiles?.reload() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in hiddenFiles?.reload() }
    }

    private func row(_ title: LocalizedStringKey, icon: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: PocketSpacing.s) {
            Label(title, systemImage: icon).font(.callout)
            Spacer(minLength: PocketSpacing.s)
            Toggle(isOn: isOn) { Text(title) }
                .pocketSwitchRow()
                .labelsHidden()
        }
    }
}

private struct DashboardWindowLayoutToggle: View {
    @ObservedObject private var service = WindowLayoutService.shared
    var body: some View {
        Toggle(isOn: $service.settings.enabled) { Label("Pencere yerleşimi", systemImage: "rectangle.split.2x1") }
            .font(.callout).pocketSwitchRow()
    }
}
