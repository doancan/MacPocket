import AppKit
import MacPocketBenchmark
import MacPocketCore
import MacPocketUI
import SwiftUI

extension DiskManagerTab {
    var subtitle: LocalizedStringKey {
        switch self {
        case .overview: "Sürücülerin doluluğu, sağlığı ve bağlantısı; diskteki alanın dağılımı."
        case .systemData: "Önbellek, günlük ve geliştirici artıklarını bul; seçtiklerini sil."
        case .lens: "Bir klasörün alanını haritada gör; büyük, eski ve yinelenen dosyaları bul."
        }
    }

    /// One line for search results.
    var detail: String {
        switch self {
        case .overview: String(localized: "Sürücüler, doluluk, SSD sağlığı, güvenli çıkarma ve kategoriler")
        case .systemData: String(localized: "Önbellek, günlük, geliştirici artıkları ve Çöp Sepeti")
        case .lens: String(localized: "Klasörlerin alanını haritada gör; büyük, eski ve yinelenen dosyaları bul")
        }
    }

    /// Words people search for, in both languages, including the names of the pages and tools merged here.
    var searchKeywords: String {
        switch self {
        case .overview: "disk analizi storage disk sağlığı disk health smart ssd nvme usb çıkar eject harici external sürücü drive kapasite capacity"
        case .systemData: "disk temizleyici disk cleaner temizlik cleanup hızlı temizlik quick clean derin tarama deep scan önbellek cache günlük log çöp trash junk disk röntgeni system data sistem verisi simülatör simulator docker xcode"
        case .lens: "alan haritası area map space lens harita klasör folder dosya files büyük large eski old yinelenen duplicates indirilenler downloads treemap"
        }
    }
}

/// Disk Yöneticisi: drives, space and cleanup on one page, one tab per job.
struct DiskManagerView: View {
    let model: PocketModel
    @ObservedObject private var navigation: PocketNavigation

