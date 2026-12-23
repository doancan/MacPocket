import AppKit
import MacPocketAIUsage
import MacPocketCore
import MacPocketUI
import SwiftUI
import UsageCore
import MacPocketShared

/// The AI usage window's content while its module is on; the window closes when the module is turned off.
struct AIUsageWindowContent: View {
    @ObservedObject private var modules = PocketModuleRuntime.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            if modules.available.contains(.aiUsage) { AIUsageSettingsView() } else { Color.clear }
        }
        .onChange(of: modules.available.contains(.aiUsage), initial: true) { _, on in
            if !on { dismiss() }
        }
    }
}

struct AIUsageSettingsView: View {
    var embedded = false
    @ObservedObject var service = AIUsageService.shared
    @ObservedObject private var bar = MenuBarSettingsStore.shared
    @State private var page = AIUsageWorkspacePage.overview
    @State private var adding = false
    @State private var customizing = false
    @State private var removing: AIUsageAccount?
    @State private var error: String?
    /// Notifications were turned off for MacPocket in System Settings, so the quota alerts cannot be shown.
    @State private var notificationsDenied = false
    @FocusState private var editingName: AIUsageAccount.ID?
    /// Names being typed, saved when the field is submitted or loses focus rather than on every keystroke.
    @State private var nameDrafts: [AIUsageAccount.ID: String] = [:]
    @Environment(\.openWindow) private var openWindow

    init(embedded: Bool = false, service: AIUsageService = .shared, initiallyAdding: Bool = false,
         page: AIUsageWorkspacePage = .overview) {
        self.embedded = embedded
        self.service = service
        _adding = State(initialValue: initiallyAdding)
        _page = State(initialValue: page)
    }

