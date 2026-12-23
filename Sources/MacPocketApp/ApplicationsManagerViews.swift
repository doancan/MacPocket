import AppKit
import MacPocketCore
import MacPocketUI
import SwiftUI

// MARK: - Summary

struct ApplicationsOverview: View {
    @Bindable var model: ApplicationWorkspaceModel
    @ObservedObject var leftovers: ApplicationLeftoversModel
    let working: Bool
    let reviewUnused: () -> Void
    let showInstallers: () -> Void
    let trashAllInstallers: () -> Void

    var body: some View {
        let query = model.catalogQuery
        let unused = model.listedApplications.filter { query.isUnused($0) && !$0.protected }
        let unusedBytes = query.bytes(of: Set(unused.map(\.id)))
        ScrollView {
            VStack(alignment: .leading, spacing: PocketSpacing.l) {
                hero(count: model.listedApplications.count)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: PocketSpacing.l, alignment: .top)],
                          spacing: PocketSpacing.l) {
                    updatesCard
                    ApplicationSummaryCard(
                        title: "Kullanılmayan uygulamalar", symbol: "moon.zzz",
                        value: model.measuring && unused.isEmpty ? nil : String(localized: "\(unused.count) uygulama"),
                        detail: unused.isEmpty ? String(localized: "Son 90 günde açılmamış uygulama yok.")
                            : String(localized: "90 günden uzun süredir açılmadı · \(unusedBytes.formatted(.byteCount(style: .file, spellsOutZero: false)))"),
                        review: ("İncele", { model.filter = .unused; model.section = .installed }),
                        primary: unused.isEmpty ? nil : ("Seç ve İncele", reviewUnused),
                        disabled: working)
                    leftoversCard
                    installersCard
                }
            }
        }
    }

    private func hero(count: Int) -> some View {
        HStack(alignment: .center, spacing: PocketSpacing.l) {
            Image(systemName: "square.grid.3x3.fill")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(PocketTheme.accent)
                .frame(width: 52, height: 52)
                .background(PocketTheme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: PocketRadius.medium, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                if model.loaded {
                    Text("Mac’inde \(count) uygulama bulundu.").font(.title2.weight(.semibold))
                } else if model.busy {
                    Text("Uygulamalar taranıyor…").font(.title2.weight(.semibold))
                } else {
                    Text("Uygulama listesi okunamadı.").font(.title2.weight(.semibold))
                }
                Text(heroDetail).font(.callout).foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer(minLength: PocketSpacing.m)
            Button("Uygulamaları Yönet") { model.filter = .all; model.section = .installed }
                .buttonStyle(.pocketPrimary)
                .controlSize(.large)
                .disabled(!model.loaded)
        }
        .pocketCard()
        .accessibilityElement(children: .contain)
    }

    private var heroDetail: String {
        let measured = model.footprints.values.compactMap(\.bytes)
        let total = measured.reduce(0, +).formatted(.byteCount(style: .file, spellsOutZero: false))
        if model.measuring { return String(localized: "Boyutlar hesaplanıyor… \(measured.count)/\(model.listedApplications.count) · \(total)") }
        if let failure = model.measureFailure { return failure }
        return String(localized: "Toplam \(total) · macOS ile gelen uygulamalar listelenmez")
    }

    private var updatesCard: some View {
        let count = model.availableUpdateCount
        let checked = model.updatesCheckedAt != nil
        return ApplicationSummaryCard(
            title: "Güncellemeler", symbol: "arrow.down.circle",
            value: model.checkingUpdates ? nil : (checked ? String(localized: "\(count) güncelleme") : String(localized: "Denetlenmedi")),
            detail: model.checkingUpdates ? (model.updateProgress ?? String(localized: "Güncellemeler kontrol ediliyor…"))
                : (checked ? (count == 0 ? String(localized: "Seçili kaynaklarda yeni sürüm yok.") : String(localized: "Yeni sürümleri gözden geçirip güncelle."))
                           : String(localized: "App Store, Homebrew ve uygulama içi kaynaklar denetlenir.")),
            tone: count > 0 ? .accent : .neutral,
            review: ("İncele", { model.section = .updates }),
            primary: ("Denetle", { Task { await model.checkUpdates() } }),
            disabled: working || model.updateSettings.sources.isEmpty)
    }

    private var leftoversCard: some View {
        let bytes = leftovers.totalBytes.formatted(.byteCount(style: .file, spellsOutZero: false))
        let value: String? = leftovers.busy || (leftovers.sizing && leftovers.rows.isEmpty == false && leftovers.totalBytes == 0) ? nil
            : (leftovers.scanned ? bytes : String(localized: "Taranmadı"))
        let detail: String = if let failure = leftovers.failure { failure }
            else if leftovers.busy { leftovers.progress }
            else if leftovers.scanned { String(localized: "Yüklü bir uygulamayla eşleşmeyen \(leftovers.rows.count) öğe.") }
            else { String(localized: "Kaldırılmış uygulamaların Library’de bıraktığı öğeleri bul.") }
        return ApplicationSummaryCard(
            title: "Uygulama artıkları", symbol: "square.dashed", value: value, detail: detail,
            tone: leftovers.failure == nil ? .neutral : .warning,
            review: ("İncele", { model.section = .leftovers }),
            primary: (leftovers.scanned ? "Yeniden Tara" : "Tara", { leftovers.scan() }),
            disabled: working || leftovers.busy)
    }

    private var installersCard: some View {
        let value: String?, detail: String, tone: PocketTone
        switch model.installerState {
        case .idle, .loading:
            (value, detail, tone) = (nil, String(localized: "İndirilenler ve Masaüstü taranıyor…"), .neutral)
        case .failed(let message):
            (value, detail, tone) = (String(localized: "Okunamadı"), message, .warning)
        case .loaded:
            // Nothing found where a folder could not be read is not "0 bytes".
            value = model.installerFiles.isEmpty && model.installerNotice != nil ? String(localized: "Okunamadı")
                : model.installerBytes.formatted(.byteCount(style: .file, spellsOutZero: false))
            let found: String? = if !model.installerFiles.isEmpty {
                String(localized: "\(model.installerFiles.count) disk görüntüsü veya kurulum paketi.")
            } else if model.installerNotice == nil {
                String(localized: "İndirilenler ve Masaüstü’nde disk görüntüsü veya paket yok.")
            } else { nil }
            detail = [found, model.installerNotice].compactMap { $0 }.joined(separator: " ")
            tone = model.installerNotice == nil ? .neutral : .warning
        }
        return ApplicationSummaryCard(
            title: "Kurulum dosyaları", symbol: "externaldrive.badge.plus", value: value, detail: detail, tone: tone,
            review: ("İncele", showInstallers),
            primary: model.installerFiles.isEmpty ? nil : ("Tümünü Kalıcı Sil…", trashAllInstallers),
            disabled: working || model.installerState == .loading)
    }
}

