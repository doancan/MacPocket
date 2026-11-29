import AppKit
import MacPocketCore
import SwiftUI

// MARK: - Shared visuals

extension StorageCategory {
    var color: Color {
        switch self {
        case .applications: Color(hex: 0x7B5CFF)
        case .documents: Color(hex: 0x0A84FF)
        case .developer: Color(hex: 0xFF9F0A)
        case .appData: Color(hex: 0x5E5CE6)
        case .appContainers: Color(hex: 0xBF5AF2)
        case .caches: Color(hex: 0xE8458B)
        case .logs: Color(hex: 0xA2845E)
        case .downloads: Color(hex: 0x30B0C7)
        case .photos: Color(hex: 0xFFC300)
        case .media: Color(hex: 0xFF453A)
        case .otherUser: Color(hex: 0x34C1A6)
        case .systemLibrary: Color(hex: 0x6C7A89)
        case .trash: Color(hex: 0x8E8E93)
        case .system: Color(light: 0xC4C7CE, dark: 0x5A5D66)
        }
    }
}

/// Indeterminate scan ring: a rotating arc around a glyph. Static when Reduce Motion is on.
struct PocketScanRing: View {
    var tint: Color
    var symbol: String
    var size: CGFloat = 132
    var active: Bool
    @PocketReduceMotion private var reduceMotion

    var body: some View {
        ZStack {
            Circle().stroke(tint.opacity(active ? 0.14 : 0.85), lineWidth: size * 0.075)
            // A separate view so its spin state starts fresh every time scanning starts.
            if active { SpinningArc(tint: tint, lineWidth: size * 0.075) }
            Circle()
                .fill(RadialGradient(colors: [tint.opacity(0.22), tint.opacity(0.04)], center: .center, startRadius: 0, endRadius: size * 0.42))
                .padding(size * 0.12)
            Image(systemName: symbol)
                .font(.system(size: size * 0.3, weight: .semibold))
                .foregroundStyle(tint)
                .symbolRenderingMode(.hierarchical)
                .contentTransition(.symbolEffect(.replace))
        }
        .frame(width: size, height: size)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: active)
        .accessibilityHidden(true)
    }
}

private struct SpinningArc: View {
    let tint: Color
    let lineWidth: CGFloat
    @State private var spin = false
    @PocketReduceMotion private var reduceMotion

    var body: some View {
        Circle()
            .trim(from: 0, to: reduceMotion ? 1 : 0.28)
            .stroke(AngularGradient(colors: [tint.opacity(reduceMotion ? 0.6 : 0), tint], center: .center),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
            .rotationEffect(.degrees(spin ? 360 : 0))
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.linear(duration: 1.1).repeatForever(autoreverses: false)) { spin = true }
            }
    }
}

/// Short description of live scan progress.
@MainActor
func pocketScanProgressText(_ snapshot: StorageScanControl.Snapshot?) -> String {
    guard let snapshot, snapshot.visitedEntries > 0 else { return String(localized: "Hazırlanıyor…") }
    var text = String(localized: "\(snapshot.visitedEntries) öğe · \(pocketDiskBytes(snapshot.measuredBytes))")
    if !snapshot.currentName.isEmpty { text += " · \(snapshot.currentName)" }
    return text
}

// MARK: - Volume overview

/// Where the overview's cards lead; the pages merge and change, so only navigation calls cross over.
struct StorageOverviewLinks {
    let openInMap: (URL) -> Void
    let openCleaner: () -> Void
    let openApplications: () -> Void
}

extension StorageCategory {
    enum Destination { case cleaner, map, applications }

    /// The page that helps most with the category; nil when Finder is all there is to offer.
    var destination: Destination? {
        switch self {
        case .caches, .logs, .trash, .downloads, .developer: .cleaner
        case .documents, .otherUser, .photos, .media: .map
        case .applications: .applications
        case .appData, .appContainers, .systemLibrary, .system: nil
        }
    }
}

extension APFSVolumeRole {
    var title: String {
        switch self {
        case .system: String(localized: "Sistem")
        case .data: String(localized: "Veri")
        case .preboot: String(localized: "Önyükleme")
        case .recovery: String(localized: "Kurtarma")
        case .vm: String(localized: "Sanal bellek")
        case .other: String(localized: "Diğer birimler")
        }
    }
}