    var body: some View {
        Group {
            if embedded {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Birden çok Claude, Codex, Grok, Antigravity ve GLM hesabını ayrı kotalarla takip et.")
                        .font(.callout).foregroundStyle(.secondary)
                    Button("Hesapları ve Kota Ayarlarını Aç") { openWindow(id: "ai-usage") }
                }
            } else {
                workspace
            }
        }
        .sheet(isPresented: $adding) { AIUsageAddAccountSheet(service: service) }
        .sheet(isPresented: $customizing) { AIUsageCustomizeSheet(service: service) }
        .onAppear(perform: takeCustomizeRequest)
        .onReceive(NotificationCenter.default.publisher(for: AIUsageIntegration.customizeNotification)) { _ in
            takeCustomizeRequest()
        }
        .confirmationDialog("Hesap takibi kaldırılsın mı?", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        )) {
            Button("Takibi Kaldır", role: .destructive) {
                if let removing { service.remove(removing.id) }
                removing = nil
            }
        } message: { Text("Bu işlem hesabı MacPocket listesinden kaldırır. CLI oturumu kendi uygulamasında yönetilir.") }
    }

    private var workspace: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("AI Kullanımı").font(.system(size: 25, weight: .semibold))
                    Text("Hesapların ve limitlerin, tek bakışta.").font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button { Task { await service.refresh(manual: true) } } label: { Label("Yenile", systemImage: "arrow.clockwise") }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).disabled(!service.active || !service.refreshing.isEmpty)
                    .help(service.refreshHelp)
                Button("Limitleri Özelleştir", systemImage: "checklist") { customizing = true }
                    .disabled(service.enabledAccounts.isEmpty)
                Button("Hesap Ekle", systemImage: "plus") { adding = true }.buttonStyle(.pocketPrimary)
            }.padding(.horizontal, 22).padding(.top, 22).padding(.bottom, 16)
            Picker("Kota görünümü", selection: $page) {
                ForEach(AIUsageWorkspacePage.allCases) { Text($0.title).tag($0) }
            }.pickerStyle(.segmented).labelsHidden().padding(.horizontal, 22).padding(.bottom, 14)
            Divider()
            Group {
                switch page {
                case .overview: AIUsageDashboardView(service: service, onAdd: { adding = true }, onCustomize: { customizing = true },
                                                     onRemove: { removing = $0 })
                case .accounts: Form { accountSection }.formStyle(.grouped)
                    // Leaving a name field (or the page) saves what was typed in it.
                    .onChange(of: editingName) { previous, _ in
                        if let previous { commitName(of: previous) }
                    }
                    .onDisappear { for id in Array(nameDrafts.keys) { commitName(of: id) } }
                case .settings: Form { quotaSettings }.formStyle(.grouped)
                    .task(id: service.settings.alertsEnabled) { await checkNotificationPermission() }
                    // Coming back from System Settings shows the change at once.
                    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                        Task { await checkNotificationPermission() }
                    }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack(spacing: 12) {
                if service.active {
                    Text("Abonelik kotası · API harcaması dahil değil.").font(.caption).foregroundStyle(.secondary)
                } else {
                    Label("Takip duraklatıldı", systemImage: "pause.circle").font(.caption).foregroundStyle(.secondary)
                    Button("Takibi Başlat") { AIUsageIntegration.shared.enableMenuBar() }.controlSize(.small)
                }
                Spacer()
                Picker("Yüzde gösterimi", selection: setting(\.mode)) {
                    ForEach(AIUsageDisplayMode.allCases) { Text($0.localizedTitle).tag($0) }
                }.labelsHidden().pocketMenuPicker().fixedSize().controlSize(.small)
            }.padding(.horizontal, 22).padding(.vertical, 12)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var accountSection: some View {
        Section {
            HStack {
                Text("Bu Mac’te giriş yapılmış Claude ve Codex hesapları kendiliğinden eklenir; kaldırdığın hesap geri gelmez. Başka bir hesabı adıyla ve oturum kaynağıyla ekleyebilirsin.")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
            }
            if service.settings.accounts.isEmpty {
                Text("Henüz hesap eklenmedi.").foregroundStyle(.secondary)
            }
            ForEach(service.settings.accounts) { account in
                accountRow(account)
            }
        } header: { Text("AI Hesapları") }
    }

    @ViewBuilder private var quotaSettings: some View {

        Section {
            Toggle("Menü çubuğunda göster", isOn: Binding(get: {
                bar.preferences.visible && bar.preferences.enabled.contains(.aiUsage)
            }, set: { enabled in
                var preferences = bar.preferences
                if enabled { preferences.enabled.insert(.aiUsage); preferences.visible = true }
                else { preferences.enabled.remove(.aiUsage) }
                bar.preferences = preferences
            }))
            Picker("Yüzde gösterimi", selection: setting(\.mode)) {
                ForEach(AIUsageDisplayMode.allCases) { Text($0.localizedTitle).tag($0) }
            }
                .pocketMenuPicker()
            Picker("Menü çubuğu görünümü", selection: Binding(
                get: { bar.preferences.settings(for: .aiUsage).style },
                set: { value in var s = bar.preferences.settings(for: .aiUsage); s.style = value; bar.preferences.modules[.aiUsage] = s }
            )) {
                Text("Hesap adları ve yüzdeler").tag(MenuBarDisplayStyle.value)
                Text("Yalnız simge").tag(MenuBarDisplayStyle.icon)
            }
                .pocketMenuPicker()
            Toggle("Kota eşiğine göre renklendir", isOn: Binding(
                get: { bar.preferences.settings(for: .aiUsage).colorMode == .thresholds },
                set: { value in var s = bar.preferences.settings(for: .aiUsage); s.colorMode = value ? .thresholds : .monochrome; bar.preferences.modules[.aiUsage] = s }
            ))
            Text("İşaretlenen ilk üç hesap menü çubuğunda gösterilir; tüm hesaplar ayrıntı panelinde bulunur.")
                .font(.caption).foregroundStyle(.secondary)
            Toggle("Yüzen kota panelini göster", isOn: setting(\.floatingPanel))
            if service.settings.floatingPanel {
                Toggle("Yüzen paneli yatay yerleştir", isOn: setting(\.floatingHorizontal))
            }
        } header: { Text("Gösterim") }

        Section {
            Picker("Kota yenileme aralığı", selection: setting(\.refreshMinutes)) {
                Text("5 dakika").tag(5)
                Text("10 dakika").tag(10)
                Text("15 dakika").tag(15)
                Text("30 dakika").tag(30)
                Text("60 dakika").tag(60)
            }
                .pocketMenuPicker()
            Toggle("Süresi dolan Claude oturumlarını yenile", isOn: setting(\.renewsExpiredSessions))
            Text("Bir Claude hesabının oturumu süresi dolunca Claude Code o hesap için kısa bir yanıtla oturumunu yeniler; hesap başına en çok saatte bir, yalnız kullanılmayan hesaplarda olur. Bu yanıt çok küçük bir kota harcar.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Şimdi Yenile", systemImage: "arrow.clockwise") { Task { await service.refresh(manual: true) } }
                    .disabled(!service.active || !service.refreshing.isEmpty || service.enabledAccounts.isEmpty)
                    .help(service.refreshHelp)
                if !service.refreshing.isEmpty { ProgressView().controlSize(.small) }
            }
            Text("Sağlayıcının bekleme süresi dolmadan yeni istek gönderilmez. Bağlantı sorunu varsa son değerlerin durumu belirtilir.")
                .font(.caption).foregroundStyle(.secondary)
        } header: { Text("Yenileme") }

        Section {
            Toggle("Kota eşiklerinde bildirim gönder", isOn: Binding(
                get: { service.settings.alertsEnabled },
                set: { enabled in
                    if !enabled { var s = service.settings; s.alertsEnabled = false; service.setSettings(s) }
                    else {
                        Task {
                            let allowed = await AIUsageIntegration.shared.requestAlerts()
                            var s = service.settings
                            s.alertsEnabled = allowed
                            service.setSettings(s)
                            if !allowed { error = String(localized: "Bildirim izni verilmedi. Sistem Ayarları’ndan MacPocket bildirimlerini açabilirsin.") }
                        }
                    }
                }
            ))
            if service.settings.alertsEnabled && notificationsDenied {
                AIUsageNotificationsDeniedRow()
            }
            Stepper(value: setting(\.warning), in: 1...98, step: 1) {
                let percent = AIUsageService.percent(service.settings.warning)
                Text("Uyarı: kullanılan \(percent)")
            }
            Stepper(value: setting(\.critical), in: (service.settings.warning + 1)...100, step: 1) {
                let percent = AIUsageService.percent(service.settings.critical)
                Text("Kritik: kullanılan \(percent)")
            }
            Toggle("Kritik kota sıfırlanınca bildir", isOn: setting(\.resetAlertsEnabled))
                .disabled(!service.settings.alertsEnabled)
            Toggle("Gizli limitler için de bildir", isOn: setting(\.alertsForHiddenLimits))
                .disabled(!service.settings.alertsEnabled)
            Text("Hem menü çubuğundan hem panellerden gizlenen limitler yalnız bu seçenek açıkken bildirim gönderir; yalnız birinden gizlenen limitler bildirmeye devam eder.")
                .font(.caption).foregroundStyle(.secondary)
            Text("Bildirimler her hesap ve kota dönemi için ayrı takip edilir.").font(.caption).foregroundStyle(.secondary)
        } header: { Text("Uyarılar") }

        Section {
            Text("Claude profilleri ayrı yapılandırma klasörleriyle açılır. MacPocket oturum verisini ilgili CLI veya Anahtar Zinciri kaydından okur.")
                .font(.callout).foregroundStyle(.secondary)
            Text("Abonelik kotası gösterilir; API harcaması ve Grok web kotası farklı olabilir.")
                .font(.caption).foregroundStyle(.secondary)
            Text("Kota bağlantıları sağlayıcıların herkese açık API sözleşmesinde yer almaz; sağlayıcı değişiklikleri erişimi etkileyebilir.")
                .font(.caption).foregroundStyle(.secondary)
            Button("Tanılama Özetini Kopyala") { AIUsageIntegration.shared.copyDiagnostics() }
                .help("Tanılama özeti oturum anahtarı içermez.")
            if let error = error ?? service.storageError { Text(error).foregroundStyle(PocketTone.warning.readableTextColor).font(.callout) }
        } header: { Text("Oturum ve Tanılama") }
    }

    private func checkNotificationPermission() async {
        notificationsDenied = service.settings.alertsEnabled ? await PocketAlertNotifier.authorizationDenied() : false
    }

    /// Saves a typed name; an empty one is dropped and the stored name shows again.
    private func commitName(of id: AIUsageAccount.ID) {
        guard let draft = nameDrafts.removeValue(forKey: id),
              var account = service.settings.accounts.first(where: { $0.id == id }), account.name != draft else { return }
        account.name = draft
        service.update(account)
    }

    private func takeCustomizeRequest() {
        guard !embedded, AIUsageIntegration.customizeRequested else { return }
        AIUsageIntegration.customizeRequested = false
        customizing = true
    }

    private func setting<Value>(_ path: WritableKeyPath<AIUsageSettings, Value>) -> Binding<Value> {
        Binding(get: { service.settings[keyPath: path] }, set: { value in
            var updated = service.settings
            updated[keyPath: path] = value
            service.setSettings(updated)
        })
    }

    private func accountRow(_ account: AIUsageAccount) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Toggle(account.provider.localizedTitle, isOn: Binding(get: {
                    service.settings.accounts.first { $0.id == account.id }?.enabled ?? false
                }, set: { enabled in var a = account
                a.enabled = enabled
                service.update(a) }))
                .pocketSwitch().labelsHidden()
                .accessibilityLabel(account.provider.localizedTitle + ": " + account.name)
                AIUsageProviderIcon(provider: account.provider, size: 20)
                VStack(alignment: .leading, spacing: 2) {
                    TextField("Hesap adı", text: Binding(get: {
                        nameDrafts[account.id] ?? service.settings.accounts.first { $0.id == account.id }?.name ?? account.name
                    }, set: { nameDrafts[account.id] = $0 }))
                    .onSubmit { commitName(of: account.id) }
                    .font(.headline).textFieldStyle(.plain).labelsHidden().multilineTextAlignment(.leading)
                    .focused($editingName, equals: account.id)
                    // An inline name reads as a label until focused; the ring shows it is being edited.
                    .pocketFocusRing(editingName == account.id, in: RoundedRectangle(cornerRadius: PocketRadius.small))
                    Text(account.provider.localizedTitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("Menüde", isOn: Binding(get: {
                    service.settings.accounts.first { $0.id == account.id }?.showInMenuBar ?? false
                }, set: { shown in var a = account
                a.showInMenuBar = shown
                service.update(a) }))
                .toggleStyle(.checkbox)
                Button { removing = account } label: { Label("Hesap Takibini Kaldır", systemImage: "minus.circle") }
                    .labelStyle(.iconOnly).buttonStyle(.borderless)
            }
            HStack(alignment: .firstTextBaseline) {
                let snapshot = service.snapshot(for: account)
                Label {
                    Text(AIUsageText.status(snapshot)).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: AIUsagePalette.symbol(snapshot))
                        .foregroundStyle(AIUsageText.needsAttention(snapshot) ? AIUsagePalette.paceWarning : AIUsagePalette.secondaryText)
                }
                .font(.caption).foregroundStyle(AIUsagePalette.secondaryText)
                Spacer()
                // Signing in again only helps an account whose session is missing or could not be renewed; for a
                // missing folder it would recreate the folder, so removal (confirmed) is offered instead.
                if snapshot?.status == .sourceMissing {
                    Button("Takibi Kaldır", role: .destructive) { removing = account }
                } else if case .claudeProfile = account.source, AIUsageText.needsAttention(snapshot) || snapshot == nil {
                    Button("Profile Giriş Yap") {
                        do { try AIUsageIntegration.shared.beginClaudeLogin(account) }
                        catch { self.error = String(localized: "Giriş penceresi açılamadı. Claude Code’un kurulu olduğunu kontrol et.") }
                    }
                }
                Button("Yenile") { Task { await service.refresh(manual: true, only: account.id) } }
                    .disabled(!service.active || !account.enabled || service.refreshing.contains(account.id))
            }
            DisclosureGroup("Oturum Kaynağı") {
                Text(account.source.location).font(.caption.monospaced()).textSelection(.enabled)
                    .lineLimit(2).truncationMode(.middle)
                Text(account.provider.loginHelp).font(.caption).foregroundStyle(.secondary)
            }
            .font(.caption)
        }
        .padding(.vertical, 4)
    }
}

