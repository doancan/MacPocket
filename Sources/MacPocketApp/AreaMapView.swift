import AppKit
import MacPocketCore
import MacPocketUI
import SwiftUI

/// The map's scan button for Disk Yöneticisi's heading, where every tab keeps its scan control.
struct AreaMapHeadingActions: View {
    let model: AreaMapModel

    var body: some View {
        if model.scanning {
            Button("Durdur") { model.stop() }
                .help("Taramayı bitirir; o ana kadar ölçülenler kısmi sonuç olarak kalır")
        } else if let root = model.rootURL, model.hasScan {
            // Before the first map the page's empty state offers the scan; one prominent action per page.
            Button { model.scan() } label: { Label("Yeniden Tara", systemImage: "arrow.clockwise") }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(model.busy)
                .help("\((root.path as NSString).abbreviatingWithTildeInPath) klasörünü tara")
        }
    }
}

enum AreaMapLayout {
    static let listWidthRange: ClosedRange<CGFloat> = 260...340

    /// The content list takes about a third of the page: 340 pt on a wide window, 260 pt at the 960 pt minimum,
    /// where a fixed 340 pt left the treemap no wider than the list.
    static func listWidth(in pageWidth: CGFloat) -> CGFloat {
        min(listWidthRange.upperBound, max(listWidthRange.lowerBound, pageWidth * 0.34))
    }
}

/// The running scan's row. It reads `progress` itself: every tick would otherwise re-evaluate the whole page.
private struct AreaMapScanStatus: View {
    let model: AreaMapModel

    var body: some View {
        let title = model.expandingPath.map { String(localized: "\(($0 as NSString).lastPathComponent) yükleniyor") }
            ?? String(localized: "\(abbreviated(model.rootURL)) haritalanıyor")
        PocketScanStatus(title: title, counters: pocketScanCounters(model.progress), current: model.progress?.currentName) {
            model.stop()
        }
        .help("Büyük klasörler bir dakikayı bulabilir. Durdurursan o ana kadar ölçülenler gösterilir.")
    }
}

private func abbreviated(_ url: URL?) -> String {
    url.map { ($0.path as NSString).abbreviatingWithTildeInPath } ?? ""
}

