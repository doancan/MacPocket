import AppKit
import MacPocketCore
import MacPocketProcesses
import MacPocketUI
import SwiftUI
import UniformTypeIdentifiers
import MacPocketShared

/// The Settings window: its pages in a sidebar, like System Settings, with a search that finds single settings.
struct PocketSettingsView: View {
    var model: PocketModel
    @ObservedObject var loginItem: LoginItemController
    @ObservedObject private var navigation = PocketSettingsNavigation.shared

    var body: some View {
        NavigationSplitView {
            PocketSettingsSidebar(navigation: navigation) { model.show(setting: $0) }
        } detail: {
            page(navigation.section)
                .navigationTitle(navigation.section.title)
        }
        .frame(width: 880, height: 620)
        .onAppear { loginItem.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            loginItem.refresh()
        }
    }

    @ViewBuilder private func page(_ section: PocketSettingsNavigation.Section) -> some View {
        switch section {
        case .general: PocketSettingsPage(page: section) { PocketGeneralSettings(model: model, loginItem: loginItem) }
        case .appearance: PocketSettingsPage(page: section) { PocketAppearanceSettings() }
        case .monitoring: PocketSettingsPage(page: section) { PocketMonitoringSettings(model: model) }
        // Modules sets up its own page: it clears its module filter before a row is shown.
        case .modules: PocketModuleSettings()
        case .shortcuts: PocketSettingsPage(page: section) { PocketShortcutSettings(model: model) }
        case .advanced: PocketSettingsPage(page: section) { PocketAdvancedSettings(model: model) }
        }
    }
}

/// Shared navigation is transient UI state; it is never included in an exported preference file.
@MainActor final class PocketSettingsNavigation: ObservableObject {
    /// The pages, in sidebar order.
    enum Section: Int, CaseIterable { case general, appearance, monitoring, modules, shortcuts, advanced }
    static let shared = PocketSettingsNavigation()
    @Published var section = Section.general
    /// The row a page scrolls to and marks for a moment, once; the page clears it when it takes it.
    @Published var highlight: Highlight?

    /// A row to show and what VoiceOver says about it, since the mark is only a color. Every request is new, so the
    /// same row shown twice is shown twice.
    struct Highlight: Equatable {
        let id: String
        let announcement: String
        private let request = UUID()
        private let requested: ContinuousClock.Instant
        /// How long a window may take to open and show the row. Without a limit, a request whose window never opened
        /// would mark its row whenever the person opens that window next.
        private static let lifetime = Duration.seconds(10)

        init(id: String, announcement: String, requested: ContinuousClock.Instant = .now) {
            self.id = id
            self.announcement = announcement
            self.requested = requested
        }

        func isExpired(at now: ContinuousClock.Instant = .now) -> Bool { now - requested > Self.lifetime }
    }

    /// Settings › Modules, with `module` marked: where a link to a module that is off leads.
    func show(_ module: PocketModule?) {
        section = .modules
        guard let module else { return }
        highlight = Highlight(id: PocketModuleSettings.item(module).id,
                              announcement: String(localized: "\(module.localizedTitle) modülü kapalı; buradan açabilirsin."))
    }

    /// Asks the page of a setting found by a search to mark it; a setting of this window opens its page here, one on
    /// a tool page is opened by `PocketModel.show(setting:)`. Unknown ids change nothing.
    func show(setting id: String) {
        guard let entry = PocketSettingsIndex.shared.entry(id: id) else { return }
        if let page = entry.settingsPage { section = page }
        highlight = Highlight(id: id, announcement: entry.spokenPath)
    }
}

extension PocketSettingsNavigation.Section {
    var title: String {
        switch self {
        case .general: String(localized: "Genel")
        case .appearance: String(localized: "Görünüm")
        case .monitoring: String(localized: "İzleme")
        case .modules: String(localized: "Modüller")
        case .shortcuts: String(localized: "Kısayollar")
        case .advanced: String(localized: "Gelişmiş")
        }
    }

