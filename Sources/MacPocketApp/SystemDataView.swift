import MacPocketCore
import MacPocketUI
import SwiftUI

/// `spellsOutZero: false` keeps an empty value as "0 bytes" instead of "Zero KB".
private func byteText(_ bytes: Int64) -> String { bytes.formatted(.byteCount(style: .file, spellsOutZero: false)) }

private func signedByteText(_ bytes: Int64) -> String {
    (bytes >= 0 ? "+" : "−") + byteText(abs(bytes))
}

extension SystemDataSafety {
    var tone: PocketTone {
        switch self { case .safe: .success; case .review: .warning; case .manual: .neutral }
    }
}

extension Color {
    /// Secondary text for this page. The system's `.secondary` measures 3.95:1 on the card in light mode,
    /// short of the 4.5:1 WCAG AA asks for at caption and callout size; this one measures above it in both
    /// appearances.
    static var readableSecondary: Color { Color(nsColor: .labelColor).opacity(0.72) }
}

struct SystemDataView: View {
    /// The rows Settings search finds, listed by the tabs that show them. The tabs appear after the first scan.
    static let searchItems = SystemDataProjectsTab.searchItems + SystemDataHistoryTab.searchItems + SystemDataAutomationTab.searchItems

    @State private var model: SystemDataViewModel
    @FocusState private var searchFocused: Bool
    @PocketReduceMotion private var reduceMotion
    @AppStorage(SystemDataViewModel.rememberChangesKey) private var rememberChanges = true
    @AppStorage(RemovalModePreference.storageKey) private var removalMode: RemovalMode = .deletePermanently

    init(model: SystemDataViewModel) { _model = State(initialValue: model) }

    var body: some View {
        // A tab of Disk Yöneticisi: the page heading above carries `SystemDataHeadingActions`.
        VStack(alignment: .leading, spacing: PocketSpacing.l) {
            ScrollView {
                VStack(alignment: .leading, spacing: PocketSpacing.l) {
                    FullDiskAccessBanner(consequence: "Uygulama kapsayıcıları, Mail ve Safari verileri Tam Disk Erişimi olmadan ölçülemez; tarama eksik kalır.")
                    if model.isScanning { SystemDataScanStatus(model: model) }
                    if let message = model.statusMessage { PocketMessage(message) }
                    if model.snapshotsMayHoldSpace {
                        HStack(alignment: .top, spacing: PocketSpacing.m) {
                            PocketMessage("Boş alan beklenen kadar artmadı: yerel Time Machine anlık görüntüleri silinen dosyaların alanını hâlâ tutuyor olabilir.", tone: .warning)
                            VStack(spacing: PocketSpacing.xs) {
                                Button("Anlık Görüntüleri Sil…") { model.removeSnapshots() }.buttonStyle(.pocketPrimary).disabled(!model.canChangeList)
                                Button("Kapat") { model.dismissSnapshotNotice() }.buttonStyle(.link)
                            }
                        }
                    }
                    if let error = model.errorMessage { PocketMessage(error, error: true) }
                    if model.report == nil, !model.isScanning, model.items.isEmpty {
                        PocketEmptyState(title: "Sistem Verisi neyle doluyor?", systemImage: "scope",
                                         detail: "macOS’un Depolama ayarlarında “Sistem Verisi” dediği alan: önbellekler, günlükler, simülatörler, yedekler ve derleme klasörleri. Tarama bunları tek tek ölçer ve neyin güvenle silinebileceğini söyler.") {
                            Button("Tara") { model.startScan() }.buttonStyle(.pocketPrimary).keyboardShortcut("r", modifiers: .command)
                        }
                    } else if model.report != nil, !model.isScanning, model.items.isEmpty {
                        PocketEmptyState(title: "Sistem Verisi temiz görünüyor", systemImage: "checkmark.seal",
                                         detail: "Bilinen konumlarda ve büyük klasörlerde temizlenebilecek bir şey bulunmadı.")
                    } else {
                        SystemDataOverview(model: model)
                        // The page's sections, in the standard full-width tab bar under the summary.
                        GlassTabBar(tabs: [GlassTab(id: SystemDataViewModel.Tab.items, title: "Öğeler", symbol: "list.bullet"),
                                           GlassTab(id: .projects, title: "Projeler", symbol: "folder"),
                                           GlassTab(id: .history, title: "Geçmiş", symbol: "clock"),
                                           GlassTab(id: .automation, title: "Otomasyon", symbol: "gearshape.2")],
                                    selection: $model.tab, label: "Görünüm")
                        switch model.tab {
                        case .items: SystemDataItemsTab(model: model, searchFocus: $searchFocused)
                        case .projects: SystemDataProjectsTab(model: model)
                        case .history: SystemDataHistoryTab(model: model, rememberChanges: $rememberChanges)
                        case .automation: SystemDataAutomationTab(rememberChanges: rememberChanges) { model.tab = .history }
                        }
                    }
                }
                .padding(.bottom, PocketSpacing.l)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                // The confirmation lives in the page, docked where the selection summary was, so the list
                // stays in view.
                if let preview = model.pendingPreview {
                    SystemDataConfirmation(preview: preview, problem: model.confirmationProblem, onCancel: { model.cancelRemoval() }) { Task { await model.confirmRemoval() } }
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                } else {
                    SelectionTray(model: model)
                }
            }
            .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: model.pendingPreview?.id)
        }
        // ⌘F (the app's Find command) jumps to the search field from any tab.
        .onReceive(NotificationCenter.default.publisher(for: .pocketFind)) { _ in
            guard model.report != nil, !model.items.isEmpty else { return }
            model.tab = .items
            searchFocused = true
        }
        .onChange(of: rememberChanges) { _, value in Task { await model.setRememberChanges(value) } }
        // The confirmation's own picker writes this preference, and so does the area map's while this page is
        // not on screen.
        .onChange(of: removalMode, initial: true) { model.removalModeChanged() }
        .announcesScan(running: model.isScanning)
        .onSettingsSearch(of: SystemDataProjectsTab.searchItems) { _ in model.tab = .projects }
        .onSettingsSearch(of: SystemDataHistoryTab.searchItems) { _ in model.tab = .history }
        .onSettingsSearch(of: SystemDataAutomationTab.searchItems) { _ in model.tab = .automation }
        .task {
            if let tab = SystemDataRouting.consumeRequestedTab() { model.tab = tab }
            await model.restoreLastReport()
            await model.loadArchives()
        }
    }

}

/// Scan controls for Disk Yöneticisi's heading while Disk Temizleyici is shown.
struct SystemDataHeadingActions: View {
    let model: SystemDataViewModel

