import MacPocketCore
import MacPocketUI
import SwiftUI

/// Geliştirici › Homebrew › Güncellemeler: the packages kept up to date without asking, when, and what the runs did.
struct HomebrewAutoUpdateSections: View {
    /// The rows Settings search finds; each row below takes its label from its item.
    static let searchItems = [automatic, notifiesItem, frequency]
    private static let automatic = SettingsSearchItem("homebrew.automatic", section: "", title: "Otomatik Güncelleme",
                                                      keywords: "auto upgrade packages paket")
    private static let notifiesItem = SettingsSearchItem("homebrew.notifies", section: "Otomatik Güncelleme", title: "Sonucu bildir",
                                                         keywords: "notification result")
    private static let frequency = SettingsSearchItem("homebrew.frequency", section: "Otomatik Güncelleme", title: "Sıklık",
                                                      keywords: "daily weekly schedule günlük haftalık")

    let model: HomebrewModel
    let autoUpdater: HomebrewAutoUpdater

    var body: some View {
        let settings = autoUpdater.settings
        HomebrewCard(Self.automatic.titleKey, icon: "arrow.triangle.2.circlepath",
                     footer: Text("Seçtiğin paketler kendiliğinden güncellenir. Sabitlenmişler, açık olan uygulamalar ve yönetici parolası isteyen adımlar atlanır; otomatik güncelleme parola sormaz.")) {
            if autoUpdater.running {
                HStack(spacing: PocketSpacing.s) {
                    ProgressView().controlSize(.small)
                    Text(verbatim: autoUpdater.currentStep ?? String(localized: "Çalışıyor…")).font(.callout).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        } content: {
            if !autoUpdater.isPermitted {
                Label("Bu MacPocket kopyası paketleri kendiliğinden güncellemez (geliştirme sürümü). Seçimler kaydedilir; yayımlanan sürümde çalışır.",
                      systemImage: "info.circle")
            }
            chosenRows(settings)
            addMenu
            if settings.isActive { controls(settings) }
        }
        .settingsSearchAnchor(Self.automatic)
        if !autoUpdater.state.history.isEmpty {
            HomebrewCard("Geçmiş", icon: "clock.arrow.circlepath") {
                Button("Temizle") { autoUpdater.clearHistory() }
                    .disabled(autoUpdater.running)
            } content: {
                ForEach(autoUpdater.state.history.prefix(5)) { record in
                    HomebrewAutoUpdateRecordRow(record: record)
                }
            }
        }
    }

    @ViewBuilder private func chosenRows(_ settings: HomebrewAutoUpdateSettings) -> some View {
        let installed = model.inventory?.packages ?? []
        if settings.chosen.isEmpty {
            Text("Henüz paket seçilmedi. Aşağıdan ekle ya da Kurulu’da bir paketin menüsünden Otomatik Güncelle’yi aç.")
                .foregroundStyle(.secondary)
        }
        ForEach(settings.chosen, id: \.self) { id in
            let package = installed.first { $0.id == id }
            let waiting = package.flatMap { model.inventory?.outdatedItem(for: $0) }
            LabeledContent {
                if let waiting {
                    HomebrewVersionChange(from: waiting.installedVersions.joined(separator: ", "), to: waiting.latestVersion)
                }
                if package == nil, model.inventory != nil {
                    Text("Kurulu değil").foregroundStyle(.secondary)
                } else if package?.pinned == true {
                    Label("Sabitlenmiş", systemImage: "pin.fill").foregroundStyle(.secondary)
                }
                Button(String(localized: "Homebrew.autoUpdate.remove", defaultValue: "Çıkar")) { autoUpdater.setChosen(id, false) }
                    .help("Otomatik güncellemeden çıkar")
                    .accessibilityLabel(Text("\(id.name) otomatik güncellemeden çıkar"))
            } label: {
                Label(id.name, systemImage: id.kind == .formula ? "shippingbox" : "macwindow")
            }
        }
    }

    private var addMenu: some View {
        let chosen = Set(autoUpdater.settings.chosen)
        let candidates = (model.inventory?.packages ?? []).filter { !chosen.contains($0.id) && ($0.kind == .cask || $0.installedOnRequest) }
        return LabeledContent {
            Menu("Paket Ekle") {
                Section("Formüller") {
                    ForEach(candidates.filter { $0.kind == .formula }) { package in
                        Button(package.name) { autoUpdater.setChosen(package.id, true) }
                    }
                }
                Section("Cask’ler") {
                    ForEach(candidates.filter { $0.kind == .cask }) { package in
                        Button(package.title != package.name ? "\(package.title) (\(package.name))" : package.name) {
                            autoUpdater.setChosen(package.id, true)
                        }
                    }
                }
            }
            .fixedSize()
            .disabled(candidates.isEmpty)
        } label: {
            Text("Adıyla kurduğun formüller ve cask’ler; bağımlılıklar onları kuran paketle güncellenir.")
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func controls(_ settings: HomebrewAutoUpdateSettings) -> some View {
        LabeledContent {
            Picker(Self.frequency.title, selection: Binding(get: { settings.schedule }, set: { autoUpdater.setSchedule($0) })) {
                Text("Her gün").tag(HomebrewAutoUpdateSettings.Schedule.daily)
                Text("Her hafta").tag(HomebrewAutoUpdateSettings.Schedule.weekly)
            }
            .labelsHidden()
            .fixedSize()
        } label: {
            Text(Self.frequency.title)
        }
        .settingsSearchAnchor(Self.frequency)
        Toggle(isOn: Binding(get: { settings.notifies }, set: { autoUpdater.setNotifies($0) })) {
            HomebrewRowLabel(Self.notifiesItem.titleKey, detail: "Kapalıyken sessiz çalışır; sorunlar yine de burada, geçmişte görünür.")
        }
        .settingsSearchAnchor(Self.notifiesItem)
        LabeledContent {
            Button("Şimdi Çalıştır") { autoUpdater.runNow() }
                .disabled(autoUpdater.running || model.isRunning || !autoUpdater.isPermitted)
                .help("Seçili paketleri şimdi denetleyip günceller; ilk adım brew update.")
        } label: {
            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                if let next = autoUpdater.nextRun, autoUpdater.isPermitted, !autoUpdater.running {
                    Text("Sıradaki: \(next.formatted(.relative(presentation: .named).locale(AppLocale.current)))")
                } else {
                    Text("Seçili paketleri şimdi güncelle")
                }
                if let notStarted = autoUpdater.notStarted {
                    Text(verbatim: notStarted).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

private struct HomebrewAutoUpdateRecordRow: View {
    let record: HomebrewAutoUpdateRecord

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                Text(verbatim: record.date.dayAndTime(date: .abbreviated, time: .shortened))
                Text(verbatim: HomebrewAutoUpdateText.summary(record)).foregroundStyle(.secondary)
                ForEach(record.outcomes) { outcome in
                    if case .upgraded(let from, let to) = outcome.result {
                        HStack {
                            Text(verbatim: outcome.package)
                            HomebrewVersionChange(from: from, to: to)
                        }
                    }
                }
                ForEach(record.outcomes.filter { if case .upgraded = $0.result { false } else { true } }) { outcome in
                    Text(verbatim: "\(outcome.package): \(HomebrewAutoUpdateText.detail(outcome.result))").foregroundStyle(.secondary)
                }
                if let problem = record.problem { Text(verbatim: problem).foregroundStyle(.secondary) }
            }
        } icon: {
            Image(systemName: record.failureCount > 0 ? "exclamationmark.triangle" : record.upgradedCount > 0 ? "checkmark.circle" : "info.circle")
                .foregroundStyle(record.failureCount > 0 ? Color.orange : record.upgradedCount > 0 ? Color.green : Color.secondary)
        }
        .textSelection(.enabled)
        .accessibilityElement(children: .combine)
    }
}
