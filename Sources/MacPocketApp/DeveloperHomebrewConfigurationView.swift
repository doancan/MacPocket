import MacPocketCore
import MacPocketShared
import SwiftUI

/// Geliştirici › Homebrew › Yapılandırma: what `brew config` reports, the `HOMEBREW_*` settings brew reads from its
/// `brew.env` files, analytics, taps and the login shell's `PATH`. A setting is written only to the person's own
/// `brew.env`, after they saw the exact line; shell start-up files are never edited, only offered to copy.
struct HomebrewConfigurationSection: View {
    @Bindable var model: HomebrewModel

    var body: some View {
        Group {
            if let configuration = model.configuration {
                ScrollView {
                    VStack(alignment: .leading, spacing: PocketSpacing.l) {
                        if !configuration.problems.isEmpty {
                            PocketMessage(configuration.problems.joined(separator: "\n"), tone: .warning)
                        }
                        HomebrewSettingsCard(model: model, configuration: configuration)
                        HomebrewShellCard(model: model, configuration: configuration)
                        HomebrewTapsCard(model: model, configuration: configuration)
                        HomebrewFactsCard(configuration: configuration)
                    }
                    .padding(.bottom, PocketSpacing.l)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                PocketProgressRow(message: "Homebrew yapılandırması okunuyor…")
            }
        }
        .task { if model.configuration == nil { await model.loadConfiguration() } }
        .sheet(item: $model.environmentEdit) { edit in
            HomebrewEnvironmentEditSheet(edit: edit, model: model)
        }
        .alert(Text("\(model.untapCandidate ?? "") deposu kaldırılsın mı?"), isPresented: Binding(
            get: { model.untapCandidate != nil }, set: { if !$0 { model.untapCandidate = nil } })) {
            Button("Kaldır", role: .destructive) { if let name = model.untapCandidate { model.confirmUntap(name) } }
            Button("Vazgeç", role: .cancel) { model.untapCandidate = nil }
        } message: {
            Text("Bu depodan kurulu bir paket varsa kaldırma yapılmaz. Depoyu yeniden eklemek için adını yeniden yazman yeterli.")
        }
    }
}

// MARK: - Settings

private struct HomebrewSettingsCard: View {
    let model: HomebrewModel
    let configuration: HomebrewConfigurationSnapshot