    var body: some View {
        if model.isScanning {
            Button("Durdur") { model.cancelScan() }
        } else {
            if let scannedAt = model.report?.scannedAt {
                // Results survive leaving the page; say how fresh they are instead of rescanning on every
                // visit.
                TimelineView(.everyMinute) { _ in
                    Text("Son tarama \(scannedAt.formatted(.relative(presentation: .named).locale(pocketLocale)))")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            // Before the first scan the page's empty state offers Tara; one prominent action per page.
            if model.report != nil || !model.items.isEmpty {
                Button { model.startScan() } label: { Label("Yeniden Tara", systemImage: "arrow.clockwise") }
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(!model.canChangeList)
            }
        }
    }
}

extension SystemDataRemovalPreview: Identifiable {
    public var id: String { lines.map(\.id).joined(separator: "|") + mode.rawValue }
}

// MARK: - Intro and overview

/// What Güvenli, İncele and Elle mean, said once beside the legend.
struct SafetyLegendInfo: View {
    var body: some View {
        InfoButton(text: String(localized: "Güvenli: sahibi olan araç kendisi yeniden oluşturur; kaybedilen yalnız zamandır. İncele: geri getirmek bir şeye mal olur (indirme, oturum, simülatör) ya da senin dosyandır; hiçbir zaman kendiliğinden seçilmez. Elle: MacPocket silmez; satır bunu nasıl yapacağını söyler."))
    }
}

/// Disk Temizleyici's `PocketScanStatus`. It reads the progress itself: every tick would otherwise re-evaluate
/// the whole page.
struct SystemDataScanStatus: View {
    let model: SystemDataViewModel

    private var counters: String {
        var counters = [String(localized: "\(model.items.count) kalem")]
        if let progress = model.scanProgress {
            counters.insert(String(localized: "Aşama \(progress.phaseIndex)/\(progress.phaseCount)"), at: 0)
            counters.insert(String(localized: "\(progress.visitedEntries.formatted()) dosya tarandı"), at: 1)
        }
        return counters.joined(separator: " · ")
    }

    var body: some View {
        if case .scanning(let text) = model.phase {
            PocketScanStatus(title: text, counters: counters, current: model.scanProgress?.currentName,
                             fraction: model.scanProgress?.fraction) { model.cancelScan() }
        }
    }
}

private struct SystemDataOverview: View {
    let model: SystemDataViewModel

    var body: some View {
        let report = model.report
        let items = model.items
        let safe = items.filter { $0.safety == .safe && $0.isRemovable }.reduce(Int64(0)) { $0 + $1.sizeBytes }
        let review = items.filter { $0.safety == .review }.reduce(Int64(0)) { $0 + $1.sizeBytes }
        let manual = items.filter { $0.safety == .manual || !$0.isRemovable && $0.safety == .safe }.reduce(Int64(0)) { $0 + $1.sizeBytes }
        let total = max(1, safe + review + manual)
        // One definition of "can go now" for the tile and the one-tap card: what the button would remove.
        let cleanable = model.isScanning ? [] : model.cleanableNow
        let cleanableBytes = cleanable.reduce(Int64(0)) { $0 + $1.sizeBytes }
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            VStack(alignment: .leading, spacing: PocketSpacing.s) {
                // One row: the numbers wrap under each other when the window is narrow, the button stays last.
                PocketFlowLayout(spacing: PocketSpacing.xl, lineSpacing: PocketSpacing.s) {
                    // The sum of the measured rows, not the figure macOS calls System Data.
                    stat("Ölçülen", byteText(items.reduce(0) { $0 + $1.sizeBytes }), help: weeklyDetail)
                    stat("Şimdi temizlenebilir", byteText(cleanableBytes), help: "Parola istemeyen, uygulaması kapalı Güvenli kalemler")
                    // Free space comes with the finished report; until then say so instead of showing a false "0
                    // bytes".
                    if let report {
                        stat("Boş alan", byteText(report.freeBytes),
                             help: "Ayrıca macOS’un kendisinin boşaltabileceği tahmini \(byteText(report.purgeableBytes)) boşaltılabilir alan var")
                    } else {
                        stat("Boş alan", "—", help: "Tarama bitince gösterilir")
                    }
                    if !cleanable.isEmpty { oneTapButton }
                }
                if !model.isScanning {
                    if model.needsRescanBeforeCleaning, let scannedAt = report?.scannedAt {
                        Label("Son tarama \(scannedAt.formatted(.relative(presentation: .named).locale(pocketLocale)))", systemImage: "clock")
                            .font(.caption).foregroundStyle(Color.readableSecondary)
                    }
                    if let skipped = model.skippedSummary {
                        Label(skipped, systemImage: "pause.circle").font(.caption).foregroundStyle(Color.readableSecondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .pocketCard(padding: PocketSpacing.m)
            VStack(alignment: .leading, spacing: PocketSpacing.xs) {
                GeometryReader { proxy in
                    HStack(spacing: 2) {
                        segment(safe, total: total, width: proxy.size.width, color: PocketTone.success.color)
                        segment(review, total: total, width: proxy.size.width, color: PocketTone.warning.color)
                        segment(manual, total: total, width: proxy.size.width, color: .secondary)
                    }
                }
                .frame(height: 10).clipShape(Capsule())
                HStack(spacing: PocketSpacing.l) {
                    legend("Güvenli", byteText(safe), PocketTone.success.color)
                    legend("İncele", byteText(review), PocketTone.warning.color)
                    legend("Elle", byteText(manual), .secondary)
                    SafetyLegendInfo()
                }
                .font(.caption)
            }
            if !model.isScanning, let report, let notice = report.partialNotice(fullDiskAccessGranted: FullDiskAccessMonitor.shared.granted) {
                switch notice {
                case .timeLimit:
                    PocketMessage("Tarama süre sınırına ulaştı; liste eksik olabilir.", tone: .warning)
                case .unreadable(let count):
                    PocketMessage("\(count) yer okunamadı (izin yok); bunların boyutu toplamlara dahil değil. Tam Disk Erişimi daha eksiksiz bir tarama sağlar.", tone: .warning)
                case .protectedBySystem(let count):
                    PocketMessage("\(count) yer macOS tarafından korunuyor ve Tam Disk Erişimi ile de okunamaz; bunların boyutu toplamlara dahil değil.", tone: .neutral)
                }
            }
        }
    }

    /// One tap cleans from the saved rows only while they are fresh; after a day it rescans first.
    @ViewBuilder private var oneTapButton: some View {
        if model.needsRescanBeforeCleaning {
            Button { model.startScan() } label: { Label("Yeniden Tara", systemImage: "arrow.clockwise") }
                .buttonStyle(.pocketPrimary).disabled(!model.canChangeList)
                .help("Sonuçlar bir günden eski; temizlemeden önce yeniden tara.")
        } else {
            Button { model.cleanSafeNow() } label: { Label("Güvenlileri Temizle…", systemImage: "sparkles") }
                .buttonStyle(.pocketPrimary).disabled(!model.canChangeList)
                .help("Her komut silmeden önce gösterilir ve onayını bekler. Parola isteyenler, uygulaması açık olanlar ve uygulama önbellekleri dahil değil; onları listeden seçebilirsin.")
        }
    }

    private func stat(_ title: LocalizedStringKey, _ value: String, help: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.caption).foregroundStyle(Color.readableSecondary)
            Text(verbatim: value).font(.title3.weight(.semibold)).monospacedDigit()
        }
        .help(help)
        .accessibilityElement(children: .combine)
    }

    private var weeklyDetail: LocalizedStringKey {
        guard let change = model.weeklyChange else { return "Önceki taramalar biriktikçe haftalık değişim görünür" }
        return "Geçen haftaya göre \(signedByteText(change))"
    }

    @ViewBuilder private func segment(_ value: Int64, total: Int64, width: CGFloat, color: Color) -> some View {
        if value > 0 { Rectangle().fill(color).frame(width: max(2, width * CGFloat(value) / CGFloat(total))) }
    }

    private func legend(_ title: LocalizedStringKey, _ value: String, _ color: Color) -> some View {
        HStack(spacing: PocketSpacing.xs) {
            Circle().fill(color).frame(width: 8, height: 8).accessibilityHidden(true)
            Text(title).foregroundStyle(Color.readableSecondary)
            Text(verbatim: value).monospacedDigit()
        }
    }
}

// MARK: - Items

private struct SystemDataItemsTab: View {
    let model: SystemDataViewModel
    var searchFocus: FocusState<Bool>.Binding

    var body: some View {
        let selection = model.selection
        // Filtering, grouping and sorting every item happens once per update, however many groups are shown.
        let groups = model.groups
        let largestBytes = groups.map(\.bytes).max() ?? 0
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            HStack(spacing: PocketSpacing.m) {
                PocketSearchField("Ada, açıklamaya veya gruba göre ara", text: Bindable(model).filter, focus: searchFocus)
                Picker("Sırala", selection: Bindable(model).sort) {
                    Text("Boyut").tag(SystemDataViewModel.Sort.size)
                    Text("Boşta kalma").tag(SystemDataViewModel.Sort.idle)
                    Text("Ad").tag(SystemDataViewModel.Sort.name)
                }
                .pickerStyle(.menu).fixedSize()
                .accessibilityLabel(Text("Sırala"))
                Menu {
                    ForEach(SystemDataViewModel.freeUpSizes, id: \.self) { size in
                        Button("\(size) GB") { model.freeUp(gigabytes: size) }
                    }
                } label: {
                    Label("Yer aç…", systemImage: "externaldrive.badge.minus")
                }
                .menuStyle(.button)
                .fixedSize().disabled(model.items.isEmpty)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Text("Belirli bir miktarda yer aç"))
                .accessibilityHint(Text("İstediğin miktarı seç; en az endişe verici kalemler seçilir"))
                Button("Güvenlileri Seç") { model.toggleSafe() }.disabled(model.items.isEmpty)
            }
            if let note = model.freeUpNote { PocketMessage(note, tone: .accent) }
            ForEach(groups, id: \.group) { entry in
                GroupSection(model: model, group: entry.group, items: entry.items, bytes: entry.bytes, largestBytes: largestBytes, selection: selection)
            }
            if groups.isEmpty, model.report != nil {
                PocketEmptyState(title: "Eşleşen kalem yok", systemImage: "magnifyingglass",
                                 detail: "Aramayı değiştir veya gizlenen kalemleri geri getir.")
            }
            if model.hiddenCount > 0 {
                Button("\(model.hiddenCount) gizli kalemi geri getir") { model.unhideAll() }.buttonStyle(.link).disabled(!model.canChangeList)
            }
        }
    }
}

private struct GroupSection: View {
    let model: SystemDataViewModel
    let group: SystemDataGroup
    let items: [SystemDataItem]
    let bytes: Int64
    /// The largest group's size, a full bar.
    let largestBytes: Int64
    let selection: Set<String>
    @PocketReduceMotion private var reduceMotion

