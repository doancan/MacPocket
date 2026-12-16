import AppKit
import MacPocketCore
import SwiftUI

/// Geliştirici › Homebrew › Genel Bakış: the state of Homebrew at a glance, each row with the one action it leads to,
/// then the installation's facts and the maintenance commands. A grouped form, as in System Settings.
struct HomebrewOverview: View {
    let model: HomebrewModel

    var body: some View {
        Form {
            HomebrewStatusSection(model: model, autoUpdater: model.autoUpdater)
            HomebrewInstallationSection(model: model)
            HomebrewMaintenanceSection(model: model)
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }
}

/// A form row's title with a secondary line under it, the way grouped forms show a subtitle.
struct HomebrewRowLabel: View {
    let title: LocalizedStringKey
    var systemImage: String?
    let detail: String

    var body: some View {
        if let systemImage {
            Label {
                Text(title)
                Text(verbatim: detail)
            } icon: {
                Image(systemName: systemImage)
            }
        } else {
            Text(title)
            Text(verbatim: detail)
        }
    }
}

// MARK: - Status

private struct HomebrewStatusSection: View {
    let model: HomebrewModel
    let autoUpdater: HomebrewAutoUpdater

    var body: some View {
        let blocked = model.changesBlocked
        Section("Durum") {
            updates(blocked: blocked)
            doctor
            cleanup(blocked: blocked)
            services
            automatic
        }
    }

    private func updates(blocked: Bool) -> some View {
        let upgradable = model.inventory?.upgradable.count ?? 0
        let pinned = (model.inventory?.outdated.count ?? 0) - upgradable
        let detail = pinned > 0 ? String(localized: "Sabitlenmiş \(pinned) paket ayrıca bekliyor") : updateDetail
        return LabeledContent {
            Text(verbatim: upgradable > 0 ? "\(upgradable)" : String(localized: "Güncel")).monospacedDigit()
            if upgradable > 0 {
                Button("Tümünü Güncelle") { model.upgradeAll() }
                    .disabled(blocked)
                    .help("Listelenen paketleri günceller; sabitlenmişler hariç.")
            } else {
                Button("Homebrew’u Güncelle") { model.perform(.update) }
                    .disabled(blocked)
                    .help("Paket listelerini yeniler (brew update); yeni sürümler ondan sonra görünür.")
            }
        } label: {
            HomebrewRowLabel(title: "Güncellemeler", systemImage: "arrow.up.circle", detail: detail)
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
        let detail = record.map { String(localized: "Doctor \($0.date.formatted(.relative(presentation: .named).locale(pocketLocale))) çalıştı") }
            ?? String(localized: "Doctor henüz çalışmadı")
        return LabeledContent {
            Text(verbatim: value)
            if model.doctorRunning {
                ProgressView().controlSize(.small).accessibilityLabel("Doctor çalışıyor")
            } else {
                Button("Doctor’ı Çalıştır") { Task { await model.runDoctor() } }
            }
        } label: {
            HomebrewRowLabel(title: "Doctor", systemImage: "stethoscope", detail: detail)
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
        return LabeledContent {
            Text(verbatim: value).monospacedDigit()
            Button("Önizle") { Task { await model.previewCleanup() } }
                .disabled(blocked || model.previewing || preview?.isEmpty == true)
                .help("brew cleanup -n ile neyin silineceğini gösterir; onaylamadan hiçbir şey silinmez.")
        } label: {
            HomebrewRowLabel(title: "Temizlenebilir", systemImage: "trash", detail: detail)
        }
    }

    private var services: some View {
        let all = model.inventory?.services ?? []
        let running = all.count(where: \.isRunning)
        let failing = all.count { $0.status == .error }
        let detail = failing > 0 ? String(localized: "\(failing) servis hata verdi")
            : all.isEmpty ? String(localized: "Kurulu paketlerin servisi yok") : String(localized: "Toplam \(all.count) servis")
        return LabeledContent {
            Text(verbatim: "\(running)").monospacedDigit()
            Button("Servisleri Göster") { model.section = .services }
                .disabled(all.isEmpty)
        } label: {
            HomebrewRowLabel(title: "Çalışan servisler", systemImage: failing > 0 ? "exclamationmark.triangle" : "gearshape.2", detail: detail)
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
        return LabeledContent {
            Text(verbatim: value)
            Button(settings.isActive ? "Ayarları Göster" : "Paket Seç") { model.section = .updates }
        } label: {
            HomebrewRowLabel(title: "Otomatik Güncelleme", systemImage: "arrow.triangle.2.circlepath", detail: detail)
        }
    }
}

// MARK: - Installation

private struct HomebrewInstallationSection: View {
    let model: HomebrewModel

    var body: some View {
        let summary = model.summary
        let inventory = model.inventory
        Section {
            fact("Sürüm", summary?.version.map { "Homebrew \($0)" } ?? "—")
            fact("Konum", summary?.prefix ?? "—")
            fact("Son güncelleme", summary?.lastUpdate.map { $0.formatted(.relative(presentation: .named).locale(pocketLocale)) }
                ?? String(localized: "Bilinmiyor"))
            fact("Formül", "\(inventory?.formulaCount ?? 0)")
            fact("Cask", "\(inventory?.caskCount ?? 0)")
            LabeledContent {
                Text(verbatim: "\(inventory?.leaves.count ?? 0)").monospacedDigit()
                Button("Göster") {
                    model.kind = .formula
                    model.requestFilter = .leaves
                    model.section = .installed
                }
                .disabled(inventory?.leaves.isEmpty ?? true)
                .accessibilityLabel("Bağımsız Formülleri Göster")
            } label: {
                Text("Bağımsız formül")
                Text("Başka hiçbir kurulu formülün ihtiyaç duymadığı formüller (brew leaves); artık kullanmadığın bir araç bunların arasındadır.")
            }
            LabeledContent {
                Text(verbatim: cacheText).monospacedDigit()
                if let cache = summary?.cachePath {
                    Button("Finder’da Göster") {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: cache, isDirectory: true)])
                    }
                    .accessibilityLabel("Önbelleği Finder’da Göster")
                }
            } label: {
                Text("İndirme önbelleği")
            }
        } header: {
            Text("Kurulum")
        }
    }

