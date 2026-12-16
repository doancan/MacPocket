import AppKit
import MacPocketCore
import SwiftUI

/// Geliştirici › Homebrew heading button.
struct DeveloperHomebrewActions: View {
    let model: HomebrewModel

    var body: some View {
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
/// One change runs at a time with its output on screen; a step that needs a password is handed to Terminal.
struct DeveloperHomebrewView: View {
    let model: HomebrewModel

    var body: some View {
        content
            .task { await model.loadIfNeeded() }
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
            HStack(spacing: PocketSpacing.s) {
                ProgressView().controlSize(.small)
                Text("Homebrew okunuyor…").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .pocketCard(padding: PocketSpacing.m, radius: PocketRadius.medium)
        case .notInstalled:
            HomebrewInstallCard(model: model)
        case .failed(let message):
            PocketEmptyState(title: "Homebrew okunamadı", systemImage: "exclamationmark.triangle") {
                VStack(spacing: PocketSpacing.m) {
                    Text(verbatim: message).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                    Button("Yeniden Dene") { Task { await model.load() } }
                }
            }
        case .loaded:
            VStack(alignment: .leading, spacing: PocketSpacing.m) {
                if model.run != nil { HomebrewRunPanel(model: model, log: model.log) }
                if let notice = model.notice {
                    PocketMessage(notice.text, tone: notice.tone).dismissible { model.notice = nil }
                }
                HomebrewSectionPicker(model: model)
                switch model.section {
                case .overview: HomebrewOverview(model: model)
                case .discover: HomebrewDiscoverSection(model: model)
                case .updates: HomebrewUpdatesSection(model: model)
                case .installed: HomebrewInstalledSection(model: model)
                case .services: HomebrewServicesSection(model: model)
                case .configuration: HomebrewConfigurationSection(model: model)
                }
            }
        }
    }
}

// MARK: - Not installed

private struct HomebrewInstallCard: View {
    let model: HomebrewModel

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketEmptyState(title: "Homebrew kurulu değil", systemImage: "mug",
                             detail: "/opt/homebrew, /usr/local ve PATH’te brew bulunamadı. Kurmak için resmî komutu Terminal’de çalıştır; MacPocket bu komutu çalıştırmaz.")
            VStack(alignment: .leading, spacing: PocketSpacing.s) {
                Text(verbatim: HomebrewLocator.installCommand)
                    .font(.callout.monospaced())
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(PocketSpacing.m)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: PocketRadius.small, style: .continuous))
                HStack {
                    Button("Komutu Kopyala", systemImage: "doc.on.doc") {
                        model.copy(HomebrewLocator.installCommand, confirmation: String(localized: "Komut kopyalandı. Terminal’e yapıştırıp çalıştır."))
                    }
                    .buttonStyle(.pocketPrimary)
                    Button("Yeniden Denetle") { Task { await model.load() } }
                    Spacer()
                }
                if let notice = model.notice { PocketMessage(notice.text, tone: notice.tone) }
            }
            .pocketCard()
        }
    }
}

// MARK: - Sections

private struct HomebrewSectionPicker: View {
    @Bindable var model: HomebrewModel

    var body: some View {
        let outdated = model.inventory?.outdated.count ?? 0
        Picker("Bölüm", selection: $model.section) {
            Text("Genel Bakış").tag(HomebrewModel.Section.overview)
            Text("Keşfet").tag(HomebrewModel.Section.discover)
            Text(outdated > 0 ? "Güncellemeler (\(outdated))" : "Güncellemeler").tag(HomebrewModel.Section.updates)
            Text("Kurulu").tag(HomebrewModel.Section.installed)
            Text("Servisler").tag(HomebrewModel.Section.services)
            Text("Yapılandırma").tag(HomebrewModel.Section.configuration)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .accessibilityLabel("Homebrew bölümü")
    }
}

// MARK: - Run

/// The change running now or the last one: its output, a way to stop it, and what to do when it needs the person.
private struct HomebrewRunPanel: View {
    let model: HomebrewModel
    let log: HomebrewLog
    /// Open while brew works and after a failure; closed when there is nothing to read in it.
    @State private var showsOutput = true

