import MacPocketCore
import MacPocketUI
import SwiftUI

/// Geliştirici › Depolama Yeri: choose an external drive once; build output and large caches go there through
/// each tool's own setting and come back to the Mac while the drive is away (ADR 0014).
struct DeveloperStorageLocationView: View {
    static let searchItems = DeveloperStorageVolumeCard.searchItems

    @State private var model = DeveloperStorageLocationModel()
    @State private var confirmingMove = false
    @State private var confirmingUndoAll = false
    @State private var deleting: DeveloperStorageLocationModel.ToolRow?
    @State private var undoing: DeveloperStorageLocationModel.ToolRow?
    @State private var confirmingStop = false
    @State private var trashingDriveFolder: DeveloperStorageLocationModel.ToolRow?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PocketSpacing.l) {
                if model.volumes.isEmpty, !model.hasRecord, model.activity != .loading {
                    PocketEmptyState(title: "Harici disk takılı değil", systemImage: "externaldrive.badge.xmark",
                                     detail: "APFS biçimli bir harici SSD tak; burada görünür.")
                } else {
                    DeveloperStorageVolumeCard(model: model, confirmingUndoAll: $confirmingUndoAll)
                }
                if let problem = model.service.recordError {
                    PocketMessage(String(localized: "Taşıma kaydı okunamadı (\(problem)). Taşınan araçlar disk takılınca ya da çıkarılınca güncellenmiyor ve kayıt okunana kadar yeni araç taşınamaz."),
                                  tone: .warning)
                }
                if let free = model.lowStartupFreeBytes, !model.largestMovable.isEmpty {
                    PocketMessage(lowDiskText(free: free), tone: .warning)
                }
                if let notice = model.notice {
                    PocketMessage(notice.text, tone: notice.tone == .success ? .success : .warning)
                        .dismissible { model.dismissNotice() }
                }
                activityRow
                if !model.rows.isEmpty {
                    toolsCard
                }
                if let docker = model.rows.first(where: { $0.tool == .docker }) {
                    DeveloperStorageDockerCard(row: docker, openDocker: model.openDocker)
                }
                notMovedNote
            }
            .padding(.bottom, PocketSpacing.l)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.automatic)
        .task {
            await model.load()
            model.startObservingDisks()
        }
        .onDisappear { model.stop() }
        // An operation reloads the page itself when it finishes; a record change it causes must not load twice.
        .onChange(of: model.service.record) { _, _ in
            guard !model.isBusy else { return }
            Task { await model.load() }
        }
        // An operation started here or on an earlier visit: the page shows its result once it has ended.
        .onChange(of: model.service.operation) { _, operation in
            guard operation == nil else { return }
            Task { await model.load() }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in
            Task { await model.refreshRunning() }
        }
        .alert(moveTitle, isPresented: $confirmingMove) {
            Button("Taşı") { model.moveSelected() }
            Button("Vazgeç", role: .cancel) {}
        } message: {
            Text(moveMessage)
        }
        .alert("Taşıma durdurulsun mu?", isPresented: $confirmingStop) {
            Button("Durdur", role: .destructive) { model.service.stopMove() }
            Button("Devam Et", role: .cancel) {}
        } message: {
            Text("Kopyalanan kısım diskten silinir ve ayar değişmez. Henüz sırası gelmemiş araçlara dokunulmaz; taşımayı sonra yeniden başlatabilirsin.")
        }
        .alert("Tüm araçlar eski konumlarına dönsün mü?", isPresented: $confirmingUndoAll) {
            Button("Hepsini Geri Al") { model.undo(model.record?.entries.map(\.tool) ?? []) }
            Button("Vazgeç", role: .cancel) {}
        } message: {
            Text(undoAllMessage)
        }
        .alert(deleteTitle, isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { row in
            Button(row.tool.isRebuildable ? "Kalıcı Olarak Sil" : "Çöp Sepeti’ne Taşı", role: .destructive) {
                model.deleteOldCopy(row.tool)
            }
            Button("Vazgeç", role: .cancel) {}
        } message: { row in
            Text(deleteMessage(row))
        }
        .alert(trashDriveFolderTitle, isPresented: Binding(get: { trashingDriveFolder != nil }, set: { if !$0 { trashingDriveFolder = nil } }),
               presenting: trashingDriveFolder) { row in
            Button("Çöp Sepeti’ne Taşı", role: .destructive) { model.trashDriveFolder(row.tool) }
            Button("Vazgeç", role: .cancel) {}
        } message: { row in
            Text(trashDriveFolderMessage(row))
        }
        .alert(undoTitle, isPresented: Binding(get: { undoing != nil }, set: { if !$0 { undoing = nil } }), presenting: undoing) { row in
            Button("Geri Al") { model.undo([row.tool]) }
            Button("Vazgeç", role: .cancel) {}
        } message: { row in
            Text(undoMessage(row))
        }
    }

    private var trashDriveFolderTitle: String {
        guard let row = trashingDriveFolder else { return "" }
        return String(localized: "Diskteki \(row.tool.title) klasörü Çöp Sepeti’ne taşınsın mı?")
    }

    /// The folder may hold what the tool wrote on the drive after an undo pointed it back: that exists nowhere else.
    private func trashDriveFolderMessage(_ row: DeveloperStorageLocationModel.ToolRow) -> String {
        let path = model.leftDriveFolder(for: row.tool) ?? ""
        return String(localized: "\(path) Çöp Sepeti’ne taşınır; araç sonra yeniden taşınabilir. Bu klasörde geri almadan sonra diske yazılmış ve başka yerde olmayan veriler olabilir; önce Finder’da göz at. Çöp Sepeti boşaltılana kadar geri alabilirsin.")
    }

    /// Names the largest movable tools while the startup disk is low; selecting and moving stays the person's.
    private func lowDiskText(free: Int64) -> String {
        let names = model.largestMovable.map { row in
            developerStorageSizeText(row.size).map { "\(row.tool.title) (\($0))" } ?? row.tool.title
        }.joined(separator: ", ")
        return String(localized: "Başlangıç diskinde \(pocketDiskBytes(free)) boş kaldı. En çok yer açacak olanlar: \(names). Seçip harici diske taşıyabilirsin.")
    }

    private var undoTitle: String {
        guard let row = undoing else { return "" }
        return String(localized: "\(row.tool.title) eski konumuna dönsün mü?")
    }

    private func undoMessage(_ row: DeveloperStorageLocationModel.ToolRow) -> String {
        let path = ((row.entry?.originalLocation ?? "") as NSString).abbreviatingWithTildeInPath
        guard let entry = row.entry else { return String(localized: "Ayar \(path) konumuna döner. Harici diskteki veri silinmez.") }
        if entry.oldCopyRemoved, !row.tool.isRebuildable {
            let copyBack = String(localized: "Ayar \(path) konumuna döner. Eski kopya silindiği için veri önce harici diskten geri kopyalanır; disk takılı olmalı.")
            return DeveloperStorageLocationModel.leavesDataOnDrive(entry) ? copyBack + " " + driveOnlyNote(entry) : copyBack
        }
        return String(localized: "Ayar \(path) konumuna döner.") + " " + driveOnlyNote(entry) + " "
            + String(localized: "Harici diskteki veri silinmez.")
    }

    private var undoAllMessage: String {
        let entries = model.record?.entries ?? []
        var lines = [String(localized: "Ayarlar taşımadan önceki değerlerine döner. Harici diskteki veriler silinmez; eski kopyası silinmiş arşiv ve modeller önce geri kopyalanır.")]
        lines += entries.filter(DeveloperStorageLocationModel.leavesDataOnDrive).map { "\($0.tool.title): \(driveOnlyNote($0))" }
        if entries.contains(where: \.tool.isRebuildable) { lines.append(Self.rebuildableNote) }
        return lines.joined(separator: "\n\n")
    }

    private static var rebuildableNote: String {
        String(localized: "Önbelleklerin taşımadan sonra diske yazılan kısmı orada kalır; araç dahili diskte yeniden oluşturur.")
    }

    /// Undo points the setting back at the kept old copy and copies nothing back: what the tool wrote to the drive
    /// since the move stays only there. Said only from a completed comparison; otherwise the check failed.
    private func driveOnlyNote(_ entry: DeveloperStorageEntry) -> String {
        if entry.tool.isRebuildable { return Self.rebuildableNote }
        switch model.driveOnly[entry.tool] {
        case .checked(let items)? where items.isEmpty:
            return String(localized: "Taşımadan sonra diske yeni bir şey yazılmamış; araç dahili diskteki kopyayla devam eder.")
        case .checked(let items)?:
            let shown = items.prefix(Self.listedDriveOnlyItems).map { "\($0.name) (\(pocketDiskBytes($0.bytes)))" }.joined(separator: ", ")
            let more = items.count - Self.listedDriveOnlyItems
            let list = more > 0 ? String(localized: "\(shown) ve \(more) öğe daha") : shown
            return String(localized: "Geri kopyalanmaz: taşımadan sonra diske yazılanlar yalnız diskte kalır ve araç onları artık görmez: \(list).")
        case .unknown(let reason)?:
            return String(localized: "Diskte yalnız orada olan veri olup olmadığı kontrol edilemedi (\(reason.explanation)). Taşımadan sonra diske yazılanlar geri kopyalanmaz; diskte kalır ve araç onları artık görmez.")
        case nil:
            return String(localized: "Diskte yalnız orada olan veri olup olmadığı kontrol edilemedi. Taşımadan sonra diske yazılanlar geri kopyalanmaz; diskte kalır ve araç onları artık görmez.")
        }
    }

    private static let listedDriveOnlyItems = 5

    // MARK: Tools

    private var toolsCard: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("Araçlar", icon: "hammer") {
                if model.rows.contains(where: \.measuring) {
                    ProgressView().controlSize(.small).accessibilityLabel("Boyutlar ölçülüyor")
                }
            }
            VStack(spacing: 0) {
                let rows = model.rows.filter { $0.tool != .docker }
                ForEach(rows) { row in
                    DeveloperStorageToolRow(model: model, row: row, onDeleteOldCopy: { deleting = row },
                                            onTrashDriveFolder: { trashingDriveFolder = row }, onUndo: {
                        Task {
                            await model.checkDriveOnlyData([row.tool])
                            undoing = row
                        }
                    })
                    if row.id != rows.last?.id { Divider() }
                }
            }
            Divider()
            moveBar
        }
        .pocketCard()
    }

    private var moveBar: some View {
        HStack(alignment: .center, spacing: PocketSpacing.m) {
            Text(planSummary).font(.callout).foregroundStyle(planProblem == nil ? .secondary : PocketTone.warning.readableTextColor)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: PocketSpacing.m)
            Button("Seçili Araçları Taşı") { confirmingMove = true }
                .buttonStyle(.pocketPrimary)
                .disabled(!canMove)
                .keyboardShortcut(.defaultAction)
        }
    }

    private var canMove: Bool {
        guard !model.isBusy, case .success? = model.plan else { return false }
        return true
    }

    /// Selected tools whose size is not known, split into those still being measured and those that could not be.
    private var unknownSizes: (measuring: Bool, failed: [DeveloperStorageTool])? {
        guard case .failure(.sizeUnknown(let tools))? = model.plan else { return nil }
        let failed = tools.filter { !model.isMeasuring(any: [$0]) }
        return (failed.count < tools.count, failed)
    }

    /// The plan waits only for sizes still being measured; that is not a problem to show as a warning.
    private var isWaitingForSizes: Bool { unknownSizes.map { $0.measuring && $0.failed.isEmpty } ?? false }

    private var planProblem: String? {
        if isWaitingForSizes { return nil }
        // Tools that could not be measured are named even while others are still being measured.
        if let failed = unknownSizes?.failed, !failed.isEmpty { return DeveloperStorageMoveProblem.sizeUnknown(failed).localizedDescription }
        if case .failure(let problem)? = model.plan, problem != .nothingToMove { return problem.localizedDescription }
        return nil
    }

    private var planSummary: String {
        if isWaitingForSizes { return String(localized: "Seçili araçların boyutu ölçülüyor; ölçüm bitince taşıyabilirsin.") }
        if let planProblem { return planProblem }
        guard case .success(let plan)? = model.plan else {
            if model.hasRecord, model.volume == nil {
                return String(localized: "Geliştirici diski takılı değil; başka araç taşımak için diski tak.")
            }
            return model.hasRecord || model.volume != nil
                ? String(localized: "Taşımak istediğin araçları seç.")
                : String(localized: "Önce uygun bir disk seç.")
        }
        let copy = plan.bytesToCopy > 0 ? pocketDiskBytes(plan.bytesToCopy) : nil
        return copy.map { String(localized: "Seçili araç: \(plan.items.count) · \($0) kopyalanacak") }
            ?? String(localized: "Seçili araç: \(plan.items.count) · kopyalama yok, araçlar yeniden oluşturur")
    }

    @ViewBuilder private var activityRow: some View {
        switch model.activity {
        case .moving(let tool):
            DeveloperStorageMoveProgressRow(service: model.service, tool: tool) { confirmingStop = true }
        case .undoing: PocketProgressRow(message: "Eski konumlar geri yükleniyor…")
        case .checkingUndo: PocketProgressRow(message: "Diskte yalnız orada olan veriler kontrol ediliyor…")
        case .deleting(let tool): PocketProgressRow(message: String(localized: "Eski kopya siliniyor: \(tool.title)…"))
        case .trashingDriveFolder(let tool):
            PocketProgressRow(message: String(localized: "Diskteki eski klasör Çöp Sepeti’ne taşınıyor: \(tool.title)…"))
        case .idle, .loading: EmptyView()
        }
    }

    private var notMovedNote: some View {
        Text("Taşınmayanlar: pnpm deposu, uv önbelleği ve conda paketleri dosyaları sabit bağlantıyla paylaşır; başka diskte her kurulum tam kopya olur. Simülatör cihazlarının resmi bir konum ayarı yoktur.")
            .font(.caption).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Alerts

    private var moveTitle: String {
        guard let name = model.volume?.name else { return String(localized: "Seçili araçlar taşınsın mı?") }
        return String(localized: "Seçili araçlar “\(name)” diskine taşınsın mı?")
    }

    private var moveMessage: String {
        guard case .success(let plan)? = model.plan else { return "" }
        var lines: [String] = []
        let copied = plan.items.filter { $0.mode == .copy }.map(\.tool.title)
        let switched = plan.items.filter { $0.mode == .switchOnly }.map(\.tool.title)
        if !copied.isEmpty { lines.append(String(localized: "Kopyalanıp doğrulanacak: \(copied.joined(separator: ", ")).")) }
        if !switched.isEmpty { lines.append(String(localized: "Kopyalanmadan geçecek, araç yeniden oluşturacak: \(switched.joined(separator: ", ")).")) }
        if !plan.slowDriveWarnings.isEmpty {
            lines.append(String(localized: "Bu disk yavaş ölçüldü; \(plan.slowDriveWarnings.map(\.title).joined(separator: ", ")) burada build'leri yavaşlatabilir."))
        }
        if plan.items.contains(where: { $0.tool.needsRestartNote }) {
            lines.append(String(localized: "Ollama, yeni konumu yeniden başlatılınca kullanır."))
        }
        if let xcodeBytes = plan.xcodeBytes {
            lines.append(String(localized: "Taşıma için Xcode kapalı olmalı; Xcode yeni konumu yeniden açıldığında kullanır."))
            if xcodeBytes > 0 {
                lines.append(String(localized: "Xcode verisinin eski kopyası (\(pocketDiskBytes(xcodeBytes))) dahili diskte kalır; sen silene kadar yer açılmaz."))
            }
        }
        lines.append(String(localized: "Eski kopyalar sen silene kadar yerinde durur. Disk çıkarılınca araçlar geçici olarak dahili diske döner."))
        return lines.joined(separator: "\n\n")
    }

    private var deleteTitle: String {
        guard let deleting else { return "" }
        return String(localized: "\(deleting.tool.title) eski kopyası silinsin mi?")
    }

    private func deleteMessage(_ row: DeveloperStorageLocationModel.ToolRow) -> String {
        let path = (row.entry?.originalLocation ?? "") as NSString
        let size = model.oldCopySizes[row.tool].flatMap(developerStorageSizeText).map { " (\($0))" } ?? ""
        var text = row.tool.isRebuildable
            ? String(localized: "\(path.abbreviatingWithTildeInPath)\(size) kalıcı olarak silinir; araç gerekirse yeniden oluşturur.")
            : String(localized: "\(path.abbreviatingWithTildeInPath)\(size) Çöp Sepeti’ne taşınır; yer, Çöp Sepeti boşaltılınca açılır.")
        if row.tool == .gradleUserHome { text += " " + String(localized: "gradle.properties ve init betikleri yerinde kalır.") }
        if !row.tool.isRebuildable {
            text += " " + String(localized: "Sonra geri alırsan veri harici diskten geri kopyalanır; o sırada disk takılı olmalı.")
        }
        // What is lost from then on: the drive holds the only copy.
        return text + " " + row.tool.oldCopyLossWarning(size: model.oldCopySizes[row.tool].flatMap(developerStorageSizeText) ?? String(localized: "bu veri"))
    }
}