/// One summary card: a figure, a sentence, a review button and at most one primary action.
struct ApplicationSummaryCard: View {
    let title: LocalizedStringKey
    let symbol: String
    /// nil while the figure is still being worked out.
    let value: String?
    let detail: String
    var tone: PocketTone = .neutral
    let review: (LocalizedStringKey, () -> Void)
    var primary: (LocalizedStringKey, () -> Void)?
    var disabled = false

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            HStack(alignment: .firstTextBaseline) {
                Label(title, systemImage: symbol).font(.headline)
                Spacer(minLength: 0)
            }
            Group {
                if let value {
                    Text(value).font(.system(.title, design: .rounded).weight(.semibold)).monospacedDigit()
                        .foregroundStyle(tone == .neutral ? Color.primary : tone.readableTextColor)
                } else {
                    ProgressView().controlSize(.small).frame(height: 34, alignment: .leading)
                        .accessibilityLabel("Hesaplanıyor")
                }
            }
            Text(detail).font(.callout).foregroundStyle(.secondary)
                .lineLimit(3, reservesSpace: true)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: PocketSpacing.s) {
                Spacer(minLength: 0)
                Button(review.0, action: review.1)
                if let primary {
                    Button(primary.0, action: primary.1).buttonStyle(.pocketPrimary).disabled(disabled)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
        // The children (title, figure, sentence, buttons) are read in order; a label here would hide the figure.
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Uninstaller

struct ApplicationUninstaller: View {
    @Bindable var model: ApplicationWorkspaceModel
    let working: Bool
    var searchFocused: FocusState<Bool>.Binding
    let review: (InstalledApplication) -> Void
    let confirmRemoval: () -> Void

    var body: some View {
        let query = model.catalogQuery
        let rows = query.rows(model.filter, search: model.search, sort: model.sort)
        HStack(spacing: 0) {
            filters(query)
                .frame(width: 210)
            Divider()
            VStack(spacing: 0) {
                toolbar
                Divider()
                list(rows, query: query)
                Divider()
                footer(query)
            }
        }
    }

    private func filters(_ query: ApplicationCatalogQuery) -> some View {
        List(selection: Binding(get: { model.filter }, set: { if let value = $0 { model.filter = value } })) {
            Section {
                filterRow("Tümü", symbol: "square.grid.2x2", .all, query)
                filterRow("Kullanılmayan", symbol: "moon.zzz", .unused, query)
                    .help("90 günden uzun süredir açılmamış uygulamalar")
                filterRow("Şüpheli", symbol: "exclamationmark.shield", .suspicious, query)
                    .help("İmzası olmayan veya imzası doğrulanamayan uygulamalar")
                filterRow("Seçili", symbol: "checkmark.circle", .selected, query)
            }
            Section("Mağazalar") {
                ForEach(ApplicationStore.allCases) { store in
                    filterRow(LocalizedStringKey(store.localizedTitle), symbol: store == .appStore ? "bag" : "shippingbox", .store(store), query)
                }
            }
            let vendors = query.vendors
            if !vendors.isEmpty {
                Section("Geliştiriciler") {
                    ForEach(vendors, id: \.key) { vendor in
                        filterRow(LocalizedStringKey(ApplicationVendor.displayName(for: vendor.key)), symbol: "building.2", .vendor(vendor.key), query)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .accessibilityLabel("Filtreler")
    }

    private func filterRow(_ title: LocalizedStringKey, symbol: String, _ filter: ApplicationFilter, _ query: ApplicationCatalogQuery) -> some View {
        Label(title, systemImage: symbol).badge(query.count(filter)).tag(filter)
    }

    private var toolbar: some View {
        HStack(spacing: PocketSpacing.m) {
            PocketSearchField("Uygulama veya bundle kimliği ara…", text: $model.search, focus: searchFocused)
                .frame(maxWidth: 320)
                .accessibilityLabel("Uygulama ara")
            Spacer(minLength: PocketSpacing.s)
            if model.measuring {
                ProgressView().controlSize(.small).help("Boyutlar hesaplanıyor")
                    .accessibilityLabel("Boyutlar hesaplanıyor")
            }
            Picker("Sırala", selection: $model.sort) {
                ForEach(ApplicationSort.allCases) { Text($0.localizedTitle).tag($0) }
            }
            .pocketMenuPicker()
            .fixedSize()
        }
        .padding(.horizontal, PocketSpacing.l)
        .padding(.vertical, PocketSpacing.m)
    }

    @ViewBuilder
    private func list(_ rows: [InstalledApplication], query: ApplicationCatalogQuery) -> some View {
        if rows.isEmpty {
            Group {
                if model.busy && !model.loaded {
                    ProgressView("Uygulamalar taranıyor…")
                } else if !model.search.isEmpty {
                    ContentUnavailableView.search(text: model.search)
                } else if model.loaded, model.filter == .selected {
                    ContentUnavailableView("Seçili uygulama yok", systemImage: "checkmark.circle",
                                           description: Text("Kaldırmak istediğin uygulamaların kutularını işaretle; burada toplanırlar."))
                } else if model.loaded {
                    ContentUnavailableView("Bu filtrede uygulama yok", systemImage: "app.dashed",
                                           description: Text("Başka bir filtre seç veya Klasör Ekle… ile başka bir konum ekle."))
                } else {
                    ContentUnavailableView("Uygulama listesi okunamadı", systemImage: "exclamationmark.triangle",
                                           description: Text("Yenile ile yeniden dene."))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(rows) { application in
                ApplicationChecklistRow(application: application, footprint: query.footprints[application.id],
                                        isChecked: model.checked.contains(application.id), measuring: model.measuring,
                                        disabled: working,
                                        toggle: { model.toggleChecked(application) },
                                        review: { review(application) })
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
        }
    }

    private func footer(_ query: ApplicationCatalogQuery) -> some View {
        let count = model.checked.count
        let bytes = query.bytes(of: model.checked).formatted(.byteCount(style: .file, spellsOutZero: false))
        return HStack(spacing: PocketSpacing.m) {
            Button("Görünenleri Seç") { model.toggleAllVisible() }
                .disabled(working)
                .help("Listedeki tüm kaldırılabilir uygulamaları seç veya seçimi kaldır")
            Spacer(minLength: PocketSpacing.s)
            Group {
                if count == 0 { Text("Uygulama seçilmedi") } else { Text("\(count) uygulama seçili · \(bytes)") }
            }
            .font(.callout.weight(.medium)).monospacedDigit()
            Spacer(minLength: PocketSpacing.s)
            // Destructive, so never the prominent primary (HIG, Buttons): the role draws it red.
            Button("Kaldır…", role: .destructive, action: confirmRemoval)
                .buttonStyle(.pocketSecondary)
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(count == 0 || working)
                .help("Seçili uygulamaları ve ilişkili dosyalarını kalıcı olarak sil (⌘⌫)")
        }
        .padding(.horizontal, PocketSpacing.l)
        .padding(.vertical, PocketSpacing.m)
    }
}

private struct ApplicationChecklistRow: View {
    let application: InstalledApplication
    let footprint: ApplicationFootprint?
    let isChecked: Bool
    let measuring: Bool
    let disabled: Bool
    let toggle: () -> Void
    let review: () -> Void

    var body: some View {
        HStack(spacing: PocketSpacing.m) {
            Toggle(isOn: Binding(get: { isChecked }, set: { _ in toggle() })) { Text(application.name) }
                .toggleStyle(.checkbox)
                .labelsHidden()
                .accessibilityLabel(Text(application.name))
                .disabled(application.protected || disabled)
                .help(application.protectionReason?.localizedDescription ?? String(localized: "Kaldırmak için seç"))
            PocketAppIcon(url: application.url, size: 30)
            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                HStack(spacing: PocketSpacing.xs) {
                    Text(application.name).font(.body.weight(.medium)).lineLimit(1)
                    if application.protected {
                        Image(systemName: "lock.fill").font(.caption).foregroundStyle(.secondary)
                            .accessibilityLabel("Korunuyor")
                    }
                    if let signature = footprint?.signature, signature != .valid {
                        Image(systemName: "exclamationmark.shield.fill").font(.caption).foregroundStyle(PocketTone.warning.color)
                            .help(signature == .unsigned ? "İmzasız uygulama" : "İmzası doğrulanamadı")
                            .accessibilityLabel(signature == .unsigned ? "İmzasız uygulama" : "İmzası doğrulanamadı")
                    }
                }
                Text(application.version).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: PocketSpacing.s)
            Text(lastUsed).font(.callout).foregroundStyle(.secondary).monospacedDigit()
                .frame(width: 110, alignment: .trailing)
                .help("Son kullanım")
            Group {
                if let bytes = footprint?.bytes {
                    Text(bytes.formatted(.byteCount(style: .file, spellsOutZero: false)))
                } else if measuring {
                    ProgressView().controlSize(.mini).accessibilityLabel("Boyut hesaplanıyor")
                } else {
                    Text(verbatim: "—")
                }
            }
            .font(.callout).monospacedDigit()
            .frame(width: 80, alignment: .trailing)
            Button(action: review) { Image(systemName: "chevron.right") }
                .buttonStyle(.borderless)
                .disabled(application.protected || disabled)
                .help("Kaldırma planını incele: öğeleri tek tek seç")
                .accessibilityLabel(Text("\(application.name) kaldırma planı"))
        }
        .padding(.vertical, PocketSpacing.xs)
        .contentShape(Rectangle())
        .onTapGesture(count: 1) { if !application.protected && !disabled { toggle() } }
        .contextMenu {
            Button("Uygulamayı Aç") { NSWorkspace.shared.open(application.url) }
            Button("Finder’da Göster") { NSWorkspace.shared.activateFileViewerSelecting([application.url]) }
        }
        // The checkbox carries the app's name and checked state for VoiceOver; the row keeps its controls reachable.
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Kaldırma planını incele", review)
    }

    private var lastUsed: String {
        guard let date = footprint?.lastUsed else { return footprint == nil ? "" : String(localized: "Bilinmiyor") }
        return date.formatted(date: .abbreviated, time: .omitted)
    }
}

// MARK: - Installer files

struct InstallerFilesSheet: View {
    @Bindable var model: ApplicationWorkspaceModel
    @Environment(\.dismiss) private var dismiss
    @State private var selection = Set<String>()
    @State private var confirm = false
    @State private var pending = false

    private var selectedBytes: Int64 { model.installerFiles.filter { selection.contains($0.id) }.reduce(0) { $0 + $1.bytes } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: PocketSpacing.xs) {
                Text("Kurulum dosyaları").font(.title2.weight(.semibold))
                Text("İndirilenler ve Masaüstü’ndeki disk görüntüleri ve paketler. Uygulama kurulduysa bunlara genellikle ihtiyaç kalmaz.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            .padding(PocketSpacing.xl)
            if let notice = model.installerNotice {
                PocketMessage(notice, tone: .warning).padding([.horizontal, .bottom], PocketSpacing.xl)
            }
            Divider()
            content.frame(maxWidth: .infinity, minHeight: 280, maxHeight: .infinity)
            Divider()
            HStack(spacing: PocketSpacing.m) {
                Text(selection.isEmpty ? String(localized: "Dosya seçilmedi")
                     : String(localized: "\(selection.count) dosya seçili · \(selectedBytes.formatted(.byteCount(style: .file, spellsOutZero: false)))"))
                    .font(.callout.weight(.medium)).monospacedDigit()
                Spacer()
                Button("Kapat") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Kalıcı Olarak Sil…", role: .destructive) {
                    if PocketConfirmation.deleteInstallers.isSkipped { deleteSelected() } else { confirm = true }
                }
                    .buttonStyle(.pocketSecondary)
                    .disabled(selection.isEmpty || pending || model.busy)
            }
            .padding(PocketSpacing.l)
        }
        .frame(width: 620, height: 480)
        .onAppear { selection = Set(model.installerFiles.map(\.id)) }
        .pocketConfirmation(Text("Seçili dosyalar kalıcı olarak silinsin mi?"), isPresented: $confirm, skip: .deleteInstallers) {
            Button("Vazgeç", role: .cancel) {}
            Button("Kalıcı Olarak Sil", role: .destructive, action: deleteSelected)
        } message: {
            Text(model.installerNames(selection) + "\n" + String(localized: "Kalıcı silme geri alınamaz."))
        }
    }

    private func deleteSelected() {
        guard !pending else { return }
        pending = true
        let ids = selection
        Task {
            await model.deleteInstallers(ids)
            selection.subtract(ids)
            pending = false
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.installerState {
        case .idle, .loading:
            ProgressView("Taranıyor…").frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let message):
            ContentUnavailableView {
                Label("Klasörler okunamadı", systemImage: "exclamationmark.triangle")
            } description: { Text(message) } actions: {
                Button("Yeniden Dene") { model.scanInstallers() }
            }
        case .loaded where model.installerFiles.isEmpty:
            if model.installerNotice == nil {
                ContentUnavailableView("Kurulum dosyası yok", systemImage: "checkmark.circle",
                                       description: Text("İndirilenler ve Masaüstü’nde disk görüntüsü veya paket bulunamadı."))
            } else {
                ContentUnavailableView("Listelenecek dosya yok", systemImage: "questionmark.folder",
                                       description: Text("Okunabilen yerlerde listelenecek disk görüntüsü veya paket bulunamadı."))
            }
        case .loaded:
            List(model.installerFiles) { file in
                HStack(spacing: PocketSpacing.m) {
                    Toggle(isOn: Binding(get: { selection.contains(file.id) },
                                         set: { if $0 { selection.insert(file.id) } else { selection.remove(file.id) } })) { Text(file.name) }
                        .toggleStyle(.checkbox).labelsHidden()
                    Image(nsImage: PocketIconCache.typeIcon(for: file.request.url, isDirectory: false)).resizable().frame(width: 24, height: 24)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                        Text(file.name).lineLimit(1).truncationMode(.middle)
                        Text(file.request.url.deletingLastPathComponent().lastPathComponent).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(file.modified.formatted(date: .abbreviated, time: .omitted)).font(.callout).foregroundStyle(.secondary)
                    Text(file.bytes.formatted(.byteCount(style: .file, spellsOutZero: false))).font(.callout).monospacedDigit()
                        .frame(width: 80, alignment: .trailing)
                }
                .accessibilityElement(children: .combine)
                .contextMenu {
                    Button("Finder’da Göster") { NSWorkspace.shared.activateFileViewerSelecting([file.request.url]) }
                }
            }
            .listStyle(.inset)
        }
    }
}
