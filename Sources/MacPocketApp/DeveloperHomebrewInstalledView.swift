import MacPocketCore
import MacPocketHomebrew
import MacPocketUI
import SwiftUI

/// Geliştirici › Homebrew › Kurulu: the installed formulae or casks in a table, the selected one's details in the
/// inspector, and its actions in the context menu and the inspector.
struct HomebrewInstalledSection: View {
    @Bindable var model: HomebrewModel
    @State private var selection: HomebrewPackageID?
    @FocusState private var searchFocused: Bool

    var body: some View {
        let visible = model.visiblePackages
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            controls
            if case .checking(let package) = model.removal {
                ProgressView(String(localized: "\(package.name) için bağımlı paketler denetleniyor…")).controlSize(.small)
            }
            if visible.isEmpty, model.inventory?.packages.contains(where: { $0.kind == model.kind }) == false {
                // Nothing of this kind is installed: no search or filter would bring anything back.
                ContentUnavailableView(model.kind == .formula ? "Kurulu formül yok" : "Kurulu cask yok", systemImage: "shippingbox",
                                       description: Text("Homebrew ile bir şey kurulunca burada listelenir."))
            } else if visible.isEmpty {
                ContentUnavailableView("Eşleşen paket yok", systemImage: "line.3.horizontal.decrease.circle",
                                       description: Text("Aramayı ya da filtreyi değiştir."))
            } else {
                table(visible)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .pocketFind)) { _ in searchFocused = true }
        .inspector(isPresented: Binding(get: { selectedPackage != nil }, set: { if !$0 { selection = nil } })) {
            if let package = selectedPackage {
                HomebrewPackageInspector(package: package, model: model) { selection = nil }
            }
        }
        .onChange(of: model.kind) { selection = nil }
        .alert(confirmTitle, isPresented: confirmPresented, presenting: confirmPackage) { package in
            Button("Kaldır", role: .destructive) { model.confirmUninstall(package) }
            Button("Vazgeç", role: .cancel) { model.removal = nil }
        } message: { _ in
            Text("Paket ve dosyaları Homebrew ile kaldırılır. Geri getirmek için yeniden kurman gerekir; ayarların ve verilerin kalır.")
        }
        .alert(blockedTitle, isPresented: blockedPresented, presenting: blockedDependents) { _ in
            Button("Tamam", role: .cancel) { model.removal = nil }
        } message: { dependents in
            Text("Kurulu şu paketler buna bağlı: \(dependents.formatted(.list(type: .and))). Kaldırılırsa onlar çalışmaz; önce onları kaldır.")
        }
    }

    private var selectedPackage: HomebrewPackage? {
        selection.flatMap { id in model.inventory?.packages.first { $0.id == id } }
    }

    private func table(_ packages: [HomebrewPackage]) -> some View {
        Table(packages, selection: $selection) {
            TableColumn("Ad") { package in
                Label(package.kind == .cask && package.title != package.name ? "\(package.title) (\(package.name))" : package.name,
                      systemImage: package.kind == .formula ? "shippingbox" : "macwindow")
            }
            TableColumn("Sürüm") { package in
                Text(verbatim: package.installedVersion).monospacedDigit()
            }
            TableColumn("Açıklama") { package in
                Text(verbatim: package.summary ?? "").foregroundStyle(.secondary)
            }
            TableColumn("Durum") { package in
                Text(verbatim: status(of: package)).foregroundStyle(.secondary)
            }
        }
        .contextMenu(forSelectionType: HomebrewPackageID.self) { ids in
            if let id = ids.first, let package = model.inventory?.packages.first(where: { $0.id == id }) {
                HomebrewPackageActions(package: package, model: model, showDetails: { selection = id })
            }
        }
    }

    /// The row's flags in words, so they read the same to everyone and to VoiceOver.
    private func status(of package: HomebrewPackage) -> String {
        var parts: [String] = []
        if model.inventory?.outdatedItem(for: package) != nil { parts.append(String(localized: "Güncelleme var")) }
        if model.autoUpdater.settings.contains(package.id) { parts.append(String(localized: "Otomatik")) }
        if package.pinned { parts.append(String(localized: "Sabit")) }
        if package.kind == .formula, package.isDependency { parts.append(String(localized: "Bağımlılık")) }
        if package.disabled { parts.append(String(localized: "Devre dışı")) } else if package.deprecated { parts.append(String(localized: "Eskimiş")) }
        return parts.joined(separator: ", ")
    }

    private var controls: some View {
        let inventory = model.inventory
        return HStack(spacing: PocketSpacing.m) {
            GlassTabBar(tabs: [GlassTab(id: HomebrewPackageKind.formula, text: Text("Formüller (\(inventory?.formulaCount ?? 0))")),
                               GlassTab(id: .cask, text: Text("Cask’ler (\(inventory?.caskCount ?? 0))"))],
                        selection: $model.kind, label: "Tür", tinted: false)
                .frame(maxWidth: 330)
            if model.kind == .formula {
                Picker("Göster", selection: $model.requestFilter) {
                    Text("Tümü").tag(HomebrewModel.RequestFilter.all)
                    Text("İstediklerin").tag(HomebrewModel.RequestFilter.requested)
                    Text("Bağımlılıklar").tag(HomebrewModel.RequestFilter.dependencies)
                    Text("Bağımsızlar").tag(HomebrewModel.RequestFilter.leaves)
                }
                .fixedSize()
                .help("İstediklerin: adıyla kurduğun formüller. Bağımlılıklar: başka bir paket için kurulanlar. Bağımsızlar: başka hiçbir formülün ihtiyaç duymadıkları (brew leaves).")
            }
            PocketSearchField("Paket ara", text: $model.installedSearch, focus: $searchFocused)
        }
    }

    private var confirmTitle: Text {
        Text("\(confirmPackage?.name ?? "") kaldırılsın mı?")
    }

    private var blockedTitle: Text {
        Text("\(model.removal?.package.name ?? "") kaldırılamaz")
    }

    private var confirmPackage: HomebrewPackage? {
        if case .confirm(let package) = model.removal { package } else { nil }
    }

    private var blockedDependents: [String]? {
        if case .blocked(_, let dependents) = model.removal { dependents } else { nil }
    }

    private var confirmPresented: Binding<Bool> {
        Binding(get: { if case .confirm = model.removal { true } else { false } },
                set: { if !$0, case .confirm = model.removal { model.removal = nil } })
    }

    private var blockedPresented: Binding<Bool> {
        Binding(get: { if case .blocked = model.removal { true } else { false } },
                set: { if !$0, case .blocked = model.removal { model.removal = nil } })
    }
}