    var body: some View {
        let expanded = model.expandedGroups.contains(group)
        let alert = model.growthAlerts.first { $0.group == group }
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
                    if expanded { model.expandedGroups.remove(group) } else { model.expandedGroups.insert(group) }
                }
            } label: {
                HStack(spacing: PocketSpacing.m) {
                    Image(systemName: "chevron.right").font(.caption.weight(.bold)).rotationEffect(.degrees(expanded ? 90 : 0))
                        .foregroundStyle(Color.readableSecondary).frame(width: 12)
                    Image(systemName: group.symbol).foregroundStyle(PocketTheme.accent).frame(width: 22)
                    Text(group.localizedTitle).font(.headline)
                    Text("\(items.count)").font(.caption).foregroundStyle(Color.readableSecondary)
                    if let alert {
                        PocketStatusBadge(text: "Yakın zamanda büyüdü \(signedByteText(alert.growthBytes))", systemImage: "arrow.up.right", tone: .warning)
                    }
                    Spacer()
                    GroupBar(items: items, scale: largestBytes)
                    Text(verbatim: byteText(bytes)).font(.headline).monospacedDigit().frame(minWidth: 72, alignment: .trailing)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("\(group.localizedTitle), \(byteText(bytes))"))
            .accessibilityValue(Text(expanded ? "Genişletilmiş" : "Daraltılmış"))
            if expanded {
                Divider().padding(.vertical, PocketSpacing.s)
                ForEach(items) { item in
                    SystemDataRow(model: model, item: item, selected: selection.contains(item.id))
                    if item.id != items.last?.id { Divider() }
                }
            }
        }
        .pocketCard(padding: PocketSpacing.m)
    }
}

private struct GroupBar: View {
    let items: [SystemDataItem]
    let scale: Int64

    var body: some View {
        let total = items.reduce(Int64(0)) { $0 + $1.sizeBytes }
        let safe = items.filter { $0.safety == .safe && $0.isRemovable }.reduce(Int64(0)) { $0 + $1.sizeBytes }
        let review = items.filter { $0.safety == .review }.reduce(Int64(0)) { $0 + $1.sizeBytes }
        let width: CGFloat = 120
        let full = scale > 0 ? width * CGFloat(total) / CGFloat(scale) : 0
        HStack(spacing: 0) {
            Rectangle().fill(PocketTone.success.color).frame(width: pieces(safe, total, full))
            Rectangle().fill(PocketTone.warning.color).frame(width: pieces(review, total, full))
            Rectangle().fill(Color.secondary.opacity(0.5)).frame(width: pieces(total - safe - review, total, full))
            Spacer(minLength: 0)
        }
        .frame(width: width, height: 6).background(Color.secondary.opacity(0.12)).clipShape(Capsule())
        .accessibilityHidden(true)
    }

    private func pieces(_ part: Int64, _ total: Int64, _ full: CGFloat) -> CGFloat {
        total > 0 ? full * CGFloat(part) / CGFloat(total) : 0
    }
}

private struct SystemDataRow: View {
    let model: SystemDataViewModel
    let item: SystemDataItem
    let selected: Bool
    @State private var hovering = false
    @Environment(\.openCatalogTarget) private var openCatalogTarget

    var body: some View {
        let expanded = model.expandedItems.contains(item.id)
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            HStack(alignment: .top, spacing: PocketSpacing.m) {
                Toggle(isOn: Binding(get: { selected }, set: { _ in model.toggle(item) })) { EmptyView() }
                    .toggleStyle(.checkbox).labelsHidden().disabled(!item.isRemovable)
                    .accessibilityLabel(Text(verbatim: item.title))
                    .accessibilityValue(Text(verbatim: "\(byteText(item.sizeBytes)), \(item.safety.localizedTitle), \(item.regeneration.localizedTitle)"))
                    .accessibilityHint(Text(verbatim: item.detail))
                // The whole text block is one big button (a row in Finder selects on click). The checkbox
                // already speaks for it, so VoiceOver skips this copy.
                Button { model.toggle(item) } label: {
                VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                    HStack(spacing: PocketSpacing.s) {
                        Text(verbatim: item.title).font(.body.weight(.medium)).lineLimit(2)
                        PocketStatusBadge(text: item.safety.localizedTitle, tone: item.safety.tone)
                    }
                    Text(verbatim: item.detail).font(.callout).foregroundStyle(Color.readableSecondary).fixedSize(horizontal: false, vertical: true)
                    // A row MacPocket won't delete says what to do instead, without having to open it.
                    if let hint = item.action.manualHint {
                        Label { Text(verbatim: hint) } icon: { Image(systemName: "hand.point.right") }
                            .font(.caption).foregroundStyle(Color.readableSecondary).textSelection(.enabled)
                    }
                    metaLine
                    if let warning = item.warning {
                        Label { Text(verbatim: warning) } icon: { Image(systemName: "exclamationmark.triangle.fill") }
                            .font(.caption).foregroundStyle(PocketTone.warning.readableTextColor)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!item.isRemovable)
                .accessibilityHidden(true)
                Spacer(minLength: PocketSpacing.m)
                trailing
            }
            if expanded { details }
        }
        .padding(.vertical, PocketSpacing.xs)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .contextMenu { actions }
        .accessibilityAction(named: Text("Ayrıntıları göster")) { toggleDetails() }
        .accessibilityAction(named: Text("Gizle")) { model.hide(item) }
    }

