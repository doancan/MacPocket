import AppKit
import MacPocketCore
import SwiftUI

/// Geliştirici › Homebrew › Genel Bakış: the state of Homebrew at a glance, each tile with the one action it
/// leads to, then the installation's facts and the maintenance commands.
struct HomebrewOverview: View {
    let model: HomebrewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PocketSpacing.l) {
                HomebrewStatusTiles(model: model, autoUpdater: model.autoUpdater)
                HomebrewSummaryCard(model: model)
                HomebrewMaintenanceCard(model: model)
            }
            .padding(.bottom, PocketSpacing.l)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Status

private struct HomebrewStatusTiles: View {
    let model: HomebrewModel
    let autoUpdater: HomebrewAutoUpdater

    var body: some View {
        let inventory = model.inventory
        let blocked = model.changesBlocked
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 168), spacing: PocketSpacing.m, alignment: .top)], alignment: .leading,
                  spacing: PocketSpacing.m) {
            updates(inventory, blocked: blocked)
            doctor
            cleanup(blocked: blocked)
            services(inventory)
            automatic
        }
    }

    private func updates(_ inventory: HomebrewInventory?, blocked: Bool) -> some View {
        let upgradable = inventory?.upgradable.count ?? 0
        let pinned = (inventory?.outdated.count ?? 0) - upgradable
        return HomebrewStatusTile(
            title: "Güncellemeler", icon: "arrow.up.circle", tone: upgradable > 0 ? .accent : .success,
            value: upgradable > 0 ? "\(upgradable)" : String(localized: "Güncel"),
            detail: pinned > 0 ? String(localized: "Sabitlenmiş \(pinned) paket ayrıca bekliyor") : updateDetail) {
            if upgradable > 0 {
                Button("Tümünü Güncelle") { model.upgradeAll() }
                    .buttonStyle(.pocketPrimary)
                    .disabled(blocked)
                    .help("Listelenen paketleri günceller; sabitlenmişler hariç.")
            } else {
                Button("Homebrew’u Güncelle") { model.perform(.update) }
                    .disabled(blocked)
                    .help("Paket listelerini yeniler (brew update); yeni sürümler ondan sonra görünür.")
            }
        }
    }

    private var updateDetail: String {
        guard let date = model.summary?.lastUpdate else { return String(localized: "Listelerin ne zaman yenilendiği bilinmiyor") }
        return String(localized: "Listeler \(date.formatted(.relative(presentation: .named).locale(pocketLocale))) yenilendi")
    }

    private var doctor: some View {
        let record = model.lastDoctor
        let value: String = switch record?.warningCount {
        case nil: "—"
        case 0?: String(localized: "Sorun yok")
        case let count?: String(localized: "\(count) uyarı")
        }
        let tone: PocketTone = switch record?.warningCount {
        case nil: .neutral
        case 0?: .success
        default: .warning
        }
        let detail = record.map { String(localized: "Doctor \($0.date.formatted(.relative(presentation: .named).locale(pocketLocale))) çalıştı") }
            ?? String(localized: "Doctor henüz çalışmadı")
        return HomebrewStatusTile(title: "Doctor", icon: "stethoscope", tone: tone, value: value, detail: detail) {
            if model.doctorRunning {
                ProgressView().controlSize(.small).accessibilityLabel("Doctor çalışıyor")
            } else {
                Button("Doctor’ı Çalıştır") { Task { await model.runDoctor() } }
            }
        }
    }

    private func cleanup(blocked: Bool) -> some View {
        let preview = model.reclaimable
        let value = preview?.totalBytes.map(pocketDiskBytes) ?? (preview?.isEmpty == true ? pocketDiskBytes(Int64(0)) : "—")
        let detail: String = switch preview {
        case nil: String(localized: "Ölçülemedi")
        case let preview? where preview.isEmpty: String(localized: "Silinecek eski sürüm ya da indirme yok")
        case let preview?: String(localized: "\(preview.items.count) eski sürüm ve indirme")
        }
        return HomebrewStatusTile(title: "Temizlenebilir", icon: "trash", tone: .neutral, value: value, detail: detail) {
            Button("Önizle") { Task { await model.previewCleanup() } }
                .disabled(blocked || model.previewing || preview?.isEmpty == true)
                .help("brew cleanup -n ile neyin silineceğini gösterir; onaylamadan hiçbir şey silinmez.")
        }
    }

    private func services(_ inventory: HomebrewInventory?) -> some View {
        let all = inventory?.services ?? []
        let running = all.count(where: \.isRunning)
        let failing = all.count { $0.status == .error }
        let detail = failing > 0 ? String(localized: "\(failing) servis hata verdi")
            : all.isEmpty ? String(localized: "Kurulu paketlerin servisi yok") : String(localized: "Toplam \(all.count) servis")
        return HomebrewStatusTile(title: "Servisler", icon: "gearshape.2", tone: failing > 0 ? .critical : running > 0 ? .success : .neutral,
                                  value: "\(running)", detail: detail) {
            Button("Servisleri Göster") { model.section = .services }
                .disabled(all.isEmpty)
        }
    }

    private var automatic: some View {
        let settings = autoUpdater.settings
        let last = autoUpdater.state.history.first
        let value = settings.isActive ? String(localized: "\(settings.chosen.count) paket") : String(localized: "Kapalı")
        let detail: String
        if autoUpdater.running {
            detail = autoUpdater.currentStep ?? String(localized: "Çalışıyor…")
        } else if let last, last.failureCount > 0 {
            detail = String(localized: "Son çalışmada \(last.failureCount) sorun")
        } else if settings.isActive, !autoUpdater.isPermitted {
            detail = String(localized: "Bu kopyada çalışmaz (geliştirme sürümü)")
        } else if settings.isActive, let next = autoUpdater.nextRun {
            detail = String(localized: "Sıradaki: \(next.formatted(.relative(presentation: .named).locale(pocketLocale)))")
        } else {
            detail = String(localized: "Seçtiğin paketleri kendiliğinden günceller")
        }
        let tone: PocketTone = (last?.failureCount ?? 0) > 0 ? .warning : settings.isActive ? .accent : .neutral
        return HomebrewStatusTile(title: "Otomatik Güncelleme", icon: "arrow.triangle.2.circlepath", tone: tone, value: value, detail: detail) {
            Button(settings.isActive ? "Ayarları Göster" : "Paket Seç") { model.section = .updates }
        }
    }
}