    private var cacheText: String {
        switch model.cacheSize {
        case nil: String(localized: "Ölçülüyor…")
        case .known(let bytes)?: pocketDiskBytes(bytes)
        case .partial(let bytes)?: String(localized: "en az \(pocketDiskBytes(bytes))")
        case .unknown?: String(localized: "Ölçülemedi")
        }
    }

    private func fact(_ title: LocalizedStringKey, _ value: String) -> some View {
        LabeledContent(title) {
            Text(verbatim: value).monospacedDigit().textSelection(.enabled)
        }
    }
}

// MARK: - Maintenance

private struct HomebrewMaintenanceSection: View {
    let model: HomebrewModel

    var body: some View {
        let blocked = model.changesBlocked
        Section("Bakım") {
            LabeledContent {
                Button("Güncelle") { model.perform(.update) }.disabled(blocked)
            } label: {
                Text("Güncelle")
                Text("Homebrew’u ve paket listelerini yeniler (brew update).")
            }
            LabeledContent {
                if model.doctorRunning { ProgressView().controlSize(.small).accessibilityLabel("Doctor çalışıyor") }
                Button("Doctor’ı Çalıştır") { Task { await model.runDoctor() } }.disabled(model.doctorRunning)
            } label: {
                Text("Doctor")
                Text("Kurulumdaki sorunları brew doctor ile arar; düzeltilebilenler için yolunu gösterir.")
            }
            if let report = model.doctorReport { doctor(report, blocked: blocked) }
            LabeledContent {
                Button("Önizle") { Task { await model.previewCleanup() } }.disabled(blocked || model.previewing)
            } label: {
                Text("Temizlik")
                Text("Eski sürümleri ve indirilen dosyaları siler. Önce neyin silineceği gösterilir (brew cleanup).")
            }
            if let preview = model.cleanupPreview { cleanup(preview, blocked: blocked) }
            LabeledContent {
                Button("Önizle") { Task { await model.previewAutoremove() } }.disabled(blocked || model.previewing)
            } label: {
                Text("Gereksiz bağımlılıklar")
                Text("Artık hiçbir paketin ihtiyaç duymadığı bağımlılıkları kaldırır (brew autoremove).")
            }
            if let names = model.autoremovePreview { autoremove(names, blocked: blocked) }
            LabeledContent {
                if model.exportingBrewfile { ProgressView().controlSize(.small).accessibilityLabel("Brewfile hazırlanıyor") }
                Button("Dışa Aktar…") { Task { await model.exportBrewfile() } }.disabled(model.exportingBrewfile)
            } label: {
                Text("Brewfile")
                Text("Kurulu formül, cask ve depoları bir dosyaya yazar; başka bir Mac’te brew bundle ile aynısı kurulur.")
            }
        }
    }

