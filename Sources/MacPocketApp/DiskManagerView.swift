import AppKit
import MacPocketBenchmark
import MacPocketCore
import SwiftUI

extension DiskManagerTab {
    var subtitle: LocalizedStringKey {
        switch self {
        case .overview: "Sürücülerin doluluğu, sağlığı ve bağlantısı; diskteki alanın dağılımı."
        case .cleanup: "Önbellekleri, günlükleri ve geliştirici artıklarını bul; seçtiklerini sil."
        case .systemData: "macOS’un “Sistem Verisi” dediği alanın içini aç: her kalemin gerçek boyutu ve silmenin bedeli."
        case .lens: "Bir klasörün alanını haritada keşfet, büyük öğeleri bul."
        case .files: "Büyük, eski ve yinelenen dosyaları bul."
        }
    }

    /// One line for search results.
    var detail: String {
        switch self {
        case .overview: String(localized: "Sürücüler, doluluk, SSD sağlığı, güvenli çıkarma ve kategoriler")
        case .cleanup: String(localized: "Önbellek, günlük, geliştirici artıkları ve Çöp Kutusu")
        case .systemData: String(localized: "Sistem Verisi’ni kalem kalem ölç ve temizle")
        case .lens: String(localized: "Klasörlerin alanını haritada gör")
        case .files: String(localized: "Büyük, eski ve yinelenen dosyalar")
        }
    }

    /// Words people search for, in both languages, including the names of the pages and tools merged here.
    var searchKeywords: String {
        switch self {
        case .overview: "disk analizi storage disk sağlığı disk health smart ssd nvme usb çıkar eject harici external sürücü drive kapasite capacity"
        case .cleanup: "temizlik cleanup önbellek cache günlük log çöp trash junk"
        case .systemData: "disk röntgeni system data sistem verisi simülatör simulator docker xcode"
        case .lens: "space lens harita map klasör folder"
        case .files: "dosya files büyük large eski old yinelenen duplicates indirilenler downloads"
        }
    }
}

/// Disk Yöneticisi: drives, space and cleanup on one page, one tab per job.
struct DiskManagerView: View {
    let model: PocketModel
    @ObservedObject private var navigation: PocketNavigation
    @ObservedObject private var storage: FileWorkspaceModel

    init(model: PocketModel) {
        self.model = model
        navigation = model.navigation
        storage = model.storage
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.l) {
            PocketPageHeading(title: "\(PocketPage.diskManager.localizedTitle)", subtitle: navigation.diskTab.subtitle,
                              icon: PocketPage.diskManager.icon) {
                accessory
            }
            .pocketPageSections(DiskManagerTab.tabs.map { GlassTab(id: $0, title: $0.tabTitle, symbol: $0.isCleaner ? "sparkles" : $0.symbol) },
                                selection: tabSelection, label: "Bölüm")
            if navigation.diskTab.isCleaner { cleanerModePicker }
            switch navigation.diskTab {
            case .overview:
                StorageOverviewPanel(model: storage.overview, openInLens: { url in
                    navigation.open(DiskManagerTab.lens)
                    storage.lens.scan(url)
                }) {
                    DrivesSection(drives: model.drives, eject: model.drives.eject, health: model.drives.health)
                }
            case .cleanup: CleanupView(model: storage.junk)
            case .systemData: SystemDataView(model: .shared)
            case .lens: SpaceLensView(model: storage.lens)
            case .files: FileWorkspaceView(model: storage)
            }
        }
        .pocketPage()
    }

    /// The tab bar shows one Disk Temizleyici tab; choosing it returns to the mode used last.
    private var tabSelection: Binding<DiskManagerTab> {
        Binding(get: { navigation.diskTab.tab }, set: { tab in
            navigation.open(tab.isCleaner ? DiskManagerTab(rawValue: lastCleanerMode) ?? .systemData : tab)
        })
    }

    @AppStorage("MacPocket.diskCleanerMode") private var lastCleanerMode = DiskManagerTab.systemData.rawValue

    /// Derin Tarama measures every item with its safety and what comes back; Hızlı picks categories and cleans
    /// them in one go.
    private var cleanerModePicker: some View {
        HStack(spacing: PocketSpacing.m) {
            Picker("Mod", selection: Binding(get: { navigation.diskTab }, set: { mode in
                lastCleanerMode = mode.rawValue
                navigation.open(mode)
            })) {
                Label("Derin Tarama", systemImage: DiskManagerTab.systemData.symbol).tag(DiskManagerTab.systemData)
                Label("Hızlı", systemImage: DiskManagerTab.cleanup.symbol).tag(DiskManagerTab.cleanup)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            Text(navigation.diskTab == .systemData
                 ? "Her kalemi boyutu, güvenlik seviyesi ve silinince ne olacağıyla gösterir."
                 : "Kategorileri seç, tek seferde tara ve temizle.")
                .font(.callout).foregroundStyle(Color.readableSecondary).lineLimit(1)
        }
        .onChange(of: navigation.diskTab) { _, tab in if tab.isCleaner { lastCleanerMode = tab.rawValue } }
    }

    @ViewBuilder private var accessory: some View {
        switch navigation.diskTab {
        case .overview: DrivesRefreshButton(drives: model.drives, eject: model.drives.eject)
        case .cleanup: CleanupHeadingActions(model: storage.junk)
        case .systemData: SystemDataHeadingActions(model: .shared)
        case .lens, .files: EmptyView()
        }
    }
}