    var body: some View {
        let effective = configuration.effective
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("Ayarlar", icon: "slider.horizontal.3") {
                Text(verbatim: (configuration.userFilePath as NSString).abbreviatingWithTildeInPath).font(.caption.monospaced())
            }
            Text("Homebrew bu ayarları brew.env dosyalarından okur. MacPocket yalnız kendi dosyanı değiştirir ve yazmadan önce satırı gösterir. Kabuk başlangıç dosyalarındaki export satırları burada görünmez.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if configuration.shellMovesUserFile {
                PocketMessage("Kabuğun XDG_CONFIG_HOME ayarlıyor: Terminal’deki brew ayarlarını $XDG_CONFIG_HOME/homebrew/brew.env dosyasından okur. Burada yapılan değişiklik MacPocket’in çalıştırdığı brew için geçerli; Terminal için aynı satırı o dosyaya ekle.",
                              tone: .warning)
            }
            flag(.noAutoUpdate, "Komutlardan önce kendiliğinden güncelleme", inverted: true, effective: effective,
                 detail: "Açıkken brew install ve upgrade önce brew update çalıştırır.")
            Divider()
            choice(.autoUpdateSeconds, "Kendiliğinden güncelleme aralığı", effective: effective,
                   options: HomebrewSetting.autoUpdateChoices, defaultValue: HomebrewSetting.defaultAutoUpdateSeconds, label: intervalText)
                .disabled(effective[HomebrewSetting.noAutoUpdate.key] != nil)
            Divider()
            flag(.noInstallCleanup, "Kurulumdan sonra temizlik", inverted: true, effective: effective,
                 detail: "Açıkken install ve upgrade eski sürümleri kendiliğinden siler.")
            Divider()
            choice(.cleanupMaxAgeDays, "Önbellekte tutma süresi", effective: effective,
                   options: HomebrewSetting.cleanupAgeChoices, defaultValue: HomebrewSetting.defaultCleanupAgeDays,
                   label: { String(localized: "\($0) gün") })
            Divider()
            flag(.noEnvHints, "Ayar ipuçlarını göster", inverted: true, effective: effective,
                 detail: "Homebrew çıktısındaki “HOMEBREW_… ile kapatabilirsin” satırları.")
            Divider()
            appFolder(effective: effective)
            Divider()
            analytics(effective: effective)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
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

    private func source(_ value: HomebrewEnvironment.Value?) -> String {
        guard let value else { return String(localized: "Homebrew varsayılanı") }
        return (configuration.environmentPaths[value.scope] ?? "").replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }

    private func row<Control: View>(_ title: LocalizedStringKey, detail: LocalizedStringKey?, value: HomebrewEnvironment.Value?,
                                    @ViewBuilder control: () -> Control) -> some View {
        HStack(alignment: .center, spacing: PocketSpacing.m) {
            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                Text(title).font(.body.weight(.medium))
                if let detail { Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                Text(verbatim: source(value)).font(.caption2.monospaced()).foregroundStyle(.tertiary)
            }
            Spacer(minLength: PocketSpacing.m)
            control()
        }
        .accessibilityElement(children: .contain)
    }

    /// A `HOMEBREW_NO_*` flag shown as the thing it turns off, so the switch reads naturally.
    private func flag(_ setting: HomebrewSetting, _ title: LocalizedStringKey, inverted: Bool, effective: [String: HomebrewEnvironment.Value],
                      detail: LocalizedStringKey) -> some View {
        let value = effective[setting.key]
        let isSet = value != nil
        return row(title, detail: detail, value: value) {
            Toggle(title, isOn: Binding(get: { inverted ? !isSet : isSet }, set: { on in
                model.proposeSetting(setting, value: (inverted ? !on : on) ? "1" : nil)
            }))
            .labelsHidden()
            .pocketSwitch()
        }
    }

    private func choice(_ setting: HomebrewSetting, _ title: LocalizedStringKey, effective: [String: HomebrewEnvironment.Value],
                        options: [Int], defaultValue: Int, label: @escaping (Int) -> String) -> some View {
        let value = effective[setting.key]
        let current = value.flatMap { Int($0.value) } ?? defaultValue
        let all = options.contains(current) ? options : (options + [current]).sorted()
        return row(title, detail: nil, value: value) {
            Picker(title, selection: Binding(get: { current }, set: { chosen in
                model.proposeSetting(setting, value: chosen == defaultValue ? nil : String(chosen))
            })) {
                ForEach(all, id: \.self) { option in
                    Text(verbatim: option == defaultValue ? String(localized: "\(label(option)) (varsayılan)") : label(option)).tag(option)
                }
            }
            .labelsHidden()
            .fixedSize()
        }
    }

    private func appFolder(effective: [String: HomebrewEnvironment.Value]) -> some View {
        let value = effective[HomebrewSetting.caskOptions.key]
        let current = HomebrewCaskOptions.appFolder(in: value?.value) ?? "/Applications"
        let userFolder = NSHomeDirectory() + "/Applications"
        let options = Array(Set(["/Applications", userFolder, current])).sorted()
        return row("Uygulamaların kurulduğu klasör", detail: "Cask’ler uygulamaları buraya koyar (HOMEBREW_CASK_OPTS --appdir); öteki seçenekler korunur.",
                   value: value) {
            Picker("Uygulamaların kurulduğu klasör", selection: Binding(get: { current }, set: { folder in
                guard HomebrewCaskOptions.isUsableFolder(folder) else { return }
                let options = HomebrewCaskOptions.setting(appFolder: folder == "/Applications" ? nil : folder, in: value?.value)
                model.proposeSetting(.caskOptions, value: options)
            })) {
                ForEach(options, id: \.self) { folder in
                    Text(verbatim: (folder as NSString).abbreviatingWithTildeInPath).tag(folder)
                }
            }
            .labelsHidden()
            .fixedSize()
        }
    }

    private func analytics(effective: [String: HomebrewEnvironment.Value]) -> some View {
        let forcedOff = effective[HomebrewSetting.noAnalytics.key]
        let enabled = configuration.analyticsEnabled
        return HStack(alignment: .center, spacing: PocketSpacing.m) {
            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                Text("Kullanım analizleri").font(.body.weight(.medium))
                Text(forcedOff != nil ? "brew.env’deki HOMEBREW_NO_ANALYTICS kapalı tutuyor; açmak için önce o satırı kaldır."
                     : "Homebrew’a hangi paketlerin kurulduğunu adsız olarak bildirir (brew analytics).")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: PocketSpacing.m)
            if let enabled {
                Toggle("Kullanım analizleri", isOn: Binding(get: { enabled && forcedOff == nil }, set: { model.setAnalytics($0) }))
                    .labelsHidden()
                    .pocketSwitch()
                    .disabled(forcedOff != nil || model.changesBlocked)
            } else {
                Text("Bilinmiyor").font(.callout).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .contain)
    }
}

/// The exact change to `brew.env`, shown before anything is written.
private struct HomebrewEnvironmentEditSheet: View {
    let edit: HomebrewEnvironmentEdit
    let model: HomebrewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            Text("Homebrew ayarı değişsin mi?").font(.title3.weight(.semibold))
            Text("Şu dosyada şu satır değişecek:").font(.callout)
            Text(verbatim: edit.path).font(.callout.monospaced()).textSelection(.enabled)
            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                if let removed = edit.removedLine { line("−", removed, tone: .critical) }
                if let added = edit.addedLine { line("+", added, tone: .success) }
            }
            .padding(PocketSpacing.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: PocketRadius.small, style: .continuous))
            Text("Dosyadaki öteki satırlar olduğu gibi kalır. Değişiklik bir sonraki brew komutunda geçerli olur.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let other = edit.alsoSetIn {
                PocketMessage(String(localized: "Aynı ayar \(other) dosyasında da var; o dosya değişmedikçe Homebrew onu okumaya devam eder."), tone: .warning)
            }
            HStack {
                if let export = edit.exportLine {
                    Button("Kabuk Satırını Kopyala", systemImage: "doc.on.doc") {
                        model.copy(export, confirmation: String(localized: "Satır kopyalandı. Kabuğunun başlangıç dosyasına kendin ekle."))
                        dismiss()
                    }
                    .help(Text(verbatim: export))
                }
                Spacer()
                Button("Vazgeç", role: .cancel) {
                    model.environmentEdit = nil
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Button("Dosyaya Yaz") { Task { await model.confirmEnvironmentEdit(edit) } }
                    .buttonStyle(.pocketPrimary)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(PocketSpacing.xl)
        .frame(width: 520)
    }

    private func line(_ mark: String, _ text: String, tone: PocketTone) -> some View {
        HStack(spacing: PocketSpacing.s) {
            Text(verbatim: mark).foregroundStyle(tone.readableTextColor).accessibilityHidden(true)
            Text(verbatim: text).textSelection(.enabled)
        }
        .font(.callout.monospaced())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(mark == "+" ? Text("Eklenecek: \(text)") : Text("Kaldırılacak: \(text)"))
    }
}

// MARK: - Shell

private struct HomebrewShellCard: View {
    let model: HomebrewModel
    let configuration: HomebrewConfigurationSnapshot

