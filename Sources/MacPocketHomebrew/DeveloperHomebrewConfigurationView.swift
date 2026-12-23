import MacPocketCore
import MacPocketShared
import MacPocketUI
import SwiftUI

/// Geliştirici › Homebrew › Yapılandırma: what `brew config` reports, the `HOMEBREW_*` settings brew reads from its
/// `brew.env` files, analytics, taps and the login shell's `PATH`. A setting is written only to the person's own
/// `brew.env`, after they saw the file and the exact line; shell start-up files are never edited, only offered to copy.
struct HomebrewConfigurationSection: View {
    @Bindable var model: HomebrewModel
    /// The tap the removal alert names; kept while the alert closes, when the model's candidate is already gone.
    @State private var untapTitle = ""

    var body: some View {
        Group {
            if let configuration = model.configuration {
                ScrollView {
                    VStack(alignment: .leading, spacing: PocketSpacing.l) {
                        if !configuration.problems.isEmpty {
                            PocketMessage(configuration.problems.joined(separator: "\n"), tone: .warning)
                        }
                        HomebrewSettingsSection(model: model, configuration: configuration)
                        HomebrewShellSection(model: model, configuration: configuration)
                        HomebrewTapsSection(model: model, configuration: configuration)
                        HomebrewFactsSection(configuration: configuration, model: model)
                    }
                    .padding(.bottom, PocketSpacing.l)
                }
            } else {
                PocketProgressRow(message: "Homebrew yapılandırması okunuyor…")
            }
        }
        .task { if model.configuration == nil { await model.loadConfiguration() } }
        .onChange(of: model.untapCandidate) { _, name in if let name { untapTitle = name } }
        .alert(Text("Homebrew ayarı değişsin mi?"), isPresented: Binding(
            get: { model.environmentEdit != nil }, set: { if !$0 { model.environmentEdit = nil } }), presenting: model.environmentEdit) { edit in
            Button("Dosyaya Yaz") { Task { await model.confirmEnvironmentEdit(edit) } }
            if let export = edit.exportLine {
                Button("Kabuk Satırını Kopyala") {
                    model.copy(export, confirmation: String(localized: "Satır kopyalandı. Kabuğunun başlangıç dosyasına kendin ekle."))
                    model.environmentEdit = nil
                }
            }
            Button("Vazgeç", role: .cancel) { model.environmentEdit = nil }
        } message: { edit in
            Text(HomebrewEnvironmentEditText.message(edit))
        }
        .alert(Text("\(untapTitle) deposu kaldırılsın mı?"), isPresented: Binding(
            get: { model.untapCandidate != nil }, set: { if !$0 { model.untapCandidate = nil } }), presenting: model.untapCandidate) { name in
            Button("Kaldır", role: .destructive) { model.confirmUntap(name) }
            Button("Vazgeç", role: .cancel) { model.untapCandidate = nil }
        } message: { _ in
            Text("Bu depodan kurulu bir paket varsa kaldırma yapılmaz. Depoyu yeniden eklemek için adını yeniden yazman yeterli.")
        }
    }
}