    private var metaLine: some View {
        HStack(spacing: PocketSpacing.m) {
            // "Downloads again" would suggest an action a row without a delete button doesn't offer.
            if item.action.manualHint == nil { Text(item.regeneration.localizedTitle) }
            if let days = item.idleDays(), days >= 14 { Text("\(days) gündür dokunulmadı") }
            if let change = model.change(of: item), abs(change) >= 50_000_000 {
                Text(verbatim: signedByteText(change) + " " + String(localized: "bu hafta")).foregroundStyle(change > 0 ? PocketTone.warning.readableTextColor : .secondary)
            }
        }
        .font(.caption).foregroundStyle(Color.readableSecondary)
    }

    private var trailing: some View {
        HStack(spacing: PocketSpacing.m) {
            let trend = model.trend(of: item)
            if trend.count > 2 {
                PocketSparkline(values: trend, color: PocketTheme.accent, ceiling: nil, floor: 0).frame(width: 56, height: 22)
            }
            // Always in the view tree so keyboard and VoiceOver users reach them; only shown (and clickable)
            // on hover.
            HStack(spacing: PocketSpacing.m) {
                Button { toggleDetails() } label: { Image(systemName: expanded ? "chevron.up" : "chevron.down") }
                    .help("En büyük girdileri göster").accessibilityLabel(Text("Ayrıntıları göster"))
                if !item.paths.isEmpty {
                    Button { model.reveal(item) } label: { Image(systemName: "magnifyingglass") }
                        .help("Finder’da göster").accessibilityLabel(Text("Finder’da göster"))
                }
                Button { model.hide(item) } label: { Image(systemName: "eye.slash") }
                    .help("Sonraki taramalarda gizle").accessibilityLabel(Text("Gizle"))
            }
            // Faint at rest, full on hover: always visible, so keyboard and VoiceOver users find them too.
            .opacity(hovering || expanded ? 1 : 0.4)
            if let page = item.managedBy {
                Button(page.openTitle) { openCatalogTarget(.developer(page.developerTab)) }
                    .controlSize(.small)
                    .help("Bu veri orada kaldırılır")
            }
            Text(verbatim: item.sizeKnown ? byteText(item.sizeBytes) : "—")
                .font(.body.weight(.semibold)).monospacedDigit().frame(minWidth: 72, alignment: .trailing)
            if model.shrinkingID == item.id {
                ProgressView().controlSize(.small).help("Sıkıştırılıyor…")
                Button { model.stopShrinking() } label: { Image(systemName: "stop.circle") }
                    .help("Küçültmeyi durdur; işlenen dosyalar sıkıştırılmış kalır").accessibilityLabel(Text("Küçültmeyi Durdur"))
            } else if item.isShrinkable {
                Button { model.startShrinking([item]) } label: { Image(systemName: "arrow.down.right.and.arrow.up.left") }
                    .disabled(!model.canChangeList)
                    .help("Sil yerine sıkıştırılmış olarak sakla; hiçbir yol değişmez").accessibilityLabel(Text(String(localized: "SystemData.shrink", defaultValue: "Küçült")))
                    .opacity(hovering ? 1 : 0.4)
            }
            if model.archivingID == item.id {
                ProgressView().controlSize(.small).help("Arşivleniyor…")
            } else if item.isArchivable {
                Button { Task { await model.archive([item]) } } label: { Image(systemName: "archivebox") }
                    .disabled(!model.canChangeList)
                    .help("Sil yerine sıkıştırılmış arşive al").accessibilityLabel(Text("Arşivle"))
                    .opacity(hovering ? 1 : 0.4)
            }
            if item.isRemovable {
                Button { model.requestRemoval(of: [item]) } label: { Image(systemName: "trash") }
                    .disabled(!model.canChangeList)
                    .help("Sil…").accessibilityLabel(Text("Sil")).tint(.red)
            }
        }
        .buttonStyle(.borderless)
    }

    private var expanded: Bool { model.expandedItems.contains(item.id) }

    private func toggleDetails() {
        if expanded { model.expandedItems.remove(item.id) } else { model.expandedItems.insert(item.id) }
    }

    @ViewBuilder private var details: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.xs) {
            if case .run(let command) = item.action {
                Text("Çalışacak komut").font(.caption).foregroundStyle(Color.readableSecondary)
                Text(verbatim: command.displayLine).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
            }
            if let entries = model.breakdowns[item.id] {
                ForEach(entries) { entry in
                    HStack {
                        Text(verbatim: entry.name).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text(verbatim: byteText(entry.bytes)).monospacedDigit().foregroundStyle(Color.readableSecondary)
                    }
                    .font(.callout)
                }
            } else if !item.paths.isEmpty {
                ProgressView().controlSize(.small)
            }
            ForEach(item.paths, id: \.self) { path in
                Text(verbatim: path).font(.system(.caption2, design: .monospaced)).foregroundStyle(Color.readableSecondary)
                    .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
            }
        }
        .padding(.leading, 28)
        // Read again when a shrink or a scan cleared what was read.
        .task(id: model.breakdowns[item.id] == nil) { await model.loadBreakdown(for: item) }
    }

    @ViewBuilder private var actions: some View {
        if item.isRemovable { Button("Sil…") { model.requestRemoval(of: [item]) }.disabled(!model.canChangeList) }
        if let page = item.managedBy { Button(page.openTitle) { openCatalogTarget(.developer(page.developerTab)) } }
        if item.isShrinkable { Button("Küçült (Sil Yerine Sıkıştır)") { model.startShrinking([item]) }.disabled(!model.canChangeList) }
        if item.isArchivable { Button("Arşivle (Tek Dosyaya Al)") { Task { await model.archive([item]) } }.disabled(!model.canChangeList) }
        if !item.paths.isEmpty { Button("Finder’da Göster") { model.reveal(item) } }
        Button("Ayrıntıları Göster") { toggleDetails() }
        Button("Sonraki Taramalarda Gizle") { model.hide(item) }
    }
}

// MARK: - Projects

private struct SystemDataProjectsTab: View {
    /// The rows Settings search finds; each row below takes its label from its item.
    static let searchItems = [externalDrives, externalTrash]
    private static let externalDrives = SettingsSearchItem("systemData.externalProjects", section: "Projeler",
                                                           title: "Harici disklerdeki projeleri de ara", keywords: "external drives")
    private static let externalTrash = SettingsSearchItem("systemData.externalTrash", section: "Projeler",
                                                          title: "Harici APFS disklerin Çöp Sepeti’ni de göster", keywords: "external trash spotlight")

    let model: SystemDataViewModel
    @AppStorage(SystemDataExternalVolumes.defaultsKey) private var externalProjects = false
    @AppStorage(SystemDataExternalVolumes.cleanupDefaultsKey) private var externalCleanup = false
    /// Plugged-in drives formatted exFAT or FAT, named in a warning.
    @State private var unsuitableDrives: [String] = []

