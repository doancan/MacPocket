import AppKit
import KeyboardShortcuts
import SwiftUI

struct SettingsView: View {
    @Bindable var model: AppModel
    @Environment(\.sshNavigate) private var navigate
    private enum ImportTarget { case config, knownHosts }
    @State private var importing = false
    @State private var lastImportTarget: ImportTarget?
    @State private var knownHostsInvalid = false
    @State private var pendingPath: String?
    @State private var invalidMessage: String?

    var body: some View {
        Form {
            general
            files
            importSection
            backups
        }
        .formStyle(.grouped)
        .fileImporter(
            isPresented: $importing,
            allowedContentTypes: [.data]
        ) { result in
            let url: URL
            switch result {
            case .success(let picked): url = picked
            case .failure(let error):
                if AppLog.isUserCancel(error) { return }
                AppLog.error(.settings, error)
                switch lastImportTarget {
                case .config: invalidMessage = String(localized: "SSH.settings.configFile.invalid", defaultValue: "Mutlak yolu olan bir dosya seçin.")
                case .knownHosts: knownHostsInvalid = true
                case nil: break
                }
                return
            }
            guard let target = lastImportTarget else { return }
            let path = model.settings.displayPath(for: url)
            switch target {
            case .config: requestSwitch(path)
            case .knownHosts: switchKnownHosts(path)
            }
        }
        .confirmationDialog(
            String(localized: "SSH.settings.switch.title", defaultValue: "Kaydedilmemiş değişiklikler kaydedilsin mi?"),
            isPresented: Binding(get: { pendingPath != nil }, set: { if !$0 { pendingPath = nil } }),
            presenting: pendingPath
        ) { path in
            Button(String(localized: "SSH.settings.switch.save", defaultValue: "Kaydet ve Değiştir")) {
                Task {
                    switch await model.saveThenSwitchConfig(to: path) {
                    case .switched: invalidMessage = nil
                    case .invalid: invalidMessage = String(localized: "SSH.settings.configFile.invalid", defaultValue: "Mutlak yolu olan bir dosya seçin.")
                    case .failed(let message): invalidMessage = message
                    }
                }
            }
            Button(String(localized: "SSH.settings.switch.discard", defaultValue: "At ve Değiştir"), role: .destructive) {
                _ = model.switchConfig(to: path, discardingUnsavedChanges: true)
            }
        }
    }

    @ViewBuilder private var general: some View {
        Section(String(localized: "SSH.settings.connection", defaultValue: "Bağlantı")) {
            Picker(String(localized: "SSH.settings.terminal", defaultValue: "Terminal"), selection: Binding(
                get: { model.settings.terminal }, set: { model.settings.setTerminal($0) }
            )) {
                ForEach(TerminalChoice.allCases, id: \.self) { choice in
                    let name = choice.displayName
                    Text(verbatim: model.isTerminalInstalled(choice) ? name : String(localized: "SSH.settings.terminal.notInstalled %@", defaultValue: "\(name) (yüklü değil)"))
                        .tag(choice).selectionDisabled(!model.isTerminalInstalled(choice))
                }
            }
            KeyboardShortcuts.Recorder(String(localized: "SSH.settings.shortcut", defaultValue: "Hızlı Bağlan kısayolu"), name: .quickConnect)
        }
    }