/// Alan Haritası: the treemap and the large, folder, stale and duplicate lists of one scan, with one
/// selection and one removal tray.
struct AreaMapView: View {
    @Bindable var model: AreaMapModel
    /// Read only by the small views that draw it, so a pointer move does not re-evaluate this page.
    @State private var hover = AreaMapHover()
    @State private var confirmRemoval = false
    @State private var showFilter = false
    @State private var showPartialInfo = false
    @State private var mapWidth: CGFloat = 1_000
    @AppStorage(RemovalModePreference.storageKey) private var removalMode: RemovalMode = .deletePermanently

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            if model.hasScan { topRow }
            FullDiskAccessBanner(consequence: "Korunan klasörler boyutlara sayılmaz; toplamlar gerçek kullanımdan düşük görünebilir.")
            if let failure = model.failure { PocketMessage(failure, tone: model.hasScan ? .warning : .critical) }
            if let result = model.resultMessage { PocketMessage(result, tone: .success) }
            content
            if !model.selection.isEmpty { tray }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .announcesScan(running: model.scanning)
        .task { model.refreshLocations() }
        .alert(removalMode == .deletePermanently ? "Seçilen öğeler kalıcı olarak silinsin mi?" : "Seçilen öğeler Çöp Sepeti’ne taşınsın mı?",
               isPresented: $confirmRemoval) {
            Button("Vazgeç", role: .cancel) {}
            Button(removalMode == .deletePermanently ? "Kalıcı Olarak Sil" : "Çöp Sepeti’ne Taşı", role: .destructive) {
                model.removeSelection(mode: removalMode)
            }
        } message: {
            Text(confirmationMessage)
        }
    }

    // MARK: Top row

    private var topRow: some View {
        HStack(spacing: PocketSpacing.s) {
            locationMenu
            Button { model.goUp() } label: { Image(systemName: "chevron.left") }
                .disabled(model.breadcrumb.count < 2 || model.busy)
                .keyboardShortcut(.upArrow, modifiers: .command)
                .help("Üst klasöre dön (⌘↑)")
                .accessibilityLabel("Üst klasör")
            breadcrumb
            Spacer(minLength: PocketSpacing.s)
            filterButton
        }
    }

    private var locationMenu: some View {
        Menu {
            ForEach(model.locations) { location in
                Button { model.scan(location.url) } label: {
                    Label(location.freeBytes.map { "\(location.title) · \(pocketDiskBytes($0)) boş" } ?? location.title,
                          systemImage: location.symbol)
                }
            }
            Divider()
            Button("Klasör Seç…") { model.chooseFolder() }
        } label: {
            Label(model.rootURL.map { FileManager.default.displayName(atPath: $0.path) } ?? String(localized: "Konum seç"),
                  systemImage: "folder")
        }
        .menuStyle(.button)
        .fixedSize()
        .disabled(model.busy)
        .help("Haritalanacak konumu seç")
    }

    private var breadcrumb: some View {
        ScrollView(.horizontal) {
            HStack(spacing: PocketSpacing.xxs) {
                let trail = model.breadcrumb
                ForEach(Array(trail.enumerated()), id: \.element.id) { index, node in
                    if index > 0 { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary) }
                    Button { model.goTo(node.path) } label: {
                        Text(index == 0 ? abbreviated(node.url) : node.name)
                            .fontWeight(index == trail.count - 1 ? .semibold : .regular)
                            .lineLimit(1)
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(index == trail.count - 1 ? .primary : .secondary)
                    .disabled(model.busy)
                }
            }
            .font(.callout)
        }
        .scrollIndicators(.hidden)
    }

    private var filterButton: some View {
        Button { showFilter.toggle() } label: {
            Image(systemName: model.filter.isActive ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
        }
        .buttonStyle(.borderless)
        .disabled(!model.mode.isList)
        .accessibilityLabel("Filtre")
        .help(model.mode.isList ? Text("Türe, boyuta ve yaşa göre süz") : Text("Filtre liste görünümlerinde çalışır"))
        .popover(isPresented: $showFilter, arrowEdge: .bottom) { AreaMapFilterPopover(filter: $model.filter).onGlassSurface() }
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        if model.scanning { AreaMapScanStatus(model: model) }
        if model.scanning, model.expandingPath == nil || !model.hasScan {
            EmptyView()
        } else if let current = model.current {
            VStack(alignment: .leading, spacing: PocketSpacing.s) {
                statusRow(current)
                AreaMapModePicker(model: model)
                switch model.mode {
                case .map: mapContent(current)
                case .duplicates: duplicatesContent
                default: listContent
                }
            }
        } else {
            emptyState
        }
    }

    private var emptyState: some View {
        PocketEmptyState(title: "Hangi konum haritalansın?", systemImage: "square.grid.3x3.square") {
            VStack(spacing: PocketSpacing.m) {
                if let root = model.rootURL {
                    Button { model.scan() } label: {
                        Label("\(FileManager.default.displayName(atPath: root.path)) Klasörünü Tara", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.pocketPrimary)
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(model.busy)
                    Button("Başka Klasör Seç…") { model.chooseFolder() }.fixedSize()
                } else {
                    Button("Klasör Seç…") { model.chooseFolder() }.buttonStyle(.pocketPrimary)
                }
                PocketFlowLayout(spacing: PocketSpacing.s, lineSpacing: PocketSpacing.s) {
                    ForEach(model.locations) { location in locationButton(location) }
                }
            }
        }
    }

    private func locationButton(_ location: AreaMapLocation) -> some View {
        Button { model.scan(location.url) } label: { Label(location.title, systemImage: location.symbol) }
            .controlSize(.small)
            .help(location.freeBytes.map { Text("\(pocketDiskBytes($0)) boş") }
                ?? model.lastScanBytes(for: location.url).map { Text("Son tarama \(pocketDiskBytes($0))") }
                ?? Text("\(abbreviated(location.url)) klasörünü tara"))
    }

    // MARK: Status

    private func statusRow(_ node: SpaceLensNode) -> some View {
        HStack(spacing: PocketSpacing.m) {
            Text(pocketDiskBytes(node.allocatedBytes)).font(.title2.weight(.bold)).monospacedDigit()
                .help(node.logicalBytes > 0 ? Text("Diskte kapladığı alan. Dosya boyutları toplamı: \(pocketDiskBytes(node.logicalBytes))") : Text("Diskte kapladığı alan"))
            Text("\(node.fileCount) dosya").foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
            if model.working {
                ProgressView().controlSize(.small)
                Text(removalMode == .deletePermanently ? "Siliniyor…" : "Çöp Sepeti’ne taşınıyor…").foregroundStyle(.secondary).lineLimit(1)
            }
            if model.isPartial { partialBadge }
            if model.catalog.cloudOnlyBytes > 0 {
                MiniBadge(text: String(localized: "iCloud’da \(pocketDiskBytes(model.catalog.cloudOnlyBytes))"), systemImage: "icloud")
                    .help("Bu dosyalar yalnız iCloud’da; Mac’te yer kaplamazlar. Boyut listelerine ve yinelenen aramasına dahil edilmez, içerikleri indirilmez.")
            }
            Spacer(minLength: 0)
            if let date = model.scannedAt {
                TimelineView(.everyMinute) { _ in
                    Text("Son tarama: \(date.formatted(.relative(presentation: .named).locale(pocketLocale)))")
                        .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                        .help(Text("Tarama zamanı: \(date.dayAndTime(date: .abbreviated, time: .standard))"))
                }
            }
        }
        .font(.callout)
    }

    private var partialBadge: some View {
        Button { showPartialInfo.toggle() } label: {
            PocketStatusBadge(text: "Kısmi sonuç", systemImage: PocketTone.warning.symbol, tone: .warning)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Nelerin eksik olduğunu göster")
        .popover(isPresented: $showPartialInfo, arrowEdge: .bottom) { partialPopover.onGlassSurface() }
    }

    private var partialPopover: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            Text("Bazı öğeler ölçülemedi").font(.headline)
            if model.stoppedEarly { Label("Tarama durduruldu; o ana kadar ölçülenler gösteriliyor.", systemImage: "stop.circle") }
            if model.limitReached { Label("Süre veya öğe sınırına ulaşıldı; bazı klasörler eksik ölçüldü.", systemImage: "timer") }
            if let tree = model.tree, tree.inaccessibleCount > 0 {
                Label("\(tree.inaccessibleCount) öğeye erişilemedi (izin gerekebilir).", systemImage: "lock")
                ForEach(model.unreadablePaths, id: \.self) { path in
                    Text(verbatim: (path as NSString).abbreviatingWithTildeInPath)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                if !FullDiskAccessMonitor.shared.granted {
                    Button("Tam Disk Erişimi Ver…") { FullDiskAccessMonitor.shared.requestAccess() }
                        .controlSize(.small)
                }
            }
        }
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 340, alignment: .leading)
        .padding(PocketSpacing.l)
    }

    // MARK: Map

    private func mapContent(_ current: SpaceLensNode) -> some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            HStack(alignment: .top, spacing: PocketSpacing.m) {
                AreaMapTreemap(model: model, node: current, hover: hover, requestRemoval: requestRemoval)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .frame(minHeight: 320)
                    .disabled(model.busy)
                AreaMapChildList(model: model, node: current, hover: hover, requestRemoval: requestRemoval)
                    .frame(width: AreaMapLayout.listWidth(in: mapWidth))
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { mapWidth = $0 }
            legend
        }
    }

    private var legend: some View {
        HStack(spacing: PocketSpacing.m) {
            ForEach([SpaceLensKind.folder, .package, .image, .video, .archive, .document, .other], id: \.self) { kind in
                HStack(spacing: PocketSpacing.xs) {
                    RoundedRectangle(cornerRadius: 2).fill(kind.color).frame(width: 9, height: 9)
                    Text(kind.title)
                }
            }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }

    // MARK: Lists

    private var listContent: some View {
        AreaMapTable(model: model, rows: model.rows, requestRemoval: requestRemoval)
            .disabled(model.busy)
            .overlay { if model.rows.isEmpty { emptyList } }
    }

    private var duplicatesContent: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            AreaMapDuplicateControls(model: model)
            AreaMapTable(model: model, rows: model.rows, requestRemoval: requestRemoval)
                .disabled(model.busy)
                .overlay { if model.rows.isEmpty { emptyList } }
        }
    }

    @ViewBuilder private var emptyList: some View {
        if model.mode == .duplicates, case .running = model.duplicateStatus {
            EmptyView()
        } else if model.filter.isActive {
            PocketEmptyState(title: "Bu görünümde öğe yok", systemImage: "line.3.horizontal.decrease.circle",
                             detail: "Filtreyi değiştirmeyi dene.")
        } else if model.mode == .duplicates {
            PocketEmptyState(title: "Yinelenen dosya yok", systemImage: "doc.on.doc")
        } else {
            PocketEmptyState(title: "Bu görünümde öğe yok", systemImage: "tray")
        }
    }

    // MARK: Selection tray and removal

    private var tray: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.xs) {
            HStack(spacing: PocketSpacing.s) {
                Text("\(model.selectedEntries.count) seçili · \(pocketDiskBytes(model.selectedBytes))")
                    .font(.callout.weight(.medium)).monospacedDigit().lineLimit(1)
                Button("Seçimi Temizle") { model.clearSelection() }.buttonStyle(.borderless)
                Spacer(minLength: PocketSpacing.s)
                Button("Finder’da Göster") { model.reveal(model.selectedEntries.map(\.path)) }
                RemovalModePicker().disabled(model.busy)
                Button(removalMode.actionTitle, role: .destructive) { confirmRemoval = true }
                    .keyboardShortcut(.delete, modifiers: .command)
                    .disabled(model.selectedEntries.isEmpty || model.busy || !model.groupsWithoutSurvivor.isEmpty)
                    .help("Seçili öğeleri kaldır (⌘⌫)")
            }
            if !model.groupsWithoutSurvivor.isEmpty {
                Label("Her yinelenen grupta en az bir kopya kalmalı.", systemImage: PocketTone.warning.symbol)
                    .font(.subheadline).foregroundStyle(PocketTone.warning.readableTextColor)
            }
        }
        .pocketCard(padding: PocketSpacing.m, radius: PocketRadius.medium)
    }

    private func requestRemoval(_ paths: [String]) {
        model.select(Set(paths))
        // The confirmation would lead nowhere when the removal is refused: say why instead.
        if let refusal = model.removalRefusal { model.failure = refusal } else { confirmRemoval = true }
    }

    /// What the confirmation lists: the first few items by name, so it is clear what goes.
    private var confirmationMessage: String {
        let shown = 5
        var lines = model.selectedEntries.prefix(shown).map { "• \($0.name)" }
        let more = model.selectedEntries.count - shown
        if more > 0 { lines.append(String(localized: "… ve \(more) öğe daha")) }
        let consequence = removalMode == .deletePermanently
            ? String(localized: "Kalıcı olarak silinir; geri alınamaz. Alan hemen açılır.")
            : String(localized: "Finder’daki Çöp Sepeti’nden geri alabilirsin; alan Çöp Sepeti boşaltılınca açılır.")
        return "\(String(localized: "\(model.selectedEntries.count) öğe · \(pocketDiskBytes(model.selectedBytes))"))\n\(lines.joined(separator: "\n"))\n\(consequence)"
    }
}