struct AIUsageAddAccountSheet: View {
    @ObservedObject var service: AIUsageService
    @Environment(\.dismiss) private var dismiss
    @State private var provider: AIUsageProvider
    @State private var name = ""
    @State private var newProfile = false
    @State private var selectedPath = ""
    @State private var keychainID = ""
    @State private var apiKey = ""
    @State private var region = ZAIRegion.global
    @State private var entries: [ClaudeKeychainEntry] = []
    @State private var error: String?
    @State private var newID = UUID()

    init(service: AIUsageService, provider: AIUsageProvider = .claude) {
        self.service = service
        _provider = State(initialValue: provider)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                AIUsageProviderIcon(provider: provider, size: 28)
                Text("AI Hesabı Ekle").font(.title2.bold())
            }
            HStack(spacing: 8) {
                ForEach(AIUsageProvider.allCases) { item in
                    Button { provider = item } label: {
                        HStack(spacing: 7) {
                            AIUsageProviderIcon(provider: item, size: 16)
                            Text(item.localizedTitle).font(.system(size: 12, weight: .medium))
                        }.padding(.vertical, 10).frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(provider == item ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(provider == item ? Color.accentColor.opacity(0.5) : Color.clear) }
                    }.buttonStyle(.plain).accessibilityAddTraits(provider == item ? [.isSelected] : [])
                }
            }
            // A name that wraps makes every button as tall as its own.
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel("Sağlayıcı")
            Form {
                TextField("Hesap adı (ör. Kişisel, İş)", text: $name)
                if provider == .claude {
                    Picker("Claude hesabı", selection: $newProfile) {
                        Text("Mevcut hesabı kullan").tag(false)
                        Text("Yeni hesaba giriş yap").tag(true)
                    }.pickerStyle(.segmented)
                    if newProfile {
                        Text("Bu hesap için ayrı bir profil klasörü oluşturulur. Giriş Claude Code’un kendi penceresinde tamamlanır.")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        ClaudeProfileSelector(directory: $selectedPath, accounts: service.settings.accounts, home: profileHome)
                        DisclosureGroup("Gelişmiş: Anahtar Zinciri") {
                            Picker("Anahtar Zinciri kaydı", selection: $keychainID) {
                                Text("Profilin kendi oturumunu bul").tag("")
                                ForEach(entries) { Text($0.service).tag($0.id) }
                            }
                                .pocketMenuPicker()
                        }.font(.caption)
                    }
                } else if provider == .antigravity {
                    Text("Antigravity oturumu Anahtar Zinciri’nden okunur; giriş Antigravity uygulamasında veya agy ile yapılır.")
                        .font(.caption).foregroundStyle(.secondary)
                } else if provider == .glm {
                    SecureField("API anahtarı", text: $apiKey)
                    Picker("Bölge", selection: $region) {
                        Text("Uluslararası (api.z.ai)").tag(ZAIRegion.global)
                        Text("Çin (open.bigmodel.cn)").tag(ZAIRegion.china)
                    }
                        .pocketMenuPicker()
                    Text(provider.loginHelp).font(.caption).foregroundStyle(.secondary)
                } else {
                    pathPicker(directory: false)
                    Button("Geçerli CLI oturumunu kullan") {
                        selectedPath = provider == .codex ? FileCodexAuthReader.defaultURL.path : FileGrokAuthReader.defaultURL.path
                    }
                    Text(provider.loginHelp).font(.caption).foregroundStyle(.secondary)
                }
                if let error { Text(error).foregroundStyle(PocketTone.warning.readableTextColor).font(.callout) }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Vazgeç", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(provider == .claude && newProfile ? "Ekle ve Giriş Yap" : "Hesabı Ekle") { add() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              || provider == .glm && apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24).frame(width: 600)
        .task { entries = await Task.detached(priority: .userInitiated) { AIUsageCredentials.claudeEntries() }.value }
        .onChange(of: provider) { _, _ in selectedPath = ""; keychainID = ""; apiKey = ""; error = nil }
        .onChange(of: selectedPath) { _, _ in keychainID = ""; error = nil }
    }

