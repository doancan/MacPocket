import AppKit
import MacPocketCore
import MacPocketProcesses
import MacPocketUI
import SwiftUI
import UniformTypeIdentifiers
import MacPocketShared

struct PocketSettingsView: View {
    var model: PocketModel
    @ObservedObject var loginItem: LoginItemController
    @ObservedObject private var navigation = PocketSettingsNavigation.shared

    var body: some View {
        TabView(selection: $navigation.section) {
            PocketGeneralSettings(model: model, loginItem: loginItem)
                .tabItem { Label("Genel", systemImage: "gearshape") }.tag(PocketSettingsNavigation.Section.general)
            PocketAppearanceSettings()
                .tabItem { Label("Görünüm", systemImage: "paintbrush") }.tag(PocketSettingsNavigation.Section.appearance)
            PocketMonitoringSettings(model: model)
                .tabItem { Label("İzleme", systemImage: "waveform.path.ecg") }.tag(PocketSettingsNavigation.Section.monitoring)
            PocketModuleSettings()
                .tabItem { Label("Modüller", systemImage: "square.grid.3x3") }.tag(PocketSettingsNavigation.Section.modules)
            PocketShortcutSettings(model: model)
                .tabItem { Label("Kısayollar", systemImage: "command") }.tag(PocketSettingsNavigation.Section.shortcuts)
            PocketAdvancedSettings(model: model)
                .tabItem { Label("Gelişmiş", systemImage: "gearshape.2") }.tag(PocketSettingsNavigation.Section.advanced)
        }
        .frame(width: 760, height: 620)
        .onAppear { loginItem.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            loginItem.refresh()
        }
    }
}

/// Shared navigation is transient UI state; it is never included in an exported preference file.
@MainActor final class PocketSettingsNavigation: ObservableObject {
    enum Section: Int { case general,appearance,monitoring,modules,advanced,shortcuts }
    static let shared = PocketSettingsNavigation()
    @Published var section = Section.general
    /// The module Settings › Modules scrolls to and marks, once; set when a link led to a module that is off.
    @Published var highlightedModule: PocketModule?

    func show(_ module: PocketModule?) {
        section = .modules
        highlightedModule = module
    }
}

// MARK: - General

private struct PocketGeneralSettings: View {
    @State private var confirmationsSkipped = false
    @ObservedObject private var modules = PocketModuleRuntime.shared
    var model: PocketModel
    @ObservedObject var loginItem: LoginItemController
    @State private var language = AppLanguage.stored
    @AppStorage(MenuBarPreferences.visibleKey) private var showMenuBar = true
    @AppStorage("MacPocket.menuBarCPU") private var menuBarCPU = true
    @AppStorage(PocketPreferenceKey.showInDock) private var showInDock = true
    @AppStorage(PocketPreferenceKey.showWindowAtLaunch) private var showWindowAtLaunch = true
    @Environment(\.openWindow) private var openWindow
    @AppStorage(PocketPreferenceKey.launchPage) private var launchPage = PocketPage.overview.rawValue
    @AppStorage(PocketPreferenceKey.confirmQuitWhileAwake) private var confirmQuitWhileAwake = true

