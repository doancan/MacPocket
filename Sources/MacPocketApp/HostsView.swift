import MacPocketCore
import MacPocketUI
import SwiftUI
import MacPocketShared

/// One draft for the app session: it outlives the page, so switching Network tabs or pages keeps unsaved edits.
@MainActor
final class HostsModel: ObservableObject {
    static var shared: HostsModel {
        if let created { return created }
        let model = HostsModel()
        created = model
        return model
    }
    private(set) static var created: HostsModel?

    /// The file as it was read; the draft's edits are made on it.
    @Published private(set) var saved = HostsFile(parsing: "")
    /// The text exactly as read; `saved.text` is normalized (it always ends in a newline), so a file without one
    /// would look changed against it. Every comparison with the disk and the write's base use this.
    private var savedRaw = ""
    @Published var draft = HostsFile(parsing: "")
    @Published private(set) var error: String?
    @Published private(set) var notice: String?
    @Published private(set) var saving = false
    @Published private(set) var hasBackup = false
    /// Another app or command wrote the file while there were unsaved edits; saving them would drop its lines.
    @Published private(set) var changedOnDisk = false
    /// Asks whether to load the file's new contents or save over them.
    @Published var conflictPresented = false
    /// Asks whether to give up the unsaved edits for the backup.
    @Published var restoreConfirmationPresented = false
    private let path: String
    private let backupText: () -> String?
    private let writeFile: (String, String) async throws -> Void

    init(path: String = HostsFile.path, backupText: @escaping () -> String? = { HostsWriter.backupText },
         writeFile: @escaping (String, String) async throws -> Void = { try await HostsWriter.write($0, replacing: $1) }) {
        self.path = path
        self.backupText = backupText
        self.writeFile = writeFile
    }

    var isDirty: Bool { draft.text != saved.text }

    /// Reads the file. Unsaved edits are kept; when the file changed under them, `changedOnDisk` says so.
    func load() {
        do {
            let text = try String(contentsOfFile: path, encoding: .utf8)
            if isDirty {
                changedOnDisk = text != savedRaw
            } else {
                savedRaw = text
                saved = HostsFile(parsing: text)
                draft = saved
                changedOnDisk = false
            }
            error = nil
        } catch {
            self.error = String(localized: "Hosts dosyası okunamadı: \(error.localizedDescription)")
        }
        hasBackup = FileManager.default.fileExists(atPath: HostsWriter.backupPath)
    }

    /// Drops the unsaved edits and shows the file as it is now.
    func reloadFromDisk() {
        draft = saved
        changedOnDisk = false
        load()
    }

    func save() async {
        if changedOnDisk { conflictPresented = true; return }
        await write(draft.text, replacing: savedRaw, success: String(localized: "Kaydedildi; DNS önbelleği temizlendi."))
    }

    /// Saves the edits over whatever the file holds now, after the person chose to.
    func saveOverChanges() async {
        guard let current = currentText() else { return }
        await write(draft.text, replacing: current, success: String(localized: "Kaydedildi; DNS önbelleği temizlendi."))
    }

    /// Restores at once when nothing would be lost, otherwise asks.
    func requestRestore() async {
        if isDirty { restoreConfirmationPresented = true } else { await restoreBackup() }
    }

    func restoreBackup() async {
        guard let text = backupText() else { error = HostsWriteError.noBackup.localizedDescription; return }
        guard let current = currentText() else { return }
        await write(text, replacing: current, success: String(localized: "Önceki hali geri yüklendi."))
    }

    private func currentText() -> String? {
        do {
            return try String(contentsOfFile: path, encoding: .utf8)
        } catch {
            self.error = String(localized: "Hosts dosyası okunamadı: \(error.localizedDescription)")
            return nil
        }
    }

    private func write(_ text: String, replacing base: String, success: String) async {
        saving = true
        defer { saving = false }
        do {
            try await writeFile(text, base)
            draft = saved
            load()
            notice = success
        } catch HostsWriteError.cancelled {
            notice = nil
        } catch HostsWriteError.changedOnDisk {
            changedOnDisk = true
            conflictPresented = true
            notice = nil
        } catch {
            self.error = error.localizedDescription
            notice = nil
        }
    }

