import AppKit
import MacPocketCore
import MacPocketHomebrew
import MacPocketUI
import SwiftUI

/// Geliştirici › Homebrew › Keşfet: the most installed formulae and casks from Homebrew's public analytics, or what
/// `brew search` finds, in one table with each package's kind, install count, whether it is installed or has an
/// update, and the action that fits. The selected one's `brew info` is in the inspector.
struct HomebrewDiscoverSection: View {
    @Bindable var model: HomebrewModel
    @FocusState private var searchFocused: Bool

    /// Typing settles for this long before brew is asked; Return asks at once.
    private static let typingPause: Duration = .milliseconds(350)

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            controls
            if isSearching { searchResults } else { popular }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .inspector(isPresented: Binding(get: { model.lookup != nil }, set: { if !$0 { model.closeDetails() } })) {
            HomebrewLookupPane(model: model)
        }
        .task { await model.loadPopular() }
        .task(id: model.discoverQuery) {
            try? await Task.sleep(for: Self.typingPause)
            guard !Task.isCancelled else { return }
            await model.search(model.discoverQuery)
        }
        .onReceive(NotificationCenter.default.publisher(for: .pocketFind)) { _ in searchFocused = true }
    }

    private var isSearching: Bool { !model.discoverQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private var controls: some View {
        HStack(spacing: PocketSpacing.m) {
            GlassTabBar(tabs: [GlassTab(id: HomebrewKindFilter.all, title: "Tümü"), GlassTab(id: .formulae, title: "Formüller"),
                               GlassTab(id: .casks, title: "Cask’ler")], selection: $model.discoverKind,
                        label: "Paket türü", tinted: false)
                .frame(maxWidth: 330)
            Picker("Dönem", selection: Binding(get: { model.popularPeriod }, set: { period in Task { await model.choosePopularPeriod(period) } })) {
                ForEach(HomebrewAnalyticsPeriod.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
            .help("Kurulum sayılarının toplandığı dönem")
            .accessibilityLabel("Kurulum dönemi")
            PocketSearchField("Formül ya da cask ara", text: $model.discoverQuery, focus: $searchFocused)
                .onSubmit { Task { await model.search(model.discoverQuery) } }
        }
    }

    // MARK: Popular

    @ViewBuilder private var popular: some View {
        switch model.popularState {
        case .idle where model.popularLoader == nil:
            PocketEmptyState(title: "Paket ara", systemImage: "magnifyingglass",
                             detail: "Adın bir kısmını yaz; Homebrew’un paket listesinde arar.")
        case .idle, .loading:
            PocketProgressRow(message: "Popüler paketler okunuyor…")
        case .failed(let message):
            PocketEmptyState(title: "Popüler paketler okunamadı", systemImage: "wifi.exclamationmark", detail: "\(message)") {
                Button("Yeniden Dene") { Task { await model.loadPopular(force: true) } }
            }
        case .loaded(let fetchedAt, let stale):
            VStack(alignment: .leading, spacing: PocketSpacing.s) {
                PocketSectionHeader("Popüler", icon: "chart.bar.xaxis") {
                    Text("Son \(model.popularPeriod.days) günde en çok kurulanlar · formulae.brew.sh")
                }
                if stale {
                    retryMessage(String(localized: "formulae.brew.sh’e ulaşılamadı; \(fetchedAt.formatted(.relative(presentation: .named).locale(pocketLocale))) alınan liste gösteriliyor."))
                }
                ForEach(HomebrewPackageKind.allCases.filter { model.popularFailures[$0] != nil && model.discoverKind.includes($0) }, id: \.self) { kind in
                    retryMessage(kind == .formula ? String(localized: "Popüler formüller okunamadı: \(model.popularFailures[kind] ?? "")")
                                                 : String(localized: "Popüler cask’ler okunamadı: \(model.popularFailures[kind] ?? "")"))
                }
                let rows = model.discoverRows
                if rows.isEmpty {
                    PocketEmptyState(title: "Bu türde popüler paket yok", systemImage: "line.3.horizontal.decrease.circle",
                                     detail: "Türü Tümü yap ya da bir ad ara.")
                } else {
                    HomebrewDiscoverTable(model: model, rows: rows)
                }
            }
        }
    }

    /// A warning about the popular list with the button that downloads it again.
    private func retryMessage(_ text: String) -> some View {
        HStack(spacing: PocketSpacing.m) {
            PocketMessage(text, tone: .warning)
            Button("Yeniden Dene") { Task { await model.loadPopular(force: true) } }
        }
    }

    // MARK: Search

    @ViewBuilder private var searchResults: some View {
        switch model.searchState {
        case .idle, .searching:
            PocketProgressRow(message: "“\(model.discoverQuery.trimmingCharacters(in: .whitespacesAndNewlines))” aranıyor…")
        case .invalid:
            PocketEmptyState(title: "Bu bir paket adı olamaz", systemImage: "character.cursor.ibeam",
                             detail: "Yalnız harf, rakam ve + _ . @ / - kullan; ad boşluk ya da tire ile başlayamaz.")
        case .failed(let message):
            PocketEmptyState(title: "Arama yapılamadı", systemImage: "exclamationmark.triangle", detail: "\(message)") {
                Button("Yeniden Dene") { Task { await model.search(model.discoverQuery) } }
            }
        case .results(let found) where found.isEmpty:
            PocketEmptyState(title: "Sonuç yok", systemImage: "questionmark.circle",
                             detail: "Başka bir ad dene. Yeni eklenen paketler için önce Genel Bakış’tan Homebrew’u güncelle.")
        case .results(let found):
            let rows = model.discoverRows
            VStack(alignment: .leading, spacing: PocketSpacing.s) {
                PocketSectionHeader("“\(found.query)” için sonuçlar", icon: "magnifyingglass") {
                    Text("\(found.formulae.count) formül, \(found.casks.count) cask")
                }
                if rows.isEmpty {
                    PocketEmptyState(title: "Bu türde sonuç yok", systemImage: "line.3.horizontal.decrease.circle",
                                     detail: "Türü Tümü yap ya da başka bir ad dene.")
                } else {
                    HomebrewDiscoverTable(model: model, rows: rows)
                }
                if found.truncated {
                    Text("Her türden ilk \(HomebrewSearchResults.limit) sonuç gösteriliyor; aramayı daralt.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// Popular packages or search hits: name and description, kind, installs, state and the action that fits.
private struct HomebrewDiscoverTable: View {
    let model: HomebrewModel
    let rows: [HomebrewDiscoverRow]

    var body: some View {
        let blocked = model.changesBlocked
        Table(rows, selection: Binding(get: { model.lookup?.id }, set: { id in
            if let id { model.showDetails(id) } else { model.closeDetails() }
        })) {
            TableColumn("Ad") { row in
                HomebrewDiscoverName(row: row)
            }
            .width(min: 200)
            TableColumn("Tür") { row in
                HomebrewKindBadge(kind: row.kind)
            }
            .width(72)
            TableColumn(Text("Kurulum (\(model.popularPeriod.days) gün)")) { row in
                installs(row)
            }
            .width(min: 116, ideal: 140)
            .alignment(.trailing)
            TableColumn("Durum") { row in
                HomebrewStateBadge(state: row.state)
            }
            .width(136)
            TableColumn(Text(String(localized: "Homebrew.discover.action", defaultValue: "İşlem"))) { row in
                action(row, blocked: blocked)
            }
            .width(96)
        }
        .contextMenu(forSelectionType: HomebrewPackageID.self) { ids in
            if let id = ids.first, let row = rows.first(where: { $0.id == id }) {
                menu(row, blocked: blocked)
            }
        }
    }

    @ViewBuilder private func installs(_ row: HomebrewDiscoverRow) -> some View {
        if let installs = row.installs {
            Text(verbatim: installs.formatted(.number.locale(pocketLocale)))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .accessibilityLabel(Text("Son \(model.popularPeriod.days) günde \(installs) kurulum"))
        } else {
            Text(verbatim: "—").foregroundStyle(.tertiary).accessibilityLabel(Text("Kurulum sayısı yok"))
        }
    }

    @ViewBuilder private func action(_ row: HomebrewDiscoverRow, blocked: Bool) -> some View {
        switch row.state {
        case .notInstalled:
            Button("Kur") { model.install(row.id) }
                .disabled(blocked || row.disabled)
                .help(Text(verbatim: HomebrewDiscover.installCommand(row.id)))
                .accessibilityLabel(Text("\(row.name) kur"))
        case .updateAvailable(let item):
            Button("Güncelle") { model.perform(.upgrade(item.id)) }
                .disabled(blocked || item.pinned)
                .help(item.pinned ? String(localized: "Sabitlenmiş; güncellemek için önce sabitlemeyi kaldır.") : String(localized: "Bu paketi güncelle"))
                .accessibilityLabel(Text("\(row.name) güncelle"))
        case .installed:
            EmptyView()
        }
    }

    @ViewBuilder private func menu(_ row: HomebrewDiscoverRow, blocked: Bool) -> some View {
        Button("Ayrıntılar", systemImage: "info.circle") { model.showDetails(row.id) }
        switch row.state {
        case .notInstalled:
            Button("Kur", systemImage: "arrow.down.circle") { model.install(row.id) }.disabled(blocked || row.disabled)
        case .updateAvailable(let item):
            Button("Güncelle", systemImage: "arrow.up.circle") { model.perform(.upgrade(item.id)) }.disabled(blocked || item.pinned)
        case .installed:
            EmptyView()
        }
        if row.state != .notInstalled {
            Button("Kurulu’da Göster", systemImage: "shippingbox") { model.showInInstalled(row.id) }
        }
        Divider()
        Button("Kurulum Komutunu Kopyala", systemImage: "doc.on.doc") {
            model.copy(HomebrewDiscover.installCommand(row.id), confirmation: String(localized: "Komut kopyalandı."))
        }
        if let homepage = row.homepage {
            Button("Ana Sayfayı Aç", systemImage: "safari") { NSWorkspace.shared.open(homepage) }
        }
        if let page = HomebrewDiscover.webPage(row.id) {
            Button("formulae.brew.sh’te Aç", systemImage: "globe") { NSWorkspace.shared.open(page) }
        }
    }
}

/// A cask's display name with its token, or a formula's name, and the description under it.
private struct HomebrewDiscoverName: View {
    let row: HomebrewDiscoverRow

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
            HStack(alignment: .firstTextBaseline, spacing: PocketSpacing.s) {
                Text(verbatim: row.title).fontWeight(.medium)
                if row.title != row.name {
                    Text(verbatim: row.name).foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            Text(verbatim: row.summary ?? " ")
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .help(row.summary ?? "")
        }
        .padding(.vertical, PocketSpacing.xxs)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(row.kind == .formula ? Text("\(row.title), formül") : Text("\(row.title), cask"))
        .accessibilityValue(Text(verbatim: row.summary ?? ""))
    }
}

/// What `brew info` says about the selected result, and Install.
private struct HomebrewLookupPane: View {
    let model: HomebrewModel

    var body: some View {
        switch model.lookup {
        case nil:
            ContentUnavailableView("Bir paket seç", systemImage: "shippingbox",
                                   description: Text("Açıklaması, sürümü, bağımlılıkları ve notları burada görünür; kurmadan önce oku."))
        case .loading(let id)?:
            ProgressView(String(localized: "\(id.name) okunuyor…")).frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let id, let message)?:
            ContentUnavailableView {
                Label(id.name, systemImage: "exclamationmark.triangle")
            } description: {
                Text(verbatim: message)
            } actions: {
                Button("Yeniden Dene") { model.showDetails(id) }
                closeButton
            }
        case .loaded(let package)?:
            details(package)
        }
    }

    private var closeButton: some View {
        Button("Kapat") { model.closeDetails() }
            .keyboardShortcut(.cancelAction)
            .help("Ayrıntıları kapat")
    }

    private func details(_ package: HomebrewPackage) -> some View {
        let installed = model.isInstalled(package.id)
        return Form {
            Section {
                LabeledContent {
                    Text(verbatim: package.kind.singularName)
                } label: {
                    Text(verbatim: package.title).font(.headline)
                    if package.title != package.name { Text(verbatim: package.name) }
                }
                if let summary = package.summary { Text(verbatim: summary) }
                if package.deprecated || package.disabled {
                    Label(package.disabled ? "Homebrew bu paketi devre dışı bıraktı; kurulamaz."
                          : "Homebrew bu paketi artık desteklemiyor; yerine başka bir paket kurmayı düşün.",
                          systemImage: "exclamationmark.triangle")
                }
                actions(package, installed: installed)
            }
            Section {
                LabeledContent("Sürüm", value: package.latestVersion == HomebrewParsers.unversioned
                               ? String(localized: "latest (her kurulumda güncel olanı indirir)") : package.latestVersion)
                if installed { LabeledContent("Kurulu sürüm", value: package.installedVersion) }
                if let tap = package.tap { LabeledContent("Depo", value: tap) }
                if !package.appNames.isEmpty { LabeledContent("Uygulama", value: package.appNames.joined(separator: ", ")) }
                if package.autoUpdates { LabeledContent("Güncelleme", value: String(localized: "Kendini güncelliyor; Homebrew de güncelleyebilir")) }
                if let homepage = package.homepage {
                    LabeledContent("Ana sayfa") { Link(homepage.host() ?? homepage.absoluteString, destination: homepage).buttonStyle(.link) }
                }
            }
            if !package.dependencies.isEmpty {
                Section(installed ? "Bağımlılıklar" : "Kurulunca gelecek bağımlılıklar") {
                    Text(verbatim: package.dependencies.joined(separator: ", ")).font(.callout.monospaced()).textSelection(.enabled)
                }
            }
            if let caveats = package.caveats {
                Section("Notlar") {
                    Text(verbatim: caveats).font(.callout.monospaced()).textSelection(.enabled)
                }
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder private func actions(_ package: HomebrewPackage, installed: Bool) -> some View {
        if installed {
            LabeledContent("Kurulu") {
                closeButton
                Button("Kurulu’da Göster") { model.showInInstalled(package.id) }
            }
        } else {
            LabeledContent {
                closeButton
                Button("Kur") { model.install(package.id) }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.changesBlocked || package.disabled)
                    .accessibilityLabel(Text("\(package.name) kur"))
            } label: {
                Text("Kurulu değil")
            }
            .help(Text(verbatim: "brew install \(package.kind == .formula ? "--formula" : "--cask") \(package.name)"))
        }
    }
}

private extension HomebrewAnalyticsPeriod {
    var title: String {
        switch self {
        case .month: String(localized: "30 gün")
        case .quarter: String(localized: "90 gün")
        case .year: String(localized: "365 gün")
        }
    }
}
