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
                case .updates: HomebrewUpdatesSection(model: model)
                case .installed: HomebrewInstalledSection(model: model)
                case .services: HomebrewServicesSection(model: model)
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
            Text(outdated > 0 ? "Güncellemeler (\(outdated))" : "Güncellemeler").tag(HomebrewModel.Section.updates)
            Text("Kurulu").tag(HomebrewModel.Section.installed)
            Text("Servisler").tag(HomebrewModel.Section.services)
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

// MARK: - Overview

private struct HomebrewOverview: View {
    let model: HomebrewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PocketSpacing.l) {
                HomebrewSummaryCard(model: model)
                HomebrewMaintenanceCard(model: model)
            }
            .padding(.bottom, PocketSpacing.l)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct HomebrewSummaryCard: View {
    let model: HomebrewModel

    var body: some View {
        let summary = model.summary
        let inventory = model.inventory
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("Özet", icon: "mug") {
                if let version = summary?.version { Text(verbatim: "Homebrew \(version)") }
            }
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: PocketSpacing.l, verticalSpacing: PocketSpacing.s) {
                GridRow {
                    fact("Konum", value: summary?.prefix ?? "—", monospaced: true)
                    fact("Son güncelleme", value: summary?.lastUpdate.map { $0.formatted(.relative(presentation: .named).locale(pocketLocale)) }
                        ?? String(localized: "Bilinmiyor"))
                }
                GridRow {
                    fact("Formül", value: "\(inventory?.formulaCount ?? 0)")
                    fact("Cask", value: "\(inventory?.caskCount ?? 0)")
                }
                GridRow {
                    fact("Güncellenebilir", value: "\(inventory?.outdated.count ?? 0)")
                    fact("Çalışan servis", value: "\(inventory?.runningServiceCount ?? 0)")
                }
                GridRow {
                    fact("İndirme önbelleği", value: cacheText)
                    fact("Sağlık", value: healthText)
                }
            }
            if let cache = summary?.cachePath {
                Button("Önbelleği Finder’da Göster", systemImage: "folder") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: cache, isDirectory: true)])
                }
                .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }

    private var cacheText: String {
        switch model.cacheSize {
        case nil: String(localized: "Ölçülüyor…")
        case .known(let bytes)?: pocketDiskBytes(bytes)
        case .partial(let bytes)?: String(localized: "en az \(pocketDiskBytes(bytes))")
        case .unknown?: String(localized: "Ölçülemedi")
        }
    }

    private var healthText: String {
        guard let record = model.lastDoctor else { return String(localized: "Doctor henüz çalışmadı") }
        let when = record.date.formatted(.relative(presentation: .named).locale(pocketLocale))
        return record.warningCount == 0 ? String(localized: "Sorun yok · \(when)") : String(localized: "\(record.warningCount) uyarı · \(when)")
    }

    @ViewBuilder private func fact(_ title: LocalizedStringKey, value: String, monospaced: Bool = false) -> some View {
        Text(title).font(.callout).foregroundStyle(.secondary)
        Text(verbatim: value)
            .font(monospaced ? .callout.monospaced() : .callout.weight(.medium))
            .monospacedDigit()
            .lineLimit(1).truncationMode(.middle)
            .textSelection(.enabled)
            .frame(minWidth: 120, alignment: .leading)
    }
}

private struct HomebrewMaintenanceCard: View {
    let model: HomebrewModel
    @State private var showsRawDoctor = false