    func add(address: String, hostnames: String, comment: String, group: String?) -> Bool {
        do {
            try draft.add(address: address, hostnames: hostnames, comment: comment, group: group)
            error = nil
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }
}

struct HostsView: View {
    @ObservedObject private var model = HostsModel.shared
    @State private var search = ""
    @State private var address = ""
    @State private var hostnames = ""
    @State private var comment = ""
    @State private var group = ""
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.l) {
            PocketPageHeading(title: "Hosts Dosyası",
                              subtitle: "Alan adlarını bir IP’ye yönlendir veya engelle; satırları ve grupları tek tıkla aç/kapat.",
                              icon: "list.bullet.rectangle.portrait") {
                HStack {
                    if model.hasBackup {
                        Button { Task { await model.requestRestore() } } label: {
                            Label("Önceki hali", systemImage: "clock.arrow.circlepath")
                        }
                        .help("MacPocket’in son kaydetmeden önce aldığı yedeği geri yükle")
                    }
                    Button("Vazgeç") { model.reloadFromDisk() }.disabled(!model.isDirty)
                    Button { Task { await model.save() } } label: { Label("Kaydet", systemImage: "checkmark") }
                        .buttonStyle(.pocketPrimary)
                        .disabled(!model.isDirty || model.saving)
                        .keyboardShortcut("s", modifiers: .command)
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: PocketSpacing.l) {
                    if let error = model.error { PocketMessage(error, tone: .warning) }
                    if let notice = model.notice, !model.isDirty { PocketMessage(notice, tone: .success) }
                    if model.isDirty && model.changedOnDisk {
                        PocketMessage("Hosts dosyası sen düzenlerken başka bir uygulama tarafından değiştirildi. Kaydetmeden önce dosyadaki hali yükleyebilir ya da değişikliklerinle üzerine yazabilirsin.",
                                      tone: .warning)
                    } else if model.isDirty {
                        PocketMessage("Kaydedilmemiş değişiklikler var. Kaydederken macOS yönetici parolasını sorar; önceki dosya yedeklenir.",
                                      tone: .accent)
                    }
                    addForm
                    PocketSearchField("IP, alan adı veya not ara…", text: $search, focus: $searchFocused).frame(maxWidth: 320)
                    ForEach(model.draft.groups) { group in
                        let entries = group.entries.filter(matches)
                        if !entries.isEmpty || (search.isEmpty && group.name != nil) {
                            HostsGroupCard(group: group, entries: entries,
                                           setGroup: { model.draft.setGroupEnabled(group.name, $0) },
                                           setEntry: { model.draft.setEnabled($0, $1) },
                                           remove: { model.draft.remove($0) })
                        }
                    }
                    Text("Kapalı satırlar dosyada # ile yorum satırına çevrilir, silinmez. “## Ad - Start ##” ile “## Ad - End ##” arasındaki satırlar bir grup sayılır. localhost ve broadcasthost satırları macOS için gereklidir ve değiştirilemez.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                .padding(.bottom, PocketSpacing.l)
            }
        }
        .pocketPage()
        .onAppear { model.load() }
        .alert("Önceki hali geri yüklensin mi?", isPresented: $model.restoreConfirmationPresented) {
            Button("Geri Yükle", role: .destructive) { Task { await model.restoreBackup() } }
            Button("Vazgeç", role: .cancel) {}
        } message: {
            Text("Kaydedilmemiş değişikliklerin silinir.")
        }
        .alert("Hosts dosyası değişti", isPresented: $model.conflictPresented) {
            Button("Dosyadaki hali yükle") { model.reloadFromDisk() }
            Button("Yine de kaydet", role: .destructive) { Task { await model.saveOverChanges() } }
            Button("Vazgeç", role: .cancel) {}
        } message: {
            Text("Sen düzenlerken başka bir uygulama ya da komut hosts dosyasını değiştirdi. Değişikliklerini kaydedersen onun eklediği satırlar silinir; dosyadaki hali yüklersen kaydedilmemiş değişikliklerin silinir.")
        }
    }

    private func matches(_ entry: HostsEntry) -> Bool {
        search.isEmpty || entry.address.localizedCaseInsensitiveContains(search)
            || entry.hostnames.contains { $0.localizedCaseInsensitiveContains(search) }
            || (entry.comment?.localizedCaseInsensitiveContains(search) ?? false)
    }

    private var groupNames: [String] { model.draft.groups.compactMap(\.name) }

    private var addForm: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("Satır ekle", icon: "plus.circle")
            HStack(spacing: PocketSpacing.s) {
                TextField("IP adresi", text: $address, prompt: Text(verbatim: "127.0.0.1"))
                    .frame(width: 150)
                Button("Engelle") { address = "0.0.0.0" }
                    .buttonStyle(.bordered)
                    .help("0.0.0.0 adresi, alan adına hiçbir yerden ulaşılamamasını sağlar")
                TextField("Alan adları", text: $hostnames, prompt: Text(verbatim: "ornek.local www.ornek.local"))
                TextField("Not", text: $comment).frame(width: 160)
                Menu {
                    Button("Grupsuz") { group = "" }
                    if !groupNames.isEmpty { Divider() }
                    ForEach(groupNames, id: \.self) { name in Button(name) { group = name } }
                } label: {
                    Text(group.isEmpty ? String(localized: "Grupsuz") : group).lineLimit(1)
                }
                .frame(width: 130)
                TextField("veya yeni grup", text: $group).frame(width: 120)
                Button {
                    if model.add(address: address, hostnames: hostnames, comment: comment, group: group.isEmpty ? nil : group) {
                        hostnames = ""
                        comment = ""
                    }
                } label: { Label("Ekle", systemImage: "plus") }
                .disabled(address.isEmpty || hostnames.isEmpty)
            }
            .pocketRoundedTextField()
        }
        .pocketCard()
    }
}