/// One fact about Homebrew with the action it leads to.
private struct HomebrewStatusTile<Action: View>: View {
    let title: LocalizedStringKey
    let icon: String
    let tone: PocketTone
    let value: String
    let detail: String
    @ViewBuilder let action: Action

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.xs) {
            Label { Text(title) } icon: { Image(systemName: icon).foregroundStyle(tone.color) }
                .font(.callout.weight(.medium))
                .foregroundStyle(.secondary)
            Text(verbatim: value)
                .font(.title2.weight(.semibold))
                .foregroundStyle(tone == .neutral ? Color.primary : tone.readableTextColor)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(verbatim: detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2, reservesSpace: true)
            action
                .controlSize(.small)
                .padding(.top, PocketSpacing.xxs)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .pocketCard(padding: PocketSpacing.m, radius: PocketRadius.medium)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(verbatim: "\(value). \(detail)"))
    }
}

// MARK: - Facts

private struct HomebrewSummaryCard: View {
    let model: HomebrewModel

    var body: some View {
        let summary = model.summary
        let inventory = model.inventory
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("Kurulum", icon: "mug") {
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
                    fact("Bağımsız formül", value: "\(inventory?.leaves.count ?? 0)",
                         help: "Başka hiçbir kurulu formülün ihtiyaç duymadığı formüller (brew leaves); artık kullanmadığın bir araç bunların arasındadır.")
                    fact("İndirme önbelleği", value: cacheText)
                }
            }
            HStack(spacing: PocketSpacing.s) {
                if let cache = summary?.cachePath {
                    Button("Önbelleği Finder’da Göster", systemImage: "folder") {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: cache, isDirectory: true)])
                    }
                }
                Button("Bağımsız Formülleri Göster", systemImage: "leaf") {
                    model.kind = .formula
                    model.requestFilter = .leaves
                    model.section = .installed
                }
                .disabled((inventory?.leaves.isEmpty ?? true))
            }
            .controlSize(.small)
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

    @ViewBuilder private func fact(_ title: LocalizedStringKey, value: String, monospaced: Bool = false, help: LocalizedStringKey? = nil) -> some View {
        Text(title).font(.callout).foregroundStyle(.secondary)
            .help(help.map { Text($0) } ?? Text(verbatim: ""))
        Text(verbatim: value)
            .font(monospaced ? .callout.monospaced() : .callout.weight(.medium))
            .monospacedDigit()
            .lineLimit(1).truncationMode(.middle)
            .textSelection(.enabled)
            .frame(minWidth: 120, alignment: .leading)
            .accessibilityLabel(Text(title))
            .accessibilityValue(Text(verbatim: value))
    }
}

// MARK: - Maintenance

private struct HomebrewMaintenanceCard: View {
    let model: HomebrewModel
    @State private var showsRawDoctor = false