    var body: some View {
        let selection = model.selection
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            HStack {
                Text("Her kart bir projenin derleme ve bağımlılık klasörleri ile DerivedData’sının toplam boyutu. Kaynak dosyalara dokunulmaz.")
                    .font(.callout).foregroundStyle(Color.readableSecondary)
                Spacer()
                Button("Boşta ve Silinmiş Projeleri Seç") { model.selectIdleProjects() }
                    .help("Klasörü artık olmayan ve 60 gündür dokunulmayan projelerin parçalarını seçer")
            }
            VStack(alignment: .leading, spacing: PocketSpacing.s) {
                VStack(alignment: .leading, spacing: PocketSpacing.xs) {
                    Toggle(Self.externalDrives.title, isOn: $externalProjects)
                        .settingsSearchAnchor(Self.externalDrives)
                    Text("Takılı disklerin en üstündeki Developer, Projects, Projeler, Code ve dev klasörlerine bakılır. Time Machine diskleri, ağ paylaşımları, salt okunur birimler ve Mac’in kendi diskleri taranmaz; diskin geri kalanına dokunulmaz. Değişiklik sonraki taramada geçerli olur.")
                        .font(.caption).foregroundStyle(Color.readableSecondary).fixedSize(horizontal: false, vertical: true)
                }
                VStack(alignment: .leading, spacing: PocketSpacing.xs) {
                    Toggle(Self.externalTrash.title, isOn: $externalCleanup)
                        .settingsSearchAnchor(Self.externalTrash)
                    Text("Açıksa APFS biçimli harici disklerin Çöp Sepeti ve Spotlight dizini de listelenir ve bu disklerin projeleri de aranır. Hiçbiri kendiliğinden silinmez; Time Machine diskleri hiç taranmaz.")
                        .font(.caption).foregroundStyle(Color.readableSecondary).fixedSize(horizontal: false, vertical: true)
                }
                if !unsuitableDrives.isEmpty {
                    PocketMessage("\(unsuitableDrives.joined(separator: ", ")) exFAT veya FAT biçimli; bağlantı ve izin desteği olmadığı için geliştirme için uygun değil ve taranmaz.", tone: .warning)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .pocketCard(padding: PocketSpacing.m)
            .task {
                unsuitableDrives = SystemDataExternalVolumes.mounted()
                    .filter { SystemDataExternalVolumes.isEligible($0) && $0.isUnsuitableForDevelopment }
                    .map { FileManager.default.displayName(atPath: $0.url.path) }
            }
            let projects = model.projects
            let deleted = projects.filter(\.isDeleted)
            if !deleted.isEmpty {
                Text("Silinmiş veya taşınmış projeler").font(.headline)
                Text("Bu yollarda artık proje yok; geriye kalan derleme çıktıları yer kaplıyor.")
                    .font(.caption).foregroundStyle(Color.readableSecondary)
            }
            ForEach(deleted, id: \.path) { projectCard($0, selection: selection) }
            ForEach(projects.filter { !$0.isDeleted }, id: \.path) { projectCard($0, selection: selection) }
            if !model.archives.isEmpty {
                VStack(alignment: .leading, spacing: PocketSpacing.s) {
                    Text("Arşivler").font(.headline)
                    ForEach(model.archives) { record in
                        HStack(spacing: PocketSpacing.m) {
                            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                                Text(verbatim: record.title).font(.callout.weight(.medium))
                                Text(verbatim: record.originalPath).font(.system(.caption2, design: .monospaced)).foregroundStyle(Color.readableSecondary)
                                    .lineLimit(1).truncationMode(.middle)
                            }
                            Spacer()
                            if !record.isAvailable {
                                Label("Arşiv bulunamıyor", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(PocketTone.warning.readableTextColor)
                                    .help("Bulunduğu disk bağlı değil ya da arşiv taşınmış veya silinmiş.")
                                    .accessibilityHint(Text("Bulunduğu disk bağlı değil ya da arşiv taşınmış veya silinmiş."))
                            }
                            Text("\(byteText(record.originalBytes)) → \(byteText(record.archiveBytes))").font(.caption).monospacedDigit().foregroundStyle(Color.readableSecondary)
                            Button("Geri Yükle") { Task { await model.restore(record) } }
                                .disabled(!record.isAvailable)
                            if record.isAvailable {
                                Button("Arşivi Sil", role: .destructive) { model.requestArchiveDeletion(record) }
                                    .disabled(model.authenticating)
                            } else {
                                Button("Listeden Kaldır") { Task { await model.removeArchiveRecord(record) } }
                                    .help("Kaydı listeden kaldırır. Arşivin diski bağlı değilse kayıt korunur.")
                            }
                        }
                    }
                }
                .pocketCard(padding: PocketSpacing.m)
                .alert(Text("“\(model.archiveAwaitingDeletion?.title ?? "")” arşivi silinsin mi?"),
                       isPresented: Binding(get: { model.archiveAwaitingDeletion != nil },
                                            set: { if !$0 { model.archiveAwaitingDeletion = nil } }),
                       presenting: model.archiveAwaitingDeletion) { record in
                    Button("Arşivi Sil", role: .destructive) { Task { await model.deleteArchive(record) } }
                    Button("Vazgeç", role: .cancel) {}
                } message: { record in
                    Text("\(record.originalPath) klasörünün (\(byteText(record.originalBytes))) arşivi kalıcı olarak silinir. Bu klasör artık geri yüklenemez.")
                }
            }
            if projects.isEmpty {
                PocketEmptyState(title: "Proje derleme klasörü bulunmadı", systemImage: "folder.badge.gearshape",
                                 detail: "20 MB’tan büyük node_modules, .build, Pods, target gibi klasörler aranır.")
            }
        }
    }

    private func projectCard(_ project: SystemDataProjectFootprint, selection: Set<String>) -> some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            HStack(spacing: PocketSpacing.m) {
                Toggle(isOn: Binding(get: { Set(project.items.map(\.id)).isSubset(of: selection) },
                                     set: { _ in model.toggleProject(project.items) })) { EmptyView() }
                    .toggleStyle(.checkbox).labelsHidden()
                    .accessibilityLabel(Text(verbatim: project.name))
                    .accessibilityValue(Text(verbatim: "\(byteText(project.bytes)), \(project.path)"))
                VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                    Text(verbatim: project.name).font(.callout.weight(.semibold))
                    Text(verbatim: (project.path as NSString).abbreviatingWithTildeInPath)
                        .font(.system(.caption, design: .monospaced)).foregroundStyle(Color.readableSecondary)
                        .lineLimit(1).truncationMode(.middle).help(project.path)
                }
                Spacer()
                // The date is the build output's, so for a project that is gone "recently used" would be wrong.
                if project.isDeleted {
                    Text("Proje klasörü yok").font(.caption).foregroundStyle(PocketTone.warning.readableTextColor)
                } else if let days = project.idleDays {
                    let idle = days >= 60
                    Text(idle ? "\(days) gündür boşta" : "Son 60 günde kullanıldı").font(.caption)
                        .foregroundStyle(idle ? PocketTone.warning.readableTextColor : Color.readableSecondary)
                }
                Text(verbatim: byteText(project.bytes)).font(.headline).monospacedDigit()
                if project.items.contains(where: { $0.id == model.shrinkingID }) {
                    ProgressView().controlSize(.small).help("Sıkıştırılıyor…")
                    Button { model.stopShrinking() } label: { Label("Durdur", systemImage: "stop.circle") }
                        .help("Küçültmeyi durdur; işlenen dosyalar sıkıştırılmış kalır").accessibilityLabel(Text("Küçültmeyi Durdur"))
                } else if project.items.contains(where: \.isShrinkable) {
                    Button { model.startShrinking(project.items) } label: { Label(String(localized: "SystemData.shrink", defaultValue: "Küçült"), systemImage: "arrow.down.right.and.arrow.up.left") }
                        .disabled(!model.canChangeList)
                        .help("Bu projenin derleme klasörlerini sıkıştırılmış olarak sakla; yollar ve kaynak dosyalar değişmez")
                }
                if project.items.contains(where: \.isArchivable) {
                    Button { Task { await model.archive(project.items) } } label: { Label("Arşivle", systemImage: "archivebox") }
                        .disabled(!model.canChangeList).help("Bu projenin derleme klasörlerini sıkıştırılmış arşive al; kaynak dosyalara dokunulmaz")
                }
            }
            // A single part is the card itself; listing it again would repeat the name and size.
            if project.items.count > 1 {
                ForEach(project.items) { item in
                    HStack {
                        Text(verbatim: item.title.components(separatedBy: " — ").first ?? item.title).font(.callout)
                        Text(item.regeneration.localizedTitle).font(.caption).foregroundStyle(Color.readableSecondary)
                        Spacer()
                        Text(verbatim: byteText(item.sizeBytes)).font(.callout).monospacedDigit().foregroundStyle(Color.readableSecondary)
                    }
                    .padding(.leading, 28)
                }
            }
        }
        .pocketCard(padding: PocketSpacing.m)
    }
}