    /// The page's part of its search ids.
    var searchID: String {
        switch self {
        case .general: "general"
        case .appearance: "appearance"
        case .monitoring: "monitoring"
        case .modules: "modules"
        case .shortcuts: "shortcuts"
        case .advanced: "advanced"
        }
    }

    /// The page's name in both languages and words people search it with.
    var searchKeywords: String {
        switch self {
        case .general: "genel general"
        case .appearance: "görünüm appearance tema theme"
        case .monitoring: "izleme monitoring uyarılar alerts"
        case .modules: "modüller modules"
        case .shortcuts: "kısayollar shortcuts keyboard klavye hotkeys"
        case .advanced: "gelişmiş advanced"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .appearance: "paintbrush"
        case .monitoring: "waveform.path.ecg"
        case .modules: "square.grid.3x3"
        case .shortcuts: "command"
        case .advanced: "gearshape.2"
        }
    }

    /// The settings a search finds on this page, listed by the page itself next to its rows.
    @MainActor var searchItems: [SettingsSearchItem] {
        switch self {
        case .general: PocketGeneralSettings.searchItems
        case .appearance: PocketAppearanceSettings.searchItems
        case .monitoring: PocketMonitoringSettings.searchItems
        case .modules: PocketModuleSettings.searchItems
        case .shortcuts: PocketShortcutSettings.searchItems
        case .advanced: PocketAdvancedSettings.searchItems
        }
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

    private static let startup = LocalizedStringResource("Settings.startupSection", defaultValue: "Başlangıç")
    private static let language = SettingsSearchItem("general.language", section: "Dil", title: "Dil / Language",
                                                     keywords: "language türkçe turkish ingilizce english")
    private static let loginItemSwitch = SettingsSearchItem("general.loginItem", section: startup,
                                                            title: "Oturum açıldığında MacPocket’ı başlat",
                                                            keywords: "başlangıç startup login item launch at login giriş öğeleri otomatik")
    private static let windowAtLaunch = SettingsSearchItem("general.windowAtLaunch", section: startup, title: "Ana pencereyi açılışta göster",
                                                           keywords: "başlangıç startup main window open at launch")
    private static let launchPageItem = SettingsSearchItem("general.launchPage", section: startup, title: "Açılışta açılacak sayfa",
                                                           keywords: "başlangıç startup launch page start page ilk sayfa")
    private static let dock = SettingsSearchItem("general.dock", section: "Dock ve Menü Çubuğu", title: "Dock’ta göster",
                                                 keywords: "dock icon simge gizle hide")
    private static let menuBarIcon = SettingsSearchItem("general.menuBar", section: "Dock ve Menü Çubuğu",
                                                        title: "Menü çubuğunda MacPocket’ı göster", keywords: "menu bar status item simge icon")
    private static let menuBarPercent = SettingsSearchItem("general.menuBarCPU", section: "Dock ve Menü Çubuğu",
                                                           title: "Menü çubuğunda CPU yüzdesini göster", keywords: "cpu işlemci percent yüzde")
    private static let menuBarItems = SettingsSearchItem("general.menuBarItems", section: "Dock ve Menü Çubuğu", title: "Menü çubuğu öğeleri",
                                                         keywords: "stats bar istatistik çubuğu menu bar items")
    private static let confirmQuit = SettingsSearchItem("general.confirmQuit", section: "Çıkış", title: "Mac uyanık tutulurken çıkmadan önce sor",
                                                        keywords: "quit çık keep awake uyanık tut onay confirm")
    private static let skippedConfirmations = SettingsSearchItem("general.confirmations", section: "Onaylar", title: "Atlanan onaylar",
                                                                 keywords: "confirmations dialog bir daha sorma don’t ask again onay")
    private static let windowSwitcher = SettingsSearchItem("general.windowSwitcher", section: "Hakkında", title: "Pencere Geçişi",
                                                           keywords: "window switcher alt tab command tab")
    private static let setup = SettingsSearchItem("general.setup", section: "Hakkında", title: "İzinler ve kurulum",
                                                  keywords: "permissions setup onboarding izin kurulum sihirbazı wizard")
    private static let version = SettingsSearchItem("general.version", section: "Hakkında", title: "Sürüm",
                                                    keywords: "version about hakkında changelog değişiklik günlüğü yenilikler what’s new")
    static let searchItems = [language, loginItemSwitch, windowAtLaunch, launchPageItem, dock, menuBarIcon, menuBarPercent, menuBarItems,
                              confirmQuit, UpdateSettingsSection.automaticChecksItem, skippedConfirmations, windowSwitcher, setup,
                              version, OwnUsageRow.item]

    var body: some View {
        Form {
            Section {
                Picker(Self.language.title, selection: $language) {
                    ForEach(AppLanguage.allCases) { Text($0.localizedTitle).tag($0) }
                }
                .onChange(of: language) { _, value in value.save(to: .standard) }
                    .pocketMenuPicker()
                    .settingsSearchAnchor(Self.language)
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
            } header: { Text(Self.language.section) }

            Section {
                Toggle(Self.loginItemSwitch.title, isOn: Binding(
                    get: { loginItem.status.isRegistered },
                    set: { value in Task { await loginItem.setEnabled(value) } }
                ))
                .disabled(loginItem.isUpdating)
                .settingsSearchAnchor(Self.loginItemSwitch)
                HStack {
                    if loginItem.isUpdating { ProgressView().controlSize(.small) }
                    Text(loginItemDescription).font(.callout).foregroundStyle(.secondary)
                }
                if loginItem.status == .requiresApproval {
                    Button("Giriş Öğeleri Ayarlarını Aç…") { loginItem.openSystemSettings() }
                }
                if let error = loginItem.error {
                    Label { Text(verbatim: error) } icon: { Image(systemName: "exclamationmark.triangle") }
                        .font(.callout).foregroundStyle(PocketTone.critical.readableTextColor).textSelection(.enabled)
                }
                Toggle(Self.windowAtLaunch.title, isOn: $showWindowAtLaunch)
                    .settingsSearchAnchor(Self.windowAtLaunch)
                Picker(Self.launchPageItem.title, selection: $launchPage) {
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
                    .settingsSearchAnchor(Self.launchPageItem)
            } header: { Text(Self.launchPageItem.section) }

            Section {
                Toggle(Self.dock.title, isOn: $showInDock)
                    .disabled(!showMenuBar)
                    .onChange(of: showInDock) { PocketDock.apply() }
                    .settingsSearchAnchor(Self.dock)
                Toggle(Self.menuBarIcon.title, isOn: $showMenuBar)
                    .onChange(of: showMenuBar) { PocketDock.apply() }
                    .settingsSearchAnchor(Self.menuBarIcon)
                Toggle(Self.menuBarPercent.title, isOn: $menuBarCPU)
                    .disabled(!showMenuBar)
                    .settingsSearchAnchor(Self.menuBarPercent)
                LabeledContent(Self.menuBarItems.title) {
                    Button("İstatistik Çubuğunu Aç…") {
                        model.navigation.openMenuBar()
                        model.openMainWindow?()
                    }
                }
                .settingsSearchAnchor(Self.menuBarItems)
                Text(showMenuBar
                     ? "Pencereyi kapattığında izleme menü çubuğunda sürer. Dock simgesi gizliyken MacPocket’a menü çubuğundan ulaşırsın."
                     : "Menü çubuğu öğesi gizliyken Dock simgesi her zaman gösterilir; böylece MacPocket’a ulaşabilirsin.")
                    .font(.callout).foregroundStyle(.secondary)
            } header: { Text(Self.dock.section) }

            Section {
                Toggle(Self.confirmQuit.title, isOn: $confirmQuitWhileAwake)
                    .settingsSearchAnchor(Self.confirmQuit)
                Text("Tamamen kapatmak için MacPocket > MacPocket’tan Çık’ı kullan.")
                    .font(.callout).foregroundStyle(.secondary)
            } header: { Text(Self.confirmQuit.section) }

            UpdateSettingsSection()

            Section {
                LabeledContent(Self.skippedConfirmations.title) {
                    Button("Yeniden Sor") { PocketConfirmation.resetAll(); confirmationsSkipped = false }
                        .disabled(!confirmationsSkipped)
                }
                .settingsSearchAnchor(Self.skippedConfirmations)
                Text("“Bir daha sorma” ile kapattığın onay pencereleri yeniden gösterilir.").font(.callout).foregroundStyle(.secondary)
            } header: { Text(Self.skippedConfirmations.section) }
            .onAppear { confirmationsSkipped = PocketConfirmation.anySkipped }

            ArchiveSettingsSection()

            Section {
                LabeledContent(Self.windowSwitcher.title) {
                    Button("Pencere Geçişi Ayarlarını Aç…") {
                        model.navigation.open(.windowSwitcher)
                        model.openMainWindow?()
                    }
                }
                .settingsSearchAnchor(Self.windowSwitcher)
                LabeledContent(Self.setup.title) {
                    Button("Kurulum Sihirbazını Aç…") { openWindow(id: "onboarding"); NSApp.activate(ignoringOtherApps: true) }
                }
                .settingsSearchAnchor(Self.setup)
                LabeledContent(Self.version.title) {
                    HStack(spacing: PocketSpacing.s) {
                        Text(verbatim: Self.versionDescription).foregroundStyle(.secondary).textSelection(.enabled)
                        Button("Yenilikler…") { showWhatsNew(since: nil, openWindow: openWindow) }
                        Link("Değişiklik Günlüğü", destination: PocketLinks.changelog)
                    }
                }
                .settingsSearchAnchor(Self.version)
                OwnUsageRow(runningModules: PocketModule.allCases.filter(modules.isRunning).count)
                Text("MacPocket tüm ölçümleri bu Mac’te tutar; veri göndermez.").font(.callout).foregroundStyle(.secondary)
            } header: { Text(Self.version.section) }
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
    static let item = SettingsSearchItem("general.ownUsage", section: "Hakkında", title: "MacPocket’in kullanımı",
                                         keywords: "memory bellek cpu işlemci usage kaynak resource")
    let runningModules: Int
    @State private var usage = OwnProcessUsage.current()
    private static let refreshInterval = Duration.seconds(5)

    var body: some View {
        LabeledContent(Self.item.title) {
            Text(verbatim: summary).foregroundStyle(.secondary).monospacedDigit()
        }
        .settingsSearchAnchor(Self.item)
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

    private static let mode = SettingsSearchItem("appearance.mode", section: "Tema", title: "Görünüm",
                                                 keywords: "appearance dark light karanlık koyu açık mode mod")
    private static let colorTheme = SettingsSearchItem("appearance.theme", section: "Tema", title: "Renk teması", keywords: "theme color renk")
    private static let accentColor = SettingsSearchItem("appearance.accent", section: "Tema", title: "Vurgu rengi",
                                                        keywords: "accent color highlight renk")
    private static let sidebarIconStyle = SettingsSearchItem("appearance.sidebarIcons", section: "Yerleşim", title: "Kenar çubuğu simgeleri",
                                                             keywords: "sidebar icons kenar çubuğu")
    private static let cardDensity = SettingsSearchItem("appearance.density", section: "Yerleşim", title: "Kart yoğunluğu",
                                                        keywords: "density compact sıkı rahat comfortable")
    private static let glass = SettingsSearchItem("appearance.liquidGlass", section: "Malzeme", title: "Liquid Glass",
                                                  keywords: "glass cam saydam transparency opak")
    private static let motion = SettingsSearchItem("appearance.reduceMotion",
                                                   section: LocalizedStringResource("Settings.motionSection", defaultValue: "Hareket"),
                                                   title: "Hareketleri azalt", keywords: "hareket motion animasyon animation reduce")
    static let searchItems = [mode, colorTheme, accentColor, sidebarIconStyle, cardDensity, glass, motion]

    var body: some View {
        Form {
            Section {
                LabeledContent(Self.mode.title) {
                    GlassTabBar(tabs: PocketAppearance.allCases.map { GlassTab(id: $0, title: $0.localizedTitle) }, selection: $appearance,
                                label: "Görünüm")
                        .frame(maxWidth: 300)
                }
                .settingsSearchAnchor(Self.mode)
                Picker(Self.colorTheme.title, selection: $theme) {
                    ForEach(PocketAppTheme.allCases) { theme in
                        Label { Text(theme.localizedTitle) } icon: {
                            Image(systemName: "circle.fill").foregroundStyle(theme.brand)
                        }
                        .tag(theme)
                    }
                }
                    .pocketMenuPicker()
                    .settingsSearchAnchor(Self.colorTheme)
                LabeledContent("Önizleme") { ThemeSwatches(theme: theme) }
                Picker(Self.accentColor.title, selection: $accent) {
                    ForEach(PocketAccentStyle.allCases) { style in
                        Label { Text(style.localizedTitle) } icon: {
                            Image(systemName: "circle.fill")
                                .foregroundStyle(style == .brand ? theme.brand : Color.accentColor)
                        }
                        .tag(style)
                    }
                }
                    .pocketMenuPicker()
                    .settingsSearchAnchor(Self.accentColor)
                Text("Sistem vurgu rengi, macOS Sistem Ayarları > Görünüm’deki rengi kullanır.")
                    .font(.callout).foregroundStyle(.secondary)
            } header: { Text(Self.mode.section) }

            Section {
                LabeledContent(Self.sidebarIconStyle.title) {
                    GlassTabBar(tabs: PocketSidebarIconStyle.allCases.map { GlassTab(id: $0, title: $0.localizedTitle) }, selection: $sidebarIcons,
                                label: "Kenar çubuğu simgeleri")
                        .frame(maxWidth: 300)
                }
                .settingsSearchAnchor(Self.sidebarIconStyle)
                LabeledContent(Self.cardDensity.title) {
                    GlassTabBar(tabs: PocketDensity.allCases.map { GlassTab(id: $0, title: $0.localizedTitle) }, selection: $density,
                                label: "Kart yoğunluğu")
                        .frame(maxWidth: 220)
                }
                .settingsSearchAnchor(Self.cardDensity)
                Text("Sıkı yoğunluk kart ve sayfa boşluklarını azaltır; küçük ekranlarda daha çok bilgi gösterir.")
                    .font(.callout).foregroundStyle(.secondary)
            } header: { Text(Self.cardDensity.section) }

            Section {
                Toggle(Self.glass.title, isOn: $liquidGlass)
                    .settingsSearchAnchor(Self.glass)
                Text(liquidGlass
                     ? "Sekmeler, arama alanları, düğmeler ve yüzen paneller Liquid Glass ile çizilir: arkasındaki içeriği yansıtır, dokunuşa ve sürüklemeye tepki verir."
                     : "MacPocket’in kendi denetimleri ve panelleri opak, düz yüzeylerle çizilir. Kenar çubuğu, araç çubuğu ve menüler gibi sistem öğeleri macOS tarafından her zaman camla çizilir.")
                    .font(.callout).foregroundStyle(.secondary)
                if liquidGlass && systemReduceTransparency {
                    Text("macOS Erişilebilirlik ayarlarında Saydamlığı azalt açık; cam yüzeyler buzlu ve daha az saydam görünür.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            } header: { Text(Self.glass.section) }

            Section {
                Toggle(Self.motion.title, isOn: $reduceMotion)
                    .disabled(systemReduceMotion)
                    .settingsSearchAnchor(Self.motion)
                Text(systemReduceMotion
                     ? "macOS Erişilebilirlik ayarlarında Hareketi azalt açık; sayfa geçişleri ve pencere geçişi animasyonları zaten azaltılıyor."
                     : "Sayfa geçişlerini ve pencere geçişi animasyonlarını sadeleştirir.")
                    .font(.callout).foregroundStyle(.secondary)
            } header: { Text(Self.motion.section) }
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

    private static let refresh = SettingsSearchItem("monitoring.refresh", section: "Örnekleme", title: "Yenileme aralığı",
                                                    keywords: "refresh interval sampling örnekleme saniye seconds")
    private static let powerHistory = SettingsSearchItem("monitoring.powerHistory", section: "Geçmiş", title: "Güç geçmişini sakla",
                                                         keywords: "power history battery pil retention gün days")
    private static let diskThresholdItem = SettingsSearchItem("monitoring.diskThreshold", section: "Uyarılar", title: "Boş alan eşiği",
                                                              keywords: "disk free space threshold boş alan uyarı alert")
    private static let batteryThresholdItem = SettingsSearchItem("monitoring.batteryThreshold", section: "Uyarılar", title: "Pil eşiği",
                                                                 keywords: "battery threshold low battery düşük pil uyarı alert")
    private static let processCPU = SettingsSearchItem("monitoring.processCPU", section: "Görev Yöneticisi", title: "Süreç CPU yüzdesi",
                                                       keywords: "process cpu percent per core çekirdek task manager")
    private static let longCommands = SettingsSearchItem("monitoring.longCommands", section: "Görev Yöneticisi",
                                                         title: "Uzun komutlar bitince bildir",
                                                         keywords: "long commands build notify notification terminal derleme bildirim")
    /// One item per resource alert, read from the alerts themselves.
    private static func alertItem(_ kind: ResourceAlertKind) -> SettingsSearchItem {
        SettingsSearchItem("monitoring.alert." + kind.rawValue, section: "Uyarılar", title: kind.localizedTitle,
                           keywords: "alert uyarı notification bildirim")
    }
    static var searchItems: [SettingsSearchItem] {
        [refresh, powerHistory] + ResourceAlertKind.allCases.map(alertItem) + [diskThresholdItem, batteryThresholdItem]
            + ForgottenSettingsSections.searchItems + [processCPU, longCommands]
    }

    var body: some View {
        Form {
            Section {
                Picker(Self.refresh.title, selection: $model.refreshSeconds) {
                    Text("1 saniye").tag(1.0)
                    Text("2 saniye").tag(2.0)
                    Text("5 saniye").tag(5.0)
                    Text("10 saniye").tag(10.0)
                }
                    .pocketMenuPicker()
                    .settingsSearchAnchor(Self.refresh)
                Text("Daha uzun aralıklar izleme yükünü azaltır. Pencere kapalıyken menü çubuğu için yalnız sistem özeti güncellenir.")
                    .font(.callout).foregroundStyle(.secondary)
            } header: { Text(Self.refresh.section) }

            Section {
                Picker(Self.powerHistory.title, selection: $historyDays) {
                    ForEach(PowerHistoryRetention.dayChoices, id: \.self) { days in
                        Text("\(days) gün").tag(days)
                    }
                }
                    .pocketMenuPicker()
                    .settingsSearchAnchor(Self.powerHistory)
                Text("Pil ve güç olayları dakikada en çok bir kez kaydedilir. Süreyi kısaltmak eski kayıtları siler.")
                    .font(.callout).foregroundStyle(.secondary)
            } header: { Text(Self.powerHistory.section) }

            Section {
                alertToggle(.lowDisk, isOn: $alertDisk)
                Picker(Self.diskThresholdItem.title, selection: $diskThreshold) {
                    ForEach(ResourceAlertSettings.diskThresholdChoices, id: \.self) { value in
                        Text(verbatim: pocketPercent(value)).tag(value)
                    }
                }
                .disabled(!alertDisk)
                    .pocketMenuPicker()
                    .settingsSearchAnchor(Self.diskThresholdItem)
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
                Picker(Self.batteryThresholdItem.title, selection: $batteryThreshold) {
                    ForEach(ResourceAlertSettings.batteryThresholdChoices, id: \.self) { Text(verbatim: pocketPercent($0)).tag($0) }
                }
                .disabled(!alertBattery)
                    .pocketMenuPicker()
                    .settingsSearchAnchor(Self.batteryThresholdItem)
                alertToggle(.highTemperature, isOn: $alertTemperature)
                Text("En sıcak sensör izlenir. İstatistik Çubuğu › Güç ve Fan öğesi sıcaklık gösteriyorsa onun sensörü ve kritik eşiği kullanılır (şu an \(pocketCelsius(MenuBarThresholds.temperatureAlert(menuBar.preferences.settings(for: .power)).critical))).")
                    .font(.callout).foregroundStyle(.secondary)
                if notificationsDenied {
                    HStack {
                        Label("MacPocket’ın bildirim izni kapalı.", systemImage: "bell.slash")
                            .foregroundStyle(PocketTone.warning.readableTextColor)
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
            } header: { Text(Self.diskThresholdItem.section) }

            if modules.available.contains(.forgottenProcesses) {
                ForgottenSettingsSections(service: ForgottenGuardService.shared, host: .app)
            }

            Section {
                Picker(Self.processCPU.title, selection: $cpuScale) {
                    ForEach(ProcessCPUScale.allCases) { Text($0.title).tag($0) }
                }
                    .pocketMenuPicker()
                    .settingsSearchAnchor(Self.processCPU)
                Text("Tüm Mac: her süreç %0–100 arasında, tüm çekirdeklere oranla gösterilir. Çekirdek başına: Unix/Linux ve Etkinlik Monitörü gibi; birden çok çekirdeği kullanan süreç %100’ü aşabilir.")
                    .font(.callout).foregroundStyle(.secondary)
                Toggle(Self.longCommands.title, isOn: $notifyLongCommands)
                    .settingsSearchAnchor(Self.longCommands)
                    .onChange(of: notifyLongCommands) { _, enabled in
                        guard enabled else { return }
                        Task {
                            let allowed = await PocketAlertNotifier.requestAuthorization()
                            notificationsDenied = PocketAlertNotifier.isAvailable && !allowed
                        }
                    }
                Text("Terminalde başlatılıp iki dakikayı geçen derleme, test ve paket kurulumları (xcodebuild, swift build, cargo, npm/pnpm/bun install, brew upgrade, docker build, Gradle) bitince bildirim gelir. Sunucular ve arka plan servisleri izlenmez.")
                    .font(.callout).foregroundStyle(.secondary)
            } header: { Text(Self.processCPU.section) }
        }
        .formStyle(.grouped)
        .task {
            guard alertDisk || alertThermal || alertMemory || alertCPU || alertBattery || alertTemperature else { return }
            notificationsDenied = await PocketAlertNotifier.authorizationDenied()
        }
    }

    private func alertToggle(_ kind: ResourceAlertKind, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) { Text(kind.localizedTitle) }
            .settingsSearchAnchor(Self.alertItem(kind))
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
    /// A chosen and validated settings file, waiting for the person's yes.
    @State private var pendingImport: Data?
    @State private var confirmClearHistory = false
    @State private var needsRelaunch = false
    @State private var filePanel: NSSavePanel?
    @State private var filePanelAnchor = SettingsFilePanelAnchor()

    private static let settingsFile = SettingsSearchItem("advanced.settingsFile", section: "Ayarlar", title: "Ayar dosyası",
                                                         keywords: "export import dışa aktar içe aktar json backup yedek transfer taşı")
    private static let reset = SettingsSearchItem("advanced.reset", section: "Ayarlar", title: "Sıfırla",
                                                  keywords: "reset defaults varsayılan tüm ayarları sıfırla factory")
    private static let clearPowerHistory = SettingsSearchItem("advanced.powerHistory", section: "Veriler", title: "Güç geçmişi",
                                                              keywords: "clear power history battery pil temizle sil delete")
    private static let dataLocation = SettingsSearchItem("advanced.dataLocation", section: "Veriler", title: "Veri konumu",
                                                         keywords: "data folder finder klasör application support")
    static let searchItems = [settingsFile, reset, clearPowerHistory, dataLocation]

    var body: some View {
        Form {
            Section {
                LabeledContent(Self.settingsFile.title) {
                    HStack {
                        Button("Dışa Aktar…", action: exportSettings)
                        Button("İçe Aktar…", action: importSettings)
                    }
                    .disabled(filePanel != nil)
                }
                .settingsSearchAnchor(Self.settingsFile)
                Text("Görünüm, menü çubuğu, izleme, pencere geçişi ve araç ayarları (fare, trackpad ve Görev Yöneticisi sütunları dahil) JSON dosyasına yazılır. İçe aktarma mevcut ayarların yerini alır. SSH ayarları dahil değildir.")
                    .font(.callout).foregroundStyle(.secondary)
                LabeledContent(Self.reset.title) {
                    Button("Tüm Ayarları Sıfırla…", role: .destructive) { confirmReset = true }
                }
                .settingsSearchAnchor(Self.reset)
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
            } header: { Text(Self.reset.section) }

            Section {
                LabeledContent(Self.clearPowerHistory.title) {
                    Button("Güç Geçmişini Temizle…", role: .destructive) { confirmClearHistory = true }
                        .disabled(model.powerHistory.isEmpty)
                }
                .settingsSearchAnchor(Self.clearPowerHistory)
                LabeledContent(Self.dataLocation.title) {
                    Button("Finder’da Göster", action: revealDataFolder)
                }
                .settingsSearchAnchor(Self.dataLocation)
                Text("MacPocket tüm ölçümleri bu Mac’te tutar; veri göndermez.").font(.callout).foregroundStyle(.secondary)
            } header: { Text(Self.dataLocation.section) }
        }
        .formStyle(.grouped)
        .background { SettingsFilePanelWindowReader(anchor: filePanelAnchor).frame(width: 0,height: 0).accessibilityHidden(true) }
        .onDisappear {
            let panel = filePanel
            filePanel = nil
            panel?.cancel(nil)
            panel?.orderOut(nil)
        }
        .confirmationDialog("Ayarlar içe aktarılsın mı?",
                            isPresented: Binding(get: { pendingImport != nil }, set: { if !$0 { pendingImport = nil } }),
                            presenting: pendingImport) { data in
            Button("İçe Aktar", role: .destructive) { applyImport(data) }
            Button("Vazgeç", role: .cancel) {}
        } message: { _ in
            Text("Mevcut ayarların yerine dosyadakiler geçer; eklediğin AI Kullanımı hesapları, İnternet Kontrolü kuralları ve özel LAN aralıkları da buna dahildir. Dosyada olmayanlar silinir ya da varsayılana döner. Dosyada olmayan hesapların API anahtarları da Anahtar Zinciri’nden silinir. SSH ayarları değişmez.")
        }
        .confirmationDialog("Tüm ayarlar sıfırlansın mı?", isPresented: $confirmReset) {
            Button("Ayarları Sıfırla", role: .destructive, action: resetSettings)
        } message: {
            Text("Görünüm, menü çubuğu, izleme, pencere geçişi ve araç ayarları (fare, trackpad ve Görev Yöneticisi sütunları dahil) varsayılanlara döner. Eklediğin AI Kullanımı hesapları, İnternet Kontrolü kuralları ve özel LAN aralıkları da silinir. Saklamak istiyorsan önce ayarları dışa aktar. AI Kullanımı’na girdiğin API anahtarları da Anahtar Zinciri’nden silinir; dosyaya yazılmadıkları için yeniden girmen gerekir. Dil seçimi, ölçüm geçmişleri, Simülatör’ün kayıtlı push içerikleri ve son bağlantıları ile kurulum bilgileri korunur. SSH ayarları sıfırlanmaz.")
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
                _ = try SettingsTransfer.importValues(from: data, policy: .app)
                message = nil
                pendingImport = data
            } catch {
                message = PocketSettingsMessage(verbatim: error.localizedDescription, tone: .critical)
            }
        }
    }

    private func applyImport(_ data: Data) {
        do {
            try SettingsTransfer.importApp(data)
            settingsDidChange()
            message = PocketSettingsMessage(key: "Ayarlar içe aktarıldı.", tone: .success)
        } catch {
            message = PocketSettingsMessage(verbatim: error.localizedDescription, tone: .critical)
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
        SettingsTransfer.resetApp()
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