    var body: some View {
        if let run = model.run {
            VStack(alignment: .leading, spacing: PocketSpacing.s) {
                HStack(spacing: PocketSpacing.m) {
                    status(run)
                    VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                        Text(verbatim: headline(run)).font(.callout.weight(.medium))
                        Text(verbatim: run.command).font(.caption.monospaced()).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                    }
                    Spacer(minLength: PocketSpacing.s)
                    actions(run)
                }
                detail(run)
                DisclosureGroup(isExpanded: $showsOutput) {
                    HomebrewLogView(log: log)
                } label: {
                    Text("Çıktı").font(.caption.weight(.medium))
                }
            }
            .pocketCard(padding: PocketSpacing.m, radius: PocketRadius.medium)
            .accessibilityElement(children: .contain)
            .onAppear { showsOutput = Self.showsOutput(for: run.state) }
            .onChange(of: run.state) { _, state in
                showsOutput = Self.showsOutput(for: state)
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
            Image(systemName: tone.symbol).foregroundStyle(tone.color).font(.title3).accessibilityHidden(true)
        }
    }

    private static func showsOutput(for state: HomebrewModel.Run.State) -> Bool {
        switch state {
        case .running, .failed: true
        case .succeeded, .cancelled, .needsPassword, .locked: false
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

    @ViewBuilder private func actions(_ run: HomebrewModel.Run) -> some View {
        switch run.state {
        case .running:
            // No Escape shortcut: a stray key press must not stop a half-hour upgrade.
            Button("Durdur", role: .cancel) { model.cancelRun() }
                .help("brew’e durmasını söyler (Ctrl-C gibi); durmazsa sonlandırır.")
        case .locked:
            Button("Yeniden Dene", systemImage: "arrow.clockwise") { model.retry() }
            closeButton
        default:
            closeButton
        }
    }

    private var closeButton: some View {
        Button("Kapat", systemImage: "xmark") { model.dismissRun() }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("Kapat")
    }

    @ViewBuilder private func detail(_ run: HomebrewModel.Run) -> some View {
        switch run.state {
        case .needsPassword(let command):
            VStack(alignment: .leading, spacing: PocketSpacing.s) {
                Text("Bu adım yönetici parolası istiyor. MacPocket sudo çalıştırmaz: komutu Terminal’de aç ya da kopyalayıp kendin çalıştır; parolayı Terminal sorar.")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Terminal’de Aç", systemImage: "terminal") { model.openInTerminal(command) }
                        .buttonStyle(.pocketPrimary)
                    Button("Komutu Kopyala", systemImage: "doc.on.doc") {
                        model.copy(command, confirmation: String(localized: "Komut kopyalandı. Terminal’e yapıştırıp çalıştır."))
                    }
                }
            }
        case .locked:
            Text("Başka bir Homebrew işlemi sürüyor (bir Terminal penceresinde ya da başka bir uygulamada olabilir). O bitince yeniden dene.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        default:
            EmptyView()
        }
    }
}

/// brew's output, newest line in view. Its own view so streaming text redraws only this.
private struct HomebrewLogView: View {
    let log: HomebrewLog

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                Text(verbatim: log.text.isEmpty ? " " : log.text)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(PocketSpacing.s)
                Color.clear.frame(height: 1).id("end")
            }
            .frame(height: 160)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: PocketRadius.small, style: .continuous))
            .onChange(of: log.revision) { proxy.scrollTo("end", anchor: .bottom) }
        }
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
        Form {
            Section {
                if outdated.isEmpty {
                    Label("Son listeye göre güncellenecek paket yok. Yeni sürümleri görmek için Genel Bakış’tan Güncelle’yi çalıştır.",
                          systemImage: "checkmark.circle")
                } else {
                    ForEach(outdated) { item in
                        HomebrewOutdatedRow(item: item, disabled: blocked, automatic: model.isChosenForAutoUpdate(item)) {
                            model.perform(.upgrade(item.id))
                        }
                    }
                }
            } header: {
                HStack {
                    Text("Güncellemeler")
                    Spacer()
                    Button { model.upgradeAll() } label: { Text("Tümünü Güncelle (\(upgradable))") }
                        .disabled(blocked || upgradable == 0)
                        .help("Listelenen paketleri günceller; sabitlenmişler hariç.")
                }
            } footer: {
                if unversioned > 0 {
                    Text("Sürümü “latest” olan \(unversioned) uygulama listelenmez: Homebrew daha yenisinin çıkıp çıkmadığını bilemez.")
                        .help("Bu cask’ler her kurulumda o günün sürümünü indirir. Güncellemek için uygulamanın kendi güncelleyicisini kullan.")
                }
            }
            HomebrewAutoUpdateSections(model: model, autoUpdater: model.autoUpdater)
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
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
            if item.pinned { Label("Sabit", systemImage: "pin.fill").labelStyle(.titleAndIcon).foregroundStyle(.secondary) }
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
                Text(verbatim: "\(item.installedVersions.joined(separator: ", ")) → \(item.latestVersion)").monospacedDigit()
            } icon: {
                Image(systemName: item.kind == .formula ? "shippingbox" : "macwindow")
            }
        }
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