// MARK: - History

private struct SystemDataHistoryTab: View {
    /// The rows Settings search finds; each row below takes its label from its item.
    static let searchItems = [remembers]
    private static let remembers = SettingsSearchItem("systemData.remember", section: "Geçmiş", title: "Neyin değiştiğini hatırla",
                                                      keywords: "history track changes")

    let model: SystemDataViewModel
    @Binding var rememberChanges: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            VStack(alignment: .leading, spacing: PocketSpacing.s) {
                Toggle(Self.remembers.title, isOn: $rememberChanges)
                    .settingsSearchAnchor(Self.remembers)
                Text("Her tarama ve silme bu Mac’te küçük bir dosyada tutulur; kalemlerin boyut değişimi, trend çizgisi ve “geri geldi” bildirimi bundan üretilir. Kapatırsan dosya silinir. Hiçbir şey Mac’inden çıkmaz.")
                    .font(.caption).foregroundStyle(Color.readableSecondary).fixedSize(horizontal: false, vertical: true)
            }
            .pocketCard(padding: PocketSpacing.m)
            if rememberChanges {
                section("Silinip geri gelenler") {
                    ForEach(model.returnedItems, id: \.itemID) { returned in
                        HStack {
                            Text(verbatim: returned.title)
                            Spacer()
                            Text("Silinen \(byteText(returned.deletedBytes)) → şimdi \(byteText(returned.currentBytes))")
                                .foregroundStyle(Color.readableSecondary).monospacedDigit()
                        }
                    }
                    if model.returnedItems.isEmpty { Text("Henüz geri gelen bir şey yok.").foregroundStyle(Color.readableSecondary) }
                }
                section("En çok büyüyenler") {
                    ForEach(model.growthAlerts, id: \.group) { alert in
                        HStack {
                            Label(alert.group.localizedTitle, systemImage: alert.group.symbol)
                            Spacer()
                            Text("Olağan \(byteText(alert.medianBytes)) → şimdi \(byteText(alert.currentBytes))")
                                .foregroundStyle(PocketTone.warning.readableTextColor).monospacedDigit()
                        }
                    }
                    if model.growthAlerts.isEmpty { Text("Olağandışı büyüyen bir grup yok.").foregroundStyle(Color.readableSecondary) }
                }
                section("Sildiklerin") {
                    ForEach(model.history.deletions.suffix(20).reversed()) { deletion in
                        HStack(alignment: .firstTextBaseline) {
                            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                                Text(verbatim: deletion.title)
                                if deletion.status != .removed, let reason = deletion.reason {
                                    Text(verbatim: reason).font(.caption).foregroundStyle(Color.readableSecondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                } else if deletion.movedToTrash {
                                    Text("Çöp Sepeti’ne taşındı").font(.caption).foregroundStyle(Color.readableSecondary)
                                }
                            }
                            Spacer()
                            switch deletion.status {
                            case .removed: Text(verbatim: byteText(deletion.bytes)).monospacedDigit()
                            case .skipped: PocketStatusBadge(text: "Atlandı", tone: .warning)
                            case .failed: PocketStatusBadge(text: "Başarısız", tone: .critical)
                            }
                            Text(verbatim: deletion.date.formatted(.dateTime.day().month().hour().minute().locale(AppLocale.twentyFourHour))).foregroundStyle(Color.readableSecondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    if model.history.deletions.isEmpty { Text("Henüz silme yok.").foregroundStyle(Color.readableSecondary) }
                }
            }
        }
    }

    private func section<Content: View>(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            Text(title).font(.headline)
            content().font(.callout)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard(padding: PocketSpacing.m)
    }
}

// MARK: - Automation

private struct SystemDataAutomationTab: View {
    /// The rows Settings search finds; each row below takes its label from its item.
    static let searchItems = [
        dailyScan, lowSpaceAlert, alertThreshold, growthAlert, weeklySummary, autoClean, lowSpaceClean, cleanThreshold,
        menuBarItem, simulatorShutdown, confirmsDeletion
    ]
    private static let dailyScan = SettingsSearchItem("systemData.dailyScan", section: "Otomasyon", title: "Günde bir kez arka planda tara",
                                                      keywords: "daily background scan")
    private static let lowSpaceAlert = SettingsSearchItem("systemData.lowSpaceAlert", section: "Otomasyon", title: "Boş alan azalınca uyar",
                                                          keywords: "low disk space alert notification")
    private static let alertThreshold = SettingsSearchItem("systemData.alertThreshold", section: "Otomasyon", title: "Uyarı eşiği",
                                                           keywords: "low space threshold gb")
    private static let growthAlert = SettingsSearchItem("systemData.growthAlert", section: "Otomasyon",
                                                        title: "Bir grup olağandışı büyüyünce uyar", keywords: "growth alert notification")
    private static let weeklySummary = SettingsSearchItem("systemData.weeklySummary", section: "Otomasyon", title: "Haftalık özet gönder",
                                                          keywords: "weekly summary notification")
    private static let autoClean = SettingsSearchItem("systemData.autoClean", section: "Otomasyon",
                                                      title: "Her hafta Güvenli öğeleri otomatik temizle", keywords: "weekly auto clean")
    private static let lowSpaceClean = SettingsSearchItem("systemData.lowSpaceClean", section: "Otomasyon",
                                                          title: "Boş alan azalınca Güvenli öğeleri hemen temizle", keywords: "auto clean low space")
    private static let cleanThreshold = SettingsSearchItem("systemData.cleanThreshold", section: "Otomasyon", title: "Temizlik eşiği",
                                                           keywords: "low space threshold gb")
    private static let menuBarItem = SettingsSearchItem("systemData.menuBar", section: "Otomasyon", title: "Menü çubuğunda göster",
                                                        keywords: "menu bar size boyut")
    private static let simulatorShutdown = SettingsSearchItem("systemData.simulators", section: "Otomasyon",
                                                              title: "Mac kapanırken açık simülatörleri hemen kapat", keywords: "simulator shut down")
    private static let confirmsDeletion = SettingsSearchItem("systemData.touchID", section: "Otomasyon",
                                                             title: "Silmeden önce Touch ID veya parola iste", keywords: "authentication password doğrulama")