    var body: some View {
        Form {
            Section {
                Picker("Dil / Language", selection: $language) {
                    ForEach(AppLanguage.allCases) { Text($0.localizedTitle).tag($0) }
                }
                .onChange(of: language) { _, value in value.save(to: .standard) }
                    .pocketMenuPicker()
                if language != PocketRelaunch.languageAtLaunch {
                    HStack {
                        Text("Yeni dil MacPocket yeniden başlatılınca uygulanır.")
                            .font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Button("Yeniden Başlat / Relaunch") { PocketRelaunch.relaunch() }
                    }
                } else {
                    Text("Sistem, macOS dil sırasını izler. Türkçe ve İngilizce desteklenir.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            } header: { Text("Dil") }

            Section {
                Toggle("Oturum açıldığında MacPocket’ı başlat", isOn: Binding(
                    get: { loginItem.status.isRegistered },
                    set: { value in Task { await loginItem.setEnabled(value) } }
                ))
                .disabled(loginItem.isUpdating)
                HStack {
                    if loginItem.isUpdating { ProgressView().controlSize(.small) }
                    Text(loginItemDescription).font(.callout).foregroundStyle(.secondary)
                }
                if loginItem.status == .requiresApproval {
                    Button("Giriş Öğeleri Ayarlarını Aç…") { loginItem.openSystemSettings() }
                }
                if let error = loginItem.error {
                    Label { Text(verbatim: error) } icon: { Image(systemName: "exclamationmark.triangle") }
                        .font(.callout).foregroundStyle(.red).textSelection(.enabled)
                }
                Toggle("Ana pencereyi açılışta göster", isOn: $showWindowAtLaunch)
                Picker("Açılışta açılacak sayfa", selection: $launchPage) {
                    Text("Son açık sayfa").tag(LaunchDestination.lastVisitedSetting)
                    Divider()
                    // A stored page whose module is now off stays listed while selected (it opens Overview).
                    ForEach(PocketPage.allCases.filter {
                        $0.rawValue == launchPage || ModuleVisibility.isVisible(owners: $0.owners, available: modules.available)
                    }) {
                        Text($0.localizedTitle).tag($0.rawValue)
                    }
                    Divider()
                    ForEach(PerformanceTab.allCases) { tab in
                        Text(verbatim: "\(PocketPage.performance.localizedTitle) · \(tab.localizedTitle)").tag(tab.rawValue)
                    }
                }
                    .pocketMenuPicker()
            } header: { Text(String(localized: "Settings.startupSection", defaultValue: "Başlangıç")) }

            Section {
                Toggle("Dock’ta göster", isOn: $showInDock)
                    .disabled(!showMenuBar)
                    .onChange(of: showInDock) { PocketDock.apply() }
                Toggle("Menü çubuğunda MacPocket’ı göster", isOn: $showMenuBar)
                    .onChange(of: showMenuBar) { PocketDock.apply() }
                Toggle("Menü çubuğunda CPU yüzdesini göster", isOn: $menuBarCPU)
                    .disabled(!showMenuBar)
                LabeledContent("Menü çubuğu öğeleri") {
                    Button("İstatistik Çubuğunu Aç…") {
                        model.navigation.openMenuBar()
                        model.openMainWindow?()
                    }
                }
                Text(showMenuBar
                     ? "Pencereyi kapattığında izleme menü çubuğunda sürer. Dock simgesi gizliyken MacPocket’a menü çubuğundan ulaşırsın."
                     : "Menü çubuğu öğesi gizliyken Dock simgesi her zaman gösterilir; böylece MacPocket’a ulaşabilirsin.")
                    .font(.callout).foregroundStyle(.secondary)
            } header: { Text("Dock ve Menü Çubuğu") }

            Section {
                Toggle("Mac uyanık tutulurken çıkmadan önce sor", isOn: $confirmQuitWhileAwake)
                Text("Tamamen kapatmak için MacPocket > MacPocket’tan Çık’ı kullan.")
                    .font(.callout).foregroundStyle(.secondary)
            } header: { Text("Çıkış") }

            UpdateSettingsSection()

            Section {
                LabeledContent("Atlanan onaylar") {
                    Button("Yeniden Sor") { PocketConfirmation.resetAll(); confirmationsSkipped = false }
                        .disabled(!confirmationsSkipped)
                }
                Text("“Bir daha sorma” ile kapattığın onay pencereleri yeniden gösterilir.").font(.callout).foregroundStyle(.secondary)
            } header: { Text("Onaylar") }
            .onAppear { confirmationsSkipped = PocketConfirmation.anySkipped }

            ArchiveSettingsSection()

            Section {
                LabeledContent("Pencere Geçişi") {
                    Button("Pencere Geçişi Ayarlarını Aç…") {
                        model.navigation.open(.windowSwitcher)
                        model.openMainWindow?()
                    }
                }
                LabeledContent("İzinler ve kurulum") {
                    Button("Kurulum Sihirbazını Aç…") { openWindow(id: "onboarding"); NSApp.activate(ignoringOtherApps: true) }
                }
                LabeledContent("Sürüm") {
                    HStack(spacing: PocketSpacing.s) {
                        Text(verbatim: Self.versionDescription).foregroundStyle(.secondary).textSelection(.enabled)
                        Button("Yenilikler…") { showWhatsNew(since: nil, openWindow: openWindow) }
                        Link("Değişiklik Günlüğü", destination: PocketLinks.changelog)
                    }
                }
                OwnUsageRow(runningModules: PocketModule.allCases.filter(modules.isRunning).count)
                Text("MacPocket tüm ölçümleri bu Mac’te tutar; veri göndermez.").font(.callout).foregroundStyle(.secondary)
            } header: { Text("Hakkında") }
        }
        .formStyle(.grouped)
    }

    private static var versionDescription: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? String(localized: "geliştirme")
        let build = info?["CFBundleVersion"] as? String
        return build.map { "\(version) (\($0))" } ?? version
    }

    private var loginItemDescription: LocalizedStringKey {
        switch loginItem.status {
        case .enabled: "macOS kaydı etkin. Sonraki oturum açılışında başlatılır."
        case .notRegistered: "Otomatik başlatma kapalı."
        case .requiresApproval: "Etkinleşmesi için macOS Giriş Öğeleri bölümünde onay gerekiyor."
        case .notFound: "macOS bu uygulamanın giriş kaydını bulamadı."
        case .unknown: "Otomatik başlatma durumu okunamadı."
        }
    }
}

/// What MacPocket itself costs, read every few seconds while this tab is open; nothing runs for it otherwise.
struct OwnUsageRow: View {
    let runningModules: Int
    @State private var usage = OwnProcessUsage.current()
    private static let refreshInterval = Duration.seconds(5)

    var body: some View {
        LabeledContent("MacPocket’in kullanımı") {
            Text(verbatim: summary).foregroundStyle(.secondary).monospacedDigit()
        }
        .help("Bellek, Etkinlik Monitörü’nün Bellek sütunuyla aynı ölçüdür. İşlemci, MacPocket açıldığından beri tek çekirdeğe göre ortalamadır.")
        .task {
            while !Task.isCancelled {
                usage = OwnProcessUsage.current()
                do { try await Task.sleep(for: Self.refreshInterval) } catch { return }
            }
        }
    }

    private var summary: String {
        let modules = String(localized: "\(runningModules) modül açık")
        guard let usage else { return modules }
        var parts = [String(localized: "\(pocketBytes(usage.footprintBytes)) bellek")]
        if let cpu = usage.averageCPUPercent {
            parts.append(String(localized: "ortalama \(pocketPercent(cpu, decimals: true)) işlemci"))
        }
        parts.append(modules)
        return parts.joined(separator: " · ")
    }
}

// MARK: - Appearance

private struct PocketAppearanceSettings: View {
    @AppStorage("MacPocket.appearance") private var appearance = PocketAppearance.defaultValue
    @AppStorage(PocketPreferenceKey.accentStyle) private var accent = PocketAccentStyle.brand
    @AppStorage(PocketPreferenceKey.theme) private var theme = PocketAppTheme.defaultValue
    @AppStorage(PocketPreferenceKey.sidebarIcons) private var sidebarIcons = PocketSidebarIconStyle.standard
    @AppStorage(PocketPreferenceKey.density) private var density = PocketDensity.comfortable
    @AppStorage(PocketPreferenceKey.reduceMotion) private var reduceMotion = false
    @AppStorage(LiquidGlass.preferenceKey) private var liquidGlass = LiquidGlass.enabledByDefault
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency

    var body: some View {
        Form {
            Section {
LabeledContent("Görünüm") {
                    GlassTabBar(tabs: PocketAppearance.allCases.map { GlassTab(id: $0, title: $0.localizedTitle) }, selection: $appearance,
                                label: "Görünüm")
                        .frame(maxWidth: 300)
                }
                Picker("Renk teması", selection: $theme) {
                    ForEach(PocketAppTheme.allCases) { theme in
                        Label { Text(theme.localizedTitle) } icon: {
                            Image(systemName: "circle.fill").foregroundStyle(theme.brand)
                        }
                        .tag(theme)
                    }
                }
                    .pocketMenuPicker()
                LabeledContent("Önizleme") { ThemeSwatches(theme: theme) }
                Picker("Vurgu rengi", selection: $accent) {
                    ForEach(PocketAccentStyle.allCases) { style in
                        Label { Text(style.localizedTitle) } icon: {
                            Image(systemName: "circle.fill")
                                .foregroundStyle(style == .brand ? theme.brand : Color.accentColor)
                        }
                        .tag(style)
                    }
                }
                    .pocketMenuPicker()
                Text("Sistem vurgu rengi, macOS Sistem Ayarları > Görünüm’deki rengi kullanır.")
                    .font(.callout).foregroundStyle(.secondary)
            } header: { Text("Tema") }

            Section {
                LabeledContent("Kenar çubuğu simgeleri") {
                    GlassTabBar(tabs: PocketSidebarIconStyle.allCases.map { GlassTab(id: $0, title: $0.localizedTitle) }, selection: $sidebarIcons,
                                label: "Kenar çubuğu simgeleri")
                        .frame(maxWidth: 300)
                }
                LabeledContent("Kart yoğunluğu") {
                    GlassTabBar(tabs: PocketDensity.allCases.map { GlassTab(id: $0, title: $0.localizedTitle) }, selection: $density,
                                label: "Kart yoğunluğu")
                        .frame(maxWidth: 220)
                }
                Text("Sıkı yoğunluk kart ve sayfa boşluklarını azaltır; küçük ekranlarda daha çok bilgi gösterir.")
                    .font(.callout).foregroundStyle(.secondary)
            } header: { Text("Yerleşim") }

            Section {
                Toggle("Liquid Glass", isOn: $liquidGlass)
                Text(liquidGlass
                     ? "Sekmeler, arama alanları, düğmeler ve yüzen paneller Liquid Glass ile çizilir: arkasındaki içeriği yansıtır, dokunuşa ve sürüklemeye tepki verir."
                     : "MacPocket’in kendi denetimleri ve panelleri opak, düz yüzeylerle çizilir. Kenar çubuğu, araç çubuğu ve menüler gibi sistem öğeleri macOS tarafından her zaman camla çizilir.")
                    .font(.callout).foregroundStyle(.secondary)
                if liquidGlass && systemReduceTransparency {
                    Text("macOS Erişilebilirlik ayarlarında Saydamlığı azalt açık; cam yüzeyler buzlu ve daha az saydam görünür.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            } header: { Text("Malzeme") }

            Section {
                Toggle("Hareketleri azalt", isOn: $reduceMotion)
                    .disabled(systemReduceMotion)
                Text(systemReduceMotion
                     ? "macOS Erişilebilirlik ayarlarında Hareketi azalt açık; sayfa geçişleri ve pencere geçişi animasyonları zaten azaltılıyor."
                     : "Sayfa geçişlerini ve pencere geçişi animasyonlarını sadeleştirir.")
                    .font(.callout).foregroundStyle(.secondary)
            } header: { Text(String(localized: "Settings.motionSection", defaultValue: "Hareket")) }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Monitoring

struct PocketMonitoringSettings: View {
    @Bindable var model: PocketModel
    @ObservedObject private var modules = PocketModuleRuntime.shared
    @AppStorage(ProcessCPUScale.key) private var cpuScale = ProcessCPUScale.defaultValue
    @AppStorage(LongCommandNotifier.enabledKey) private var notifyLongCommands = false
    @AppStorage(PowerHistoryRetention.key) private var historyDays = PowerHistoryRetention.defaultDays
    @AppStorage(ResourceAlertSettings.enabledKey(.lowDisk)) private var alertDisk = false
    @AppStorage(ResourceAlertSettings.enabledKey(.thermal)) private var alertThermal = false
    @AppStorage(ResourceAlertSettings.enabledKey(.memoryPressure)) private var alertMemory = false
    @AppStorage(ResourceAlertSettings.diskThresholdKey) private var diskThreshold = 10.0
    @AppStorage(ResourceAlertSettings.enabledKey(.sustainedCPU)) private var alertCPU = false
    @AppStorage(ResourceAlertSettings.cpuThresholdKey) private var cpuThreshold = 85.0
    @AppStorage(ResourceAlertSettings.cpuMinutesKey) private var cpuMinutes = 5
    @AppStorage(ResourceAlertSettings.enabledKey(.lowBattery)) private var alertBattery = false
    @AppStorage(ResourceAlertSettings.batteryThresholdKey) private var batteryThreshold = 15.0
    @AppStorage(ResourceAlertSettings.enabledKey(.highTemperature)) private var alertTemperature = false
    @ObservedObject private var menuBar = MenuBarSettingsStore.shared
    @State private var notificationsDenied = false

    var body: some View {
        Form {
            Section {
                Picker("Yenileme aralığı", selection: $model.refreshSeconds) {
                    Text("1 saniye").tag(1.0)
                    Text("2 saniye").tag(2.0)
                    Text("5 saniye").tag(5.0)
                    Text("10 saniye").tag(10.0)
                }
                    .pocketMenuPicker()
                Text("Daha uzun aralıklar izleme yükünü azaltır. Pencere kapalıyken menü çubuğu için yalnız sistem özeti güncellenir.")
                    .font(.callout).foregroundStyle(.secondary)
            } header: { Text("Örnekleme") }

            Section {
                Picker("Güç geçmişini sakla", selection: $historyDays) {
                    ForEach(PowerHistoryRetention.dayChoices, id: \.self) { days in
                        Text("\(days) gün").tag(days)
                    }
                }
                    .pocketMenuPicker()
                Text("Pil ve güç olayları dakikada en çok bir kez kaydedilir. Süreyi kısaltmak eski kayıtları siler.")
                    .font(.callout).foregroundStyle(.secondary)
            } header: { Text("Geçmiş") }

            Section {
                alertToggle(.lowDisk, isOn: $alertDisk)
                Picker("Boş alan eşiği", selection: $diskThreshold) {
                    ForEach(ResourceAlertSettings.diskThresholdChoices, id: \.self) { value in
                        Text(verbatim: pocketPercent(value)).tag(value)
                    }
                }
                .disabled(!alertDisk)
                    .pocketMenuPicker()
                alertToggle(.thermal, isOn: $alertThermal)
                alertToggle(.memoryPressure, isOn: $alertMemory)
                alertToggle(.sustainedCPU, isOn: $alertCPU)
                HStack {
                    Picker("Eşik", selection: $cpuThreshold) {
                        ForEach(ResourceAlertSettings.cpuThresholdChoices, id: \.self) { Text(verbatim: pocketPercent($0)).tag($0) }
                    }
                        .pocketMenuPicker()
                    Picker("Süre", selection: $cpuMinutes) {
                        ForEach(ResourceAlertSettings.cpuMinuteChoices, id: \.self) { Text("\($0) dk").tag($0) }
                    }
                        .pocketMenuPicker()
                }
                .disabled(!alertCPU)
                alertToggle(.lowBattery, isOn: $alertBattery)
                Picker("Pil eşiği", selection: $batteryThreshold) {
                    ForEach(ResourceAlertSettings.batteryThresholdChoices, id: \.self) { Text(verbatim: pocketPercent($0)).tag($0) }
                }
                .disabled(!alertBattery)
                    .pocketMenuPicker()
                alertToggle(.highTemperature, isOn: $alertTemperature)
                Text("En sıcak sensör izlenir. İstatistik Çubuğu › Güç ve Fan öğesi sıcaklık gösteriyorsa onun sensörü ve kritik eşiği kullanılır (şu an \(pocketCelsius(MenuBarThresholds.temperatureAlert(menuBar.preferences.settings(for: .power)).critical))).")
                    .font(.callout).foregroundStyle(.secondary)
                if notificationsDenied {
                    HStack {
                        Label("MacPocket’ın bildirim izni kapalı.", systemImage: "bell.slash")
                            .foregroundStyle(.orange)
                        Spacer()
                        Button("Bildirim Ayarlarını Aç…") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                } else if !PocketAlertNotifier.isAvailable {
                    Text("Bildirimler yalnız paketlenmiş MacPocket uygulamasında çalışır.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Text("Koşul sürdükçe her uyarı en çok saatte bir gönderilir.")
                    .font(.callout).foregroundStyle(.secondary)
            } header: { Text("Uyarılar") }

            if modules.available.contains(.forgottenProcesses) {
                ForgottenSettingsSections(service: ForgottenGuardService.shared, host: .app)
            }

            Section {
                Picker("Süreç CPU yüzdesi", selection: $cpuScale) {
                    ForEach(ProcessCPUScale.allCases) { Text($0.title).tag($0) }
                }
                    .pocketMenuPicker()
                Text("Tüm Mac: her süreç %0–100 arasında, tüm çekirdeklere oranla gösterilir. Çekirdek başına: Unix/Linux ve Etkinlik Monitörü gibi; birden çok çekirdeği kullanan süreç %100’ü aşabilir.")
                    .font(.callout).foregroundStyle(.secondary)
                Toggle("Uzun komutlar bitince bildir", isOn: $notifyLongCommands)
                    .onChange(of: notifyLongCommands) { _, enabled in
                        guard enabled else { return }
                        Task {
                            let allowed = await PocketAlertNotifier.requestAuthorization()
                            notificationsDenied = PocketAlertNotifier.isAvailable && !allowed
                        }
                    }
                Text("Terminalde başlatılıp iki dakikayı geçen derleme, test ve paket kurulumları (xcodebuild, swift build, cargo, npm/pnpm/bun install, brew upgrade, docker build, Gradle) bitince bildirim gelir. Sunucular ve arka plan servisleri izlenmez.")
                    .font(.callout).foregroundStyle(.secondary)
            } header: { Text("Görev Yöneticisi") }
        }
        .formStyle(.grouped)
        .task {
            guard alertDisk || alertThermal || alertMemory || alertCPU || alertBattery || alertTemperature else { return }
            notificationsDenied = await PocketAlertNotifier.authorizationDenied()
        }
    }

    private func alertToggle(_ kind: ResourceAlertKind, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) { Text(kind.localizedTitle) }
            .onChange(of: isOn.wrappedValue) { _, enabled in
                guard enabled else { return }
                Task {
                    let allowed = await PocketAlertNotifier.requestAuthorization()
                    notificationsDenied = PocketAlertNotifier.isAvailable && !allowed
                }
            }
    }
}

// MARK: - Advanced

private struct PocketAdvancedSettings: View {
    var model: PocketModel
    @State private var message: PocketSettingsMessage?
    @State private var confirmReset = false
    @State private var confirmClearHistory = false
    @State private var needsRelaunch = false
    @State private var filePanel: NSSavePanel?
    @State private var filePanelAnchor = SettingsFilePanelAnchor()

    var body: some View {
        Form {
            Section {
                LabeledContent("Ayar dosyası") {
                    HStack {
                        Button("Dışa Aktar…", action: exportSettings)
                        Button("İçe Aktar…", action: importSettings)
                    }
                    .disabled(filePanel != nil)
                }
                Text("Görünüm, menü çubuğu, izleme, pencere geçişi ve araç ayarları (fare ve trackpad dahil) JSON dosyasına yazılır. İçe aktarma mevcut ayarların yerini alır.")
                    .font(.callout).foregroundStyle(.secondary)
                LabeledContent("Sıfırla") {
                    Button("Tüm Ayarları Sıfırla…", role: .destructive) { confirmReset = true }
                }
                if let message {
                    PocketMessage(message.text, tone: message.tone)
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(Text(verbatim: message.text))
                }
                if needsRelaunch {
                    HStack {
                        Text("Bazı ayarlar MacPocket yeniden başlatılınca uygulanır.").font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Button("Yeniden Başlat") { PocketRelaunch.relaunch() }
                    }
                }
            } header: { Text("Ayarlar") }

            Section {
                LabeledContent("Güç geçmişi") {
                    Button("Güç Geçmişini Temizle…", role: .destructive) { confirmClearHistory = true }
                        .disabled(model.powerHistory.isEmpty)
                }
                LabeledContent("Veri konumu") {
                    Button("Finder’da Göster", action: revealDataFolder)
                }
                Text("MacPocket tüm ölçümleri bu Mac’te tutar; veri göndermez.").font(.callout).foregroundStyle(.secondary)
            } header: { Text("Veriler") }
        }
        .formStyle(.grouped)
        .background { SettingsFilePanelWindowReader(anchor: filePanelAnchor).frame(width: 0,height: 0).accessibilityHidden(true) }
        .onDisappear {
            let panel = filePanel
            filePanel = nil
            panel?.cancel(nil)
            panel?.orderOut(nil)
        }
        .confirmationDialog("Tüm ayarlar sıfırlansın mı?", isPresented: $confirmReset) {
            Button("Ayarları Sıfırla", role: .destructive, action: resetSettings)
        } message: {
            Text("Görünüm, menü çubuğu, izleme, pencere geçişi ve araç ayarları (fare ve trackpad dahil) varsayılanlara döner. Dil seçimi, geçmişler ve kurulum bilgileri korunur.")
        }
        .confirmationDialog("Güç geçmişi temizlensin mi?", isPresented: $confirmClearHistory) {
            Button("Geçmişi Temizle", role: .destructive) {
                Task {
                    await model.clearPowerHistory()
                    message = model.powerHistoryError.map { PocketSettingsMessage(verbatim: $0, tone: .critical) }
                        ?? PocketSettingsMessage(key: "Güç geçmişi temizlendi.", tone: .success)
                }
            }
        } message: {
            Text("Kaydedilen pil ve güç olayları silinir. Bu işlem geri alınamaz.")
        }
    }

    private func exportSettings() {
        guard filePanel == nil else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = String(localized: "MacPocket Ayarları") + ".json"
        panel.prompt = String(localized: "Dışa Aktar")
        #if DEBUG
        SwitcherTransferRuntimeAudit.prepareFilePanelForAudit(panel)
        #endif
        presentFilePanel(panel) {
            guard let url = panel.url else { return }
            do {
                let data = try SettingsTransfer.exportData(from: SettingsTransfer.currentValues(.standard, domain: PocketDefaults.domain, policy: .app), policy: .app)
                try data.write(to: url, options: .atomic)
                message = PocketSettingsMessage(key: "Ayarlar dışa aktarıldı.", tone: .success)
            } catch {
                message = PocketSettingsMessage(verbatim: error.localizedDescription, tone: .critical)
            }
        }
    }

    private func importSettings() {
        guard filePanel == nil else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.prompt = String(localized: "İçe Aktar")
        #if DEBUG
        SwitcherTransferRuntimeAudit.prepareFilePanelForAudit(panel)
        #endif
        presentFilePanel(panel) {
            guard let url = panel.url else { return }
            do {
                let data = try SettingsTransfer.readImportData(from: url)
                try SettingsTransfer.importAndApply(data,to: .standard,domain: PocketDefaults.domain,policy: .app)
                settingsDidChange()
                message = PocketSettingsMessage(key: "Ayarlar içe aktarıldı.", tone: .success)
            } catch {
                message = PocketSettingsMessage(verbatim: error.localizedDescription, tone: .critical)
            }
        }
    }

    private func presentFilePanel(_ panel: NSSavePanel,accepted: @escaping @MainActor () -> Void) {
        guard filePanel == nil,let window = filePanelAnchor.view?.window else {
            message = PocketSettingsMessage(key: "Dosya seçicisi açılamadı. Ayarlar penceresinde yeniden dene.",tone: .critical)
            return
        }
        filePanel = panel
        panel.beginSheetModal(for: window) { response in
            panel.orderOut(nil)
            guard filePanel === panel else { return }
            filePanel = nil
            if response == .OK { accepted() }
            else if response != .cancel {
                message = PocketSettingsMessage(key: "Dosya seçicisi açılamadı. Ayarlar penceresinde yeniden dene.",tone: .critical)
            }
        }
    }

    private func resetSettings() {
        SettingsTransfer.reset(.standard, domain: PocketDefaults.domain, policy: .app)
        settingsDidChange()
        message = PocketSettingsMessage(key: "Tüm ayarlar varsayılanlara döndü.", tone: .success)
    }

    /// Most settings follow UserDefaults live; these are read once and are refreshed here.
    private func settingsDidChange() {
        model.refreshSeconds = RefreshInterval.seconds(from: .standard)
        PocketDock.apply()
        needsRelaunch = true
    }

    private func revealDataFolder() {
        let folder = PocketIdentity.supportDirectory
        if FileManager.default.fileExists(atPath: folder.path) {
            NSWorkspace.shared.activateFileViewerSelecting([folder])
        } else {
            NSWorkspace.shared.open(folder.deletingLastPathComponent())
        }
    }
}

@MainActor private final class SettingsFilePanelAnchor { weak var view: NSView? }
private struct SettingsFilePanelWindowReader: NSViewRepresentable {
    let anchor: SettingsFilePanelAnchor
    func makeNSView(context: Context) -> NSView { let view = NSView();anchor.view = view;return view }
    func updateNSView(_ nsView: NSView,context: Context) { anchor.view = nsView }
}

private struct PocketSettingsMessage {
    let text: String
    let tone: PocketTone

    init(key: String.LocalizationValue, tone: PocketTone) {
        text = String(localized: key)
        self.tone = tone
    }

    init(verbatim: String, tone: PocketTone) {
        text = verbatim
        self.tone = tone
    }
}

/// The surfaces and brand colors of a theme, drawn as a miniature card on its canvas, in the current
/// appearance.
private struct ThemeSwatches: View {
    let theme: PocketAppTheme

    var body: some View {
        HStack(spacing: PocketSpacing.s) {
            RoundedRectangle(cornerRadius: PocketRadius.small, style: .continuous)
                .fill(theme.background)
                .frame(width: 96, height: 44)
                .overlay {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(theme.panel)
                        .padding(6)
                        .overlay(alignment: .leading) {
                            HStack(spacing: 5) {
                                Circle().fill(theme.brand).frame(width: 12, height: 12)
                                Capsule().fill(theme.brandSecondary).frame(width: 26, height: 5)
                            }
                            .padding(.leading, 12)
                        }
                }
                .overlay { RoundedRectangle(cornerRadius: PocketRadius.small, style: .continuous).strokeBorder(PocketTheme.line) }
            Capsule().fill(theme.brandGradient).frame(width: 60, height: 12)
        }
        .accessibilityHidden(true)
    }
}
