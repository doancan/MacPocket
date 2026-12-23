import AppKit
import MacPocketCore
import MacPocketUI
import SwiftUI

/// Geliştirici › Homebrew heading button.
package struct DeveloperHomebrewActions: View {
    let model: HomebrewModel

    package init(model: HomebrewModel) {
        self.model = model
    }

    package var body: some View {
        HStack(spacing: PocketSpacing.s) {
            if model.refreshing, model.phase == .loaded {
                ProgressView().controlSize(.small).accessibilityLabel("Yenileniyor")
            }
            Button { Task { await model.load() } } label: { Label("Yenile", systemImage: "arrow.clockwise") }
                .disabled(model.refreshing)
                .keyboardShortcut("r", modifiers: .command)
        }
    }
}

/// Geliştirici › Homebrew: what is installed, what can be upgraded, the services and the maintenance commands.
/// One change runs at a time with its progress on screen; brew's output stays one click away.
package struct DeveloperHomebrewView: View {
    /// The rows Settings search finds, listed by the sections that show them.
    package static let searchItems = HomebrewAutoUpdateSections.searchItems + HomebrewSettingsSection.searchItems

    let model: HomebrewModel

    package init(model: HomebrewModel) {
        self.model = model
    }

    package var body: some View {
        content
            .task { await model.loadIfNeeded() }
            .onSettingsSearch(of: HomebrewAutoUpdateSections.searchItems) { _ in model.section = .updates }
            .onSettingsSearch(of: HomebrewSettingsSection.searchItems) { _ in model.section = .configuration }
            .task(id: model.notice) {
                guard let notice = model.notice, notice.tone == .success else { return }
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled, model.notice == notice else { return }
                model.notice = nil
            }
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .idle, .loading:
            // Pinned under the heading like the other tabs' first read, not floating in the middle of the page.
            PocketProgressRow(message: "Homebrew okunuyor…")
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        case .notInstalled:
            HomebrewInstallGuide(model: model)
        case .failed(let message):
            ContentUnavailableView {
                Label("Homebrew okunamadı", systemImage: "exclamationmark.triangle")
            } description: {
                Text(verbatim: message)
            } actions: {
                Button("Yeniden Dene") { Task { await model.load() } }
            }
        case .loaded:
            // The switcher stays where it is; what a change reports appears under it, above the section it belongs to.
            VStack(alignment: .leading, spacing: PocketSpacing.l) {
                HomebrewSectionPicker(model: model)
                if model.run != nil { HomebrewRunPanel(model: model, log: model.log) }
                if let notice = model.notice { HomebrewNoticeRow(notice: notice) { model.notice = nil } }
                switch model.section {
                case .overview: HomebrewOverview(model: model)
                case .discover: HomebrewDiscoverSection(model: model)
                case .updates: HomebrewUpdatesSection(model: model)
                case .installed: HomebrewInstalledSection(model: model)
                case .services: HomebrewServicesSection(model: model)
                case .configuration: HomebrewConfigurationSection(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

/// A short message about the last action, with a way to close it.
private struct HomebrewNoticeRow: View {
    let notice: HomebrewModel.Notice
    let dismiss: () -> Void

    var body: some View {
        PocketMessage(notice.text, tone: notice.tone).dismissible(dismiss)
    }
}

// MARK: - Not installed

/// Homebrew is installed with its own script in a terminal; MacPocket shows it and does not run it.
private struct HomebrewInstallGuide: View {
    let model: HomebrewModel

    var body: some View {
        ContentUnavailableView {
            Label("Homebrew kurulu değil", systemImage: "mug")
        } description: {
            Text("/opt/homebrew, /usr/local ve PATH’te brew bulunamadı. Homebrew kendi kurulum betiğiyle Terminal’de kurulur; MacPocket bu betiği çalıştırmaz.")
        } actions: {
            GroupBox {
                Text(verbatim: HomebrewLocator.installCommand)
                    .font(.callout.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Button("Komutu Kopyala", systemImage: "doc.on.doc") {
                    model.copy(HomebrewLocator.installCommand, confirmation: String(localized: "Komut kopyalandı. Terminal’e yapıştırıp çalıştır."))
                }
                .buttonStyle(.borderedProminent)
                Button("Yeniden Denetle") { Task { await model.load() } }
            }
            if let notice = model.notice { HomebrewNoticeRow(notice: notice) { model.notice = nil } }
        }
    }
}

// MARK: - Sections

/// The tab's own sections, as wide as the content under them: the app's tab bar, untinted so it reads as one level
/// below the page's tabs above.
private struct HomebrewSectionPicker: View {
    @Bindable var model: HomebrewModel

    var body: some View {
        let outdated = model.inventory?.outdated.count ?? 0
        GlassTabBar(tabs: [
            GlassTab(id: HomebrewModel.Section.overview, title: "Genel Bakış", symbol: "square.grid.2x2"),
            GlassTab(id: .discover, title: "Keşfet", symbol: "sparkle.magnifyingglass"),
            GlassTab(id: .updates, text: outdated > 0 ? Text("Güncellemeler (\(outdated))") : Text("Güncellemeler"), symbol: "arrow.up.circle"),
            GlassTab(id: .installed, title: "Kurulu", symbol: "shippingbox"),
            GlassTab(id: .services, title: "Servisler", symbol: "gearshape.2"),
            GlassTab(id: .configuration, title: "Yapılandırma", symbol: "slider.horizontal.3"),
        ], selection: $model.section, label: "Homebrew bölümü", tinted: false)
    }
}

// MARK: - Run

/// The change running now or the last one: what it is doing, how it ended in a sentence, and brew's own output
/// under Ayrıntılar.
private struct HomebrewRunPanel: View {
    let model: HomebrewModel
    let log: HomebrewLog
    @State private var showsDetails = false

    var body: some View {
        if let run = model.run {
            VStack(alignment: .leading, spacing: PocketSpacing.s) {
                HStack(alignment: .firstTextBaseline) {
                    status(run)
                    VStack(alignment: .leading) {
                        Text(verbatim: headline(run)).font(.headline)
                        if let sentence = sentence(run) {
                            Text(verbatim: sentence).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer()
                    actions(run)
                }
                DisclosureGroup("Ayrıntılar", isExpanded: $showsDetails) {
                    VStack(alignment: .leading) {
                        HStack {
                            Text(verbatim: run.command).font(.callout.monospaced()).foregroundStyle(.secondary)
                                .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                            Spacer()
                            Button("Komutu Kopyala") {
                                model.copy(run.command, confirmation: String(localized: "Komut kopyalandı."))
                            }
                        }
                        HomebrewLogView(log: log)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .pocketCard(padding: PocketSpacing.m, radius: PocketRadius.medium)
            .accessibilityElement(children: .contain)
            .onChange(of: run.id) { showsDetails = false }
            .onChange(of: run.state) { _, state in
                guard state != .running else { return }
                AccessibilityNotification.Announcement(headline(run, state: state)).post()
            }
        }
    }

    @ViewBuilder private func status(_ run: HomebrewModel.Run) -> some View {
        switch run.state {
        case .running: ProgressView().controlSize(.small).accessibilityHidden(true)
        default:
            let tone = tone(of: run.state)
            Image(systemName: tone.symbol).foregroundStyle(tone.color).accessibilityHidden(true)
        }
    }

    private func tone(of state: HomebrewModel.Run.State) -> PocketTone {
        switch state {
        case .running: .accent
        case .succeeded: .success
        case .cancelled: .neutral
        case .failed: .critical
        case .needsPassword, .locked: .warning
        }
    }

    private func headline(_ run: HomebrewModel.Run, state: HomebrewModel.Run.State? = nil) -> String {
        switch state ?? run.state {
        case .running: String(localized: "\(run.title)…")
        case .succeeded: String(localized: "Tamamlandı")
        case .cancelled: String(localized: "Durduruldu")
        case .failed: String(localized: "Tamamlanamadı")
        case .needsPassword: String(localized: "Yönetici parolası gerekiyor")
        case .locked: String(localized: "Homebrew başka bir işlemle meşgul")
        }
    }

    /// What happened, in words; brew's own lines stay under Ayrıntılar.
    private func sentence(_ run: HomebrewModel.Run) -> String? {
        switch run.state {
        case .running, .succeeded: nil
        case .cancelled: String(localized: "Yapılan adımlar yerinde kalır; listeler yeniden okundu.")
        case .failed(let message): message
        case .needsPassword:
            if case .service = run.operation {
                String(localized: "Sistem servisleri (root olarak çalışanlar) yalnız brew yönetici olarak çalıştırılınca değişir; MacPocket bunu yapmaz. Komut Ayrıntılar’da.")
            } else {
                String(localized: "Parola sorulamadı. Komut Ayrıntılar’da; Terminal’de çalıştırabilirsin.")
            }
        case .locked: String(localized: "Başka bir Homebrew işlemi sürüyor (bir Terminal penceresinde ya da başka bir uygulamada olabilir). O bitince yeniden dene.")
        }
    }

    @ViewBuilder private func actions(_ run: HomebrewModel.Run) -> some View {
        switch run.state {
        case .running:
            // No Escape shortcut: a stray key press must not stop a half-hour upgrade.
            Button("Durdur", role: .cancel) { model.cancelRun() }
                .help("brew’e durmasını söyler (Ctrl-C gibi); durmazsa sonlandırır.")
        case .locked:
            Button("Yeniden Dene") { model.retry() }
            closeButton
        // Cleanup and autoremove run again only after a new dry run.
        case .failed where run.operation != .cleanup && run.operation != .autoremove:
            Button("Yeniden Dene") { model.retry() }
            closeButton
        default:
            closeButton
        }
    }

    private var closeButton: some View {
        Button("Kapat", systemImage: "xmark") { model.dismissRun() }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .help("Kapat")
    }
}

/// brew's output, newest line in view. Its own view so streaming text redraws only this.
private struct HomebrewLogView: View {
    let log: HomebrewLog

    var body: some View {
        ScrollView {
            Text(verbatim: log.text.isEmpty ? " " : log.text)
                .font(.caption.monospaced())
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .defaultScrollAnchor(.bottom)
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
        // A quarter of the page: room to read, the section below still in view.
        .containerRelativeFrame(.vertical) { height, _ in height / 4 }
        .accessibilityLabel("Homebrew çıktısı")
    }
}

// MARK: - Updates

private struct HomebrewUpdatesSection: View {
    @Bindable var model: HomebrewModel

    var body: some View {
        let outdated = model.inventory?.outdated ?? []
        let upgradable = model.inventory?.upgradable.count ?? 0
        let unversioned = model.inventory?.unversionedCasks.count ?? 0
        let blocked = model.changesBlocked
        ScrollView {
            VStack(alignment: .leading, spacing: PocketSpacing.l) {
                HomebrewCard("Güncellemeler", icon: "arrow.up.circle", footer: unversionedFooter(unversioned)) {
                    Button("Güncellemeleri Denetle") { model.perform(.update) }
                        .disabled(blocked)
                        .help("Paket listelerini yeniler (brew update); yeni sürümler ondan sonra görünür.")
                    Button { model.upgradeAll() } label: { Text("Tümünü Güncelle (\(upgradable))") }
                        .disabled(blocked || upgradable == 0)
                        .help("Listelenen paketleri günceller; sabitlenmişler hariç.")
                } content: {
                    if outdated.isEmpty {
                        Label("Son listeye göre güncellenecek paket yok. Yeni sürümleri görmek için Güncellemeleri Denetle’yi kullan.",
                              systemImage: "checkmark.circle")
                    } else {
                        ForEach(outdated) { item in
                            HomebrewOutdatedRow(item: item, disabled: blocked, automatic: model.isChosenForAutoUpdate(item)) {
                                model.perform(.upgrade(item.id))
                            }
                        }
                    }
                }
                HomebrewAutoUpdateSections(model: model, autoUpdater: model.autoUpdater)
            }
            .padding(.bottom, PocketSpacing.l)
        }
    }

    private func unversionedFooter(_ count: Int) -> Text? {
        guard count > 0 else { return nil }
        // Two sentences, each translated whole.
        return Text(verbatim: String(localized: "Sürümü “latest” olan \(count) uygulama listelenmez: Homebrew daha yenisinin çıkıp çıkmadığını bilemez.")
            + " " + String(localized: "Bu cask’ler her kurulumda o günün sürümünü indirir. Güncellemek için uygulamanın kendi güncelleyicisini kullan."))
    }
}

private struct HomebrewOutdatedRow: View {
    let item: HomebrewOutdatedItem
    let disabled: Bool
    /// Chosen for automatic updates.
    let automatic: Bool
    let upgrade: () -> Void

    var body: some View {
        LabeledContent {
            if item.pinned { Label("Sabitlenmiş", systemImage: "pin.fill").labelStyle(.titleAndIcon).foregroundStyle(.secondary) }
            if automatic { HomebrewAutomaticBadge() }
            Button("Güncelle", action: upgrade)
                .disabled(disabled || item.pinned)
                .help(item.pinned ? String(localized: "Sabitlenmiş; güncellemek için önce sabitlemeyi kaldır.") : String(localized: "Bu paketi güncelle"))
                .accessibilityLabel(Text("\(item.name) güncelle"))
        } label: {
            Label {
                Text(verbatim: item.name)
                    // The kind is shown only by the icon, which VoiceOver skips.
                    .accessibilityLabel(item.kind == .formula ? Text("\(item.name), formül") : Text("\(item.name), cask"))
                HomebrewVersionChange(from: item.installedVersions.joined(separator: ", "), to: item.latestVersion)
            } icon: {
                Image(systemName: item.kind == .formula ? "shippingbox" : "macwindow")
            }
        }
    }
}

/// "1.2.3 → 1.3.0" with the new version in an accent capsule so it stands out; read as "from 1.2.3 to 1.3.0".
struct HomebrewVersionChange: View {
    let from: String
    let to: String
    @Environment(\.self) private var environment

    var body: some View {
        // A little darker than the accent, so the text on it stays readable with every accent colour.
        let fill = PocketTheme.accent.mix(with: .black, by: 0.2)
        HStack(spacing: PocketSpacing.xs) {
            Text(verbatim: from).foregroundStyle(.secondary)
            Image(systemName: "arrow.right").foregroundStyle(.secondary)
            Text(verbatim: to)
                .fontWeight(.semibold)
                .foregroundStyle(HomebrewBadgeText.lightText(on: fill.resolve(in: environment)) ? Color.white : Color.black)
                .padding(.horizontal, PocketSpacing.xs)
                .background(fill, in: Capsule())
        }
        .font(.caption.monospacedDigit())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(from) sürümünden \(to) sürümüne"))
    }
}

/// Text on a coloured capsule: white or black, whichever is easier to read on it (WCAG contrast).
enum HomebrewBadgeText {
    static func lightText(on fill: Color.Resolved) -> Bool {
        let luminance = relativeLuminance(fill)
        return 1.05 / (luminance + 0.05) >= (luminance + 0.05) / 0.05
    }

    /// `Color.Resolved` holds linear sRGB components already.
    static func relativeLuminance(_ color: Color.Resolved) -> Double {
        0.2126 * Double(color.linearRed) + 0.7152 * Double(color.linearGreen) + 0.0722 * Double(color.linearBlue)
    }
}

/// Marks a package chosen for automatic updates.
struct HomebrewAutomaticBadge: View {
    var body: some View {
        Image(systemName: "arrow.triangle.2.circlepath")
            .foregroundStyle(.secondary)
            .help("Otomatik güncelleme için seçili")
            .accessibilityLabel("Otomatik güncelleme için seçili")
    }
}

// MARK: - Services

/// Geliştirici › Homebrew › Servisler: `brew services` in a table, with start, stop and restart per row.
private struct HomebrewServicesSection: View {
    let model: HomebrewModel

    var body: some View {
        let services = model.inventory?.services ?? []
        let disabled = model.changesBlocked
        if services.isEmpty {
            ContentUnavailableView("Servis yok", systemImage: "gearshape.2",
                                   description: Text("Kurulu paketlerin hiçbiri arka planda çalışan bir servis sunmuyor."))
        } else {
            VStack(alignment: .leading) {
                Table(services) {
                    TableColumn("Servis") { service in
                        if service.runsAsRoot {
                            Label(service.name, systemImage: "lock").help("root olarak çalışır; değiştirmek sudo ister.")
                        } else {
                            Label(service.name, systemImage: "gearshape.2")
                        }
                    }
                    TableColumn("Durum") { service in
                        HomebrewServiceStatus(service: service)
                    }
                    TableColumn("Dosya") { service in
                        Text(verbatim: service.file.map { ($0 as NSString).abbreviatingWithTildeInPath } ?? "")
                            .foregroundStyle(.secondary).truncationMode(.middle).help(service.file ?? "")
                    }
                    TableColumn("İşlemler") { service in
                        HomebrewServiceActions(service: service, disabled: disabled) { model.perform(.service($0, service)) }
                    }
                }
                Text("Sistem servisleri (root olarak çalışanlar) yalnız brew yönetici olarak çalıştırılınca değişir; MacPocket bunu yapmaz, komutu kopyalamak için gösterir.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct HomebrewServiceStatus: View {
    let service: HomebrewService

    var body: some View {
        switch service.status {
        case .started: label(String(localized: "Çalışıyor"), "play.circle", .green)
        case .stopped: label(String(localized: "Durdu"), "stop.circle", .secondary)
        case .none: label(String(localized: "Kayıtlı değil"), "circle.dashed", .secondary)
        case .scheduled: label(String(localized: "Zamanlanmış"), "clock", .secondary)
        case .error:
            label(service.exitCode.map { String(localized: "Hata (\($0))") } ?? String(localized: "Homebrew.service.error", defaultValue: "Hata"),
                  "exclamationmark.triangle", .red)
                .help("Servis başlatılamadı ya da hata ile çıktı. Ayrıntı için kayıt dosyasına bak.")
        case .other(let text): label(text, "questionmark.circle", .secondary)
        }
    }

    /// The colour is on the symbol only; the words stay in the primary colour for contrast.
    private func label(_ text: String, _ symbol: String, _ color: Color) -> some View {
        Label { Text(verbatim: text) } icon: { Image(systemName: symbol).foregroundStyle(color) }
    }
}

private struct HomebrewServiceActions: View {
    let service: HomebrewService
    let disabled: Bool
    let act: (HomebrewOperation.ServiceAction) -> Void

    var body: some View {
        HStack {
            if service.isRunning {
                Button(String(localized: "Homebrew.service.restart", defaultValue: "Yeniden Başlat")) { act(.restart) }
                    .accessibilityLabel(Text("\(service.name) yeniden başlat"))
                Button("Durdur") { act(.stop) }
                    .accessibilityLabel(Text("\(service.name) durdur"))
            } else {
                Button("Başlat") { act(.start) }
                    .accessibilityLabel(Text("\(service.name) başlat"))
                if service.status == .error {
                    Button("Durdur") { act(.stop) }
                        .accessibilityLabel(Text("\(service.name) durdur"))
                }
            }
        }
        .disabled(disabled)
    }
}