// MARK: - Mode picker and duplicate controls

/// Both read state that changes on every duplicate-scan tick (`duplicateStatus`), so they live apart from the page.
private struct AreaMapModePicker: View {
    @Bindable var model: AreaMapModel

    var body: some View {
        Picker("Görünüm", selection: $model.mode) {
            ForEach(AreaMapMode.allCases) { mode in title(of: mode).tag(mode) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(maxWidth: 600)
        .disabled(model.busy)
    }

    private func title(of mode: AreaMapMode) -> Text {
        guard mode == .duplicates, case .ready = model.duplicateStatus, model.duplicateCount > 0 else { return Text(mode.title) }
        return Text("\(Text(mode.title)) \(Text(verbatim: "\(model.duplicateCount)").foregroundStyle(.secondary))")
    }
}

private struct AreaMapDuplicateControls: View {
    let model: AreaMapModel

    var body: some View {
        HStack(spacing: PocketSpacing.m) {
            switch model.duplicateStatus {
            case .running(let progress):
                PocketScanStatus(title: String(localized: "İçerikler karşılaştırılıyor"),
                                 counters: "\(pocketDiskBytes(progress.completedBytes)) / \(pocketDiskBytes(progress.totalBytes))",
                                 fraction: Double(progress.completedBytes) / Double(max(1, progress.totalBytes))) {
                    model.cancelDuplicates()
                }
            case .ready:
                let reclaimable = model.duplicateGroups.reduce(Int64(0)) { $0 + $1.reclaimableBytes }
                Text("\(model.duplicateCount) grup · en çok \(pocketDiskBytes(reclaimable)) geri alınabilir").foregroundStyle(.secondary).monospacedDigit()
                InfoButton(text: String(localized: "Klonlanmış kopyalar alan açmayabilir."))
                Button("Fazla Kopyaları Seç") { model.selectExtraCopies() }
                    .controlSize(.small)
                    .disabled(model.duplicateGroups.isEmpty || model.busy)
                    .help("Her grupta korunan kopya dışındakileri seç")
                InfoButton(text: String(localized: "Yalnız 1 MB ve üstü dosyalara bakılır. Her grupta en eski kopya korunur; başka bir kopyayı korumak için satırın yıldızına tıkla. Kopyalardan en az biri her zaman kalır."))
            case .failed(let message):
                PocketMessage(message, tone: .warning)
            case .idle:
                Text("Yinelenen arama durduruldu").foregroundStyle(.secondary)
                Button("Yeniden Ara") { model.findDuplicates() }.controlSize(.small).disabled(model.busy)
            }
            Spacer(minLength: 0)
        }
        .font(.callout)
        .announcesScan(running: model.duplicateStatus.isRunning)
    }
}

// MARK: - Filter

private struct AreaMapFilterPopover: View {
    @Binding var filter: AreaMapFilter

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            Text("Tür").font(.headline)
            PocketFlowLayout(spacing: PocketSpacing.xs, lineSpacing: PocketSpacing.xs) {
                ForEach(AreaMapFilter.offeredKinds, id: \.self) { kind in
                    Toggle(isOn: Binding(get: { filter.kinds.contains(kind) }, set: { on in
                        if on { filter.kinds.insert(kind) } else { filter.kinds.remove(kind) }
                    })) { Label(kind.title, systemImage: kind.symbol) }
                    .toggleStyle(.button)
                    .controlSize(.small)
                }
            }
            Picker("En az boyut", selection: $filter.minimumBytes) {
                Text("Tüm boyutlar").tag(Int64(0))
                ForEach(AreaMapFilter.sizeSteps, id: \.self) { Text("\(pocketDiskBytes($0))+").tag($0) }
            }
            Picker("Son değiştirilme", selection: $filter.olderThanDays) {
                Text("Hepsi").tag(0)
                Text("30 günden eski").tag(30)
                Text("90 günden eski").tag(90)
                Text("1 yıldan eski").tag(365)
            }
            HStack {
                Spacer()
                Button("Sıfırla") { filter = AreaMapFilter() }.disabled(!filter.isActive)
            }
        }
        .frame(width: 320)
        .padding(PocketSpacing.l)
    }
}