private struct HostsGroupCard: View {
    let group: HostsGroup
    let entries: [HostsEntry]
    let setGroup: (Bool) -> Void
    let setEntry: (UUID, Bool) -> Void
    let remove: (UUID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            HStack {
                Label {
                    Text(group.name.map { String($0) } ?? String(localized: "Genel")).font(.headline)
                } icon: {
                    Image(systemName: group.name == nil ? "doc.plaintext" : "folder")
                }
                Text(String(localized: "\(group.entries.count) satır")).font(.caption).foregroundStyle(.secondary)
                Spacer()
                if !group.editable.isEmpty {
                    Toggle(isOn: Binding(get: { group.anyEnabled }, set: { setGroup($0) })) { Text("Grubu aç/kapat") }
                        .pocketSwitch().labelsHidden()
                        .help(group.anyEnabled ? "Gruptaki tüm satırları kapat" : "Gruptaki tüm satırları aç")
                }
            }
            if entries.isEmpty {
                Text("Satır yok").foregroundStyle(.secondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                        if index > 0 { Divider() }
                        row(entry)
                    }
                }
            }
        }
        .pocketCard()
    }

    private func row(_ entry: HostsEntry) -> some View {
        HStack(spacing: PocketSpacing.m) {
            // The visible label is the row itself; VoiceOver still needs to hear which line the checkbox
            // switches.
            Toggle(isOn: Binding(get: { entry.isEnabled }, set: { setEntry(entry.id, $0) })) {
                Text("\(entry.address) \(entry.hostnames.joined(separator: " ")) satırı etkin")
            }
                .toggleStyle(.checkbox).labelsHidden()
                .disabled(entry.isSystem)
            Text(verbatim: entry.address).font(.callout.monospaced()).frame(width: 170, alignment: .leading)
                .foregroundStyle(entry.isBlock ? PocketTone.warning.readableTextColor : .primary)
                .textSelection(.enabled)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: entry.hostnames.joined(separator: "  ")).lineLimit(2).textSelection(.enabled)
                if let comment = entry.comment { Text(verbatim: comment).font(.caption).foregroundStyle(.secondary) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if entry.isSystem {
                Image(systemName: "lock.fill").foregroundStyle(.tertiary).help("macOS için gerekli")
                    .frame(width: 24)
            } else {
                Button { remove(entry.id) } label: { Image(systemName: "trash") }
                    .buttonStyle(.borderless).help("Satırı sil").accessibilityLabel("Satırı sil")
                    .frame(width: 24)
            }
        }
        .opacity(entry.isEnabled ? 1 : 0.55)
        .padding(.vertical, PocketSpacing.xs)
    }
}