    @ViewBuilder private func doctor(_ report: HomebrewDoctorReport, blocked: Bool) -> some View {
        if report.isHealthy {
            Label("Homebrew sorun bulmadı.", systemImage: "checkmark.circle")
        } else {
            ForEach(report.warnings) { warning in
                HomebrewDoctorWarningRow(warning: warning, model: model, blocked: blocked)
            }
        }
        DisclosureGroup("Ham çıktı") {
            Text(verbatim: report.raw).font(.caption.monospaced()).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private func cleanup(_ preview: HomebrewCleanupPreview, blocked: Bool) -> some View {
        if preview.isEmpty {
            LabeledContent {
                Button("Tamam") { model.dismissCleanupPreview() }
            } label: {
                Label("Silinecek bir şey yok.", systemImage: "checkmark.circle")
            }
        } else {
            ForEach(preview.items) { item in
                LabeledContent {
                    if let size = item.sizeText { Text(verbatim: size).monospacedDigit() }
                } label: {
                    Text(verbatim: (item.path as NSString).abbreviatingWithTildeInPath)
                        .font(.callout.monospaced()).lineLimit(1).truncationMode(.middle).help(item.path)
                }
            }
            HStack {
                Spacer()
                Button("Vazgeç") { model.dismissCleanupPreview() }
                Button(role: .destructive) { model.perform(.cleanup) } label: {
                    Text(preview.totalBytes.map { String(localized: "Temizle (\(pocketDiskBytes($0)))") }
                         ?? String(localized: "Homebrew.cleanup.run", defaultValue: "Temizle"))
                }
                .disabled(blocked)
            }
        }
    }

    @ViewBuilder private func autoremove(_ names: [String], blocked: Bool) -> some View {
        if names.isEmpty {
            LabeledContent {
                Button("Tamam") { model.dismissAutoremovePreview() }
            } label: {
                Label("Kaldırılacak gereksiz bağımlılık yok.", systemImage: "checkmark.circle")
            }
        } else {
            Text(verbatim: names.formatted(.list(type: .and))).font(.callout.monospaced()).textSelection(.enabled)
            HStack {
                Spacer()
                Button("Vazgeç") { model.dismissAutoremovePreview() }
                Button(role: .destructive) { model.perform(.autoremove) } label: { Text("\(names.count) Paketi Kaldır") }
                    .disabled(blocked)
            }
        }
    }
}

/// One doctor warning with what can be done about it: known repairs run in MacPocket with their progress on top
/// of the tab; other commands brew printed are shown under Ayrıntılar to copy.
private struct HomebrewDoctorWarningRow: View {
    let warning: HomebrewDoctorReport.Warning
    let model: HomebrewModel
    let blocked: Bool

    var body: some View {
        let fixes = warning.fixes
        let commands = fixes.compactMap { if case .command(let text) = $0 { text } else { nil } }
        VStack(alignment: .leading) {
            Label {
                Text(verbatim: warning.title)
            } icon: {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            ForEach(fixes) { fix in repairRow(fix) }
            if !warning.detail.isEmpty || !commands.isEmpty {
                DisclosureGroup("Ayrıntılar") {
                    VStack(alignment: .leading) {
                        if !warning.detail.isEmpty {
                            Text(verbatim: warning.detail).font(.caption.monospaced()).textSelection(.enabled)
                        }
                        ForEach(commands, id: \.self) { command in
                            HStack {
                                Text(verbatim: command).font(.caption.monospaced()).lineLimit(1).truncationMode(.middle)
                                    .textSelection(.enabled).help(command)
                                Spacer()
                                Button("Kopyala") {
                                    model.copy(HomebrewDoctorFix.terminalCommand(command, brew: model.brewPath ?? "brew"),
                                               confirmation: String(localized: "Komut kopyalandı."))
                                }
                                .controlSize(.small)
                                .accessibilityLabel(Text("Komutu kopyala"))
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func repairRow(_ fix: HomebrewDoctorFix) -> some View {
        switch fix {
        case .link(let names):
            repair(String(localized: "\(names.formatted(.list(type: .and))) bağlanabilir."), button: String(localized: "Bağla")) {
                model.perform(.link(names))
            }
        case .run(let operation):
            repair(model.repairText(operation), button: String(localized: "Onar")) { model.perform(operation) }
        case .installCommandLineTools:
            repair(String(localized: "Komut satırı araçları macOS’un kendi kurulumuyla yeniden kurulabilir."), button: String(localized: "Kurulumu Aç"),
                   disabled: false) { Task { await model.installCommandLineTools() } }
        case .command:
            EmptyView()
        }
    }

    private func repair(_ text: String, button: String, disabled: Bool? = nil, action: @escaping () -> Void) -> some View {
        LabeledContent {
            Button(button, action: action).disabled(disabled ?? blocked)
        } label: {
            Text(verbatim: text).foregroundStyle(.secondary)
        }
    }
}