/// The confirmation's text: the file, the exact lines, and what else reads the setting.
enum HomebrewEnvironmentEditText {
    static func message(_ edit: HomebrewEnvironmentEdit) -> String {
        var lines = [String(localized: "Şu dosyada şu satır değişecek:"), edit.path]
        if let removed = edit.removedLine { lines.append(String(localized: "Kaldırılacak: \(removed)")) }
        if let added = edit.addedLine { lines.append(String(localized: "Eklenecek: \(added)")) }
        lines.append(String(localized: "Dosyadaki öteki satırlar olduğu gibi kalır. Değişiklik bir sonraki brew komutunda geçerli olur."))
        if let other = edit.alsoSetIn {
            lines.append(String(localized: "Aynı ayar \(other) dosyasında da var; o dosya değişmedikçe Homebrew onu okumaya devam eder."))
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - Settings

struct HomebrewSettingsSection: View {
    /// The rows Settings search finds; each row below takes its label from its item.
    static let searchItems = [autoUpdate, autoUpdateInterval, installCleanup, cacheAge, hints, appFolderItem, analyticsItem]
    private static let autoUpdate = SettingsSearchItem("homebrew.autoUpdate", section: "Ayarlar",
                                                       title: "Komutlardan önce kendiliğinden güncelleme", keywords: "HOMEBREW_NO_AUTO_UPDATE brew update")
    private static let autoUpdateInterval = SettingsSearchItem("homebrew.autoUpdateInterval", section: "Ayarlar",
                                                               title: "Kendiliğinden güncelleme aralığı", keywords: "HOMEBREW_AUTO_UPDATE_SECS")
    private static let installCleanup = SettingsSearchItem("homebrew.cleanup", section: "Ayarlar", title: "Kurulumdan sonra temizlik",
                                                           keywords: "HOMEBREW_NO_INSTALL_CLEANUP")
    private static let cacheAge = SettingsSearchItem("homebrew.cacheAge", section: "Ayarlar", title: "Önbellekte tutma süresi",
                                                     keywords: "HOMEBREW_CLEANUP_MAX_AGE_DAYS cache")
    private static let hints = SettingsSearchItem("homebrew.hints", section: "Ayarlar", title: "Ayar ipuçlarını göster",
                                                  keywords: "HOMEBREW_NO_ENV_HINTS")
    private static let appFolderItem = SettingsSearchItem("homebrew.appFolder", section: "Ayarlar", title: "Uygulamaların kurulduğu klasör",
                                                          keywords: "HOMEBREW_CASK_OPTS appdir cask applications")
    private static let analyticsItem = SettingsSearchItem("homebrew.analytics", section: "Ayarlar", title: "Kullanım analizleri",
                                                          keywords: "analytics telemetry gizlilik")

    let model: HomebrewModel
    let configuration: HomebrewConfigurationSnapshot

    var body: some View {
        let effective = configuration.effective
        HomebrewCard("Ayarlar", icon: "slider.horizontal.3",
                     footer: Text("Homebrew bu ayarları brew.env dosyalarından okur. MacPocket yalnız kendi dosyanı değiştirir ve yazmadan önce satırı gösterir. Kabuk başlangıç dosyalarındaki export satırları burada görünmez.")) {
            if configuration.shellMovesUserFile {
                Label("Kabuğun XDG_CONFIG_HOME ayarlıyor: Terminal’deki brew ayarlarını $XDG_CONFIG_HOME/homebrew/brew.env dosyasından okur. Burada yapılan değişiklik MacPocket’in çalıştırdığı brew için geçerli; Terminal için aynı satırı o dosyaya ekle.",
                      systemImage: "exclamationmark.triangle")
            }
            flag(.noAutoUpdate, Self.autoUpdate.titleKey, effective: effective,
                 detail: "Açıkken brew install ve upgrade önce brew update çalıştırır.")
                .settingsSearchAnchor(Self.autoUpdate)
            choice(.autoUpdateSeconds, Self.autoUpdateInterval.titleKey, effective: effective,
                   options: HomebrewSetting.autoUpdateChoices, defaultValue: HomebrewSetting.defaultAutoUpdateSeconds, label: intervalText)
                .disabled(effective[HomebrewSetting.noAutoUpdate.key] != nil)
                .settingsSearchAnchor(Self.autoUpdateInterval)
            flag(.noInstallCleanup, Self.installCleanup.titleKey, effective: effective,
                 detail: "Açıkken install ve upgrade eski sürümleri kendiliğinden siler.")
                .settingsSearchAnchor(Self.installCleanup)
            choice(.cleanupMaxAgeDays, Self.cacheAge.titleKey, effective: effective,
                   options: HomebrewSetting.cleanupAgeChoices, defaultValue: HomebrewSetting.defaultCleanupAgeDays,
                   label: { String(localized: "\($0) gün") })
                .settingsSearchAnchor(Self.cacheAge)
            flag(.noEnvHints, Self.hints.titleKey, effective: effective,
                 detail: "Homebrew çıktısındaki “HOMEBREW_… ile kapatabilirsin” satırları.")
                .settingsSearchAnchor(Self.hints)
            appFolder(effective: effective)
                .settingsSearchAnchor(Self.appFolderItem)
            analytics(effective: effective)
                .settingsSearchAnchor(Self.analyticsItem)
        }
    }

    private func intervalText(_ seconds: Int) -> String {
        switch seconds {
        case 300: String(localized: "5 dakika")
        case 3_600: String(localized: "1 saat")
        case 86_400: String(localized: "1 gün")
        case 604_800: String(localized: "1 hafta")
        default: String(localized: "\(seconds) saniye")
        }
    }

    /// Where the value in effect comes from: a `brew.env` file, or Homebrew's default.
    private func source(_ value: HomebrewEnvironment.Value?) -> String {
        guard let value else { return String(localized: "Homebrew varsayılanı") }
        return (configuration.environmentPaths[value.scope] ?? "").replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }

    /// A `HOMEBREW_NO_*` flag shown as the thing it turns off, so the switch reads naturally.
    private func flag(_ setting: HomebrewSetting, _ title: LocalizedStringKey, effective: [String: HomebrewEnvironment.Value],
                      detail: LocalizedStringKey) -> some View {
        let value = effective[setting.key]
        return Toggle(isOn: Binding(get: { value == nil }, set: { on in model.proposeSetting(setting, value: on ? nil : "1") })) {
            HomebrewRowLabel(title, detail: detail, source: source(value))
        }
    }

    private func choice(_ setting: HomebrewSetting, _ title: LocalizedStringKey, effective: [String: HomebrewEnvironment.Value],
                        options: [Int], defaultValue: Int, label: @escaping (Int) -> String) -> some View {
        let value = effective[setting.key]
        let current = value.flatMap { Int($0.value) } ?? defaultValue
        let all = options.contains(current) ? options : (options + [current]).sorted()
        return LabeledContent {
            Picker(selection: Binding(get: { current }, set: { chosen in
                model.proposeSetting(setting, value: chosen == defaultValue ? nil : String(chosen))
            })) {
                ForEach(all, id: \.self) { option in
                    Text(verbatim: option == defaultValue ? String(localized: "\(label(option)) (varsayılan)") : label(option)).tag(option)
                }
            } label: {
                Text(title)
            }
            .labelsHidden()
            .fixedSize()
        } label: {
            HomebrewRowLabel(title, source: source(value))
        }
    }

    private func appFolder(effective: [String: HomebrewEnvironment.Value]) -> some View {
        let value = effective[HomebrewSetting.caskOptions.key]
        let current = HomebrewCaskOptions.appFolder(in: value?.value) ?? "/Applications"
        let userFolder = NSHomeDirectory() + "/Applications"
        let options = Array(Set(["/Applications", userFolder, current])).sorted()
        return LabeledContent {
            Picker(selection: Binding(get: { current }, set: { folder in
                guard HomebrewCaskOptions.isUsableFolder(folder) else { return }
                let options = HomebrewCaskOptions.setting(appFolder: folder == "/Applications" ? nil : folder, in: value?.value)
                model.proposeSetting(.caskOptions, value: options)
            })) {
                ForEach(options, id: \.self) { folder in
                    Text(verbatim: (folder as NSString).abbreviatingWithTildeInPath).tag(folder)
                }
            } label: {
                Text(Self.appFolderItem.title)
            }
            .labelsHidden()
            .fixedSize()
        } label: {
            HomebrewRowLabel(Self.appFolderItem.titleKey,
                             detail: "Cask’ler uygulamaları buraya koyar (HOMEBREW_CASK_OPTS --appdir); öteki seçenekler korunur.",
                             source: source(value))
        }
    }

    @ViewBuilder private func analytics(effective: [String: HomebrewEnvironment.Value]) -> some View {
        let forcedOff = effective[HomebrewSetting.noAnalytics.key]
        if let enabled = configuration.analyticsEnabled {
            Toggle(isOn: Binding(get: { enabled && forcedOff == nil }, set: { model.setAnalytics($0) })) {
                HomebrewRowLabel(Self.analyticsItem.titleKey,
                                 detail: forcedOff != nil ? "brew.env’deki HOMEBREW_NO_ANALYTICS kapalı tutuyor; açmak için önce o satırı kaldır."
                                     : "Homebrew’a hangi paketlerin kurulduğunu adsız olarak bildirir (brew analytics).")
            }
            .disabled(forcedOff != nil || model.changesBlocked)
        } else {
            LabeledContent(Self.analyticsItem.title) { Text("Bilinmiyor").foregroundStyle(.secondary) }
        }
    }
}

// MARK: - Shell

private struct HomebrewShellSection: View {
    let model: HomebrewModel
    let configuration: HomebrewConfigurationSnapshot

    var body: some View {
        let fish = (ProcessInfo.processInfo.environment["SHELL"] ?? "").hasSuffix("/fish")
        let line = HomebrewShellCheck.shellenvLine(brew: model.brewPath ?? "/opt/homebrew/bin/brew", fish: fish)
        HomebrewCard("Kabuk", icon: "terminal") {
            switch configuration.shellFinding {
            case .fine:
                Label("Yeni bir kabuk Homebrew komutlarını sistemdekilerden önce bulur.", systemImage: "checkmark.circle")
            case .missing, .afterSystem:
                Label(configuration.shellFinding == .missing
                      ? "Homebrew’un klasörü yeni bir kabuğun PATH’inde yok; brew ile kurulan komutlar Terminal’de bulunmaz."
                      : "Yeni bir kabukta /usr/bin, Homebrew’un klasöründen önce geliyor; ikisinde de olan komutlarda sistemdeki çalışır.",
                      systemImage: "exclamationmark.triangle")
                LabeledContent {
                    Button("Kopyala") {
                        model.copy(line, confirmation: String(localized: "Satır kopyalandı. Kabuğunun giriş dosyasına ekle, sonra yeni bir Terminal penceresi aç."))
                    }
                    .accessibilityLabel("Kabuk Satırını Kopyala")
                } label: {
                    VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                        Text(verbatim: line).font(.callout.monospaced()).textSelection(.enabled)
                        Text("Homebrew’un önerdiği satırı kabuğunun giriş dosyasına (zsh için ~/.zprofile) ekle. MacPocket bu dosyayı değiştirmez.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
}

// MARK: - Taps

private struct HomebrewTapsSection: View {
    let model: HomebrewModel
    let configuration: HomebrewConfigurationSnapshot
    @State private var newTap = ""

    var body: some View {
        let blocked = model.changesBlocked
        HomebrewCard("Depolar", icon: "point.3.connected.trianglepath.dotted",
                     footer: Text("Yalnız GitHub’daki kullanıcı/depo adıyla eklenir (brew tap). Bir depo, Homebrew’un kendi listelerinde olmayan paketleri getirir; güvendiğin kaynakları ekle.")) {
            if configuration.taps.isEmpty {
                Text("Ek depo yok. Homebrew kendi formül ve cask listelerini depo eklemeden okur.").foregroundStyle(.secondary)
            }
            ForEach(configuration.taps, id: \.self) { tap in
                LabeledContent {
                    Button("Kaldır…") { model.untapCandidate = tap }
                        .disabled(blocked)
                        .accessibilityLabel(Text("\(tap) deposunu kaldır"))
                } label: {
                    Text(verbatim: tap).font(.body.monospaced())
                }
            }
            LabeledContent {
                Button("Depo Ekle", action: add)
                    .disabled(blocked || newTap.trimmingCharacters(in: .whitespaces).isEmpty)
            } label: {
                TextField("Eklenecek depo", text: $newTap, prompt: Text("kullanıcı/depo"))
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(add)
            }
        }
    }

    private func add() {
        guard !model.changesBlocked else { return }
        if model.addTap(newTap) { newTap = "" }
    }
}

// MARK: - Facts

private struct HomebrewFactsSection: View {
    let configuration: HomebrewConfigurationSnapshot
    let model: HomebrewModel

    var body: some View {
        HomebrewCard("brew config", icon: "info.circle") {
            if let config = configuration.config {
                if config.commandLineTools == nil {
                    LabeledContent {
                        Button("Kurulumu Aç") { Task { await model.installCommandLineTools() } }
                    } label: {
                        Label("Komut satırı araçları (CLT) kurulu değil; bazı formüller derlenemez.", systemImage: "exclamationmark.triangle")
                    }
                }
                ForEach(config.facts) { entry in
                    LabeledContent {
                        Text(verbatim: entry.value).foregroundStyle(.secondary).textSelection(.enabled)
                    } label: {
                        Text(verbatim: entry.key)
                    }
                }
            } else {
                Text("brew config okunamadı.").foregroundStyle(.secondary)
            }
        }
    }
}