    let rememberChanges: Bool
    let showHistory: () -> Void
    @State private var settings = SystemDataAutomationSettings.load(from: .standard)
    @State private var state = SystemDataAutomationState.load(from: .standard)
    @State private var notificationsDenied = false
    @AppStorage(SimulatorShutdown.defaultsKey) private var shutdownSimulators = SimulatorShutdown.defaultEnabled
    @AppStorage(SystemDataMenuBarStyle.key) private var menuBarStyle = SystemDataMenuBarStyle.off.rawValue
    @AppStorage(SystemDataViewModel.confirmDeleteWithAuthenticationKey) private var confirmDeleteWithAuthentication = false

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            Text("Hepsi isteğe bağlıdır ve kapalı başlar. MacPocket’ın kendiliğinden yaptığı tek şey, açarsan güvenli temizliktir: haftada bir ya da boş alan azalınca.")
                .font(.callout).foregroundStyle(Color.readableSecondary).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: PocketSpacing.m) {
                Toggle(Self.dailyScan.title, isOn: $settings.dailyScan)
                    .settingsSearchAnchor(Self.dailyScan)
                Toggle(Self.lowSpaceAlert.title, isOn: $settings.lowSpaceAlert)
                    .settingsSearchAnchor(Self.lowSpaceAlert)
                if settings.lowSpaceAlert {
                    Picker(Self.alertThreshold.title, selection: $settings.lowSpaceGigabytes) {
                        ForEach(SystemDataAutomationSettings.allowedLowSpaceGigabytes, id: \.self) { Text("\($0) GB").tag($0) }
                    }
                    .pickerStyle(.menu).fixedSize()
                    .settingsSearchAnchor(Self.alertThreshold)
                    Text("Aşağı inerken bir kez uyarır; boş alan eşiğin üstüne çıkana kadar sessiz kalır.")
                        .font(.caption).foregroundStyle(Color.readableSecondary)
                }
                Toggle(Self.growthAlert.title, isOn: $settings.growthAlert)
                    .settingsSearchAnchor(Self.growthAlert)
                Toggle(Self.weeklySummary.title, isOn: $settings.weeklySummary)
                    .settingsSearchAnchor(Self.weeklySummary)
                Divider()
                Toggle(Self.autoClean.title, isOn: $settings.autoClean)
                    .settingsSearchAnchor(Self.autoClean)
                Text("Yalnızca “Güvenli” olan, parola istemeyen ve sahibi uygulaması kapalı öğeler kaldırılır; “İncele” öğelerine hiç dokunulmaz. İzlediğin bir taramada çalışmaz.")
                    .font(.caption).foregroundStyle(Color.readableSecondary).fixedSize(horizontal: false, vertical: true)
                Toggle(Self.lowSpaceClean.title, isOn: $settings.lowSpaceClean)
                    .settingsSearchAnchor(Self.lowSpaceClean)
                if settings.lowSpaceClean {
                    Picker(Self.cleanThreshold.title, selection: $settings.lowSpaceCleanGigabytes) {
                        ForEach(SystemDataAutomationSettings.allowedLowSpaceCleanGigabytes, id: \.self) { Text("\($0) GB").tag($0) }
                    }
                    .pickerStyle(.menu).fixedSize()
                    .settingsSearchAnchor(Self.cleanThreshold)
                }
                Text("Boş alan eşiğin altına inince aynı güvenli temizlik çalışır ve onaylarsan ne kadar daha boşalabileceğini bildirir. Aşağı inerken bir kez çalışır.")
                    .font(.caption).foregroundStyle(Color.readableSecondary).fixedSize(horizontal: false, vertical: true)
            }
            .pocketCard(padding: PocketSpacing.m)
            VStack(alignment: .leading, spacing: PocketSpacing.xs) {
                Picker(Self.menuBarItem.title, selection: $menuBarStyle) {
                    Text("Kapalı").tag(SystemDataMenuBarStyle.off.rawValue)
                    Text("Yalnız simge").tag(SystemDataMenuBarStyle.icon.rawValue)
                    Text("Sistem Verisi boyutu").tag(SystemDataMenuBarStyle.systemData.rawValue)
                    Text("Boş alan").tag(SystemDataMenuBarStyle.freeSpace.rawValue)
                }
                .pickerStyle(.menu).fixedSize()
                .settingsSearchAnchor(Self.menuBarItem)
                Text("Son taramanın değerlerini gösterir; kendiliğinden tarama yapmaz. Günlük tarama açıksa sayı kendini yeniler.")
                    .font(.caption).foregroundStyle(Color.readableSecondary).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .pocketCard(padding: PocketSpacing.m)
            VStack(alignment: .leading, spacing: PocketSpacing.xs) {
                Toggle(Self.simulatorShutdown.title, isOn: $shutdownSimulators)
                    .settingsSearchAnchor(Self.simulatorShutdown)
                Text("Açık bir iOS simülatörü kapatma isteğini yok sayar ve macOS onu 33 saniye bekleyip sonlandırır. Kapanış başlayınca simülatörleri kapatmak bu beklemeyi kaldırır.")
                    .font(.caption).foregroundStyle(Color.readableSecondary).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .pocketCard(padding: PocketSpacing.m)
            VStack(alignment: .leading, spacing: PocketSpacing.xs) {
                Toggle(Self.confirmsDeletion.title, isOn: $confirmDeleteWithAuthentication)
                    .settingsSearchAnchor(Self.confirmsDeletion)
                Text("Silmeyi onayladığında önce Touch ID, Apple Watch veya parola istenir; doğrulanmazsa hiçbir şey silinmez. Otomatik temizlik, Kısayollar ve komut satırı bundan etkilenmez.")
                    .font(.caption).foregroundStyle(Color.readableSecondary).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .pocketCard(padding: PocketSpacing.m)
            if (settings.growthAlert || settings.weeklySummary) && !rememberChanges {
                PocketMessage("Büyüme uyarısı ve haftalık özet için Geçmiş sekmesinde “Neyin değiştiğini hatırla” açık olmalı.", tone: .warning)
            }
            if notificationsDenied {
                PocketMessage("Bildirimler kapalı; uyarıları görmek için Sistem Ayarları’nda MacPocket’a izin ver.", tone: .warning)
            }
            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                lastRun("Son otomatik tarama", state.lastScan)
                lastRun("Son otomatik temizlik", state.lastAutoClean)
                if let result = state.lastAutoCleanResult, !result.needsAttention { Text(result.text).fixedSize(horizontal: false, vertical: true) }
            }
            .font(.caption).foregroundStyle(Color.readableSecondary)
            if let result = state.lastAutoCleanResult, result.needsAttention {
                PocketMessage(result.text, tone: .warning)
                if rememberChanges { Button("Geçmiş’te göster", action: showHistory).buttonStyle(.link).font(.caption) }
            }
        }
        .onChange(of: settings) { old, new in
            new.save(to: .standard)
            let alertsTurnedOn = (new.lowSpaceAlert && !old.lowSpaceAlert) || (new.growthAlert && !old.growthAlert)
                || (new.weeklySummary && !old.weeklySummary) || (new.autoClean && !old.autoClean) || (new.lowSpaceClean && !old.lowSpaceClean)
            if alertsTurnedOn { Task { _ = await PocketAlertNotifier.requestAuthorization(); notificationsDenied = await PocketAlertNotifier.authorizationDenied() } }
        }
        .task { notificationsDenied = await PocketAlertNotifier.authorizationDenied(); state = SystemDataAutomationState.load(from: .standard) }
        .task {
            // Follows Settings › Import and Reset while the tab is open, so its next change does not save the older copy.
            for await _ in DefaultsKeyObserver.shared.changes(of: [SystemDataAutomationSettings.key]) {
                let stored = SystemDataAutomationSettings.load(from: .standard)
                if settings != stored { settings = stored }
            }
        }
    }