    var body: some View {
        let running = model.isRunning
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("Bakım", icon: "wrench.and.screwdriver")
            row("Güncelle", detail: "Homebrew’u ve paket listelerini yeniler (brew update).") {
                Button("Güncelle") { model.perform(.update) }.disabled(running)
            }
            Divider()
            row("Doctor", detail: "Kurulumdaki sorunları brew doctor ile arar.") {
                if model.doctorRunning { ProgressView().controlSize(.small).accessibilityLabel("Doctor çalışıyor") }
                Button("Doctor’ı Çalıştır") { Task { await model.runDoctor() } }.disabled(model.doctorRunning)
            }
            if let report = model.doctorReport { doctor(report) }
            Divider()
            row("Temizlik", detail: "Eski sürümleri ve indirilen dosyaları siler. Önce neyin silineceği gösterilir (brew cleanup).") {
                Button("Önizle") { Task { await model.previewCleanup() } }.disabled(running || model.previewing)
            }
            if let preview = model.cleanupPreview { cleanup(preview, running: running) }
            Divider()
            row("Gereksiz bağımlılıklar", detail: "Artık hiçbir paketin ihtiyaç duymadığı bağımlılıkları kaldırır (brew autoremove).") {
                Button("Önizle") { Task { await model.previewAutoremove() } }.disabled(running || model.previewing)
            }
            if let names = model.autoremovePreview { autoremove(names, running: running) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }

    private func row<Trailing: View>(_ title: LocalizedStringKey, detail: LocalizedStringKey,
                                     @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: PocketSpacing.m) {
            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                Text(title).font(.body.weight(.medium))
                Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: PocketSpacing.m)
            trailing()
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private func doctor(_ report: HomebrewDoctorReport) -> some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            if report.isHealthy {
                PocketMessage("Homebrew sorun bulmadı.", tone: .success)
            } else {
                ForEach(report.warnings) { warning in
                    VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                        Label { Text(verbatim: warning.title).font(.callout.weight(.medium)) } icon: {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        }
                        if !warning.detail.isEmpty {
                            Text(verbatim: warning.detail).font(.caption.monospaced()).foregroundStyle(.secondary)
                                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                                .padding(.leading, PocketSpacing.xl)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            DisclosureGroup("Ham çıktı", isExpanded: $showsRawDoctor) {
                ScrollView {
                    Text(verbatim: report.raw).font(.caption.monospaced()).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 200)
            }
            .font(.caption)
        }
        .padding(.leading, PocketSpacing.s)
    }

    @ViewBuilder private func cleanup(_ preview: HomebrewCleanupPreview, running: Bool) -> some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            if preview.isEmpty {
                PocketMessage("Silinecek bir şey yok.", tone: .success).dismissible { model.dismissCleanupPreview() }
            } else {
                ForEach(preview.items) { item in
                    HStack(spacing: PocketSpacing.s) {
                        Text(verbatim: (item.path as NSString).abbreviatingWithTildeInPath)
                            .font(.caption.monospaced()).lineLimit(1).truncationMode(.middle).help(item.path)
                        Spacer(minLength: PocketSpacing.s)
                        if let size = item.sizeText { Text(verbatim: size).font(.caption).foregroundStyle(.secondary).monospacedDigit() }
                    }
                    .accessibilityElement(children: .combine)
                }
                HStack {
                    Button(role: .destructive) { model.perform(.cleanup) } label: {
                        Text(preview.totalBytes.map { String(localized: "Temizle (\(pocketDiskBytes($0)))") } ?? String(localized: "Homebrew.cleanup.run", defaultValue: "Temizle"))
                    }
                    .buttonStyle(.pocketPrimary)
                    .disabled(running)
                    Button("Vazgeç") { model.dismissCleanupPreview() }
                    Spacer()
                }
            }
        }
        .padding(.leading, PocketSpacing.s)
    }

    @ViewBuilder private func autoremove(_ names: [String], running: Bool) -> some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            if names.isEmpty {
                PocketMessage("Kaldırılacak gereksiz bağımlılık yok.", tone: .success).dismissible { model.dismissAutoremovePreview() }
            } else {
                Text(verbatim: names.formatted(.list(type: .and))).font(.callout.monospaced()).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button(role: .destructive) { model.perform(.autoremove) } label: { Text("\(names.count) Paketi Kaldır") }
                        .buttonStyle(.pocketPrimary)
                        .disabled(running)
                    Button("Vazgeç") { model.dismissAutoremovePreview() }
                    Spacer()
                }
            }
        }
        .padding(.leading, PocketSpacing.s)
    }
}

// MARK: - Updates

private struct HomebrewUpdatesSection: View {
    @Bindable var model: HomebrewModel