private struct HomebrewServicesSection: View {
    let model: HomebrewModel

    var body: some View {
        let services = model.inventory?.services ?? []
        let running = model.changesBlocked
        if services.isEmpty {
            PocketEmptyState(title: "Servis yok", systemImage: "gearshape.2",
                             detail: "Kurulu paketlerin hiçbiri arka planda çalışan bir servis sunmuyor.")
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(services.enumerated()), id: \.element.id) { index, service in
                        if index > 0 { Divider() }
                        HomebrewServiceRow(service: service, disabled: running) { model.perform(.service($0, service)) }
                    }
                }
                .padding(.horizontal, PocketSpacing.l)
                .padding(.vertical, PocketSpacing.xs)
                .pocketCard(padding: 0)
                VStack(alignment: .leading) {
                    Text("Sistem servisleri (root olarak çalışanlar) sudo ister; MacPocket onlar için komutu Terminal’e verir.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, PocketSpacing.s)
            }
        }
    }
}

private struct HomebrewServiceRow: View {
    let service: HomebrewService
    let disabled: Bool
    let act: (HomebrewOperation.ServiceAction) -> Void

    var body: some View {
        HStack(spacing: PocketSpacing.m) {
            Image(systemName: "gearshape.2").font(.title3).foregroundStyle(.tint).frame(width: 24).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                HStack(spacing: PocketSpacing.s) {
                    Text(verbatim: service.name).font(.body.weight(.medium))
                    status
                    if service.runsAsRoot { PocketStatusBadge(text: "Sistem", systemImage: "lock", tone: .neutral).help("root olarak çalışır; değiştirmek sudo ister.") }
                }
                if let file = service.file {
                    Text(verbatim: (file as NSString).abbreviatingWithTildeInPath).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle).help(file)
                }
            }
            Spacer(minLength: PocketSpacing.m)
            if service.isRunning {
                Button(String(localized: "Homebrew.service.restart", defaultValue: "Yeniden Başlat")) { act(.restart) }.controlSize(.small).disabled(disabled)
                    .accessibilityLabel(Text("\(service.name) yeniden başlat"))
                Button("Durdur") { act(.stop) }.controlSize(.small).disabled(disabled)
                    .accessibilityLabel(Text("\(service.name) durdur"))
            } else {
                Button("Başlat") { act(.start) }.controlSize(.small).disabled(disabled)
                    .accessibilityLabel(Text("\(service.name) başlat"))
                if service.status == .error {
                    Button("Durdur") { act(.stop) }.controlSize(.small).disabled(disabled)
                        .accessibilityLabel(Text("\(service.name) durdur"))
                }
            }
        }
        .padding(.vertical, PocketSpacing.s)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var status: some View {
        switch service.status {
        case .started: PocketStatusBadge(text: "Çalışıyor", systemImage: "play.fill", tone: .success)
        case .stopped: PocketStatusBadge(text: "Durdu", tone: .neutral)
        case .none: PocketStatusBadge(text: "Kayıtlı değil", tone: .neutral)
        case .scheduled: PocketStatusBadge(text: "Zamanlanmış", systemImage: "clock", tone: .neutral)
        case .error:
            PocketStatusBadge(service.exitCode.map { Text("Hata (\($0))") } ?? Text(String(localized: "Homebrew.service.error", defaultValue: "Hata")), systemImage: "exclamationmark.triangle", tone: .critical)
                .help("Servis başlatılamadı ya da hata ile çıktı. Ayrıntı için kayıt dosyasına bak.")
        case .other(let text): PocketStatusBadge(text: text, tone: .neutral)
        }
    }
}