    @ViewBuilder private func lastRun(_ title: LocalizedStringKey, _ date: Date?) -> some View {
        HStack {
            Text(title)
            if let date { Text(verbatim: date.formatted(.dateTime.day().month().hour().minute().locale(AppLocale.twentyFourHour))) } else { Text("henüz yok") }
        }
    }
}

// MARK: - Selection tray and confirmation

private struct SelectionTray: View {
    let model: SystemDataViewModel

    var body: some View {
        if !model.selection.isEmpty {
            HStack(spacing: PocketSpacing.m) {
                VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                    Text("\(model.selection.count) öğe seçili · \(byteText(model.selectedBytes))").font(.headline).monospacedDigit()
                    if model.selectedOffScreenCount > 0 {
                        Text("\(model.selectedOffScreenCount) seçili öğe filtre yüzünden görünmüyor").font(.caption).foregroundStyle(PocketTone.warning.readableTextColor)
                    }
                }
                Spacer()
                Button("Seçimi Kaldır") { model.clearSelection() }
                Button { model.requestRemoval() } label: { Label("Seçilenleri Sil…", systemImage: "trash") }
                    .buttonStyle(.pocketPrimary).disabled(!model.canChangeList)
            }
            .padding(PocketSpacing.m)
            .background(.bar)
            .overlay(alignment: .top) { Divider() }
        }
    }
}

/// The confirmation, inline: every operation exactly as it will run, then the choice.
struct SystemDataConfirmation: View {
    let preview: SystemDataRemovalPreview
    /// Why the last confirm didn't go through (the identity check failed): shown here, where the person is
    /// looking, not at the top of a page they may have scrolled away from.
    var problem: String?
    let onCancel: () -> Void
    let onConfirm: () -> Void
    /// Open for a short list; a long one starts folded so the page behind (the selected rows) stays in view.
    @State private var showsOperations: Bool

    init(preview: SystemDataRemovalPreview, problem: String? = nil, onCancel: @escaping () -> Void, onConfirm: @escaping () -> Void) {
        self.preview = preview
        self.problem = problem
        self.onCancel = onCancel
        self.onConfirm = onConfirm
        _showsOperations = State(initialValue: preview.lines.count <= 3)
    }

    var body: some View {
        let permanent = preview.isPermanent
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            HStack(alignment: .firstTextBaseline, spacing: PocketSpacing.m) {
                VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                    Text(verbatim: preview.question)
                        .font(.headline)
                    Text("\(preview.lines.count) öğe · toplam \(byteText(preview.totalBytes))").font(.callout).foregroundStyle(Color.readableSecondary).monospacedDigit()
                }
                Spacer()
                Button { showsOperations.toggle() } label: {
                    Label(showsOperations ? "Komutları Gizle" : "Komutları Göster", systemImage: showsOperations ? "chevron.down" : "chevron.up")
                }
                .buttonStyle(.borderless)
            }
            if !showsOperations {
                // Folded, the panel still says what is about to go.
                Text(verbatim: preview.lines.map(\.title).joined(separator: " · "))
                    .font(.caption).foregroundStyle(Color.readableSecondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            if showsOperations {
                ScrollView {
                    VStack(alignment: .leading, spacing: PocketSpacing.s) {
                        ForEach(preview.lines) { line in
                            VStack(alignment: .leading, spacing: PocketSpacing.xs) {
                                HStack {
                                    Text(verbatim: line.title).font(.callout.weight(.semibold))
                                    PocketStatusBadge(text: line.safety.localizedTitle, tone: line.safety.tone)
                                    if preview.mode == .moveToTrash && line.alwaysPermanent {
                                        PocketStatusBadge(text: "Kalıcı", tone: .warning)
                                    }
                                    Text(line.regeneration.localizedTitle).font(.caption).foregroundStyle(Color.readableSecondary)
                                    Spacer()
                                    Text(verbatim: byteText(line.sizeBytes)).monospacedDigit()
                                }
                                ForEach(line.operations, id: \.self) { operation in
                                    Text(verbatim: operation).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                                        .padding(PocketSpacing.xs).frame(maxWidth: .infinity, alignment: .leading)
                                        .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
                                }
                                if let warning = line.warning {
                                    Label { Text(verbatim: warning) } icon: { Image(systemName: "exclamationmark.triangle.fill") }
                                        .font(.caption).foregroundStyle(PocketTone.warning.readableTextColor)
                                }
                            }
                        }
                    }
                }
                .frame(maxHeight: 150)
            }
            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                if preview.emptiesTrash {
                    Label("Çöp Sepeti kalıcı olarak boşaltılır; geri alınamaz.", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(PocketTone.warning.readableTextColor)
                }
                // Said here too, so a folded list of operations does not hide it.
                let commands = preview.permanentInTrashMode.filter { !$0.emptiesTrash }
                if !commands.isEmpty {
                    Label("Çöp Sepeti’ne taşınamayan \(commands.count) öğe kalıcı olarak silinir: \(commands.map(\.title).joined(separator: ", ")).",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(PocketTone.warning.readableTextColor)
                }
                if preview.networkBytes > 0 {
                    Text("Bunun \(byteText(preview.networkBytes)) kadarı geri gelmek için internet ister.").font(.caption).foregroundStyle(Color.readableSecondary)
                }
                if preview.requiresAdministrator {
                    Text("\(preview.administratorLineCount) işlem yönetici parolası ister; mümkün olan her şey tek istemde toplanır.")
                        .font(.caption).foregroundStyle(Color.readableSecondary)
                }
            }
            if let problem {
                Label { Text(verbatim: problem) } icon: { Image(systemName: "exclamationmark.triangle.fill") }
                    .font(.callout).foregroundStyle(PocketTone.warning.readableTextColor)
            }
            HStack {
                RemovalModePicker()
                Button("Planı Kopyala") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(preview.copyText, forType: .string)
                }
                Spacer()
                // Permanent deletion cannot be undone, so Return cancels; deleting takes a click or ⌘⌫.
                // Moving to the Trash is recoverable, so there Return confirms as usual.
                Button("Vazgeç", action: onCancel).keyboardShortcut(permanent ? .defaultAction : .cancelAction)
                Button(permanent ? "Kalıcı Olarak Sil" : "Çöp Sepeti’ne Taşı", role: .destructive, action: onConfirm)
                    .keyboardShortcut(permanent ? KeyboardShortcut(.delete, modifiers: .command) : .defaultAction)
            }
        }
        .padding(PocketSpacing.m)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Silme onayı"))
    }
}

extension SystemDataManagingPage {
    var developerTab: DeveloperTab {
        switch self {
        case .developerSimulators: .simulators
        case .developerStorageLocation: .storageLocation
        }
    }

    var openTitle: LocalizedStringKey {
        switch self {
        case .developerSimulators: "Simülatörler’de Aç"
        case .developerStorageLocation: "Depolama Yeri’nde Aç"
        }
    }
}
