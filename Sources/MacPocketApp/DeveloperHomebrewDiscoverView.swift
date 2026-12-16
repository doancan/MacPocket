import AppKit
import MacPocketCore
import SwiftUI

/// Geliştirici › Homebrew › Keşfet: finds formulae and casks with `brew search` in a table, shows what `brew info`
/// says about the selected one in the inspector, and installs it by its exact name and kind.
struct HomebrewDiscoverSection: View {
    @Bindable var model: HomebrewModel
    @State private var searchPresented = false

    /// Typing settles for this long before brew is asked; Return asks at once.
    private static let typingPause: Duration = .milliseconds(350)

    var body: some View {
        results
            .searchable(text: $model.discoverQuery, isPresented: $searchPresented, placement: .toolbar, prompt: Text("Formül ya da cask ara"))
            .onSubmit(of: .search) { Task { await model.search(model.discoverQuery) } }
            .toolbar {
                if case .searching = model.searchState {
                    ToolbarItem { ProgressView().controlSize(.small).accessibilityLabel("Aranıyor") }
                }
            }
            .inspector(isPresented: Binding(get: { model.lookup != nil }, set: { if !$0 { model.closeDetails() } })) {
                HomebrewLookupPane(model: model)
            }
            .task(id: model.discoverQuery) {
                try? await Task.sleep(for: Self.typingPause)
                guard !Task.isCancelled else { return }
                await model.search(model.discoverQuery)
            }
            .onAppear { if model.discoverQuery.isEmpty { searchPresented = true } }
            .onReceive(NotificationCenter.default.publisher(for: .pocketFind)) { _ in searchPresented = true }
    }

    @ViewBuilder private var results: some View {
        switch model.searchState {
        case .idle:
            ContentUnavailableView("Paket ara", systemImage: "magnifyingglass",
                                   description: Text("Adın bir kısmını yaz; Homebrew’un paket listesinde arar. Liste son brew update’ten gelir."))
        case .invalid:
            ContentUnavailableView("Bu bir paket adı olamaz", systemImage: "character.cursor.ibeam",
                                   description: Text("Yalnız harf, rakam ve + _ . @ / - kullan; ad boşluk ya da tire ile başlayamaz."))
        case .searching(let query):
            ProgressView(String(localized: "“\(query)” aranıyor…")).frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let message):
            ContentUnavailableView {
                Label("Arama yapılamadı", systemImage: "exclamationmark.triangle")
            } description: {
                Text(verbatim: message)
            } actions: {
                Button("Yeniden Dene") { Task { await model.search(model.discoverQuery) } }
            }
        case .results(let found) where found.isEmpty:
            ContentUnavailableView("Sonuç yok", systemImage: "questionmark.circle",
                                   description: Text("Başka bir ad dene. Yeni eklenen paketler için önce Genel Bakış’tan Homebrew’u güncelle."))
        case .results(let found):
            HomebrewSearchTable(model: model, rows: found.formulae + found.casks)
            if found.truncated {
                Text("Her türden ilk \(HomebrewSearchResults.limit) sonuç gösteriliyor; aramayı daralt.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct HomebrewSearchTable: View {
    let model: HomebrewModel
    let rows: [HomebrewSearchResult]

    var body: some View {
        Table(rows, selection: Binding(get: { model.lookup?.id }, set: { id in
            if let id { model.showDetails(id) } else { model.closeDetails() }
        })) {
            TableColumn("Ad") { row in
                Label {
                    Text(verbatim: row.name)
                } icon: {
                    Image(systemName: row.kind == .formula ? "shippingbox" : "macwindow")
                }
                .accessibilityLabel(row.kind == .formula ? Text("\(row.name), formül") : Text("\(row.name), cask"))
            }
            TableColumn("Tür") { row in
                Text(row.kind == .formula ? "Formül" : "Cask")
            }
            TableColumn("Durum") { row in
                if model.isInstalled(row.id) { Text("Kurulu") }
            }
        }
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
                    Text(package.kind == .formula ? "Formül" : "Cask")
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
                Button("Kurulu’da Göster") {
                    model.kind = package.kind
                    model.requestFilter = .all
                    model.installedSearch = package.name
                    model.section = .installed
                }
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