// MARK: - Drives

/// What the drive cards show beyond the eject list: connection, health join key and per-volume capacity.
struct DriveDetails: Equatable, Sendable {
    var connection: DiskConnection?
    /// Matches `DiskHealthReading.id`.
    var storageDeviceID: UInt64?
    var volumes: [MountedCapacity]

    struct MountedCapacity: Equatable, Sendable, Identifiable {
        let path: String
        let capacity: VolumeCapacity
        var id: String { path }
    }

    /// Reads I/O Registry and file system values; call off the main thread.
    static func read(bsdName: String?, mountPaths: [String]) -> DriveDetails {
        DriveDetails(connection: bsdName.flatMap(DiskConnection.read(bsdName:)),
                     storageDeviceID: bsdName.flatMap(DiskConnection.storageDeviceID(bsdName:)),
                     volumes: mountPaths.compactMap { path in
                         (try? VolumeCapacity.read(URL(fileURLWithPath: path))).map { MountedCapacity(path: path, capacity: $0) }
                     })
    }
}

/// Every drive on one model so the overview's cards survive tab and page switches.
@MainActor
final class DiskDrivesModel: ObservableObject {
    let eject = USBEjectModel()
    let health = DiskHealthModel()
    @Published private(set) var startup: DriveDetails?
    /// By `EjectDrive.id`.
    @Published private(set) var external: [String: DriveDetails] = [:]

    /// Watches drives and health while the overview is on screen.
    func run() async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.eject.run() }
            group.addTask { await self.health.run() }
        }
    }

    /// Re-reads connections and free space; cheap, so it follows every drive or health update.
    func reloadDetails() async {
        let drives = eject.drives.map { ($0.id, $0.mountPaths) }
        // The home folder's volume is the one Finder and Storage settings describe (the data volume).
        let home = NSHomeDirectory()
        let (startup, external) = await Task.detached(priority: .utility) {
            let startup = DriveDetails.read(bsdName: DiskConnection.bsdName(volumePath: "/"), mountPaths: [home])
            let external = Dictionary(drives.map { ($0.0, DriveDetails.read(bsdName: $0.0, mountPaths: $0.1)) },
                                      uniquingKeysWith: { first, _ in first })
            return (startup, external)
        }.value
        if self.startup != startup { self.startup = startup }
        if self.external != external { self.external = external }
    }

    /// Health readings no card claimed (a drive without volumes, or a join that failed): still shown.
    func unmatchedReadings() -> [DiskHealthReading] {
        // Until the drives are read, every reading would look unclaimed and the startup SSD would show twice.
        guard startup != nil else { return [] }
        let claimed = Set(([startup] + external.values.map(Optional.some)).compactMap { $0?.storageDeviceID })
        return health.readings.filter { !claimed.contains($0.id) }
    }

    func reading(for details: DriveDetails?) -> DiskHealthReading? {
        guard let id = details?.storageDeviceID else { return nil }
        return health.readings.first { $0.id == id }
    }
}

