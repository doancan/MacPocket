import MacPocketCore
import SwiftUI

/// Geliştirici › Homebrew › Güncellemeler: the packages kept up to date without asking, when, and what each run did.
struct HomebrewAutoUpdateCard: View {
    let model: HomebrewModel
    let autoUpdater: HomebrewAutoUpdater

    var body: some View {
        let settings = autoUpdater.settings
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("Otomatik Güncelleme", icon: "arrow.triangle.2.circlepath") {
                if autoUpdater.running {
                    HStack(spacing: PocketSpacing.xs) {
                        ProgressView().controlSize(.small)
                        Text(verbatim: autoUpdater.currentStep ?? String(localized: "Çalışıyor…"))
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            Text("Seçtiğin paketler kendiliğinden güncellenir. Sabitlenmişler, açık olan uygulamalar ve yönetici parolası isteyen adımlar atlanır; MacPocket sudo çalıştırmaz.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !autoUpdater.isPermitted {
                PocketMessage("Bu MacPocket kopyası paketleri kendiliğinden güncellemez (geliştirme sürümü). Seçimler kaydedilir; yayımlanan sürümde çalışır.", tone: .neutral)
            }
            chosenList(settings)
            if settings.isActive { controls(settings) }
            if !autoUpdater.state.history.isEmpty { history }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }

    @ViewBuilder private func chosenList(_ settings: HomebrewAutoUpdateSettings) -> some View {
        let installed = model.inventory?.packages ?? []
        let chosen = settings.chosen
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            if chosen.isEmpty {
                Text("Henüz paket seçilmedi. Aşağıdan ekle ya da Kurulu’da bir paketin menüsünden Otomatik Güncelle’yi aç.")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(chosen, id: \.self) { id in
                    HStack(spacing: PocketSpacing.s) {
                        HomebrewKindIcon(kind: id.kind)
                        Text(verbatim: id.name).font(.callout.weight(.medium))
                        if !installed.contains(where: { $0.id == id }), model.inventory != nil {
                            PocketStatusBadge(text: "Kurulu değil", tone: .warning)
                        } else if installed.first(where: { $0.id == id })?.pinned == true {
                            PocketStatusBadge(text: "Sabit", systemImage: "pin.fill", tone: .neutral)
                        }
                        Spacer(minLength: PocketSpacing.s)
                        Button("Çıkar", systemImage: "minus.circle") { autoUpdater.setChosen(id, false) }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                            .foregroundStyle(.secondary)
                            .help("Otomatik güncellemeden çıkar")
                            .accessibilityLabel(Text("\(id.name) otomatik güncellemeden çıkar"))
                    }
                    .accessibilityElement(children: .contain)
                }
            }
            addMenu(installed: installed, chosen: Set(chosen))
        }
    }

    private func addMenu(installed: [HomebrewPackage], chosen: Set<HomebrewPackageID>) -> some View {
        let candidates = installed.filter { !chosen.contains($0.id) && ($0.kind == .cask || $0.installedOnRequest) }
        return Menu {
            Section("Formüller") {
                ForEach(candidates.filter { $0.kind == .formula }) { package in
                    Button(package.name) { autoUpdater.setChosen(package.id, true) }
                }
            }
            Section("Cask’ler") {
                ForEach(candidates.filter { $0.kind == .cask }) { package in
                    Button(package.kind == .cask && package.title != package.name ? "\(package.title) (\(package.name))" : package.name) {
                        autoUpdater.setChosen(package.id, true)
                    }
                }
            }
        } label: {
            Label("Paket Ekle", systemImage: "plus")
        }
        .fixedSize()
        .disabled(candidates.isEmpty)
        .help("Adıyla kurduğun formüller ve cask’ler; bağımlılıklar onları kuran paketle güncellenir.")
    }

    private func controls(_ settings: HomebrewAutoUpdateSettings) -> some View {
        HStack(spacing: PocketSpacing.l) {
            Picker("Sıklık", selection: Binding(get: { settings.schedule }, set: { autoUpdater.setSchedule($0) })) {
                Text("Her gün").tag(HomebrewAutoUpdateSettings.Schedule.daily)
                Text("Her hafta").tag(HomebrewAutoUpdateSettings.Schedule.weekly)
            }
            .fixedSize()
            Toggle("Sonucu bildir", isOn: Binding(get: { settings.notifies }, set: { autoUpdater.setNotifies($0) }))
                .pocketSwitch()
                .help("Kapalıyken sessiz çalışır; sorunlar yine de burada, geçmişte görünür.")
            Spacer(minLength: PocketSpacing.s)
            if let next = autoUpdater.nextRun, autoUpdater.isPermitted, !autoUpdater.running {
                Text("Sıradaki: \(next.formatted(.relative(presentation: .named).locale(pocketLocale)))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Button("Şimdi Çalıştır") { autoUpdater.runNow() }
                .disabled(autoUpdater.running || model.isRunning || !autoUpdater.isPermitted)
                .help("Seçili paketleri şimdi denetleyip günceller; ilk adım brew update.")
        }
        .controlSize(.small)
    }

    private var history: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            HStack {
                Text("Geçmiş").font(.callout.weight(.semibold))
                Spacer()
                Button("Temizle") { autoUpdater.clearHistory() }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .disabled(autoUpdater.running)
            }
            ForEach(autoUpdater.state.history.prefix(5)) { record in
                HomebrewAutoUpdateRecordRow(record: record)
                if record.id != autoUpdater.state.history.prefix(5).last?.id { Divider() }
            }
        }
    }
}

private struct HomebrewAutoUpdateRecordRow: View {
    let record: HomebrewAutoUpdateRecord

    var body: some View {
        let tone: PocketTone = record.failureCount > 0 ? .warning : record.upgradedCount > 0 ? .success : .neutral
        VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
            HStack(alignment: .firstTextBaseline, spacing: PocketSpacing.s) {
                Image(systemName: tone.symbol).foregroundStyle(tone.color).accessibilityHidden(true)
                Text(verbatim: record.date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(pocketLocale)))
                    .font(.callout.weight(.medium)).monospacedDigit()
                Text(verbatim: HomebrewAutoUpdateText.summary(record)).font(.callout).foregroundStyle(.secondary)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(record.outcomes.filter { if case .upgraded = $0.result { false } else { true } }) { outcome in
                Text(verbatim: "\(outcome.package): \(HomebrewAutoUpdateText.detail(outcome.result))")
                    .font(.caption)
                    .foregroundStyle(outcome.isFailure ? PocketTone.critical.readableTextColor : .secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, PocketSpacing.xl)
            }
            if let problem = record.problem {
                Text(verbatim: problem).font(.caption).foregroundStyle(PocketTone.warning.readableTextColor).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, PocketSpacing.xl)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