    var body: some View {
        let fish = (ProcessInfo.processInfo.environment["SHELL"] ?? "").hasSuffix("/fish")
        let line = HomebrewShellCheck.shellenvLine(brew: model.brewPath ?? "/opt/homebrew/bin/brew", fish: fish)
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("Kabuk", icon: "terminal")
            switch configuration.shellFinding {
            case .fine:
                PocketMessage("Yeni bir kabuk Homebrew komutlarını sistemdekilerden önce bulur.", tone: .success)
            case .missing, .afterSystem:
                PocketMessage(configuration.shellFinding == .missing
                              ? "Homebrew’un klasörü yeni bir kabuğun PATH’inde yok; brew ile kurulan komutlar Terminal’de bulunmaz."
                              : "Yeni bir kabukta /usr/bin, Homebrew’un klasöründen önce geliyor; ikisinde de olan komutlarda sistemdeki çalışır.",
                              tone: .warning)
                Text("Homebrew’un önerdiği satırı kabuğunun giriş dosyasına (zsh için ~/.zprofile) ekle. MacPocket bu dosyayı değiştirmez.")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: PocketSpacing.s) {
                    Text(verbatim: line).font(.callout.monospaced()).textSelection(.enabled)
                        .padding(PocketSpacing.s)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: PocketRadius.small, style: .continuous))
                    Button("Kopyala", systemImage: "doc.on.doc") {
                        model.copy(line, confirmation: String(localized: "Satır kopyalandı. Kabuğunun giriş dosyasına ekle, sonra yeni bir Terminal penceresi aç."))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }
}

// MARK: - Taps

private struct HomebrewTapsCard: View {
    let model: HomebrewModel
    let configuration: HomebrewConfigurationSnapshot
    @State private var newTap = ""