private struct DrivesRefreshButton: View {
    let drives: DiskDrivesModel
    @ObservedObject var eject: USBEjectModel

    var body: some View {
        Button {
            Task {
                await eject.refresh()
                await drives.health.refresh()
                await drives.reloadDetails()
            }
        } label: { Label("Yenile", systemImage: "arrow.clockwise") }
        .disabled(eject.refreshing || eject.ejecting)
        .help("Sürücüleri, sağlık bilgisini ve boş alanı yeniden oku")
    }
}

private struct DrivesSection: View {
    @ObservedObject var drives: DiskDrivesModel
    @ObservedObject var eject: USBEjectModel
    @ObservedObject var health: DiskHealthModel

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("Sürücüler", icon: "externaldrive.connected.to.line.below") {
                if eject.drives.count > 1 {
                    Button { Task { await eject.eject(Set(eject.drives.map(\.id))) } } label: {
                        Label("Tümünü Çıkar", systemImage: "eject")
                    }
                    .controlSize(.small)
                    .disabled(eject.ejecting)
                    .help("Bütün harici diskleri güvenle çıkar")
                }
            }
            if let error = eject.error { CompactNotice(summary: String(localized: "Harici diskler okunamadı"), detail: error, tone: .warning) }
            if let success = eject.success { CompactNotice(summary: success, tone: .success) }
            PocketEqualHeightGrid(minimumWidth: 380, spacing: PocketSpacing.m) {
                DriveCard(kind: .startup, details: drives.startup, reading: drives.reading(for: drives.startup), healthLoaded: health.loaded)
                ForEach(eject.drives) { drive in
                    let details = drives.external[drive.id]
                    DriveCard(kind: .external(drive, eject), details: details, reading: drives.reading(for: details), healthLoaded: health.loaded)
                }
                ForEach(drives.unmatchedReadings()) { reading in
                    DriveCard(kind: .healthOnly, details: nil, reading: reading, healthLoaded: health.loaded)
                }
                if eject.loaded, eject.drives.isEmpty { NoExternalDriveCard() }
            }
        }
        .task { await drives.run() }
        // Connections and free space follow the eject list (plug, unplug, eject) and each health reading.
        .task(id: eject.drives.map(\.identity)) { await drives.reloadDetails() }
        .onChange(of: health.updatedAt) { Task { await drives.reloadDetails() } }
    }
}