// MARK: - Move progress

/// The running move: which tool, how much of its data reached the drive, and a way to stop it.
private struct DeveloperStorageMoveProgressRow: View {
    let service: DeveloperStorageService
    let tool: DeveloperStorageTool?
    let stop: () -> Void

    var body: some View {
        HStack(spacing: PocketSpacing.m) {
            VStack(alignment: .leading, spacing: PocketSpacing.xs) {
                HStack(spacing: PocketSpacing.s) {
                    if progress == nil { ProgressView().controlSize(.small) }
                    Text(verbatim: message).font(.callout).foregroundStyle(.secondary)
                }
                if let progress {
                    ProgressView(value: progress.fraction)
                        .accessibilityLabel(Text(verbatim: message))
                    Text(verbatim: String(localized: "yaklaşık \(pocketDiskBytes(progress.copiedBytes)) / \(pocketDiskBytes(progress.totalBytes))"))
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            Button(service.isStopping ? "Durduruluyor…" : "Durdur", action: stop)
                .buttonStyle(.pocketSecondary)
                .controlSize(.small)
                .disabled(service.isStopping)
                .help("Kopyalanan kısmı silip taşımayı durdurur")
        }
        .pocketCard(padding: PocketSpacing.m)
    }

    private var progress: DeveloperStorageService.CopyProgress? {
        guard let progress = service.copyProgress, progress.tool == tool else { return nil }
        return progress
    }

    private var message: String {
        if service.isStopping { return String(localized: "Taşıma durduruluyor; yarım kopya siliniyor…") }
        guard let tool else { return String(localized: "Taşıma hazırlanıyor…") }
        return String(localized: "Taşınıyor: \(tool.title)…")
    }
}

// MARK: - Volume

private struct DeveloperStorageVolumeCard: View {
    /// The rows Settings search finds; each row below takes its label from its item.
    static let searchItems = [volume]
    private static let volume = SettingsSearchItem("developer.storage.volume", section: "", title: "Geliştirici diski",
                                                   keywords: "developer drive external ssd harici")

    let model: DeveloperStorageLocationModel
    @Binding var confirmingUndoAll: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            if let record = model.record, !record.isEmpty {
                recorded(record)
            } else {
                chooser
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }

    private func recorded(_ record: DeveloperStorageRecord) -> some View {
        let status = model.service.status
        let connected = if case .connected = status { true } else { false }
        return HStack(alignment: .center, spacing: PocketSpacing.m) {
            Image(systemName: connected ? "externaldrive.fill" : "externaldrive.badge.xmark")
                .font(.title2).foregroundStyle(connected ? Color.accentColor : PocketTone.warning.color)
                .frame(width: 32).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                Text(verbatim: record.volumeName).font(.headline)
                Text(verbatim: status.line ?? "").font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let volume = model.volume, let free = volume.availableBytes {
                    Text("\(pocketDiskBytes(free)) boş").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            Spacer(minLength: PocketSpacing.m)
            PocketStatusBadge(text: connected ? String(localized: "Bağlı") : String(localized: "Takılı değil"),
                              systemImage: connected ? "checkmark.circle" : "exclamationmark.triangle",
                              tone: connected ? .success : .warning)
            Button("Hepsini Geri Al…") {
                Task {
                    await model.checkDriveOnlyData(record.entries.map(\.tool))
                    confirmingUndoAll = true
                }
            }
                .disabled(model.isBusy)
        }
        .accessibilityElement(children: .contain)
    }

    private var chooser: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            Picker(Self.volume.title, selection: Binding(get: { model.chosenVolumeUUID }, set: { model.chosenVolumeUUID = $0 })) {
                ForEach(model.volumes, id: \.url) { volume in
                    Text(verbatim: label(for: volume)).tag(volume.uuid)
                }
            }
            .pickerStyle(.menu)
            .frame(maxWidth: 420, alignment: .leading)
            .disabled(model.isBusy)
            .settingsSearchAnchor(Self.volume)
            if let volume = model.volumes.first(where: { $0.uuid == model.chosenVolumeUUID }) ?? model.volumes.first {
                volumeDetail(volume)
            }
            Text("Seçtiğin araçlar kendi ayarlarıyla bu diske yazar. Disk çıkarılınca dahili diske döner, takınca yeniden bu diske geçer.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func label(for volume: SystemDataExternalVolumes.Volume) -> String {
        let free = volume.availableBytes.map { " — " + String(localized: "\(pocketDiskBytes($0)) boş") } ?? ""
        return volume.name + free
    }

    @ViewBuilder private func volumeDetail(_ volume: SystemDataExternalVolumes.Volume) -> some View {
        if let problem = DeveloperStorageVolumes.problem(with: volume) {
            PocketMessage(problem.explanation, tone: .warning)
        } else if model.measuringSpeed == volume.uuid {
            HStack(spacing: PocketSpacing.s) {
                ProgressView().controlSize(.small)
                Text("Yazma hızı ölçülüyor…").font(.callout).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        } else if let uuid = volume.uuid, let value = model.speedValues[uuid] {
            let speed = pocketDiskBytes(Int64(value)) + "/s"
            if model.speed(of: volume) == .slow {
                PocketMessage(String(localized: "Yazma hızı \(speed): yavaş bir disk. Arşivleri ve indirme önbelleklerini taşı; DerivedData burada build'leri yavaşlatır."),
                              tone: .warning)
            } else {
                Label { Text("Yazma hızı \(speed): build için yeterince hızlı.") } icon: {
                    Image(systemName: "checkmark.circle").foregroundStyle(PocketTone.success.color)
                }
                .font(.callout)
            }
        }
    }
}

// MARK: - Tool row

private struct DeveloperStorageToolRow: View {
    let model: DeveloperStorageLocationModel
    let row: DeveloperStorageLocationModel.ToolRow
    let onDeleteOldCopy: () -> Void
    let onTrashDriveFolder: () -> Void
    let onUndo: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: PocketSpacing.m) {
            Toggle(isOn: Binding(get: { model.selection.contains(row.tool) }, set: { _ in model.toggle(row.tool) })) {
                Text(verbatim: row.tool.title)
            }
            .toggleStyle(.checkbox)
            .labelsHidden()
            .disabled(!model.isSelectable(row) || model.isBusy)
            .opacity(row.entry == nil ? 1 : 0)
            .accessibilityHidden(row.entry != nil)
            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                Text(verbatim: row.tool.title).font(.body.weight(.medium))
                Text(verbatim: (row.location as NSString).abbreviatingWithTildeInPath)
                    .font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
                    .help(row.location)
                if let note { Text(verbatim: note).font(.caption).foregroundStyle(noteIsWarning ? PocketTone.warning.readableTextColor : .secondary)
                    .fixedSize(horizontal: false, vertical: true) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Group {
                if let text = developerStorageSizeText(row.size) {
                    Text(verbatim: text)
                } else {
                    Text(row.measuring ? "Ölçülüyor…" : "Ölçülemedi").foregroundStyle(.tertiary)
                }
            }
            .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            .frame(minWidth: 72, alignment: .trailing)
            badge.frame(minWidth: 110, alignment: .trailing)
            actions.frame(width: 28)
        }
        .padding(.vertical, PocketSpacing.s)
        .contentShape(Rectangle())
        .accessibilityElement(children: .contain)
    }

    private var waitingOwners: [String]? { model.service.waiting[row.tool] }

    @ViewBuilder private var badge: some View {
        if waitingOwners != nil {
            PocketStatusBadge(text: String(localized: "Developer.storage.waiting", defaultValue: "Bekliyor"), systemImage: "clock", tone: .warning)
        } else {
            switch row.entry?.phase {
            case .active?: PocketStatusBadge(text: String(localized: "Harici disk"), systemImage: "externaldrive", tone: .success)
            case .fallback?: PocketStatusBadge(text: String(localized: "Geçici: dahili"), systemImage: "arrow.uturn.backward", tone: .warning)
            case .changedElsewhere?: PocketStatusBadge(text: String(localized: "Elle değiştirildi"), systemImage: "hand.raised", tone: .neutral)
            case .switching?: PocketStatusBadge(text: String(localized: "Geçiliyor"), tone: .neutral)
            case nil: PocketStatusBadge(text: String(localized: "Dahili disk"), systemImage: "internaldrive", tone: .neutral)
            }
        }
    }

    @ViewBuilder private var actions: some View {
        if let entry = row.entry {
            Menu {
                Button("Finder’da Göster") { model.reveal(row.location) }
                if model.oldCopySize(row) != nil {
                    Button("Eski Kopyayı Sil…", role: .destructive, action: onDeleteOldCopy)
                }
                Divider()
                Button("Eski Konuma Geri Al…", action: onUndo)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .disabled(model.isBusy)
            .help("Diğer işlemler")
            .accessibilityLabel(String(localized: "\(row.tool.title) işlemleri"))
            .id(entry.tool)
        } else if let folder = model.leftDriveFolder(for: row.tool) {
            Menu {
                Button("Finder’da Göster") { model.reveal(folder) }
                Button("Diskteki Klasörü Çöp Sepeti’ne Taşı…", role: .destructive, action: onTrashDriveFolder)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .disabled(model.isBusy)
            .help("Diğer işlemler")
            .accessibilityLabel(String(localized: "\(row.tool.title) işlemleri"))
        }
    }

    private var followFailure: String? { model.service.failures[row.tool] }

    private var noteIsWarning: Bool {
        if waitingOwners != nil || followFailure != nil { return true }
        if case .ownerRunning? = model.skipReason(for: row.tool), row.entry == nil { return true }
        if case .driveFolderExists? = model.skipReason(for: row.tool), row.entry == nil { return true }
        if row.entry == nil, row.tool.isLatencySensitive, let volume = model.volume, model.speed(of: volume) == .slow { return true }
        return false
    }

    private var note: String? {
        if let owners = waitingOwners {
            return String(localized: "\(owners.joined(separator: ", ")) kapanınca ayar güncellenecek.")
        }
        if let followFailure { return String(localized: "Ayar diskin durumuna göre güncellenemedi: \(followFailure)") }
        if let entry = row.entry {
            switch entry.phase {
            case .fallback: return String(localized: "Disk takılınca yeniden harici diske geçer.")
            case .active where entry.lastFallbackAt != nil && !entry.oldCopyRemoved:
                return String(localized: "Disk takılı değilken araç eski konuma yazmış olabilir; eski kopyayı Finder’da kendin gözden geçir.")
            case .changedElsewhere: return String(localized: "Ayar MacPocket dışında değiştirildi; artık dokunulmuyor.")
            case .active where !entry.oldCopyRemoved:
                return model.oldCopySize(row).flatMap(developerStorageSizeText).map { String(localized: "Eski kopya hâlâ dahili diskte: \($0).") }
            default: return nil
            }
        }
        if let reason = model.skipReason(for: row.tool), reason != .guided, reason != .alreadyMoved { return reason.explanation }
        if row.tool.isLatencySensitive, let volume = model.volume, model.speed(of: volume) == .slow {
            return String(localized: "Bu disk yavaş; build'ler yavaşlar. Dahili diskte bırakman önerilir.")
        }
        if row.tool.isRebuildable { return String(localized: "Kopyalanmaz; araç yeni yerde yeniden oluşturur.") }
        if row.tool.needsRestartNote { return String(localized: "Taşıdıktan sonra Ollama'yı yeniden başlat.") }
        return nil
    }
}

// MARK: - Docker

private struct DeveloperStorageDockerCard: View {
    let row: DeveloperStorageLocationModel.ToolRow
    let openDocker: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            PocketSectionHeader("Docker", icon: "shippingbox") {
                if let text = developerStorageSizeText(row.size) { Text(verbatim: text).monospacedDigit() }
            }
            Text("Docker Desktop disk görüntüsünün yerini yalnızca kendi ayarlarından değiştirir. Docker'ı aç, Settings › Resources › Advanced › Disk image location ile harici diskteki “MacPocket Developer/Docker” klasörünü seç ve Apply & Restart'a bas. Docker görüntüyü kendisi taşır.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Docker’ı Aç", action: openDocker)
        }
        .pocketCard()
    }
}

/// A measured size for display; a partial one reads as a lower bound. Nil when nothing could be measured.
@MainActor private func developerStorageSizeText(_ size: DeveloperStorageSize) -> String? {
    switch size {
    case .known(let bytes): pocketDiskBytes(bytes)
    case .partial(let bytes): String(localized: "en az \(pocketDiskBytes(bytes))")
    case .unknown: nil
    }
}