    var body: some View {
        let blocked = model.changesBlocked
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("Depolar", icon: "tray.2") {
                Text(verbatim: "\(configuration.taps.count)")
            }
            if configuration.taps.isEmpty {
                Text("Ek depo yok. Homebrew kendi formül ve cask listelerini depo eklemeden okur.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(configuration.taps, id: \.self) { tap in
                    HStack {
                        Image(systemName: "tray").foregroundStyle(.tint).accessibilityHidden(true)
                        Text(verbatim: tap).font(.callout.monospaced())
                        Spacer()
                        Button("Kaldır…") { model.untapCandidate = tap }
                            .controlSize(.small)
                            .disabled(blocked)
                            .accessibilityLabel(Text("\(tap) deposunu kaldır"))
                    }
                }
            }
            HStack(spacing: PocketSpacing.s) {
                TextField("kullanıcı/depo", text: $newTap)
                    .pocketRoundedTextField()
                    .font(.callout.monospaced())
                    .frame(maxWidth: 260)
                    .onSubmit(add)
                    .accessibilityLabel("Eklenecek depo")
                Button("Depo Ekle", action: add)
                    .disabled(blocked || newTap.trimmingCharacters(in: .whitespaces).isEmpty)
                Spacer(minLength: 0)
            }
            Text("Yalnız GitHub’daki kullanıcı/depo adıyla eklenir (brew tap). Bir depo, Homebrew’un kendi listelerinde olmayan paketleri getirir; güvendiğin kaynakları ekle.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }

    private func add() {
        guard !model.changesBlocked else { return }
        if model.addTap(newTap) { newTap = "" }
    }
}

// MARK: - Facts

private struct HomebrewFactsCard: View {
    let configuration: HomebrewConfigurationSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("brew config", icon: "info.circle")
            if let config = configuration.config {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: PocketSpacing.l, verticalSpacing: PocketSpacing.xs) {
                    ForEach(config.facts) { entry in
                        GridRow {
                            Text(verbatim: entry.key).foregroundStyle(.secondary)
                            Text(verbatim: entry.value).font(.callout.monospaced()).textSelection(.enabled)
                                .lineLimit(2).truncationMode(.middle)
                        }
                        .font(.callout)
                        .accessibilityElement(children: .combine)
                    }
                }
                if config.commandLineTools == nil {
                    PocketMessage("Komut satırı araçları (CLT) kurulu değil; bazı formüller derlenemez. Kurmak için Terminal’de xcode-select --install çalıştır.",
                                  tone: .warning)
                }
            } else {
                Text("brew config okunamadı.").font(.callout).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }
}