    init(model: PocketModel) {
        self.model = model
        navigation = model.navigation
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.l) {
            PocketPageHeading(title: "\(PocketPage.diskManager.localizedTitle)", subtitle: navigation.diskTab.subtitle,
                              icon: PocketPage.diskManager.icon) {
                accessory
            }
            .pocketPageSections(DiskManagerTab.allCases.map { GlassTab(id: $0, title: $0.localizedTitle, symbol: $0.symbol) },
                                selection: Binding(get: { navigation.diskTab }, set: { navigation.open($0) }), label: "Bölüm")
            switch navigation.diskTab {
            case .overview:
                let links = StorageOverviewLinks(openInMap: { url in
                    navigation.open(DiskManagerTab.lens)
                    model.areaMap.scan(url)
                }, openCleaner: { navigation.open(DiskManagerTab.systemData) },
                openApplications: { navigation.select(.applications) })
                StorageOverviewPanel(model: model.overview, links: links) {
                    DrivesSection(drives: model.drives, eject: model.drives.eject, health: model.drives.health,
                                  openInMap: links.openInMap, openCleaner: links.openCleaner)
                }
            case .systemData: SystemDataView(model: .shared)
            case .lens: AreaMapView(model: model.areaMap)
            }
        }
        .pocketPage()
    }

    @ViewBuilder private var accessory: some View {
        switch navigation.diskTab {
        case .overview: OverviewHeadingActions(overview: model.overview, drives: model.drives, eject: model.drives.eject)
        case .systemData: SystemDataHeadingActions(model: .shared)
        case .lens: AreaMapHeadingActions(model: model.areaMap)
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

    /// An external drive's details; call off the main thread.
    static func read(_ drive: EjectDrive) -> DriveDetails {
        DriveDetails(connection: DiskConnection.read(bsdName: drive.id), storageDeviceID: DiskConnection.storageDeviceID(bsdName: drive.id),
                     volumes: capacityRows(of: drive) { try? VolumeCapacity.read(URL(fileURLWithPath: $0)) })
    }

    /// One row per mounted volume, except that the APFS volumes of one container share a row: each of them reports
    /// the container's size and free space, so separate rows would make the drive look several times its size.
    /// A partition of the physical disk (`disk4s1` on `disk4`) has a size of its own and keeps its row.
    static func capacityRows(of drive: EjectDrive, capacity: (String) -> VolumeCapacity?) -> [MountedCapacity] {
        var rows: [(key: String, path: String, names: [String], capacity: VolumeCapacity)] = []
        var seenPaths = Set<String>()
        for volume in drive.volumes {
            guard let path = volume.mountPath, seenPaths.insert(path).inserted, let measured = capacity(path) else { continue }
            let container = volume.id.range(of: #"^disk[0-9]+"#, options: .regularExpression).map { String(volume.id[$0]) }
            let key = container.flatMap { $0 == drive.id ? nil : $0 } ?? path
            if let index = rows.firstIndex(where: { $0.key == key }) {
                rows[index].names.append(volume.name)
            } else {
                rows.append((key, path, [volume.name], measured))
            }
        }
        return rows.map { row in
            guard row.names.count > 1 else { return MountedCapacity(path: row.path, capacity: row.capacity) }
            let shared = VolumeCapacity(name: row.names.joined(separator: ", "), totalBytes: row.capacity.totalBytes,
                                        availableBytes: row.capacity.availableBytes,
                                        importantAvailableBytes: row.capacity.importantAvailableBytes)
            return MountedCapacity(path: row.path, capacity: shared)
        }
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


    /// What the details are read from. Mounting a volume ("Bağla") keeps the drive's identity but adds a mount
    /// path, and the card's free space has to follow it.
    nonisolated static func detailsKey(_ drives: [EjectDrive]) -> [[String]] {
        drives.map { [$0.identity] + $0.mountPaths }
    }

    /// Free space changes as files are copied, so it is re-read while the window is on screen, but less often than
    /// SMART: each read asks macOS to size the purgeable data on every mounted volume.
    static let freeSpaceInterval: Duration = .seconds(60)

    func followFreeSpace(visible: Bool) async {
        guard visible else { return }
        while !Task.isCancelled {
            do { try await Task.sleep(for: Self.freeSpaceInterval) } catch { return }
            await reloadDetails()
        }
    }

    /// Re-reads connections and free space: on a drive change, Rescan, and every minute while the window is shown.
    func reloadDetails() async {
        let drives = eject.drives
        // The home folder's volume is the one Finder and Storage settings describe (the data volume).
        let home = NSHomeDirectory()
        let (startup, external) = await Task.detached(priority: .utility) {
            let startup = DriveDetails.read(bsdName: DiskConnection.bsdName(volumePath: "/"), mountPaths: [home])
            let external = Dictionary(drives.map { ($0.id, DriveDetails.read($0)) },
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

/// The overview's scan button: re-reads the drives and measures the categories again.
private struct OverviewHeadingActions: View {
    @ObservedObject var overview: StorageOverviewModel
    let drives: DiskDrivesModel
    @ObservedObject var eject: USBEjectModel

    var body: some View {
        if overview.scanning {
            Button("Durdur") { overview.cancel() }
        } else if overview.report != nil || !overview.cacheChecked {
            // Before the first scan the page's empty state offers Tara; one prominent action per page.
            Button {
                Task {
                    await eject.refresh()
                    await drives.health.refresh()
                    await drives.reloadDetails()
                }
                overview.scan()
            } label: { Label(overview.report == nil ? "Tara" : "Yeniden Tara", systemImage: "arrow.clockwise") }
            .keyboardShortcut("r", modifiers: .command)
            .disabled(eject.refreshing || eject.ejecting)
            .help("Sürücüleri, sağlık bilgisini ve boş alanı yeniden oku; kategorileri yeniden ölç")
        }
    }
}

private struct DrivesSection: View {
    @ObservedObject var drives: DiskDrivesModel
    @ObservedObject var eject: USBEjectModel
    @ObservedObject var health: DiskHealthModel
    let openInMap: (URL) -> Void
    let openCleaner: () -> Void
    @State private var confirmEjectAll = false
    /// The drives the open confirmation lists; confirming ejects these, not whatever is plugged in by then.
    @State private var ejectAllTargets: [EjectDrive] = []
    @State private var windowVisible = false

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("Sürücüler", icon: "externaldrive.connected.to.line.below") {
                if eject.drives.filter({ !eject.isEjected($0) }).count > 1 {
                    Button {
                        ejectAllTargets = eject.drives.filter { !eject.isEjected($0) }
                        confirmEjectAll = true
                    } label: {
                        Label("Tümünü Çıkar", systemImage: "eject")
                    }
                    .controlSize(.small)
                    .disabled(eject.ejecting)
                    .help("Bütün harici diskleri güvenle çıkar")
                    .confirmationDialog("Bütün harici diskler çıkarılsın mı?", isPresented: $confirmEjectAll, titleVisibility: .visible) {
                        Button("Tümünü Çıkar") { Task { await eject.eject(ejectAllTargets) } }
                    } message: {
                        Text(verbatim: ejectAllTargets.map(\.displayName).joined(separator: ", "))
                    }
                }
            }
            if let error = eject.error { CompactNotice(summary: String(localized: "Harici diskler okunamadı"), detail: error, tone: .warning) }
            if let success = eject.success { CompactNotice(summary: success, tone: .success) }
            // Two cards fit side by side at the minimum window width.
            PocketEqualHeightGrid(minimumWidth: 320, spacing: PocketSpacing.m) {
                DriveCard(kind: .startup, details: drives.startup, reading: drives.reading(for: drives.startup), healthLoaded: health.loaded,
                          openInMap: openInMap, openCleaner: openCleaner)
                ForEach(eject.drives) { drive in
                    let details = drives.external[drive.id]
                    DriveCard(kind: .external(drive, eject), details: details, reading: drives.reading(for: details), healthLoaded: health.loaded,
                              openInMap: openInMap)
                }
                ForEach(drives.unmatchedReadings()) { reading in
                    DriveCard(kind: .healthOnly, details: nil, reading: reading, healthLoaded: health.loaded, openInMap: openInMap)
                }
                if eject.loaded, eject.drives.isEmpty { NoExternalDriveCard() }
            }
        }
        .background { MainWindowVisibility(changed: { windowVisible = $0 }) }
        // Disk Arbitration events cost nothing while idle and are followed while the overview is open; the SMART
        // reads poll, so they pause while the window is hidden, minimized or covered.
        .task { await eject.run() }
        .task(id: windowVisible) { await health.run(visible: windowVisible) }
        // Connections and free space follow the eject list (plug, unplug, eject) and Rescan. Not each health poll:
        // free space asks macOS to size purgeable data on every mounted volume, which is far costlier than SMART.
        .task(id: DiskDrivesModel.detailsKey(eject.drives)) { await drives.reloadDetails() }
        .task(id: windowVisible) { await drives.followFreeSpace(visible: windowVisible) }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in
            Task { await eject.applicationQuit() }
        }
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
    let openInMap: (URL) -> Void
    /// Only the startup disk offers the cleaner; it cleans that disk.
    var openCleaner: (() -> Void)?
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
                if let reading { healthBadge(reading) }
            }
            badges
            ForEach(details?.volumes ?? []) { volume in
                VolumeCapacityRow(volume: volume, showName: (details?.volumes.count ?? 0) > 1)
            }
            if case let .external(drive, eject) = kind { unmountedVolumes(of: drive, eject: eject) }
            if let openCleaner, details?.volumes.first?.capacity.suggestsCleaning == true {
                HStack(spacing: PocketSpacing.s) {
                    Label("Yer açmak için Disk Temizleyici’yi dene", systemImage: "sparkles").font(.callout)
                    Spacer(minLength: PocketSpacing.s)
                    Button("Aç", action: openCleaner).controlSize(.small)
                }
            }
            Spacer(minLength: 0)
            if case let .external(drive, eject) = kind {
                if let failure = eject.failures[drive.id] {
                    CompactNotice(summary: String(localized: "Çıkarılamadı"), detail: failure, tone: .warning)
                    BlockingApps(users: eject.usage[drive.id]?.users ?? [])
                }
                if let failure = eject.mountFailures[drive.id] {
                    // diskutil's own words stay behind the info button.
                    CompactNotice(summary: String(localized: "macOS bölümü bağlayamadı. Diski çıkarıp yeniden tak."), detail: failure, tone: .warning)
                }
            }
            actions
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .pocketCard()
    }

    /// "Sağlıklı · Ömür %98" in the card's corner; the full SMART card opens from the Sağlık button.
    private func healthBadge(_ reading: DiskHealthReading) -> some View {
        let assessment = reading.health.assessment
        return PocketStatusBadge(text: String(localized: "\(assessment.title) · Ömür %\(reading.health.lifeRemaining)"),
                                 systemImage: assessment.tone.symbol, tone: assessment.tone)
    }

    private var isExternal: Bool { if case .external = kind { true } else { false } }

    private var title: String {
        switch kind {
        case .startup: details?.volumes.first?.capacity.name ?? String(localized: "Başlangıç diski")
        case let .external(drive, _): drive.displayName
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

    /// The startup card opens the whole disk; the capacity row measures the home folder's volume, whose path
    /// is not the one people mean by "the disk".
    private var browsePath: String? {
        switch kind {
        case .startup: "/"
        case .external: details?.volumes.first?.path
        case .healthOnly: nil
        }
    }

    @ViewBuilder private var badges: some View {
        if let connection = details?.connection {
            PocketFlowLayout(spacing: PocketSpacing.xs, lineSpacing: PocketSpacing.xs) {
                ForEach(Array(connection.badges(measuredSequentialRead: nil, deviationsOnly: true).enumerated()), id: \.offset) { _, badge in
                    MiniBadge(text: badge.text, systemImage: badge.symbol, tint: badge.tint)
                        .help(connection.detailText(measuredSequentialRead: nil))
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

    /// Partitions macOS knows but has not mounted: dimmed, with a way to mount them. The EFI partition is
    /// left out; it is never mounted by hand.
    @ViewBuilder private func unmountedVolumes(of drive: EjectDrive, eject: USBEjectModel) -> some View {
        let unmounted = drive.volumes.filter { $0.mountPath == nil && !$0.isEFI }
        ForEach(unmounted, id: \.id) { volume in
            HStack(spacing: PocketSpacing.s) {
                Image(systemName: "externaldrive.badge.minus").foregroundStyle(.secondary).accessibilityHidden(true)
                Text(verbatim: volume.name).lineLimit(1)
                Text("Bağlı değil").font(.caption).foregroundStyle(.secondary)
                Spacer(minLength: PocketSpacing.s)
                Button("Bağla") { Task { await eject.mount(volume, of: drive) } }
                    .controlSize(.small)
                    .disabled(eject.mounting.contains(volume.id) || eject.ejecting)
                    .help(Text("\(volume.name) bölümünü bağla"))
            }
            .font(.callout)
            .opacity(0.7)
            .accessibilityElement(children: .combine)
        }
        if unmounted.isEmpty, drive.volumes.allSatisfy({ $0.mountPath == nil }) {
            Label("Bağlı bölüm yok. Diski çıkarıp yeniden takmayı dene.", systemImage: "externaldrive").font(.callout).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var actions: some View {
        HStack(spacing: PocketSpacing.s) {
            if let path = browsePath {
                iconButton("Finder", symbol: "folder", help: "Finder’da aç") { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
                if isExternal {
                    iconButton("Haritada Aç", symbol: "square.grid.3x3.square", help: "Diskin alanını haritada gör") {
                        openInMap(URL(fileURLWithPath: path))
                    }
                }
            }
            if let reading {
                iconButton("Sağlık", symbol: "heart.text.square",
                           help: "SSD’nin kendi bildirdiği yıpranma, yazılan veri ve hata sayaçları (NVMe SMART)") { showHealth = true }
                    .popover(isPresented: $showHealth, arrowEdge: .bottom) {
                        ScrollView { DiskHealthCard(reading: reading).padding() }
                            .frame(width: 520, height: 460)
                            .onGlassSurface()
                    }
            }
            if case let .external(drive, eject) = kind {
                iconButton("Kullanan uygulamalar", symbol: "person.2", help: "Diski kullanan uygulamaları ve açık dosyaları gör") { showUsers = true }
                    .popover(isPresented: $showUsers, arrowEdge: .bottom) {
                        DriveUsersList(eject: eject, drive: drive)
                            .padding()
                            .frame(width: 440)
                            .onGlassSurface()
                            // Always checked again: the cached list can name an app that has quit since.
                            .task { await eject.inspect(drive) }
                    }
                Spacer(minLength: 0)
                if eject.isEjected(drive) {
                    Label("Çıkarıldı · kabloyu çekebilirsin", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(PocketTone.success.readableTextColor)
                        .help("Disk güvenle çıkarıldı. Bazı kasalar kablo çekilene kadar listede görünmeye devam eder.")
                } else {
                    Button { Task { await eject.eject([drive.id]) } } label: { Label("Çıkar", systemImage: "eject.fill") }
                        .buttonStyle(.pocketPrimary)
                        .disabled(eject.ejecting)
                        .help("Diskin bütün bölümlerini güvenle çıkar")
                }
            }
        }
        .controlSize(.small)
    }

    /// Icon only; the label stays for VoiceOver and the tooltip says what it does.
    private func iconButton(_ title: LocalizedStringKey, symbol: String, help: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: symbol).labelStyle(.iconOnly) }
            .help(help)
    }
}

extension EjectDrive {
    /// What the card is called: the first mounted volume's name, as Finder shows it, else the media name.
    var displayName: String { volumes.first(where: { $0.mountPath != nil })?.name ?? name }
}

/// Up to three apps that kept a drive from ejecting, each with a way to its window to close the file.
private struct BlockingApps: View {
    private static let shownLimit = 3
    let users: [DiskUser]

    var body: some View {
        if !users.isEmpty {
            VStack(alignment: .leading, spacing: PocketSpacing.xs) {
                ForEach(users.prefix(Self.shownLimit)) { user in DriveUserHeader(user: user, showsPID: false) }
                if users.count > Self.shownLimit {
                    Text("ve \(users.count - Self.shownLimit) tane daha").font(.caption).foregroundStyle(.secondary)
                }
            }
            .font(.callout)
        }
    }
}

/// An app holding files open on a drive, with a button to bring it forward.
private struct DriveUserHeader: View {
    let user: DiskUser
    var showsPID = true

    var body: some View {
        let app = NSRunningApplication(processIdentifier: user.pid)
        HStack {
            Text(verbatim: app?.localizedName ?? user.command).fontWeight(.medium)
            if showsPID { Text(verbatim: "PID \(user.pid)").foregroundStyle(.secondary) }
            Spacer()
            if let url = app?.bundleURL {
                Button("Uygulamaya Git") { NSWorkspace.shared.open(url) }.controlSize(.small)
            }
        }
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

extension VolumeCapacity {
    /// The card points at the cleaner exactly when its bar turns from green: both read the same free space.
    var suggestsCleaning: Bool {
        totalBytes > 0 && SystemHealth.diskLevel(availableBytes: importantAvailableBytes, totalBytes: totalBytes) != .normal
    }
}

struct VolumeCapacityRow: View {
    let volume: DriveDetails.MountedCapacity
    let showName: Bool

    var body: some View {
        let capacity = volume.capacity
        let total = Double(max(1, capacity.totalBytes))
        let used = min(1, max(0, Double(capacity.usedBytes) / total))
        // Free space is Finder's figure, purgeable space included, as on the Overview, in the System Monitor and in
        // the health verdict.
        let free = capacity.importantAvailableBytes
        let level = SystemHealth.diskLevel(availableBytes: free, totalBytes: capacity.totalBytes)
        VStack(alignment: .leading, spacing: PocketSpacing.xs) {
            HStack(alignment: .firstTextBaseline, spacing: PocketSpacing.xs) {
                if showName { Text(verbatim: capacity.name).font(.callout.weight(.medium)).lineLimit(1) }
                Text("\(pocketDiskBytes(free)) boş").font(.callout.weight(.semibold)).monospacedDigit()
                if let note = pocketDiskLevelNote(level) {
                    Text(verbatim: "· \(note)").font(.callout).foregroundStyle(PocketTone(status: level).readableTextColor)
                }
                if capacity.purgeableBytes > 0 {
                    InfoButton(text: String(localized: "Finder’daki gibi, \(pocketDiskBytes(capacity.purgeableBytes)) boşaltılabilir alan dahil: iCloud’da da bulunan dosyalar, anlık görüntüler ve önbellekler. macOS yer gerektiğinde bunu kendisi boşaltır; o zamana kadar hemen kullanılabilen \(pocketDiskBytes(capacity.availableBytes)). Çubukta taralı görünür ve Disk Temizleyici’nin temizleyebileceği alandan ayrıdır."))
                        .font(.caption)
                }
                Spacer(minLength: PocketSpacing.s)
                Text("\(pocketDiskBytes(max(0, capacity.totalBytes - free))) / \(pocketDiskBytes(capacity.totalBytes))")
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            DriveCapacityBar(used: used, purgeable: min(used, Double(capacity.purgeableBytes) / total),
                        tint: pocketStatusColor(level, tint: PocketTheme.disk))
        }
        .accessibilityElement(children: .combine)
    }
}

/// Used space as a solid bar followed by the purgeable share, hatched: the solid length matches "used" and the
/// hatched and empty parts together match the free text, as Finder counts it.
private struct DriveCapacityBar: View {
    let used: Double
    let purgeable: Double
    let tint: Color

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                Rectangle().fill(.quaternary)
                Rectangle().fill(tint).frame(width: width * (used - purgeable))
                if purgeable > 0 {
                    PurgeableHatch(tint: tint)
                        .frame(width: width * purgeable)
                        .offset(x: width * (used - purgeable))
                }
            }
            .clipShape(Capsule())
        }
        .frame(height: 6)
        .accessibilityHidden(true)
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
                                DriveUserHeader(user: user)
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