    @ViewBuilder private var files: some View {
        Section(String(localized: "SSH.settings.configFile", defaultValue: "Config Dosyası")) {
            LabeledContent(String(localized: "SSH.settings.configFile", defaultValue: "Config Dosyası")) {
                Text(verbatim: model.settings.configPath).lineLimit(1).truncationMode(.middle)
                    .textSelection(.enabled).help(model.settings.configPath)
            }
            HStack {
                Button(String(localized: "SSH.action.choose", defaultValue: "Seç…")) { lastImportTarget = .config; importing = true }
                Button(String(localized: "SSH.settings.configFile.useDefault", defaultValue: "~/.ssh/config Kullan")) { requestSwitch(AppSettings.defaultConfigPath) }
                    .disabled(model.commandBuilder.usesDefaultConfig)
                Spacer()
                RevealInFinderButton(url: model.store.fileURL, exists: model.store.loadState != .missing)
            }
            if let invalidMessage {
                Text(verbatim: invalidMessage).font(.footnote).foregroundStyle(.red)
            }
            if !model.commandBuilder.usesDefaultConfig {
                Text(String(localized: "SSH.settings.configFile.customNote", defaultValue: "Terminalde doğrudan “ssh host” yazarsanız bu dosya kullanılmaz; uygulama -F ile bağlanır."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if !model.commandBuilder.usesDefaultConfig || model.settings.knownHostsPath != AppSettings.defaultKnownHostsPath {
                Button(String(localized: "SSH.systemLink.open", defaultValue: "Sistem ssh’ında Etkinleştir…")) { model.beginSystemLink() }
                    .help(String(localized: "SSH.systemLink.help", defaultValue: "Terminal ve VS Code gibi araçların bu config’i görmesini sağlar."))
            }
        }

        Section(String(localized: "SSH.settings.knownHostsFile", defaultValue: "known_hosts dosyası")) {
            LabeledContent(String(localized: "SSH.settings.knownHostsFile", defaultValue: "known_hosts dosyası")) {
                Text(verbatim: model.settings.knownHostsPath).lineLimit(1).truncationMode(.middle)
                    .textSelection(.enabled).help(model.settings.knownHostsPath)
            }
            HStack {
                Button(String(localized: "SSH.action.choose", defaultValue: "Seç…")) { lastImportTarget = .knownHosts; importing = true }
                Button(String(localized: "SSH.settings.knownHostsFile.useDefault", defaultValue: "~/.ssh/known_hosts kullan")) {
                    switchKnownHosts(AppSettings.defaultKnownHostsPath)
                }
                .disabled(model.settings.knownHostsPath == AppSettings.defaultKnownHostsPath)
                Spacer()
                RevealInFinderButton(url: model.knownHosts.fileURL, exists: model.knownHosts.loadState != .missing)
            }
            if knownHostsInvalid {
                Text(String(localized: "SSH.settings.knownHostsFile.invalid", defaultValue: "Bu yol kullanılamaz. Mutlak bir yol seçin.")).font(.footnote).foregroundStyle(.red)
            }
            if model.settings.knownHostsPath != AppSettings.defaultKnownHostsPath {
                Text(String(localized: "SSH.settings.knownHostsFile.customNote", defaultValue: "ssh, config'inizde UserKnownHostsFile ayarlı değilse yine ~/.ssh/known_hosts okur."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var importSection: some View {
        Section {
            LabeledContent {
                ExportButton(model: model)
            } label: {
                Text(String(localized: "SSH.export.title", defaultValue: "SSH yedeği"))
                Text(String(localized: "SSH.export.detail", defaultValue: "config, Include dosyaları, anahtarlar ve known_hosts tek bir klasöre kopyalanır. Klasör özel anahtarlarınızı içerir; yalnızca sizin erişebildiğiniz bir yerde saklayın."))
            }
            LabeledContent {
                ImportButton(model: model, title: String(localized: "SSH.restore.choose", defaultValue: "Yedekten Geri Yükle…"))
            } label: {
                Text(String(localized: "SSH.restore.title", defaultValue: "Geri yükle"))
                Text(String(localized: "SSH.import.section.footer", defaultValue: "Bir SSH yedeğini, başka bir Mac’ten kopyalanmış .ssh klasörünü ya da tek bir config veya known_hosts dosyasını seçin. Mevcut hiçbir dosyanın üzerine yazılmaz."))
            }
        } header: {
            Text(String(localized: "SSH.backupRestore.section", defaultValue: "Yedekle ve Geri Yükle"))
        }
    }

    @ViewBuilder private var backups: some View {
        Section {
            let count = String(model.settings.backupCount)
            Stepper(
                value: Binding(get: { model.settings.backupCount }, set: { model.setBackupCount($0) }),
                in: AppSettings.backupCountRange
            ) {
                Text(String(localized: "SSH.settings.backups.count %@", defaultValue: "Saklanacak yedek sayısı: \(count)"))
            }
            Button(String(localized: "SSH.settings.backups.show", defaultValue: "Kayıt Geçmişini Göster…")) { navigate(.backups) }
        } header: {
            Text(String(localized: "SSH.settings.backups", defaultValue: "Kayıt Geçmişi"))
        } footer: {
            Text(String(localized: "SSH.settings.backups.footer", defaultValue: "Her kaydetmeden önce config ve known_hosts dosyasının eski hâli saklanır; geri almak içindir. Yeni bir Mac’e taşınmak için “SSH Yedeği Al…” kullanın."))
        }
    }

    private func switchKnownHosts(_ path: String) {
        knownHostsInvalid = !model.switchKnownHosts(to: path)
    }

    private func requestSwitch(_ path: String) {
        invalidMessage = nil
        switch model.switchConfig(to: path) {
        case .needsConfirmation: pendingPath = path
        case .invalid: invalidMessage = String(localized: "SSH.settings.configFile.invalid", defaultValue: "Mutlak yolu olan bir dosya seçin.")
        case .switched, .unchanged: break
        }
    }
}

/// Shows the file in Finder (the path as configured, a symlink itself rather than its target). Disabled, with
/// the reason as help, while the file does not exist.
private struct RevealInFinderButton: View {
    let url: URL
    let exists: Bool

    var body: some View {
        Button(String(localized: "SSH.settings.revealInFinder", defaultValue: "Finder’da Göster")) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
        .disabled(!exists)
        .help(exists ? url.path : String(localized: "SSH.settings.revealInFinder.missing", defaultValue: "Dosya henüz yok."))
    }
}

/// Asks for a folder and copies ~/.ssh into a new private folder there ("ssh-backup-…"); the result is shown
/// in an alert with a way to open it.
private struct ExportButton: View {
    @Bindable var model: AppModel
    @State private var choosing = false
    @State private var working = false

    var body: some View {
        Button(String(localized: "SSH.export.choose", defaultValue: "SSH Yedeği Al…")) { choosing = true }
            .disabled(working)
            .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { result in
                switch result {
                case .success(let url):
                    let scoped = url.startAccessingSecurityScopedResource()
                    working = true
                    Task {
                        await model.exportSSHFolder(to: url)
                        if scoped { url.stopAccessingSecurityScopedResource() }
                        working = false
                    }
                case .failure(let error):
                    if AppLog.isUserCancel(error) { return }
                    AppLog.error(.settings, error)
                    model.errorMessage = Messages.text(for: error)
                }
            }
            .alert(
                String(localized: "SSH.export.done.title", defaultValue: "SSH Yedeği Alındı"),
                isPresented: Binding(get: { model.exportResult != nil }, set: { if !$0 { model.exportResult = nil } }),
                presenting: model.exportResult
            ) { result in
                Button(String(localized: "SSH.settings.revealInFinder", defaultValue: "Finder’da Göster")) {
                    NSWorkspace.shared.activateFileViewerSelecting([result.folder])
                    model.exportResult = nil
                }
                Button(String(localized: "SSH.action.close", defaultValue: "Kapat"), role: .cancel) { model.exportResult = nil }
            } message: { result in
                let count = String(result.files.count)
                let folder = model.settings.displayPath(for: result.folder)
                Text(String(localized: "SSH.export.done.message %@ %@", defaultValue: "\(count) dosya şuraya kopyalandı: \(folder). Yeni Mac’te SSH Ayarları → “Yedekten Geri Yükle…” ile geri yükleyin."))
            }
    }
}