// MARK: - Shared item actions

/// The actions every surface offers for items: tiles, list rows and table rows.
private struct AreaMapItemMenu: View {
    let model: AreaMapModel
    let paths: [String]
    let requestRemoval: ([String]) -> Void
    @AppStorage(RemovalModePreference.storageKey) private var removalMode: RemovalMode = .deletePermanently

    var body: some View {
        let allSelected = paths.allSatisfy(model.isSelected)
        Button("Hızlı Bak") { model.quickLook(paths) }
        Button("Aç") { model.open(paths) }
        Button("Finder’da Göster") { model.reveal(paths) }
        Button("Yolu Kopyala") { model.copyPaths(paths) }
        Divider()
        Button(allSelected ? ("Seçimi Kaldır" as LocalizedStringKey) : "Seç") {
            if allSelected { model.select(model.selection.subtracting(paths)) } else { model.add(Set(paths)) }
        }
        Button(removalMode.actionTitle, role: .destructive) { requestRemoval(paths) }
            .disabled(model.busy)
    }
}

// MARK: - Lists

private struct AreaMapTable: View {
    let model: AreaMapModel
    let rows: [AreaMapRow]
    let requestRemoval: ([String]) -> Void
    @State private var sortOrder = [KeyPathComparator(\AreaMapRow.allocatedBytes, order: .reverse)]
    /// Sorted once per change of rows or order, not in every `body`: the list can hold thousands of rows.
    @State private var sortedRows: [AreaMapRow]
    @State private var visibleIDs: Set<String>

    init(model: AreaMapModel, rows: [AreaMapRow], requestRemoval: @escaping ([String]) -> Void) {
        self.model = model
        self.rows = rows
        self.requestRemoval = requestRemoval
        let order = [KeyPathComparator(\AreaMapRow.allocatedBytes, order: .reverse)]
        _sortedRows = State(initialValue: Self.sorted(rows, by: order, mode: model.mode))
        _visibleIDs = State(initialValue: Set(rows.map(\.id)))
    }

    /// Duplicate copies stay adjacent in their groups; other lists follow the chosen column.
    private static func sorted(_ rows: [AreaMapRow], by order: [KeyPathComparator<AreaMapRow>], mode: AreaMapMode) -> [AreaMapRow] {
        mode == .duplicates ? rows : rows.sorted(using: order)
    }

    private func resort() {
        sortedRows = Self.sorted(rows, by: sortOrder, mode: model.mode)
        visibleIDs = Set(rows.map(\.id))
    }

    private var selectionBinding: Binding<Set<String>> {
        Binding(get: { model.selection.intersection(visibleIDs) },
                set: { model.replaceSelection(among: visibleIDs, with: $0) })
    }

    var body: some View {
        Table(sortedRows, selection: selectionBinding, sortOrder: $sortOrder) {
            TableColumn("Ad", value: \.name) { row in
                HStack(spacing: PocketSpacing.s) {
                    Image(nsImage: PocketIconCache.typeIcon(for: row.url, isDirectory: row.isFolder))
                        .resizable().scaledToFit().frame(width: 20, height: 20).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                        Text(verbatim: row.name).lineLimit(1)
                        Text(verbatim: subtitle(row)).font(.subheadline).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    if model.mode == .duplicates { keeperControl(row) }
                }
                .padding(.vertical, PocketSpacing.xxs)
                .help(row.path)
            }
            .width(min: 260, ideal: 460)
            TableColumn("Tür", value: \.kindTitle) { row in
                Text(verbatim: row.kindTitle).foregroundStyle(.secondary)
            }
            .width(min: 70, ideal: 100)
            TableColumn("Boyut", value: \.allocatedBytes) { row in
                Text(pocketDiskBytes(row.allocatedBytes)).monospacedDigit()
                    .help(Text("Diskte kapladığı alan. Dosya boyutu: \(pocketDiskBytes(row.logicalBytes))"))
            }
            .width(min: 80, ideal: 100)
            TableColumn("Değiştirilme", value: \.modified) { row in
                Text(row.modified.formatted(date: .abbreviated, time: .omitted)).foregroundStyle(.secondary)
            }
            .width(min: 100, ideal: 130)
        }
        .tableStyle(.inset)
        .onChange(of: rows) { resort() }
        .onChange(of: sortOrder) { resort() }
        .contextMenu(forSelectionType: String.self) { ids in
            if !ids.isEmpty { AreaMapItemMenu(model: model, paths: orderedPaths(ids), requestRemoval: requestRemoval) }
        } primaryAction: { ids in
            if ids.count == 1, let id = ids.first { model.activate(id) }
        }
        .onKeyPress(.space) {
            let visible = orderedPaths(model.selection.intersection(visibleIDs))
            guard !visible.isEmpty else { return .ignored }
            model.quickLook(visible)
            return .handled
        }
    }