    var body: some View {
        let outdated = model.inventory?.outdated ?? []
        let upgradable = model.inventory?.upgradable.count ?? 0
        let unversioned = model.inventory?.unversionedCasks.count ?? 0
        let running = model.isRunning
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            HStack(spacing: PocketSpacing.m) {
                if unversioned > 0 {
                    Label {
                        Text("Sürümü “latest” olan \(unversioned) uygulama listelenmez: Homebrew daha yenisinin çıkıp çıkmadığını bilemez.")
                    } icon: {
                        Image(systemName: "info.circle")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help("Bu cask’ler her kurulumda o günün sürümünü indirir. Güncellemek için uygulamanın kendi güncelleyicisini kullan.")
                }
                Spacer(minLength: PocketSpacing.s)
                Button { model.upgradeAll() } label: { Text("Tümünü Güncelle (\(upgradable))") }
                    .buttonStyle(.pocketPrimary)
                    .disabled(running || upgradable == 0)
                    .help("Sabitlenmiş paketler güncellenmez.")
            }
            if outdated.isEmpty {
                PocketEmptyState(title: "Her şey güncel", systemImage: "checkmark.circle",
                                 detail: "Son listeye göre güncellenecek paket yok. Yeni sürümleri görmek için Genel Bakış’tan Güncelle’yi çalıştır.")
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(outdated.enumerated()), id: \.element.id) { index, item in
                            if index > 0 { Divider() }
                            HomebrewOutdatedRow(item: item, disabled: running) { model.perform(.upgrade(item.id)) }
                        }
                    }
                    .padding(.horizontal, PocketSpacing.l)
                    .padding(.vertical, PocketSpacing.xs)
                    .pocketCard(padding: 0)
                    .padding(.bottom, PocketSpacing.l)
                }
            }
        }
    }
}

private struct HomebrewOutdatedRow: View {
    let item: HomebrewOutdatedItem
    let disabled: Bool
    let upgrade: () -> Void

    var body: some View {
        HStack(spacing: PocketSpacing.m) {
            HomebrewKindIcon(kind: item.kind)
            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                HStack(spacing: PocketSpacing.s) {
                    Text(verbatim: item.name).font(.body.weight(.medium)).lineLimit(1)
                        // The kind is shown only by the icon, which VoiceOver skips.
                        .accessibilityLabel(item.kind == .formula ? Text("\(item.name), formül") : Text("\(item.name), cask"))
                    if item.pinned { PocketStatusBadge(text: "Sabit", systemImage: "pin.fill", tone: .neutral) }
                }
                Text(verbatim: "\(item.installedVersions.joined(separator: ", ")) → \(item.latestVersion)")
                    .font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: PocketSpacing.m)
            Button("Güncelle", action: upgrade)
                .controlSize(.small)
                .disabled(disabled || item.pinned)
                .help(item.pinned ? String(localized: "Sabitlenmiş; güncellemek için önce sabitlemeyi kaldır.") : String(localized: "Bu paketi güncelle"))
                .accessibilityLabel(Text("\(item.name) güncelle"))
        }
        .padding(.vertical, PocketSpacing.s)
        .accessibilityElement(children: .contain)
    }
}

private struct HomebrewKindIcon: View {
    let kind: HomebrewPackageKind

    var body: some View {
        Image(systemName: kind == .formula ? "shippingbox" : "macwindow")
            .font(.title3)
            .foregroundStyle(.tint)
            .frame(width: 24)
            .accessibilityHidden(true)
    }
}

// MARK: - Installed

private struct HomebrewInstalledSection: View {
    @Bindable var model: HomebrewModel
    @FocusState private var searchFocused: Bool