/// A lighter, diagonally striped block: space macOS gives back when it needs it.
struct PurgeableHatch: View {
    let tint: Color

    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(tint.opacity(0.18)))
            var stripes = Path()
            var x = -size.height
            while x < size.width {
                stripes.move(to: CGPoint(x: x, y: size.height))
                stripes.addLine(to: CGPoint(x: x + size.height, y: 0))
                x += 5
            }
            context.stroke(stripes, with: .color(tint.opacity(0.6)), lineWidth: 1)
        }
        .accessibilityHidden(true)
    }
}

/// Disk Yöneticisi's overview: `top` (the drive cards) above the startup disk's capacity and categories.
struct StorageOverviewPanel<Top: View>: View {
    @ObservedObject var model: StorageOverviewModel
    let links: StorageOverviewLinks
    @ViewBuilder let top: Top
    @State private var hovered: StorageCategory?
    @PocketReduceMotion private var reduceMotion

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PocketSpacing.l) {
                top
                capacityCard
                FullDiskAccessBanner(consequence: "Korunan klasörler kategori boyutlarına sayılmaz; \"Sistem ve Diğer\" payı gerçekte olduğundan büyük görünebilir.")
                if let failure = model.failure { PocketMessage(failure, tone: .critical) }
                if let report = model.report {
                    categoryGrid(report)
                } else if model.cacheChecked, !model.scanning {
                    ContentUnavailableView {
                        Label("Kategorileri ölç", systemImage: "chart.bar.xaxis")
                    } description: {
                        Text("Uygulamalar, belgeler, önbellekler ve geliştirici verilerinin diskte gerçekte kapladığı alanı ölçer. Dosyalar değiştirilmez.")
                    } actions: {
                        Button("Ölçmeyi Başlat") { model.scan() }.buttonStyle(.pocketPrimary)
                    }
                    .padding(.vertical, PocketSpacing.xl)
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.bottom, PocketSpacing.l)
        }
        .scrollIndicators(.automatic)
        .onAppear { model.loadIfNeeded() }
    }

    // MARK: Capacity

    /// Used space now; a category scan can be days old, so its remainder is computed against this.
    private func currentUsedBytes(_ report: StorageOverviewReport) -> Int64 { model.volume?.usedBytes ?? report.volume.usedBytes }

    /// What fills the startup disk; its free space and purgeable share are on the drive card above.
    private var capacityCard: some View {
        let volume = model.volume ?? model.report?.volume
        return VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("Alan dağılımı", icon: "chart.bar.xaxis") {
                Text(verbatim: volume?.name ?? "")
            }
            capacityBar(volume)
                .frame(height: 22)
            if let report = model.report { legend(report) }
            Divider()
            statusRow(volume)
        }
        .pocketCard()
    }

    private func capacityBar(_ volume: VolumeCapacity?) -> some View {
        GeometryReader { proxy in
            let total = Double(max(1, volume?.totalBytes ?? 1))
            let segments: [(StorageCategory?, Int64)] = model.report.map { report in report.segments(usedBytes: currentUsedBytes(report)).map { ($0.category, $0.bytes) } }
                ?? [(nil, volume?.usedBytes ?? 0)]
            // Measured sizes can exceed used space (APFS clones are counted per copy); scale to fit.
            let used = max(Double(segments.reduce(0) { $0 + $1.1 }), 1)
            let usedFraction = min(1, Double(volume?.usedBytes ?? 0) / total)
            let usedWidth = proxy.size.width * usedFraction
            let scale = usedWidth / used
            // Purgeable space is part of "used"; it closes the used part, like the drive card's bar.
            let purgeableWidth = min(usedWidth, proxy.size.width * Double(volume?.purgeableBytes ?? 0) / total)
            HStack(spacing: 1.5) {
                ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                    let width = max(0, Double(segment.1) * scale - 1.5)
                    if width >= 1 {
                        Rectangle()
                            .fill(segment.0?.color ?? PocketPage.diskManager.tint)
                            .opacity(hovered == nil || hovered == segment.0 ? 1 : 0.35)
                            .frame(width: width)
                            .help(segment.0.map { Text(verbatim: "\($0.title): \(pocketDiskBytes(segment.1))") } ?? Text("Kullanılan: \(pocketDiskBytes(segment.1))"))
                            .onHover { inside in if inside { hovered = segment.0 } else if hovered == segment.0 { hovered = nil } }
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .overlay(alignment: .leading) {
                if purgeableWidth >= 1, let volume {
                    PurgeableHatch(tint: PocketPage.diskManager.tint)
                        .frame(width: purgeableWidth)
                        .offset(x: usedWidth - purgeableWidth)
                        .help(Text("Temizlenebilir: \(pocketDiskBytes(volume.purgeableBytes))"))
                }
            }
            .background { PocketTheme.sidebar }
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: hovered)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Disk doluluğu")
        .accessibilityValue(volume.map { Text("\(pocketDiskBytes($0.usedBytes)) kullanımda, \(pocketDiskBytes($0.availableBytes)) boş") } ?? Text(verbatim: ""))
    }

    private func legend(_ report: StorageOverviewReport) -> some View {
        // Wide enough for the longest category name ("Diğer Kullanıcı Dosyaları") plus its size.
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: PocketSpacing.l, alignment: .leading)],
                  alignment: .leading, spacing: PocketSpacing.xs) {
            ForEach(report.segments(usedBytes: currentUsedBytes(report)), id: \.category) { segment in
                HStack(spacing: PocketSpacing.s) {
                    Circle().fill(segment.category.color).frame(width: 9, height: 9)
                    Text(segment.category.title).lineLimit(1).layoutPriority(1)
                    Spacer(minLength: PocketSpacing.xs)
                    Text(pocketDiskBytes(segment.bytes)).foregroundStyle(.secondary).monospacedDigit()
                }
                .font(.callout)
                .padding(.vertical, 2).padding(.horizontal, PocketSpacing.xs)
                .background(hovered == segment.category ? segment.category.color.opacity(0.12) : .clear,
                            in: RoundedRectangle(cornerRadius: PocketRadius.small))
                .onHover { inside in if inside { hovered = segment.category } else if hovered == segment.category { hovered = nil } }
            }
        }
    }

    @ViewBuilder
    private func statusRow(_ volume: VolumeCapacity?) -> some View {
        HStack(spacing: PocketSpacing.m) {
            if model.scanning {
                ProgressView().controlSize(.small)
                Text(pocketScanProgressText(model.progress))
                    .font(.callout).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                Spacer(minLength: PocketSpacing.s)
                Button("İptal Et", role: .cancel) { model.cancel() }
            } else {
                if let report = model.report {
                    Label("Son ölçüm \(report.scannedAt.formatted(.relative(presentation: .named).locale(pocketLocale)))",
                          systemImage: "clock")
                        .help(Text("\(report.scannedAt.formatted(date: .complete, time: .standard)) · \(Int(report.duration.rounded())) sn"))
                    if report.isOutdated(usedBytes: currentUsedBytes(report)) {
                        PocketStatusBadge(text: "Ölçüm güncel değil", systemImage: PocketTone.warning.symbol, tone: .warning)
                            .help("Disk doluluğu son ölçümden bu yana çok değişti. Kategori boyutlarını güncellemek için Yenile’ye bas.")
                    }
                    if report.budgetExhausted {
                        PocketStatusBadge(text: "Süre sınırına ulaşıldı", systemImage: PocketTone.warning.symbol, tone: .warning)
                            .help(budgetHelp(report))
                    }
                    if report.unreadableCount > 0 {
                        PocketStatusBadge(text: "\(report.unreadableCount) öğe okunamadı", systemImage: PocketTone.neutral.symbol)
                            .help("Korumalı birkaç öğe okunamadı; boyutlar biraz eksik olabilir. Tam Disk Erişimi verirsen hepsi ölçülür.")
                    }
                } else {
                    Label("Kategoriler henüz ölçülmedi", systemImage: "clock")
                }
                Spacer(minLength: PocketSpacing.s)
                // Before the first scan the card below offers it, with what measuring does.
                if model.report != nil {
                    Button("Yenile") { model.scan() }.help("Kategorileri yeniden ölç")
                }
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
    }

    private func budgetHelp(_ report: StorageOverviewReport) -> String {
        let names = report.categories.filter { $0.measurement.truncated }.map(\.category.title).formatted(.list(type: .and))
        return String(localized: "Süre veya öğe sınırına ulaşıldı; boyutlar eksik olabilir: \(names). Yenile’ye basarak yeniden ölç.")
    }

    // MARK: Categories

    private func categoryGrid(_ report: StorageOverviewReport) -> some View {
        let usedBytes = currentUsedBytes(report)
        let used = Double(max(1, usedBytes))
        let (large, small) = report.splitSmall(usedBytes: usedBytes)
        return VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("Kategoriler", icon: "square.grid.2x2") {
                Text("Diskte kapladığı gerçek alan (ayrılmış boyut)")
            }
            PocketEqualHeightGrid(minimumWidth: 300, spacing: PocketSpacing.m) {
                ForEach(large) { usage in
                    StorageCategoryCard(usage: usage, share: Double(usage.bytes) / used, highlighted: hovered == usage.category, links: links)
                        .onHover { inside in if inside { hovered = usage.category } else if hovered == usage.category { hovered = nil } }
                }
                if !small.isEmpty { SmallCategoriesCard(usages: small, used: used) }
                systemCard(report, usedBytes: usedBytes)
            }
        }
    }

    /// "Sistem ve Diğer" split into what APFS reports exactly and what nothing explains.
    private func systemCard(_ report: StorageOverviewReport, usedBytes: Int64) -> some View {
        let total = report.systemAndOtherBytes(usedBytes: usedBytes)
        let unexplained = report.unexplainedBytes(usedBytes: usedBytes)
        return VStack(alignment: .leading, spacing: PocketSpacing.s) {
            HStack(spacing: PocketSpacing.m) {
                PocketIconTile(symbol: StorageCategory.system.symbol, tint: Color(hex: 0x8E8E93), size: 34)
                VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                    HStack(spacing: PocketSpacing.xs) {
                        Text(StorageCategory.system.title).font(.headline)
                        InfoButton(text: StorageCategory.system.detail + " " + String(localized: "Kullanılan alandan ölçülen kategoriler çıkarılarak hesaplanır."))
                    }
                    Text("\(pocketPercent(Double(total) / Double(max(1, usedBytes)) * 100)) kullanılan alanın").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Text(pocketDiskBytes(total)).font(.title3.weight(.semibold)).monospacedDigit()
            }
            if let apfs = report.apfs, apfs.systemSideBytes > 0 { systemSideRows(apfs) }
            if unexplained > 0 {
                VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                    HStack(spacing: PocketSpacing.xs) {
                        Text("Açıklanamayan").font(.callout.weight(.medium))
                        InfoButton(text: String(localized: "Ölçülen kategorilere ve macOS bölümlerine sığmayan alan: anlık görüntüler, ~/Library’nin geri kalanı, korumalı klasörler. Derin Tarama bunları kalem kalem ölçer."))
                        Spacer(minLength: PocketSpacing.s)
                        Text(pocketDiskBytes(unexplained)).font(.callout.weight(.medium)).monospacedDigit()
                    }
                    Button { links.openCleaner() } label: { Label("Derin Tarama’da incele", systemImage: "magnifyingglass") }
                        .buttonStyle(.borderless).controlSize(.small)
                        .help("Derin Tarama’yı aç ve alanı kalem kalem ölç")
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .pocketCard(padding: PocketSpacing.m)
    }

    private func systemSideRows(_ apfs: APFSContainerUsage) -> some View {
        VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
            HStack(spacing: PocketSpacing.xs) {
                Text("macOS ve bölümleri").font(.callout.weight(.medium))
                MiniBadge(text: String(localized: "Tam değer"), systemImage: "checkmark")
                InfoButton(text: String(localized: "APFS kapsayıcısının bildirdiği, bu bölümlerin gerçekten kapladığı alan; tahmin değil."))
                Spacer(minLength: PocketSpacing.s)
                Text(pocketDiskBytes(apfs.systemSideBytes)).font(.callout.weight(.medium)).monospacedDigit()
            }
            ForEach(apfs.systemSideRows, id: \.role) { row in
                HStack {
                    Text(row.role.title)
                    Spacer(minLength: PocketSpacing.s)
                    Text(pocketDiskBytes(row.bytes)).monospacedDigit()
                }
                .font(.caption).foregroundStyle(.secondary)
                .padding(.leading, PocketSpacing.m)
            }
        }
    }
}

/// Categories under half a percent of the used space share one card instead of one each.
private struct SmallCategoriesCard: View {
    let usages: [StorageCategoryUsage]
    let used: Double

    var body: some View {
        let total = usages.reduce(0) { $0 + $1.bytes }
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            HStack(spacing: PocketSpacing.m) {
                PocketIconTile(symbol: "ellipsis.circle", tint: Color(hex: 0x8E8E93), size: PocketIconSize.item)
                VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                    Text("Diğer küçük (\(usages.count))").font(.headline)
                    Text("\(pocketPercent(Double(total) / used * 100)) kullanılan alanın").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: PocketSpacing.s)
                Text(pocketDiskBytes(total)).font(.title3.weight(.semibold)).monospacedDigit()
            }
            VStack(spacing: PocketSpacing.xxs) {
                ForEach(usages) { usage in
                    HStack(spacing: PocketSpacing.s) {
                        Circle().fill(usage.category.color).frame(width: 9, height: 9)
                        Text(usage.category.title).lineLimit(1)
                        Spacer(minLength: PocketSpacing.s)
                        Text(pocketDiskBytes(usage.bytes)).foregroundStyle(.secondary).monospacedDigit()
                    }
                    .font(.callout)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .pocketCard(padding: PocketSpacing.m)
    }
}

private struct StorageCategoryCard: View {
    let usage: StorageCategoryUsage
    let share: Double
    let highlighted: Bool
    let links: StorageOverviewLinks

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            HStack(spacing: PocketSpacing.m) {
                PocketIconTile(symbol: usage.category.symbol, tint: usage.category.color, size: PocketIconSize.item)
                VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                    HStack(spacing: PocketSpacing.xs) {
                        Text(usage.category.title).font(.headline)
                        // Only a cut-off walk warns; a few unreadable entries are summarised on the status row.
                        if usage.measurement.truncated {
                            Image(systemName: PocketTone.warning.symbol).foregroundStyle(PocketTone.warning.color).font(.subheadline)
                                .help("Ölçüm sınıra ulaştı; boyut eksik olabilir.")
                        }
                    }
                    Text("\(usage.measurement.fileCount) dosya · \(pocketPercent(share * 100)) kullanılan alanın")
                        .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                }
                Spacer(minLength: PocketSpacing.s)
                Text(pocketDiskBytes(usage.bytes)).font(.title3.weight(.semibold)).monospacedDigit()
            }
            ProgressView(value: min(1, max(0, share))).tint(usage.category.color)
                .accessibilityHidden(true)
            if !usage.largestItems.isEmpty {
                VStack(spacing: PocketSpacing.xxs) {
                    ForEach(usage.largestItems.prefix(4)) { item in
                        StorageItemRow(item: item)
                    }
                }
            }
            actions
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .pocketCard(padding: PocketSpacing.m)
        .overlay {
            RoundedRectangle(cornerRadius: PocketRadius.large, style: .continuous)
                .strokeBorder(usage.category.color.opacity(highlighted ? 0.6 : 0), lineWidth: 1.5)
        }
        .help(usage.category.detail)
    }

    private var actions: some View {
        HStack(spacing: PocketSpacing.s) {
            switch usage.category.destination {
            case .cleaner:
                iconButton("Disk Temizleyici’de aç", symbol: "sparkles") { links.openCleaner() }
            case .map:
                if let folder = usage.mapFolder() {
                    iconButton("Haritada Aç", symbol: "square.grid.3x3.square",
                               help: Text("\((folder as NSString).abbreviatingWithTildeInPath) klasörünü haritada aç")) {
                        links.openInMap(URL(fileURLWithPath: folder))
                    }
                }
            case .applications:
                iconButton("Uygulamalar sayfasını aç", symbol: "app.badge") { links.openApplications() }
            case nil:
                EmptyView()
            }
            if let root = usage.measuredRoots.first {
                iconButton("Finder’da aç", symbol: "folder") { NSWorkspace.shared.open(URL(fileURLWithPath: root)) }
            }
            Spacer(minLength: 0)
        }
        .controlSize(.small)
        .buttonStyle(.borderless)
    }

    private func iconButton(_ title: LocalizedStringKey, symbol: String, help: Text? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: symbol).labelStyle(.iconOnly) }
            .help(help ?? Text(title))
    }
}

private struct StorageItemRow: View {
    let item: StorageItemUsage

    var body: some View {
        let url = URL(fileURLWithPath: item.path)
        HStack(spacing: PocketSpacing.s) {
            Image(nsImage: PocketIconCache.icon(for: url)).resizable().scaledToFit().frame(width: 16, height: 16)
                .accessibilityHidden(true)
            Text(FileManager.default.displayName(atPath: item.path)).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: PocketSpacing.s)
            Text(pocketDiskBytes(item.allocatedBytes)).foregroundStyle(.secondary).monospacedDigit()
        }
        .font(.callout)
        .contentShape(Rectangle())
        .help(item.path)
        .contextMenu {
            Button("Finder’da Göster") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }
    }
}