    private func orderedPaths(_ ids: Set<String>) -> [String] { sortedRows.map(\.id).filter(ids.contains) }

    private func subtitle(_ row: AreaMapRow) -> String {
        guard let group = row.group else { return (row.parent as NSString).abbreviatingWithTildeInPath }
        return String(localized: "Grup \(group) · \(row.groupSize) kopya") + " · " + (row.parent as NSString).abbreviatingWithTildeInPath
    }

    @ViewBuilder private func keeperControl(_ row: AreaMapRow) -> some View {
        Spacer(minLength: 0)
        if row.isKeeper {
            MiniBadge(text: String(localized: "Korunur"), systemImage: "star.fill", tint: PocketTone.success.color)
        } else {
            Button { model.setKeeper(row.path) } label: { Image(systemName: "star") }
                .buttonStyle(.borderless)
                .help("Bunu koru, diğerlerini kaldırılabilir say")
                .accessibilityLabel("Bunu koru")
        }
    }
}

// MARK: - Treemap

extension SpaceLensKind {
    /// The tile fill of a kind, as a hex value: the label color is chosen from it.
    var fillHex: UInt32 {
        switch self {
        case .folder: 0x0A84FF
        case .package: 0x7B5CFF
        case .image: 0xFFB800
        case .video: 0xFF375F
        case .audio: 0xFF6FB5
        case .archive: 0xA2845E
        case .document: 0x30B0C7
        case .code: 0x32B76A
        case .diskImage: 0x5E5CE6
        case .other: 0x8E8E93
        case .remainder: 0xC9CCD3
        }
    }

    var color: Color { self == .remainder ? Color(light: 0xC9CCD3, dark: 0x4A4D55) : Color(hex: fillHex) }

    var symbol: String {
        switch self {
        case .folder: "folder.fill"
        case .package: "shippingbox.fill"
        case .image: "photo"
        case .video: "film"
        case .audio: "waveform"
        case .archive: "doc.zipper"
        case .document: "doc.text"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .diskImage: "externaldrive"
        case .other: "doc"
        case .remainder: "ellipsis"
        }
    }
}

/// Folder colors rotate through cool hues so neighbouring folders stay distinguishable.
private let folderPaletteHex: [UInt32] = [0x0A84FF, 0x30B0C7, 0x5E5CE6, 0x22A55B, 0x00A6C8, 0x6C8CFF, 0x3D9BE9, 0x34C1A6]

private func tileFillHex(_ node: SpaceLensNode, folderIndex: Int) -> UInt32 {
    node.kind == .folder ? folderPaletteHex[folderIndex % folderPaletteHex.count] : node.kind.fillHex
}

private func tileColor(_ node: SpaceLensNode, folderIndex: Int) -> Color {
    node.kind == .folder ? Color(hex: tileFillHex(node, folderIndex: folderIndex)) : node.kind.color
}

/// The text color of a tile label. White on yellow, teal or pink measured 1.5 to 2.5:1, so each fill gets the
/// text color that reads better on it.
enum TreemapLabelStyle: Equatable {
    case light, dark
    /// The remainder tile follows the appearance instead of a fixed fill.
    case adaptive

    private static let backdrops: [(r: Double, g: Double, b: Double)] = [(1, 1, 1), (0.12, 0.12, 0.12)]
    /// The tile gradient runs from 92 % to 74 % opaque, so the page behind it shows through.
    private static let opacities = [0.92, 0.74]

    /// Picks the text color whose worst contrast is higher across the fill's opacities over a light and a dark page.
    static func forFill(_ hex: UInt32) -> TreemapLabelStyle {
        let fill = (r: Double(hex >> 16 & 0xFF) / 255, g: Double(hex >> 8 & 0xFF) / 255, b: Double(hex & 0xFF) / 255)
        var whiteWorst = Double.infinity, blackWorst = Double.infinity
        for backdrop in backdrops {
            for opacity in opacities {
                let blended = (r: fill.r * opacity + backdrop.r * (1 - opacity), g: fill.g * opacity + backdrop.g * (1 - opacity),
                               b: fill.b * opacity + backdrop.b * (1 - opacity))
                let light = relativeLuminance(blended)
                whiteWorst = min(whiteWorst, 1.05 / (light + 0.05))
                blackWorst = min(blackWorst, (light + 0.05) / 0.05)
            }
        }
        return blackWorst > whiteWorst ? .dark : .light
    }

    private static func relativeLuminance(_ c: (r: Double, g: Double, b: Double)) -> Double {
        func channel(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * channel(c.r) + 0.7152 * channel(c.g) + 0.0722 * channel(c.b)
    }

    var nameColor: Color {
        switch self {
        case .light: .white
        case .dark: .black.opacity(0.88)
        case .adaptive: .primary
        }
    }

    var sizeColor: Color {
        switch self {
        case .light: .white.opacity(0.85)
        case .dark: .black.opacity(0.72)
        case .adaptive: .secondary
        }
    }
}

/// The hovered tile or row and the pointer. The page, the treemap and the list do not read it: only the views that
/// draw the highlight, the tooltip and a row's background do, so a pointer move invalidates nothing else.
@MainActor
@Observable
final class AreaMapHover {
    private(set) var id: String?
    private(set) var pointer: CGPoint?
    /// For action handlers (menus, keys): reading it registers no dependency.
    @ObservationIgnored private(set) var currentID: String?

