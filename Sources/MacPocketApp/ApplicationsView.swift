import AppKit
import MacPocketCore
import MacPocketUI
import SwiftUI

/// The Applications page: summary cards first, then a manager with sections (uninstaller, updater,
/// leftovers), filters with counts and a checklist that removes the ticked apps into the Trash.
struct ApplicationsView: View {
    @Bindable var model: ApplicationWorkspaceModel
    @StateObject private var leftovers = ApplicationLeftoversModel()
    @State private var uninstallPlan: UninstallPlan?
    @State private var pendingUpdate: HomebrewCask?
    @State private var confirmUpdate = false
    @State private var confirmBatch = false
    @State private var showInstallers = false
    @State private var confirmInstallers = false
    @FocusState private var searchFocused: Bool

    private var working: Bool { model.busy || model.checkingUpdates || model.updatingToken != nil || model.batchProgress != nil }
    private var progressMessage: String {
        if let batch = model.batchProgress, !batch.isEmpty { return batch }
        if let token = model.updatingToken {
            // `packageAction` names the running Homebrew command; compared in both raw and localized form.
            let removing = ["kaldırılıyor", String(localized: "kaldırılıyor")].contains(model.packageAction)
            return removing ? String(localized: "\(token) Homebrew ile kaldırılıyor…") : String(localized: "\(token) Homebrew ile güncelleniyor…")
        }
        return model.checkingUpdates ? (model.updateProgress ?? String(localized: "Güncellemeler kontrol ediliyor…")) : String(localized: "Uygulamalar inceleniyor…")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.l) {
            PocketPageHeading(title: "Uygulamalar", subtitle: "Kurulu uygulamalar, güncellemeler ve geride kalan dosyalar.", icon: "app.badge") {
                headingActions
            }
            if working, !(model.showsManager && model.section == .leftovers) { PocketProgressRow(message: progressMessage) }
            if let error = model.failure { PocketMessage(error, tone: .warning) }
            if let result = model.resultMessage { lastOperation(result) }
            if model.showsManager {
                manager
            } else {
                ApplicationsOverview(model: model, leftovers: leftovers, working: working,
                                     reviewUnused: { model.checkUnused(); model.section = .installed },
                                     showInstallers: { showInstallers = true },
                                     trashAllInstallers: {
                                         if PocketConfirmation.deleteInstallers.isSkipped { deleteAllInstallers() } else { confirmInstallers = true }
                                     })
            }
        }
        .pocketPage()
        .task {
            if !model.loaded { await model.load() }
            if model.installerState == .idle { model.scanInstallers() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .pocketFind)) { _ in
            // The leftovers section focuses its own search field.
            guard !(model.showsManager && model.section == .leftovers) else { return }
            model.section = .installed
            searchFocused = true
        }
        .sheet(item: $uninstallPlan) { plan in
            UninstallPlanView(plan: plan, model: model)
        }
        .sheet(isPresented: $showInstallers) { InstallerFilesSheet(model: model) }
        .pocketConfirmation(Text(batchTitle), isPresented: $confirmBatch, skip: .removeApplications) {
            Button("Vazgeç", role: .cancel) {}
            Button("Kalıcı Olarak Sil", role: .destructive) { model.startUninstallChecked() }
        } message: {
            Text(batchMessage)
        }
        .pocketConfirmation(Text("Seçili dosyalar kalıcı olarak silinsin mi?"), isPresented: $confirmInstallers, skip: .deleteInstallers) {
            Button("Vazgeç", role: .cancel) {}
            Button("Kalıcı Olarak Sil", role: .destructive, action: deleteAllInstallers)
        } message: {
            Text(String(localized: "\(model.installerFiles.count) disk görüntüsü veya kurulum paketi.") + " "
                 + model.installerBytes.formatted(.byteCount(style: .file, spellsOutZero: false)) + "\n"
                 + model.installerNames(Set(model.installerFiles.map(\.id))) + "\n" + String(localized: "Kalıcı silme geri alınamaz."))
        }
        .alert("Uygulama güncellensin mi?", isPresented: $confirmUpdate) {
            Button("Vazgeç", role: .cancel) { pendingUpdate = nil }
            Button("Homebrew ile Güncelle") {
                if let update = pendingUpdate { Task { await model.upgrade(update) } }
                pendingUpdate = nil
            }
        } message: {
            if let update = pendingUpdate {
                Text("\(update.name): \(update.installedVersion) → \(update.currentVersion). Uygulamanın açık pencerelerini ve çalışmalarını kapatmalısın. Güncelleme Homebrew tarafından yürütülür.")
            }
        }
    }

    private func deleteAllInstallers() {
        Task { await model.deleteInstallers(Set(model.installerFiles.map(\.id))) }
    }

    private var batchTitle: String {
        String(localized: "\(model.checked.count) uygulama kaldırılsın mı?")
    }
    private var batchMessage: String {
        let size = model.catalogQuery.bytes(of: model.checked).formatted(.byteCount(style: .file, spellsOutZero: false))
        let names = model.listedApplications.filter { model.checked.contains($0.id) }.map(\.name)
        let listed = names.prefix(5).joined(separator: ", ") + (names.count > 5 ? "…" : "")
        return listed + "\n\n" + String(localized: "Seçilen uygulamalar (\(size)) ve bulunan tüm ilişkili dosyaları, kullanıcı verileri dahil, kalıcı olarak silinir. Çalışan uygulamalara önce çıkış isteği gönderilir; kapanmayanlar atlanır. Bu işlem geri alınamaz.")
    }

    @ViewBuilder
    private var headingActions: some View {
        HStack(spacing: PocketSpacing.s) {
            if model.batchProgress != nil {
                Button("Durdur") { model.stopUninstallChecked() }
                    .help("Sıradaki uygulamaya geçmeden durur; kalan uygulamalar kurulu kalır")
            }
            if model.showsManager {
                Button { model.showsManager = false } label: { Label("Özet", systemImage: "chevron.left") }
                    .help("Özet ekranına dön")
                switch model.section {
                case .leftovers:
                    ApplicationLeftoversActions(model: leftovers)
                case .updates:
                    if model.checkingUpdates {
                        Button("Denetimi İptal Et") { model.cancelUpdateCheck() }
                    } else {
                        Button("Güncellemeleri Kontrol Et") { Task { await model.checkUpdates() } }
                            .buttonStyle(.pocketPrimary)
                            .disabled(working || model.updateSettings.sources.isEmpty)
                            .help("Seçilen kaynaklarda yeni sürümleri ara")
                    }
                case .installed:
                    Button("Klasör Ekle…") { model.chooseApplicationFolder() }
                        .disabled(working)
                        .help("Standart konumlar dışındaki bir uygulama klasörünü envantere ekle")
                }
            }
            Button {
                Task { await model.load() }
                model.scanInstallers()
            } label: { Label("Yenile", systemImage: "arrow.clockwise") }
            .disabled(working)
            .help("Uygulama envanterini yeniden oku")
        }
    }

    private func lastOperation(_ result: String) -> some View {
        DisclosureGroup {
            ScrollView {
                Text(String(result.prefix(5000)))
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 160)
        } label: {
            // A run that reported a failure is not shown as a success, whatever it managed to remove.
            if model.failure == nil {
                Label("Son işlem tamamlandı", systemImage: PocketTone.success.symbol).foregroundStyle(PocketTone.success.readableTextColor)
            } else {
                Label("Son işlem hatalarla bitti", systemImage: PocketTone.warning.symbol).foregroundStyle(PocketTone.warning.readableTextColor)
            }
        }
        .font(.callout)
        .pocketCard(padding: PocketSpacing.m)
    }

    // MARK: Manager

    private var manager: some View {
        HStack(spacing: 0) {
            List(selection: Binding(get: { model.section }, set: { if let value = $0 { model.section = value } })) {
                ForEach(ApplicationsSection.allCases) { section in
                    Label(section.title, systemImage: section.symbol)
                        .badge(badge(for: section))
                        .tag(section)
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .frame(width: 170)
            .accessibilityLabel("Bölümler")
            Divider()
            Group {
                switch model.section {
                case .installed:
                    ApplicationUninstaller(model: model, working: working, searchFocused: $searchFocused,
                                           review: openPlan, confirmRemoval: {
                                               if PocketConfirmation.removeApplications.isSkipped { model.startUninstallChecked() }
                                               else { confirmBatch = true }
                                           })
                case .updates: updateList.padding(PocketSpacing.l)
                case .leftovers: ApplicationLeftoversSection(model: leftovers).padding(PocketSpacing.l)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .pocketCard(padding: 0, radius: PocketRadius.medium)
    }

    private func badge(for section: ApplicationsSection) -> Int {
        switch section {
        case .installed: model.listedApplications.count
        case .updates: model.availableUpdateCount
        case .leftovers: leftovers.rows.count
        }
    }

    private func openPlan(_ application: InstalledApplication) {
        do { uninstallPlan = try UninstallPlanner.plan(application, others: model.applications) }
        catch { model.failure = error.localizedDescription }
    }

    // MARK: Updates

    private var updateList: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            ApplicationUpdateSourcesView(model: model, working: working)
            HStack(spacing: PocketSpacing.s) {
                if let checked = model.updatesCheckedAt {
                    Text("Son kontrol \(checked.dayAndTime(date: .abbreviated, time: .shortened))")
                } else { Text("Henüz kontrol edilmedi") }
                Spacer(minLength: 0)
                if model.availableUpdateCount > 0 { Text("\(model.availableUpdateCount) güncelleme") }
            }.font(.callout).foregroundStyle(.secondary)
            if model.updateCheckCancelled {
                PocketMessage("Denetim iptal edildi. Tamamlanmış kaynakların sonuçları gösteriliyor.", tone: .warning)
            }
            if model.availableUpdateCount == 0, !model.checkingUpdates {
                ContentUnavailableView {
                    Label(model.updatesCheckedAt == nil ? "Güncellemeleri kontrol et" : "Uygun güncelleme bulunamadı", systemImage: "arrow.triangle.2.circlepath")
                } description: {
                    Text("Kaynak durumlarını kontrol et. Eşleşmeyen, atlanan veya hatalı kaynaklar güncel sayılmaz; kanal ve sistem gereksinimleri uygulanır.")
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: PocketSpacing.s) {
                        ForEach(model.visibleHomebrewUpdates) { update in updateRow(update) }
                        ForEach(model.visibleRemoteUpdates) { update in remoteUpdateRow(update) }
                    }
                }
            }
        }
    }

    private func remoteUpdateRow(_ update: ApplicationUpdateFinding) -> some View {
        HStack(spacing: PocketSpacing.m) {
            PocketAppIcon(url: update.app.url, size: 36)
            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                Text(update.app.name).font(.headline).lineLimit(1)
                Text("\(update.installedVersion) → \(update.availableVersion)").font(.callout).foregroundStyle(.secondary).monospacedDigit()
                Text(update.source.localizedTitle).font(.caption).foregroundStyle(.secondary)
                if let channel = update.release.channel { Text("Kanal: \(channel)").font(.caption).foregroundStyle(.secondary) }
            }
            Spacer(minLength: PocketSpacing.s)
            Button(update.source == .appStore ? "App Store’da Aç" : "Uygulamayı Aç") {
                if let id = update.release.storeID, let url = URL(string: "macappstore://apps.apple.com/\(model.updateSettings.country.lowercased())/app/id\(id)") {
                    NSWorkspace.shared.open(url)
                } else {
                    NSWorkspace.shared.openApplication(at: update.app.url, configuration: .init())
                }
            }.disabled(working)
        }.pocketCard(padding: PocketSpacing.m, radius: PocketRadius.medium)
    }

    private func updateRow(_ update: HomebrewCask) -> some View {
        let app = model.application(for: update)
        let name = app?.name ?? model.casks.first { $0.token == update.token }?.name ?? update.name
        let updating = model.updatingToken == update.token
        return HStack(spacing: PocketSpacing.m) {
            if let app {
                PocketAppIcon(url: app.url, size: 36)
            } else {
                Image(systemName: "shippingbox")
                    .font(.title2)
                    .foregroundStyle(PocketTheme.accent)
                    .frame(width: 36, height: 36)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                Text(name).font(.headline).lineLimit(1)
                Text("\(update.installedVersion) → \(update.currentVersion)")
                    .font(.callout).foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer(minLength: PocketSpacing.s)
            if update.pinned {
                PocketStatusBadge(text: "Sürüm sabitlenmiş" as LocalizedStringKey, systemImage: "pin", tone: .neutral)
                    .help("brew unpin ile sabitlemeyi kaldırmadan güncellenemez")
            }
            if updating {
                ProgressView().controlSize(.small)
                    .accessibilityLabel("Güncelleniyor")
            }
            Button("Güncelle…") { pendingUpdate = update; confirmUpdate = true }
                .disabled(update.pinned || model.updatingToken != nil || model.checkingUpdates)
                .help("\(name) uygulamasını Homebrew ile güncelle")
        }
        .pocketCard(padding: PocketSpacing.m)
        .accessibilityElement(children: .contain)
    }
}