private struct NoExternalDriveCard: View {
    var body: some View {
        VStack(spacing: PocketSpacing.s) {
            Image(systemName: "externaldrive.badge.plus").font(.title2).foregroundStyle(.secondary)
            Text("Harici disk bağlı değil").font(.headline)
            Text("USB bellek veya harici SSD bağladığında burada görünür; güvenle çıkarabilirsin.")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(PocketSpacing.l)
        .overlay {
            RoundedRectangle(cornerRadius: PocketRadius.large, style: .continuous)
                .strokeBorder(.secondary.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
        }
    }
}

private struct DriveCard: View {
    enum Kind {
        case startup
        case external(EjectDrive, USBEjectModel)
        /// A drive only the health reader saw.
        case healthOnly
    }

    let kind: Kind
    let details: DriveDetails?
    let reading: DiskHealthReading?
    /// Until the first health read finishes, a missing reading means "not yet", not "none".
    let healthLoaded: Bool
    @State private var showHealth = false
    @State private var showUsers = false

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            HStack(alignment: .top, spacing: PocketSpacing.m) {
                PocketIconTile(symbol: symbol, tint: tint, size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: title).font(.headline).lineLimit(1)
                    if let subtitle { Text(verbatim: subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer(minLength: PocketSpacing.s)
                if let reading { HealthBadge(reading: reading) }
            }
            badges
            ForEach(details?.volumes ?? []) { volume in
                VolumeCapacityRow(volume: volume, showName: (details?.volumes.count ?? 0) > 1)
            }
            if case let .external(drive, _) = kind, drive.volumes.allSatisfy({ $0.mountPath == nil }) {
                Label("Bağlı bölüm yok", systemImage: "externaldrive").font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if case let .external(drive, eject) = kind, let failure = eject.failures[drive.id] {
                CompactNotice(summary: String(localized: "Çıkarılamadı"), detail: failure, tone: .warning)
            }
            actions
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .pocketCard()
    }

    private var isExternal: Bool { if case .external = kind { true } else { false } }

    private var title: String {
        switch kind {
        case .startup: details?.volumes.first?.capacity.name ?? String(localized: "Başlangıç diski")
        case let .external(drive, _): drive.volumes.first(where: { $0.mountPath != nil })?.name ?? drive.name
        case .healthOnly: reading?.model ?? String(localized: "NVMe disk")
        }
    }

    private var subtitle: String? {
        let model = details?.connection?.deviceModel ?? reading?.model
        switch kind {
        case .startup: return model ?? String(localized: "Dahili disk")
        case let .external(drive, _):
            return [model ?? drive.name, pocketDiskBytes(Int64(clamping: drive.capacity))].joined(separator: " · ")
        case .healthOnly: return reading?.capacityBytes.map(pocketDiskBytes)
        }
    }

    private var symbol: String {
        switch kind {
        case .startup: "internaldrive.fill"
        case .external: details?.connection?.symbol ?? "externaldrive.fill"
        case .healthOnly: "internaldrive"
        }
    }

    private var tint: Color { isExternal ? Color(hex: 0x0A84FF) : PocketTheme.disk }

    @ViewBuilder private var badges: some View {
        if let connection = details?.connection {
            PocketFlowLayout(spacing: PocketSpacing.xs, lineSpacing: PocketSpacing.xs) {
                ForEach(Array(connection.badges(measuredSequentialRead: nil).enumerated()), id: \.offset) { _, badge in
                    MiniBadge(text: badge.text, systemImage: badge.symbol, tint: badge.tint)
                }
                if let temperature = reading?.health.temperatureCelsius {
                    MiniBadge(text: "\(temperature.formatted(.number.precision(.fractionLength(0)))) °C", systemImage: "thermometer.medium")
                } else if reading == nil, healthLoaded {
                    MiniBadge(text: String(localized: "Sağlık verisi yok"), systemImage: "heart.slash")
                        .help("Bu disk SMART sağlık bilgisi yayınlamıyor. USB kutuları bu bilgiyi genellikle iletmez; dahili ve doğrudan bağlı NVMe diskler bildirir.")
                }
            }
        }
    }

    @ViewBuilder private var actions: some View {
        HStack(spacing: PocketSpacing.s) {
            if let path = details?.volumes.first?.path {
                Button { NSWorkspace.shared.open(URL(fileURLWithPath: path)) } label: { Label("Finder", systemImage: "folder") }
                    .help("Finder’da aç")
            }
            if let reading {
                Button { showHealth = true } label: { Label("Sağlık", systemImage: "heart.text.square") }
                    .help("SSD’nin kendi bildirdiği yıpranma, yazılan veri ve hata sayaçları (NVMe SMART)")
                    .popover(isPresented: $showHealth, arrowEdge: .bottom) {
                        ScrollView { DiskHealthCard(reading: reading).padding() }
                            .frame(width: 520, height: 460)
                    }
            }
            if case let .external(drive, eject) = kind {
                Button { showUsers = true } label: { Label("Kullananlar", systemImage: "person.2") }
                    .help("Diski kullanan uygulamaları ve açık dosyaları gör")
                    .popover(isPresented: $showUsers, arrowEdge: .bottom) {
                        DriveUsersList(eject: eject, drive: drive)
                            .padding()
                            .frame(width: 440)
                            .task { if eject.usage[drive.id] == nil { await eject.inspect(drive) } }
                    }
                Spacer(minLength: 0)
                Button { Task { await eject.eject([drive.id]) } } label: { Label("Çıkar", systemImage: "eject.fill") }
                    .buttonStyle(.pocketPrimary)
                    .disabled(eject.ejecting)
                    .help("Diskin bütün bölümlerini güvenle çıkar")
            }
        }
        .controlSize(.small)
    }
}

/// "Sağlıklı · Ömür %98" in the card's corner; the full SMART card opens from the Sağlık button.
private struct HealthBadge: View {
    let reading: DiskHealthReading

    var body: some View {
        let assessment = reading.health.assessment
        PocketStatusBadge(text: String(localized: "\(assessment.title) · Ömür %\(reading.health.lifeRemaining)"),
                          systemImage: assessment.tone.symbol, tone: assessment.tone)
    }
}

extension DiskHealthAssessment {
    var tone: PocketTone {
        switch level {
        case .good: .success
        case .attention: .warning
        case .critical: .critical
        }
    }
}

private struct VolumeCapacityRow: View {
    let volume: DriveDetails.MountedCapacity
    let showName: Bool

    var body: some View {
        let capacity = volume.capacity
        let used = Double(capacity.usedBytes) / Double(max(1, capacity.totalBytes))
        VStack(alignment: .leading, spacing: PocketSpacing.xs) {
            HStack(alignment: .firstTextBaseline) {
                if showName { Text(verbatim: capacity.name).font(.callout.weight(.medium)).lineLimit(1) }
                Text("\(pocketDiskBytes(capacity.availableBytes)) boş").font(.callout.weight(.semibold)).monospacedDigit()
                Spacer(minLength: PocketSpacing.s)
                Text("\(pocketDiskBytes(capacity.usedBytes)) / \(pocketDiskBytes(capacity.totalBytes))")
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            ProgressView(value: min(1, max(0, used))).tint(used > 0.9 ? PocketTone.critical.color : used > 0.8 ? .orange : PocketTheme.disk)
            if capacity.purgeableBytes > 0 {
                Text("\(pocketDiskBytes(capacity.purgeableBytes)) temizlenebilir alan; macOS gerektiğinde boşaltır")
                    .font(.caption).foregroundStyle(.secondary)
                    .help("Boşaltılabilir (purgeable) veri: iCloud’da da bulunan dosyalar, anlık görüntüler ve önbellekler.")
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Apps holding files open on a drive: why an eject fails, and where to go to fix it.
struct DriveUsersList: View {
    @ObservedObject var eject: USBEjectModel
    let drive: EjectDrive

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            Text("Diski kullanan uygulamalar").font(.headline)
            if eject.checking.contains(drive.id) { ProgressView("Kullanım denetleniyor…").controlSize(.small) }
            if let report = eject.usage[drive.id] {
                if report.users.isEmpty {
                    Text("Bu oturumda açık dosya bildirilmedi. macOS çıkarma sırasında yeniden denetler.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: PocketSpacing.s) {
                        ForEach(report.users) { user in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    let app = NSRunningApplication(processIdentifier: user.pid)
                                    Text(verbatim: app?.localizedName ?? user.command).fontWeight(.medium)
                                    Text(verbatim: "PID \(user.pid)").foregroundStyle(.secondary)
                                    Spacer()
                                    if let url = app?.bundleURL {
                                        Button("Uygulamaya Git") { NSWorkspace.shared.open(url) }.controlSize(.small)
                                    }
                                }
                                Text(String(localized: "\(user.files.count) açık dosya")).font(.caption).foregroundStyle(.secondary)
                                ForEach(Array(user.files.prefix(5)), id: \.self) { path in
                                    Text(verbatim: path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .font(.callout)
                        }
                    }
                }
                .frame(maxHeight: 280)
                if report.limited { PocketMessage(String(localized: "Bazı kullanım bilgileri okunamadı."), tone: .warning) }
            }
            Text("Yalnız bu oturumda erişilebilen süreçler gösterilir. Açık dosyaları kaydedip ilgili uygulamayı kapatarak yeniden deneyebilirsin.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button("Kullanımı Yenile") { Task { await eject.inspect(drive) } }
                .controlSize(.small).disabled(eject.checking.contains(drive.id))
        }
    }
}