    func move(to id: String?, at point: CGPoint) {
        if self.id != id { self.id = id; currentID = id }
        pointer = point
    }

    func set(_ id: String?) {
        guard self.id != id else { return }
        self.id = id
        currentID = id
    }

    func clear() {
        set(nil)
        if pointer != nil { pointer = nil }
    }
}

struct TreemapTile {
    let node: SpaceLensNode
    let rect: CGRect
    let color: Color
    let label: TreemapLabelStyle
    let nested: [(rect: CGRect, color: Color)]

    /// The drawn shape: tiles keep a one-point gutter.
    var shapeRect: CGRect { rect.insetBy(dx: 1, dy: 1) }
    var cornerRadius: CGFloat { min(6, min(shapeRect.width, shapeRect.height) / 4) }
}

/// Lays the tiles out once per folder, size and content. Pointer moves and progress ticks re-run views, but
/// the layout (and the grandchildren glimpses) only change with these inputs.
@MainActor
final class TreemapLayoutCache {
    private struct Key: Equatable {
        let size: CGSize
        let signature: Int
    }

    private var key: Key?
    private var cached: [TreemapTile] = []
    private(set) var layoutCount = 0

    func tiles(for node: SpaceLensNode, in size: CGSize) -> [TreemapTile] {
        var hasher = Hasher()
        hasher.combine(node.id)
        for child in node.children ?? [] {
            hasher.combine(child.id)
            hasher.combine(child.allocatedBytes)
            hasher.combine(child.children?.count)
        }
        let newKey = Key(size: size, signature: hasher.finalize())
        if newKey != key {
            cached = Self.layout(node, in: CGRect(origin: .zero, size: size))
            key = newKey
            layoutCount += 1
        }
        return cached
    }

    static func layout(_ node: SpaceLensNode, in bounds: CGRect) -> [TreemapTile] {
        let children = (node.children ?? []).filter { $0.allocatedBytes > 0 }
        guard !children.isEmpty else { return [] }
        let rects = Treemap.layout(children.map { Double($0.allocatedBytes) }, in: bounds.insetBy(dx: 2, dy: 2))
        var folderIndex = 0
        return zip(children, rects).compactMap { child, rect in
            guard rect.width >= 1, rect.height >= 1 else { return nil }
            let color = tileColor(child, folderIndex: folderIndex)
            let label = child.kind == .remainder ? TreemapLabelStyle.adaptive
                : TreemapLabelStyle.forFill(tileFillHex(child, folderIndex: folderIndex))
            if child.kind == .folder { folderIndex += 1 }
            // A glimpse of the next level inside large folders.
            var nested: [(CGRect, Color)] = []
            if child.kind == .folder, rect.width > 90, rect.height > 70, let grandchildren = child.children {
                let inner = rect.insetBy(dx: 5, dy: 5)
                let area = CGRect(x: inner.minX, y: inner.minY + 20, width: inner.width, height: max(0, inner.height - 20))
                let visible = grandchildren.filter { $0.allocatedBytes > 0 }.prefix(60)
                let innerRects = Treemap.layout(visible.map { Double($0.allocatedBytes) }, in: area)
                nested = zip(visible, innerRects).filter { $1.width >= 3 && $1.height >= 3 }.map { grandchild, innerRect in
                    (innerRect, grandchild.kind == .folder ? Color.white : grandchild.kind.color)
                }
            }
            return TreemapTile(node: child, rect: rect, color: color, label: label, nested: nested)
        }
    }
}

private struct AreaMapTreemap: View {
    let model: AreaMapModel
    let node: SpaceLensNode
    let hover: AreaMapHover
    let requestRemoval: ([String]) -> Void
    @State private var layoutCache = TreemapLayoutCache()