    private var profileHome: URL {
        #if DEBUG
        if AIUsageFixtures.requested { return AIUsageFixtures.profileSearchHome }
        #endif
        return FileManager.default.homeDirectoryForCurrentUser
    }

    private func pathPicker(directory: Bool) -> some View {
        HStack {
            Text(selectedPath.isEmpty ? String(localized: "Oturum kaynağı seçilmedi") : selectedPath)
                .font(.caption.monospaced()).lineLimit(1).truncationMode(.middle)
            Spacer()
            Button(directory ? "Klasör Seç…" : "auth.json Seç…") {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = directory
                panel.canChooseFiles = !directory
                panel.allowsMultipleSelection = false
                panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser
                if panel.runModal() == .OK, let url = panel.url { selectedPath = url.path }
            }
        }
    }
    private func add() {
        if provider == .glm { return addKeyed() }
        let source: AIUsageSource
        if provider == .claude {
            if newProfile {
                let path = FileManager.default.homeDirectoryForCurrentUser.appending(path: PocketIdentity.supportPathInHome)
                    .appending(path: "AIUsage/ClaudeProfiles/\(newID.uuidString)").path
                source = .claudeProfile(directory: path, service: nil)
            } else {
                let input = selectedPath.trimmingCharacters(in: .whitespacesAndNewlines)
                let selected = entries.first { $0.id == keychainID }
                if input.isEmpty {
                    source = .claudeKeychain(service: selected?.service ?? "Claude Code-credentials", account: selected?.account ?? NSUserName())
                } else {
                    guard let folder = ClaudeProfileDiscovery.folderURL(input, home: profileHome) else {
                        error = String(localized: "Geçerli bir klasör yolu gir veya listeden bir profil seç.")
                        return
                    }
                    var isDirectory: ObjCBool = false
                    guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else {
                        error = String(localized: "Bu klasör bulunamadı. Yolu kontrol et veya Klasör Seç’i kullan.")
                        return
                    }
                    source = selected.map { .claudeProfile(directory: folder.path, service: $0.service) }
                        ?? ClaudeProfileDiscovery.source(for: folder, home: profileHome, entries: entries)
                }
            }
        } else if provider == .antigravity {
            source = .antigravityKeychain
        } else {
            guard !selectedPath.isEmpty else { error = String(localized: "Önce bu hesabın auth.json dosyasını seç."); return }
            source = provider == .codex ? .codexFile(path: selectedPath) : .grokFile(path: selectedPath)
        }
        let account = AIUsageAccount(id: newID, name: name.trimmingCharacters(in: .whitespacesAndNewlines), source: source)
        guard service.add(account) else { error = String(localized: "Bu oturum kaynağı zaten ekli veya hesap bilgileri geçersiz."); return }
        AIUsageIntegration.shared.enableMenuBar()
        if provider == .claude && newProfile {
            do { try AIUsageIntegration.shared.beginClaudeLogin(account) }
            catch { /* The account remains available with its Profile Login action. */ }
        }
        dismiss()
    }