/// What can be done with an installed package, for the context menu and the inspector's menu.
private struct HomebrewPackageActions: View {
    let package: HomebrewPackage
    let model: HomebrewModel
    var showDetails: (() -> Void)?

    var body: some View {
        let disabled = model.changesBlocked
        if let showDetails {
            Button("Ayrıntılar", systemImage: "info.circle", action: showDetails)
        }
        if package.homepage != nil {
            Button("Ana Sayfayı Aç", systemImage: "safari") { model.openHomepage(package) }
        }
        Divider()
        if package.pinned {
            Button("Sabitlemeyi Kaldır", systemImage: "pin.slash") { model.perform(.unpin(package.id)) }.disabled(disabled)
        } else {
            Button("Sabitle", systemImage: "pin") { model.perform(.pin(package.id)) }.disabled(disabled)
        }
        Toggle(isOn: Binding(get: { model.autoUpdater.settings.contains(package.id) }, set: { model.autoUpdater.setChosen(package.id, $0) })) {
            Label("Otomatik Güncelle", systemImage: "arrow.triangle.2.circlepath")
        }
        Divider()
        Button("Kaldır…", systemImage: "trash", role: .destructive) { Task { await model.requestUninstall(package) } }
            .disabled(disabled)
    }
}

/// What `brew info` says about one installed package, from the list already read; nothing runs to show it.
private struct HomebrewPackageInspector: View {
    let package: HomebrewPackage
    let model: HomebrewModel
    let close: () -> Void

    var body: some View {
        let dependents = model.inventory?.dependents(of: package.name) ?? []
        Form {
            Section {
                LabeledContent {
                    Menu("İşlemler") { HomebrewPackageActions(package: package, model: model) }
                        .fixedSize()
                        .accessibilityLabel(Text("\(package.name) işlemleri"))
                    Button("Kapat", action: close)
                        .keyboardShortcut(.cancelAction)
                        .help("Ayrıntıları kapat")
                } label: {
                    Text(verbatim: package.title).font(.headline)
                    if package.title != package.name { Text(verbatim: package.name) }
                }
                if let summary = package.summary { Text(verbatim: summary) }
                if package.deprecated || package.disabled {
                    Label("Homebrew bu paketi artık desteklemiyor; yerine başka bir paket kurmayı düşün.", systemImage: "exclamationmark.triangle")
                }
            }
            Section {
                LabeledContent("Kurulu sürüm", value: package.installedVersion)
                LabeledContent("Son sürüm", value: package.latestVersion)
                if let date = package.installedAt {
                    LabeledContent("Kuruldu", value: date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(pocketLocale)))
                }
                if package.kind == .formula {
                    LabeledContent("Kurulma nedeni", value: package.installedOnRequest ? String(localized: "Adıyla istendi") : String(localized: "Bağımlılık olarak"))
                }
                if let tap = package.tap { LabeledContent("Depo", value: tap) }
                if package.autoUpdates { LabeledContent("Güncelleme", value: String(localized: "Kendini güncelliyor")) }
                if let homepage = package.homepage {
                    LabeledContent("Ana sayfa") { Link(homepage.host() ?? homepage.absoluteString, destination: homepage).buttonStyle(.link) }
                }
            }
            if !package.dependencies.isEmpty {
                Section("Bağımlılıklar") {
                    Text(verbatim: package.dependencies.joined(separator: ", ")).font(.callout.monospaced()).textSelection(.enabled)
                }
            }
            if !dependents.isEmpty {
                Section("Buna bağlı olanlar") {
                    Text(verbatim: dependents.joined(separator: ", ")).font(.callout.monospaced()).textSelection(.enabled)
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
}