    var body: some View {
        let visible = model.visiblePackages
        let running = model.isRunning
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            controls
            if case .checking(let package) = model.removal {
                PocketProgressRow(message: String(localized: "\(package.name) için bağımlı paketler denetleniyor…"))
            }
            if visible.isEmpty, model.inventory?.packages.contains(where: { $0.kind == model.kind }) == false {
                // Nothing of this kind is installed: no search or filter would bring anything back.
                PocketEmptyState(title: model.kind == .formula ? "Kurulu formül yok" : "Kurulu cask yok", systemImage: "shippingbox",
                                 detail: "Homebrew ile bir şey kurulunca burada listelenir.")
            } else if visible.isEmpty {
                PocketEmptyState(title: "Eşleşen paket yok", systemImage: "line.3.horizontal.decrease.circle",
                                 detail: "Aramayı ya da filtreyi değiştir.")
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(visible.enumerated()), id: \.element.id) { index, package in
                            if index > 0 { Divider() }
                            HomebrewPackageRow(package: package, hasUpdate: model.inventory?.outdatedItem(for: package) != nil, disabled: running, model: model)
                        }
                    }
                    .padding(.horizontal, PocketSpacing.l)
                    .padding(.vertical, PocketSpacing.xs)
                    .pocketCard(padding: 0)
                    .padding(.bottom, PocketSpacing.l)
                }
            }
        }
        .alert(confirmTitle, isPresented: confirmPresented, presenting: confirmPackage) { package in
            Button("Kaldır", role: .destructive) { model.confirmUninstall(package) }
            Button("Vazgeç", role: .cancel) { model.removal = nil }
        } message: { _ in
            Text("Paket ve dosyaları Homebrew ile kaldırılır. Geri getirmek için yeniden kurman gerekir; ayarların ve verilerin kalır.")
        }
        .alert(blockedTitle, isPresented: blockedPresented) {
            Button("Tamam", role: .cancel) { model.removal = nil }
        } message: {
            if case .blocked(_, let dependents) = model.removal {
                Text("Kurulu şu paketler buna bağlı: \(dependents.formatted(.list(type: .and))). Kaldırılırsa onlar çalışmaz; önce onları kaldır.")
            }
        }
    }

    private var controls: some View {
        let inventory = model.inventory
        return HStack(spacing: PocketSpacing.m) {
            PocketSearchField("Paket ara…", text: $model.search, focus: $searchFocused).frame(maxWidth: 240)
            Picker("Tür", selection: $model.kind) {
                Text("Formüller (\(inventory?.formulaCount ?? 0))").tag(HomebrewPackageKind.formula)
                Text("Cask’ler (\(inventory?.caskCount ?? 0))").tag(HomebrewPackageKind.cask)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            if model.kind == .formula {
                Picker("Göster", selection: $model.requestFilter) {
                    Text("Tümü").tag(HomebrewModel.RequestFilter.all)
                    Text("İstediklerin").tag(HomebrewModel.RequestFilter.requested)
                    Text("Bağımlılıklar").tag(HomebrewModel.RequestFilter.dependencies)
                }
                .fixedSize()
                .help("İstediklerin: adıyla kurduğun formüller. Bağımlılıklar: başka bir paket için kurulanlar.")
            }
            Spacer(minLength: 0)
        }
    }

    private var confirmTitle: Text {
        Text("\(model.removal?.package.name ?? "") kaldırılsın mı?")
    }

    private var blockedTitle: Text {
        Text("\(model.removal?.package.name ?? "") kaldırılamaz")
    }

    private var confirmPackage: HomebrewPackage? {
        if case .confirm(let package) = model.removal { package } else { nil }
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

private struct HomebrewPackageRow: View {
    let package: HomebrewPackage
    let hasUpdate: Bool
    let disabled: Bool
    /// Used only by actions and the details popover, never read while the row draws.
    let model: HomebrewModel
    @State private var showsDetails = false

    var body: some View {
        HStack(spacing: PocketSpacing.m) {
            HomebrewKindIcon(kind: package.kind)
            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                HStack(spacing: PocketSpacing.s) {
                    Text(verbatim: package.kind == .cask && package.title != package.name ? "\(package.title) (\(package.name))" : package.name)
                        .font(.body.weight(.medium)).lineLimit(1)
                    Text(verbatim: package.installedVersion).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                }
                if let summary = package.summary {
                    Text(verbatim: summary).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: PocketSpacing.m)
            badges
            Menu { menuItems } label: { Label("İşlemler", systemImage: "ellipsis") }
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .labelStyle(.iconOnly)
                .controlSize(.small)
                .fixedSize()
                .help("İşlemler")
                .accessibilityLabel(Text("\(package.name) işlemleri"))
        }
        .padding(.vertical, PocketSpacing.s)
        .contentShape(Rectangle())
        .contextMenu { menuItems }
        .popover(isPresented: $showsDetails, arrowEdge: .trailing) {
            HomebrewPackageDetails(package: package, dependents: model.inventory?.dependents(of: package.name) ?? [])
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: package.name))
    }

    @ViewBuilder private var badges: some View {
        HStack(spacing: PocketSpacing.xs) {
            if hasUpdate { PocketStatusBadge(text: "Güncelleme var", systemImage: "arrow.up.circle", tone: .accent) }
            if package.pinned { PocketStatusBadge(text: "Sabit", systemImage: "pin.fill", tone: .neutral) }
            if package.kind == .formula, package.isDependency { PocketStatusBadge(text: "Bağımlılık", tone: .neutral) }
            if package.deprecated || package.disabled {
                PocketStatusBadge(text: package.disabled ? "Devre dışı" : "Eskimiş", systemImage: "exclamationmark.triangle", tone: .warning)
                    .help("Homebrew bu paketi artık desteklemiyor; yerine başka bir paket kurmayı düşün.")
            }
        }
    }

    @ViewBuilder private var menuItems: some View {
        Button("Ayrıntılar", systemImage: "info.circle") { showsDetails = true }
        if package.homepage != nil {
            Button("Ana Sayfayı Aç", systemImage: "safari") { model.openHomepage(package) }
        }
        Divider()
        if package.pinned {
            Button("Sabitlemeyi Kaldır", systemImage: "pin.slash") { model.perform(.unpin(package.id)) }.disabled(disabled)
        } else {
            Button("Sabitle", systemImage: "pin") { model.perform(.pin(package.id)) }.disabled(disabled)
        }
        Divider()
        Button("Kaldır…", systemImage: "trash", role: .destructive) { Task { await model.requestUninstall(package) } }
            .disabled(disabled)
    }
}

/// What `brew info` says about one package, from the list already read; nothing runs to show it.
private struct HomebrewPackageDetails: View {
    let package: HomebrewPackage
    let dependents: [String]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PocketSpacing.m) {
                VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                    Text(verbatim: package.title).font(.title3.weight(.semibold))
                    if let summary = package.summary { Text(verbatim: summary).foregroundStyle(.secondary) }
                }
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: PocketSpacing.m, verticalSpacing: PocketSpacing.xs) {
                    row("Ad", package.name)
                    row("Kurulu sürüm", package.installedVersion)
                    row("Son sürüm", package.latestVersion)
                    if let date = package.installedAt {
                        row("Kuruldu", date.formatted(date: .abbreviated, time: .shortened))
                    }
                    if package.kind == .formula {
                        row("Kurulma nedeni", package.installedOnRequest ? String(localized: "Adıyla istendi") : String(localized: "Bağımlılık olarak"))
                    }
                    if package.autoUpdates { row("Güncelleme", String(localized: "Kendini güncelliyor")) }
                }
                if let homepage = package.homepage {
                    Link(destination: homepage) { Label(homepage.absoluteString, systemImage: "safari") }.font(.callout)
                }
                list("Bağımlılıklar", package.dependencies)
                list("Buna bağlı olanlar", dependents)
                if let caveats = package.caveats {
                    VStack(alignment: .leading, spacing: PocketSpacing.xs) {
                        Text("Notlar").font(.callout.weight(.semibold))
                        Text(verbatim: caveats).font(.caption.monospaced()).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(PocketSpacing.l)
        }
        .frame(width: 380)
        .frame(maxHeight: 460)
    }

    private func row(_ title: LocalizedStringKey, _ value: String) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary)
            Text(verbatim: value).font(.callout.monospaced()).textSelection(.enabled)
        }
        .font(.callout)
    }

    @ViewBuilder private func list(_ title: LocalizedStringKey, _ names: [String]) -> some View {
        if !names.isEmpty {
            VStack(alignment: .leading, spacing: PocketSpacing.xs) {
                Text(title).font(.callout.weight(.semibold))
                Text(verbatim: names.joined(separator: ", ")).font(.callout.monospaced()).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Services

private struct HomebrewServicesSection: View {
    let model: HomebrewModel

    var body: some View {
        let services = model.inventory?.services ?? []
        let running = model.isRunning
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