    private func addKeyed() {
        guard let key = AIUsageKeyStore.validated(apiKey) else {
            error = String(localized: "Geçerli bir API anahtarı gir: boşluk içermeyen tek bir değer.")
            return
        }
        let account = AIUsageAccount(id: newID, name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                                     source: .zaiKey(reference: newID, region: region))
        do {
            guard try service.add(account, key: key) else {
                error = String(localized: "Bu oturum kaynağı zaten ekli veya hesap bilgileri geçersiz.")
                return
            }
        } catch {
            self.error = String(localized: "API anahtarı Anahtar Zinciri’ne kaydedilemedi.")
            return
        }
        apiKey = ""
        AIUsageIntegration.shared.enableMenuBar()
        dismiss()
    }
}

enum AIUsageWorkspacePage: String, CaseIterable, Identifiable {
    case overview, accounts, settings
    var id: String { rawValue }
    var title: String {
        switch self {
        case .overview: String(localized: "Genel Bakış")
        case .accounts: String(localized: "Hesaplar")
        case .settings: String(localized: "Ayarlar")
        }
    }
}

/// The page's customize list in a sheet, so the overview stays as it was behind it.
private struct AIUsageCustomizeSheet: View {
    @ObservedObject var service: AIUsageService
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Limitleri Özelleştir").font(.title2.bold()).padding([.horizontal, .top], 24).padding(.bottom, 12)
            ScrollView { AIUsageLimitCustomizeList(service: service).padding(.horizontal, 24).padding(.bottom, 16) }
            Divider()
            HStack {
                Spacer()
                Button("Bitti") { dismiss() }.keyboardShortcut(.defaultAction)
            }.padding(.horizontal, 24).padding(.vertical, 14)
        }
        .frame(width: 520, height: 560)
    }
}

/// Quota alerts are on but macOS does not let MacPocket show notifications.
struct AIUsageNotificationsDeniedRow: View {
    var body: some View {
        HStack {
            AIUsageNoticeLabel(text: String(localized: "MacPocket’ın bildirim izni kapalı; kota uyarıları gösterilemiyor."),
                               symbol: "bell.slash")
            Button("Bildirim Ayarlarını Aç…") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                    NSWorkspace.shared.open(url)
                }
            }
        }
    }
}