    var body: some View {
        let blocked = model.changesBlocked
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("Bakım", icon: "wrench.and.screwdriver")
            row("Güncelle", detail: "Homebrew’u ve paket listelerini yeniler (brew update).") {
                Button("Güncelle") { model.perform(.update) }.disabled(blocked)
            }
            Divider()
            row("Doctor", detail: "Kurulumdaki sorunları brew doctor ile arar; düzeltilebilenler için yolunu gösterir.") {
                if model.doctorRunning { ProgressView().controlSize(.small).accessibilityLabel("Doctor çalışıyor") }
                Button("Doctor’ı Çalıştır") { Task { await model.runDoctor() } }.disabled(model.doctorRunning)
            }
            if let report = model.doctorReport { doctor(report, blocked: blocked) }
            Divider()
            row("Temizlik", detail: "Eski sürümleri ve indirilen dosyaları siler. Önce neyin silineceği gösterilir (brew cleanup).") {
                Button("Önizle") { Task { await model.previewCleanup() } }.disabled(blocked || model.previewing)
            }
            if let preview = model.cleanupPreview { cleanup(preview, blocked: blocked) }
            Divider()
            row("Gereksiz bağımlılıklar", detail: "Artık hiçbir paketin ihtiyaç duymadığı bağımlılıkları kaldırır (brew autoremove).") {
                Button("Önizle") { Task { await model.previewAutoremove() } }.disabled(blocked || model.previewing)
            }
            if let names = model.autoremovePreview { autoremove(names, blocked: blocked) }
            Divider()
            row("Brewfile", detail: "Kurulu formül, cask ve depoları bir dosyaya yazar; başka bir Mac’te brew bundle ile aynısı kurulur.") {
                if model.exportingBrewfile { ProgressView().controlSize(.small).accessibilityLabel("Brewfile hazırlanıyor") }
                Button("Dışa Aktar…") { Task { await model.exportBrewfile() } }.disabled(model.exportingBrewfile)
            }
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

    @ViewBuilder private func doctor(_ report: HomebrewDoctorReport, blocked: Bool) -> some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            if report.isHealthy {
                PocketMessage("Homebrew sorun bulmadı.", tone: .success)
            } else {
                ForEach(report.warnings) { warning in
                    HomebrewDoctorWarningView(warning: warning, model: model, blocked: blocked)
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

    @ViewBuilder private func cleanup(_ preview: HomebrewCleanupPreview, blocked: Bool) -> some View {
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
                    .disabled(blocked)
                    Button("Vazgeç") { model.dismissCleanupPreview() }
                    Spacer()
                }
            }
        }
        .padding(.leading, PocketSpacing.s)
    }

    @ViewBuilder private func autoremove(_ names: [String], blocked: Bool) -> some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            if names.isEmpty {
                PocketMessage("Kaldırılacak gereksiz bağımlılık yok.", tone: .success).dismissible { model.dismissAutoremovePreview() }
            } else {
                Text(verbatim: names.formatted(.list(type: .and))).font(.callout.monospaced()).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button(role: .destructive) { model.perform(.autoremove) } label: { Text("\(names.count) Paketi Kaldır") }
                        .buttonStyle(.pocketPrimary)
                        .disabled(blocked)
                    Button("Vazgeç") { model.dismissAutoremovePreview() }
                    Spacer()
                }
            }
        }
        .padding(.leading, PocketSpacing.s)
    }
}

/// One doctor warning with what can be done about it: kegs to link in MacPocket, commands to copy, and the safe ones
/// to open in Terminal (where sudo asks for the password, never MacPocket).
private struct HomebrewDoctorWarningView: View {
    let warning: HomebrewDoctorReport.Warning
    let model: HomebrewModel
    let blocked: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.xs) {
            Label { Text(verbatim: warning.title).font(.callout.weight(.medium)) } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            .accessibilityElement(children: .combine)
            if !warning.detail.isEmpty {
                Text(verbatim: warning.detail).font(.caption.monospaced()).foregroundStyle(.secondary)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, PocketSpacing.xl)
            }
            ForEach(warning.fixes) { fix in
                fixRow(fix).padding(.leading, PocketSpacing.xl)
            }
        }
    }

    @ViewBuilder private func fixRow(_ fix: HomebrewDoctorFix) -> some View {
        switch fix {
        case .link(let names):
            HStack(spacing: PocketSpacing.s) {
                Button {
                    model.perform(.link(names))
                } label: {
                    Label("Bağla", systemImage: "link")
                }
                .buttonStyle(.pocketPrimary)
                .controlSize(.small)
                .disabled(blocked)
                .accessibilityLabel(Text("\(names.formatted(.list(type: .and))) bağla"))
                Text("brew link ile \(names.formatted(.list(type: .and)))").font(.caption).foregroundStyle(.secondary)
            }
        case .command(let command, let opensInTerminal):
            HStack(spacing: PocketSpacing.s) {
                Text(verbatim: command).font(.caption.monospaced()).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                    .help(command)
                Spacer(minLength: PocketSpacing.s)
                if opensInTerminal {
                    Button("Terminal’de Aç", systemImage: "terminal") {
                        model.openInTerminal(HomebrewDoctorFix.terminalCommand(command, brew: model.brewPath ?? "brew"))
                    }
                        .controlSize(.small)
                        .help("Komutu Terminal’de çalıştırır; parola gerekirse Terminal sorar.")
                }
                Button("Kopyala", systemImage: "doc.on.doc") {
                    model.copy(HomebrewDoctorFix.terminalCommand(command, brew: model.brewPath ?? "brew"), confirmation: String(localized: "Komut kopyalandı. Terminal’e yapıştırıp çalıştır."))
                }
                .labelStyle(.iconOnly)
                .controlSize(.small)
                .help("Komutu kopyala")
                .accessibilityLabel(Text("Komutu kopyala"))
            }
            .padding(PocketSpacing.s)
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: PocketRadius.small, style: .continuous))
        }
    }
}
