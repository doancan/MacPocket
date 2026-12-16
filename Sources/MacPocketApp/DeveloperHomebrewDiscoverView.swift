import AppKit
import MacPocketCore
import SwiftUI

/// Geliştirici › Homebrew › Keşfet: finds formulae and casks with `brew search`, shows what `brew info` says about
/// the one chosen, and installs it by its exact name and kind.
struct HomebrewDiscoverSection: View {
    @Bindable var model: HomebrewModel
    @FocusState private var searchFocused: Bool

    /// Typing settles for this long before brew is asked; Return asks at once.
    private static let typingPause: Duration = .milliseconds(350)

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            HStack(spacing: PocketSpacing.m) {
                PocketSearchField("Formül ya da cask ara…", text: $model.discoverQuery, focus: $searchFocused)
                    .frame(maxWidth: 320)
                    .onSubmit { Task { await model.search(model.discoverQuery) } }
                    .accessibilityLabel("Homebrew’da ara")
                if case .searching = model.searchState {
                    ProgressView().controlSize(.small).accessibilityLabel("Aranıyor")
                }
                Spacer(minLength: 0)
            }
            HStack(alignment: .top, spacing: PocketSpacing.m) {
                results
                    .frame(minWidth: 240, idealWidth: 300, maxWidth: 360, maxHeight: .infinity, alignment: .top)
                HomebrewLookupPane(model: model)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
        .task(id: model.discoverQuery) {
            try? await Task.sleep(for: Self.typingPause)
            guard !Task.isCancelled else { return }
            await model.search(model.discoverQuery)
        }
        .onAppear { if model.discoverQuery.isEmpty { searchFocused = true } }
    }

    @ViewBuilder private var results: some View {
        switch model.searchState {
        case .idle:
            PocketEmptyState(title: "Paket ara", systemImage: "magnifyingglass",
                             detail: "Adın bir kısmını yaz; Homebrew’un paket listesinde arar. Liste son brew update’ten gelir.")
                .pocketCard()
        case .invalid:
            PocketMessage("Yalnız harf, rakam ve + _ . @ / - kullan; ad boşluk ya da tire ile başlayamaz.", tone: .warning)
        case .searching(let query):
            PocketProgressRow(message: String(localized: "“\(query)” aranıyor…"))
        case .failed(let message):
            VStack(alignment: .leading, spacing: PocketSpacing.s) {
                PocketMessage(message, tone: .warning)
                Button("Yeniden Dene") { Task { await model.search(model.discoverQuery) } }
            }
        case .results(let found) where found.isEmpty:
            PocketEmptyState(title: "Sonuç yok", systemImage: "questionmark.circle",
                             detail: "Başka bir ad dene. Yeni eklenen paketler için önce Genel Bakış’tan Homebrew’u güncelle.")
                .pocketCard()
        case .results(let found):
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    group("Formüller", found.formulae)
                    group("Cask’ler", found.casks)
                    if found.truncated {
                        Text("Her türden ilk \(HomebrewSearchResults.limit) sonuç gösteriliyor; aramayı daralt.")
                            .font(.caption).foregroundStyle(.secondary)
                            .padding(PocketSpacing.m)
                    }
                }
            }
            .pocketCard(padding: 0)
        }
    }

    @ViewBuilder private func group(_ title: LocalizedStringKey, _ items: [HomebrewSearchResult]) -> some View {
        if !items.isEmpty {
            Section {
                ForEach(items) { item in
                    HomebrewSearchRow(item: item, installed: model.isInstalled(item.id), selected: model.lookup?.id == item.id) {
                        model.showDetails(item.id)
                    }
                }
            } header: {
                HStack {
                    Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Text(verbatim: "\(items.count)").font(.caption).foregroundStyle(.tertiary).monospacedDigit()
                    Spacer()
                }
                .padding(.horizontal, PocketSpacing.m)
                .padding(.vertical, PocketSpacing.xs)
                .background(.bar)
                .accessibilityAddTraits(.isHeader)
            }
        }
    }
}

private struct HomebrewSearchRow: View {
    let item: HomebrewSearchResult
    let installed: Bool
    let selected: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            HStack(spacing: PocketSpacing.s) {
                HomebrewKindIcon(kind: item.kind)
                Text(verbatim: item.name).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: PocketSpacing.s)
                if installed { PocketStatusBadge(text: "Kurulu", systemImage: "checkmark", tone: .success) }
            }
            .padding(.horizontal, PocketSpacing.m)
            .padding(.vertical, PocketSpacing.s)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .background(selected ? Color.accentColor.opacity(0.14) : .clear)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(item.kind == .formula ? "\(item.name), formül" : "\(item.name), cask"))
        .accessibilityValue(installed ? Text("Kurulu") : Text(verbatim: ""))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// What `brew info` says about the chosen result, and Install.