    var body: some View {
        GeometryReader { proxy in
            let tiles = layoutCache.tiles(for: node, in: proxy.size)
            ZStack(alignment: .topLeading) {
                Canvas { context, _ in
                    for tile in tiles { draw(tile, in: &context) }
                }
                TreemapHighlights(model: model, hover: hover, tiles: tiles)
                TreemapTooltipLayer(hover: hover, tiles: tiles, size: proxy.size)
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let location):
                    hover.move(to: tiles.first { $0.rect.contains(location) }?.node.id, at: location)
                case .ended:
                    hover.clear()
                }
            }
            // A single click selects (folders too); a double click enters a folder or previews a file.
            .gesture(SpatialTapGesture(count: 2).exclusively(before: SpatialTapGesture(count: 1)).onEnded { value in
                switch value {
                case .first(let tap):
                    if let tile = tile(at: tap.location, in: tiles) { model.activate(tile.node.path) }
                case .second(let tap):
                    if let tile = tile(at: tap.location, in: tiles) { model.toggle(tile.node.path) }
                }
            })
            .contextMenu {
                if let id = hover.currentID, let tile = tiles.first(where: { $0.node.id == id }), tile.node.kind != .remainder {
                    AreaMapItemMenu(model: model, paths: [tile.node.path], requestRemoval: requestRemoval)
                }
            }
            .background(PocketTheme.sidebar, in: RoundedRectangle(cornerRadius: PocketRadius.medium, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: PocketRadius.medium, style: .continuous))
            // After the clip, so the focus ring is not cut off by the rounded corners.
            .focusable()
            .onKeyPress(.space) {
                let paths = keyTarget.map { [$0] } ?? model.selectedEntries.map(\.path)
                guard !paths.isEmpty else { return .ignored }
                model.quickLook(paths)
                return .handled
            }
            .onKeyPress(.return) {
                guard let path = keyTarget, model.tree?.node(at: path)?.kind == .folder else { return .ignored }
                model.enter(path)
                return .handled
            }
            // The content list beside the map carries the same data, in a form VoiceOver can use.
            .accessibilityHidden(true)
        }
    }

    /// What a key acts on: the tile under the pointer, else the one selected item.
    private var keyTarget: String? {
        hover.currentID ?? (model.selectedEntries.count == 1 ? model.selectedEntries.first?.path : nil)
    }

    private func tile(at point: CGPoint, in tiles: [TreemapTile]) -> TreemapTile? {
        tiles.first { $0.rect.contains(point) && $0.node.kind != .remainder }
    }

    private func draw(_ tile: TreemapTile, in context: inout GraphicsContext) {
        let rect = tile.shapeRect
        guard rect.width > 0, rect.height > 0 else { return }
        let shape = Path(roundedRect: rect, cornerRadius: tile.cornerRadius, style: .continuous)
        context.fill(shape, with: .linearGradient(Gradient(colors: [tile.color.opacity(0.92), tile.color.opacity(0.74)]),
                                                  startPoint: CGPoint(x: rect.minX, y: rect.minY),
                                                  endPoint: CGPoint(x: rect.minX, y: rect.maxY)))
        for nested in tile.nested {
            let inner = nested.rect.insetBy(dx: 0.75, dy: 0.75)
            guard inner.width > 0, inner.height > 0 else { continue }
            context.fill(Path(roundedRect: inner, cornerRadius: min(3, min(inner.width, inner.height) / 4)),
                         with: .color(nested.color.opacity(nested.color == .white ? 0.18 : 0.55)))
        }
        guard rect.width > 54, rect.height > 22 else { return }
        // Tiles with nested children have no room below the name, so their size rides on the same line.
        let name = Text(tile.node.name).font(.system(size: 11, weight: .semibold))
        let size = Text(pocketDiskBytes(tile.node.allocatedBytes)).font(.system(size: 10, weight: .medium)).foregroundStyle(tile.label.sizeColor)
        let label = tile.nested.isEmpty ? name.foregroundStyle(tile.label.nameColor)
            : Text("\(name)  \(size)").foregroundStyle(tile.label.nameColor)
        var clipped = context
        clipped.clip(to: Path(rect.insetBy(dx: 5, dy: 3)))
        clipped.draw(label, at: CGPoint(x: rect.minX + 6, y: rect.minY + 4), anchor: .topLeading)
        if rect.height > 40, tile.nested.isEmpty {
            clipped.draw(size, at: CGPoint(x: rect.minX + 6, y: rect.minY + 19), anchor: .topLeading)
        }
    }
}

/// Hover and selection outlines over the tiles. Drawn apart from the tiles, so a hover or a selection change
/// redraws a few strokes instead of every label.
private struct TreemapHighlights: View {
    let model: AreaMapModel
    let hover: AreaMapHover
    let tiles: [TreemapTile]

    var body: some View {
        let hoveredID = hover.id
        let marked = tiles.filter { $0.node.id == hoveredID || model.isSelected($0.node.path) }
        let selected = Set(marked.filter { model.isSelected($0.node.path) }.map(\.node.id))
        Canvas { context, _ in
            for tile in marked {
                let rect = tile.shapeRect
                guard rect.width > 0, rect.height > 0 else { continue }
                let radius = tile.cornerRadius
                let shape = Path(roundedRect: rect, cornerRadius: radius, style: .continuous)
                if tile.node.id == hoveredID { context.fill(shape, with: .color(.white.opacity(0.12))) }
                if selected.contains(tile.node.id) {
                    context.stroke(shape, with: .color(.white), lineWidth: 3)
                    context.stroke(Path(roundedRect: rect.insetBy(dx: 3, dy: 3), cornerRadius: max(0, radius - 2)),
                                   with: .color(.black.opacity(0.35)), lineWidth: 1)
                } else {
                    context.stroke(shape, with: .color(.white.opacity(0.9)), lineWidth: 2)
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// The tooltip follows the pointer, so it is the only view that reads the pointer position.
private struct TreemapTooltipLayer: View {
    let hover: AreaMapHover
    let tiles: [TreemapTile]
    let size: CGSize
    @State private var tooltipSize = CGSize(width: 220, height: 80)

    var body: some View {
        if let id = hover.id, let pointer = hover.pointer, let tile = tiles.first(where: { $0.node.id == id }) {
            tooltip(tile.node)
                .onGeometryChange(for: CGSize.self) { $0.size } action: { tooltipSize = $0 }
                .offset(origin(for: pointer))
                .allowsHitTesting(false)
        }
    }

    private func tooltip(_ node: SpaceLensNode) -> some View {
        VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
            HStack(spacing: PocketSpacing.xs) {
                Image(systemName: node.kind.symbol).foregroundStyle(node.kind == .folder ? PocketTheme.accent : node.kind.color)
                Text(node.name).font(.callout.weight(.semibold)).lineLimit(1)
            }
            (node.fileCount > 1 ? Text("\(pocketDiskBytes(node.allocatedBytes)) · \(node.kind.title) · \(node.fileCount) dosya")
                : Text(verbatim: "\(pocketDiskBytes(node.allocatedBytes)) · \(node.kind.title)"))
                .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
            if node.logicalBytes > 0, node.logicalBytes != node.allocatedBytes {
                Text("Dosya boyutu \(pocketDiskBytes(node.logicalBytes))").font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            if node.kind != .remainder {
                Text("Tıkla: seç").font(.caption2).foregroundStyle(.secondary)
                (node.kind == .folder ? Text("Çift tıkla: içine gir") : Text("Çift tıkla: Hızlı Bak")).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, PocketSpacing.s).padding(.vertical, PocketSpacing.xs + 2)
        .frame(maxWidth: 260, alignment: .leading)
        // Opaque: over the colorful tiles a translucent panel lets the text lose its contrast.
        .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: PocketRadius.small + 2, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: PocketRadius.small + 2, style: .continuous).strokeBorder(.separator, lineWidth: 0.5) }
        .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
        .fixedSize()
    }

    /// Top-left corner of the tooltip: right below the pointer, flipped to the other side before it would leave the map.
    private func origin(for point: CGPoint) -> CGSize {
        TreemapTooltipPlacement.origin(pointer: point, tooltip: tooltipSize, in: size)
    }
}

enum TreemapTooltipPlacement {
    static let offset = CGSize(width: 16, height: 18)

    static func origin(pointer: CGPoint, tooltip: CGSize, in bounds: CGSize) -> CGSize {
        var x = pointer.x + offset.width
        var y = pointer.y + offset.height
        if x + tooltip.width > bounds.width { x = pointer.x - offset.width - tooltip.width }
        if y + tooltip.height > bounds.height { y = pointer.y - offset.height - tooltip.height }
        return CGSize(width: max(0, x), height: max(0, y))
    }
}

// MARK: - Children list

/// A row's hover and selection tint; the row itself does not read the hover.
private struct AreaMapRowBackground: View {
    let hover: AreaMapHover
    let id: String
    let selected: Bool

    var body: some View {
        if hover.id == id {
            Color.accentColor.opacity(0.1)
        } else if selected {
            Color.accentColor.opacity(0.06)
        }
    }
}

private struct AreaMapChildList: View {
    let model: AreaMapModel
    let node: SpaceLensNode
    let hover: AreaMapHover
    let requestRemoval: ([String]) -> Void

    var body: some View {
        let children = node.children ?? []
        let total = Double(max(1, node.allocatedBytes))
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("İçerik").font(.headline)
                Spacer()
                Text("\(children.count) öğe").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(.horizontal, PocketSpacing.m).padding(.vertical, PocketSpacing.s)
            Divider()
            if children.isEmpty {
                PocketEmptyState(title: "Klasör boş", systemImage: "folder", detail: "Burada ölçülecek öğe yok.")
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(children.enumerated()), id: \.element.id) { index, child in
                            row(child, index: index, share: Double(child.allocatedBytes) / total)
                        }
                    }
                    .padding(.vertical, PocketSpacing.xs)
                }
            }
        }
        .frame(maxHeight: .infinity)
        .pocketCard(padding: 0, radius: PocketRadius.medium)
    }

    private func row(_ child: SpaceLensNode, index: Int, share: Double) -> some View {
        let selectable = child.identity != nil && child.kind != .remainder
        let selected = model.isSelected(child.path)
        return HStack(spacing: PocketSpacing.s) {
            Toggle("", isOn: Binding(get: { selected }, set: { _ in model.toggle(child.path) }))
                .toggleStyle(.checkbox).labelsHidden()
                .disabled(!selectable || model.busy)
                .opacity(selectable ? 1 : 0)
                .accessibilityLabel("\(child.name) seç")
            Group {
                if child.kind == .remainder {
                    Image(systemName: "ellipsis.circle").resizable().foregroundStyle(.secondary)
                } else {
                    Image(nsImage: PocketIconCache.typeIcon(for: child.url, isDirectory: child.kind == .folder || child.kind == .package))
                        .resizable()
                }
            }
            .scaledToFit().frame(width: 20, height: 20).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: PocketSpacing.xs) {
                    Text(verbatim: child.name).lineLimit(1).truncationMode(.middle)
                    if !child.complete {
                        Image(systemName: PocketTone.warning.symbol).font(.caption2).foregroundStyle(PocketTone.warning.color)
                            .help("Bu klasör tam ölçülemedi.")
                    }
                }
                GeometryReader { proxy in
                    Capsule().fill(Color.secondary.opacity(0.15))
                        .overlay(alignment: .leading) {
                            Capsule().fill(barColor(child, index: index)).frame(width: max(2, proxy.size.width * share))
                        }
                }
                .frame(height: 3)
            }
            Text(pocketDiskBytes(child.allocatedBytes)).font(.callout).foregroundStyle(.secondary).monospacedDigit()
            if child.kind == .folder {
                Button { model.enter(child.path) } label: { Image(systemName: "chevron.right") }
                    .buttonStyle(.borderless)
                    .disabled(model.busy)
                    .help(child.needsExpansion ? Text("İçini tara ve aç") : Text("İçine gir"))
                    .accessibilityLabel("\(child.name) klasörünü aç")
            } else {
                Image(systemName: "chevron.right").opacity(0).accessibilityHidden(true)
            }
        }
        .padding(.horizontal, PocketSpacing.m).padding(.vertical, 5)
        .background { AreaMapRowBackground(hover: hover, id: child.id, selected: selected) }
        .contentShape(Rectangle())
        .onHover { inside in
            if inside { hover.set(child.id) } else if hover.currentID == child.id { hover.set(nil) }
        }
        .onTapGesture(count: 2) { if selectable { model.activate(child.path) } }
        .onTapGesture { if selectable { model.toggle(child.path) } }
        .help(child.kind == .remainder ? Text("Ayrı gösterilemeyecek kadar küçük öğelerin toplamı") : Text(verbatim: child.path))
        .contextMenu {
            if selectable { AreaMapItemMenu(model: model, paths: [child.path], requestRemoval: requestRemoval) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: child.name))
        .accessibilityValue(Text(verbatim: "\(pocketDiskBytes(child.allocatedBytes)), \(share.formatted(.percent.precision(.fractionLength(0))))"))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityActions {
            if selectable {
                Button(selected ? ("Seçimi Kaldır" as LocalizedStringKey) : "Seç") { model.toggle(child.path) }
                if child.kind == .folder { Button("İçine gir") { model.enter(child.path) } }
                Button("Aç") { model.open([child.path]) }
                Button("Hızlı Bak") { model.quickLook([child.path]) }
            }
        }
    }

    private func barColor(_ child: SpaceLensNode, index: Int) -> Color {
        guard child.kind == .folder else { return child.kind.color }
        let folderIndex = (node.children ?? []).prefix(index).filter { $0.kind == .folder && $0.allocatedBytes > 0 }.count
        return tileColor(child, folderIndex: folderIndex)
    }
}