private struct HomebrewLookupPane: View {
    let model: HomebrewModel

    var body: some View {
        switch model.lookup {
        case nil:
            PocketEmptyState(title: "Bir paket seç", systemImage: "shippingbox",
                             detail: "Açıklaması, sürümü, bağımlılıkları ve notları burada görünür; kurmadan önce oku.")
                .pocketCard()
        case .loading(let id)?:
            PocketProgressRow(message: String(localized: "\(id.name) okunuyor…"))
        case .failed(let id, let message)?:
            VStack(alignment: .leading, spacing: PocketSpacing.s) {
                PocketMessage(message, tone: .warning)
                Button("Yeniden Dene") { model.showDetails(id) }
            }
        case .loaded(let package)?:
            ScrollView {
                details(package)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .pocketCard()
            }
        }
    }

    private func details(_ package: HomebrewPackage) -> some View {
        let installed = model.isInstalled(package.id)
        return VStack(alignment: .leading, spacing: PocketSpacing.m) {
            HStack(alignment: .firstTextBaseline, spacing: PocketSpacing.s) {
                VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                    Text(verbatim: package.title).font(.title3.weight(.semibold)).textSelection(.enabled)
                    if package.title != package.name {
                        Text(verbatim: package.name).font(.callout.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
                Spacer(minLength: PocketSpacing.s)
                PocketStatusBadge(text: package.kind == .formula ? "Formül" : "Cask", tone: .neutral)
            }
            if let summary = package.summary {
                Text(verbatim: summary).font(.body).fixedSize(horizontal: false, vertical: true)
            }
            actions(package, installed: installed)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: PocketSpacing.m, verticalSpacing: PocketSpacing.xs) {
                row("Sürüm", package.latestVersion == HomebrewParsers.unversioned ? String(localized: "latest (her kurulumda güncel olanı indirir)")
                    : package.latestVersion)
                if installed { row("Kurulu sürüm", package.installedVersion) }
                if let tap = package.tap { row("Depo", tap) }
                if !package.appNames.isEmpty { row("Uygulama", package.appNames.joined(separator: ", ")) }
                if package.autoUpdates { row("Güncelleme", String(localized: "Kendini güncelliyor; Homebrew de güncelleyebilir")) }
            }
            .font(.callout)
            if let homepage = package.homepage {
                Link(destination: homepage) { Label(homepage.absoluteString, systemImage: "safari") }
                    .buttonStyle(.link)
                    .font(.callout)
            }
            if package.deprecated || package.disabled {
                PocketMessage(package.disabled ? "Homebrew bu paketi devre dışı bıraktı; kurulamaz." : "Homebrew bu paketi artık desteklemiyor; yerine başka bir paket kurmayı düşün.",
                              tone: .warning)
            }
            if !package.dependencies.isEmpty {
                VStack(alignment: .leading, spacing: PocketSpacing.xs) {
                    Text(installed ? "Bağımlılıklar" : "Kurulunca gelecek bağımlılıklar").font(.callout.weight(.semibold))
                    Text(verbatim: package.dependencies.joined(separator: ", ")).font(.callout.monospaced()).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let caveats = package.caveats {
                VStack(alignment: .leading, spacing: PocketSpacing.xs) {
                    Text("Notlar").font(.callout.weight(.semibold))
                    Text(verbatim: caveats).font(.caption.monospaced()).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    @ViewBuilder private func actions(_ package: HomebrewPackage, installed: Bool) -> some View {
        HStack(spacing: PocketSpacing.s) {
            if installed {
                PocketStatusBadge(text: "Kurulu", systemImage: "checkmark", tone: .success)
                Button("Kurulu’da Göster") {
                    model.kind = package.kind
                    model.requestFilter = .all
                    model.installedSearch = package.name
                    model.section = .installed
                }
            } else {
                Button {
                    model.install(package.id)
                } label: {
                    Label("Kur", systemImage: "arrow.down.circle")
                }
                .buttonStyle(.pocketPrimary)
                .disabled(model.changesBlocked || package.disabled)
                .help(Text(verbatim: "brew install \(package.kind == .formula ? "--formula" : "--cask") \(package.name)"))
                .accessibilityLabel(Text("\(package.name) kur"))
            }
            Spacer(minLength: 0)
        }
    }

    private func row(_ title: LocalizedStringKey, _ value: String) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary)
            Text(verbatim: value).font(.callout.monospaced()).textSelection(.enabled)
        }
    }
}
