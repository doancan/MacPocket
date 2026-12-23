import AppKit
import MacPocketCore
import MacPocketUI
import SwiftUI

@MainActor
final class ApplicationLeftoversModel: ObservableObject {
    @Published private(set) var rows: [ApplicationLeftover] = []
    @Published var selection = Set<String>()
    @Published private(set) var busy = false
    @Published private(set) var scanned = false
    @Published private(set) var progress = ""
    @Published var message: String?
    @Published var failure: String?
    @Published var search = "" { didSet { if search != oldValue { selection = [] } } }
    /// Allocated size of each candidate, filled in after a scan.
    @Published private(set) var sizes: [String: Int64] = [:]
    @Published private(set) var sizing = false
    private var operation: Task<Void, Never>?
    /// True while `operation` moves items; leaving the tab does not stop that.
    private var removing = false
    private var sizingTask: Task<Void, Never>?

    /// A leftover is a guess from "no installed app claims it": Application Support or Preferences can hold the only
    /// copy of someone's data (an app on an unmounted disk, a command-line tool). It goes to the Trash, where it can
    /// be put back.
    static let removalMode = RemovalMode.moveToTrash

    typealias Remove = @Sendable ([FileTrashRequest], RemovalMode) async -> [FileTrashResult]
    private let installedIDs: @Sendable () async throws -> Set<String>
    private let scanner: @Sendable (Set<String>) async throws -> ApplicationLeftoverScan
    private let isRegistered: @MainActor (String) -> Bool
    private let remove: Remove

    init(installedIDs: @escaping @Sendable () async throws -> Set<String> = { Set(try await ApplicationInventory().scan().map(\.bundleID)) },
         scanner: @escaping @Sendable (Set<String>) async throws -> ApplicationLeftoverScan = { try await ApplicationLeftoverScanner().scan(installedIDs: $0) },
         isRegistered: @escaping @MainActor (String) -> Bool = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil },
         remove: @escaping Remove = { await FileTrashService().remove($0, mode: $1) }) {
        self.installedIDs = installedIDs
        self.scanner = scanner
        self.isRegistered = isRegistered
        self.remove = remove
    }

    var totalBytes: Int64 { rows.reduce(0) { $0 + (sizes[$1.id] ?? 0) } }

    /// Measures each candidate in the background; a new scan cancels the previous measurement.
    private func measure() {
        sizingTask?.cancel()
        let targets = rows.map(\.request.url)
        sizing = true
        sizingTask = Task { [weak self] in
            let probe = SystemApplicationFootprintProbe()
            for url in targets {
                guard !Task.isCancelled else { return }
                // A candidate that vanished or can't be read counts as zero rather than hiding the total.
                let bytes = (try? await probe.bytes(of: url)) ?? 0
                self?.sizes[url.path] = bytes
            }
            self?.sizing = false
        }
    }

    var filtered: [ApplicationLeftover] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return rows }
        return rows.filter { $0.bundleID.localizedCaseInsensitiveContains(query) || $0.request.url.path.localizedCaseInsensitiveContains(query) }
    }
    var selectedRows: [ApplicationLeftover] { filtered.filter { selection.contains($0.id) } }

    func scan() {
        guard !busy else { return }
        busy = true
        selection = []
        message = nil
        failure = nil
        progress = String(localized: "Kurulu uygulamalar ve Library konumları inceleniyor…")
        operation = Task {
            defer { busy = false; operation = nil }
            do {
                let installed = try await installedIDs()
                try Task.checkCancellation()
                // An empty inventory would make every item look orphaned; refuse to build a list.
                guard !installed.isEmpty else {
                    rows = []
                    scanned = false
                    failure = String(localized: "Uygulama envanteri okunamadı; güvenlik için kalıntı listesi oluşturulmadı.")
                    return
                }
                let scan = try await scanner(installed)
                rows = scan.candidates.filter { !isRegistered($0.bundleID) }
                scanned = true
                sizes = [:]
                measure()
                let shared = rows.filter(\.sharedVendor).count
                let found = shared > 0
                    ? String(localized: "\(rows.count) aday bulundu. \(shared) öğenin üreticisine ait başka bir uygulama kurulu.")
                    : String(localized: "\(rows.count) aday bulundu.")
                message = ([found] + Self.gaps(in: scan)).joined(separator: " ")
            } catch is CancellationError {
                message = String(localized: "Tarama iptal edildi.")
            } catch {
                failure = error.localizedDescription
            }
        }
    }

    /// What the scan did not look at: leftovers there are missing from the list.
    private static func gaps(in scan: ApplicationLeftoverScan) -> [String] {
        var gaps: [String] = []
        if !scan.unreadableFolders.isEmpty {
            gaps.append(String(localized: "Okunamayan klasörler: \(scan.unreadableFolders.joined(separator: ", "))."))
        }
        if !scan.truncatedFolders.isEmpty {
            gaps.append(String(localized: "Yalnız bir kısmı okunan kalabalık klasörler: \(scan.truncatedFolders.joined(separator: ", "))."))
        }
        return gaps
    }

    func cancel() { operation?.cancel() }

    /// Leaving the tab stops a scan. A removal goes on to the end, so the selection is never left half tried.
    func leave() {
        if !removing { operation?.cancel() }
    }

    func trash() {
        guard !busy else { return }
        let selected = selectedRows
        guard !selected.isEmpty else { return }
        busy = true
        failure = nil
        message = nil
        progress = String(localized: "Envanter yeniden doğrulanıyor…")
        removing = true
        operation = Task {
            defer { busy = false; removing = false; operation = nil }
            let installedIDs: Set<String>
            do {
                let inventory = try await self.installedIDs()
                try Task.checkCancellation()
                guard !inventory.isEmpty else {
                    failure = String(localized: "Uygulama envanteri okunamadı; güvenlik için hiçbir öğe taşınmadı.")
                    return
                }
                installedIDs = inventory
            } catch {
                if error is CancellationError { message = String(localized: "İşlem iptal edildi.") } else { failure = error.localizedDescription }
                return
            }
            let stillUnregistered = selected.filter { candidate in
                !installedIDs.contains(where: { candidate.bundleID == $0 || candidate.bundleID.hasPrefix($0 + ".") })
                    && !isRegistered(candidate.bundleID)
            }
            let mode = Self.removalMode
            progress = mode.inProgress(stillUnregistered.count)
            let results = await remove(stillUnregistered.map(\.request), mode)
            let moved = Set(results.filter(\.succeeded).map(\.id))
            rows.removeAll { moved.contains($0.id) }
            // Stopped part way: what was never tried stays selected, so it can be moved with one more click.
            let tried = Set(results.map(\.id))
            let untried = stillUnregistered.filter { !tried.contains($0.request.url.path) }
            selection = Set(untried.map(\.id))
            let skipped = selected.count - stillUnregistered.count
            var parts = [mode.completed(moved.count)]
            if skipped > 0 { parts.append(String(localized: "\(skipped) öğe artık kurulu bir uygulamayla eşleştiği için atlandı.")) }
            if !untried.isEmpty { parts.append(String(localized: "\(untried.count) öğe durdurulduğu için taşınmadı.")) }
            message = parts.joined(separator: " ")
            failure = FileTrashResult.failureSummary(FileTrashResult.failures(in: results))
        }
    }
}

/// The Uygulama Kalıntıları tab of the Applications page; its scan actions live in the page heading.
struct ApplicationLeftoversSection: View {
    @ObservedObject var model: ApplicationLeftoversModel
    @State private var confirm = false
    @State private var showInfo = false
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.l) {
            HStack(spacing: PocketSpacing.s) {
                Text("Kurulu veya kayıtlı bir uygulamayla eşleşmeyen bundle kimliği adayları. Aday olması gereksiz olduğu anlamına gelmez; taşınmadan önce incele.")
                    .font(.subheadline).foregroundStyle(.secondary)
                Button { showInfo.toggle() } label: { Image(systemName: "info.circle") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Tarama kapsamı hakkında")
                    .help("Tarama kapsamı ve güvenlik notları")
                    .popover(isPresented: $showInfo, arrowEdge: .bottom) { infoPopover.onGlassSurface() }
                Spacer(minLength: 0)
            }
            FullDiskAccessBanner(consequence: "Korunan klasörlerdeki kalıntılar taramaya girmez.")
            if model.busy { PocketProgressRow(message: model.progress) }
            if let failure = model.failure { PocketMessage(failure, tone: .critical) }
            if let message = model.message { PocketMessage(message, tone: .success) }
            if model.scanned {
                results
            } else if !model.busy {
                ContentUnavailableView {
                    Label("Kalıntıları tara", systemImage: "square.dashed")
                } description: {
                    Text("Tarama dosyaları değiştirmez. Taşınacak öğeleri sonuçlardan sen seçersin.")
                } actions: {
                    Button("Tara") { model.scan() }.buttonStyle(.pocketPrimary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Spacer(minLength: 0)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .pocketFind)) { _ in searchFocused = true }
        .onDisappear { model.leave() }
        .pocketConfirmation(Text("Seçili adaylar Çöp Sepeti’ne taşınsın mı?"), isPresented: $confirm, skip: .deleteLeftovers) {
            Button("Vazgeç", role: .cancel) {}
            Button("Çöp Sepeti’ne Taşı", role: .destructive) { model.trash() }
        } message: {
            Text(confirmationMessage)
        }
    }

    private var confirmationMessage: String {
        let selected = model.selectedRows
        let shared = selected.filter(\.sharedVendor).count
        if shared > 0 {
            return String(localized: "Seçilen \(selected.count) öğe tercih veya kullanıcı verisi içerebilir. Uygulaması başka yerdeyse bu verilere ihtiyaç duyabilir. \(shared) öğenin üreticisine ait başka bir uygulama kurulu; bu öğeler hâlâ kullanılıyor olabilir. \(recoveryNote)")
        }
        return String(localized: "Seçilen \(selected.count) öğe tercih veya kullanıcı verisi içerebilir. Uygulaması başka yerdeyse bu verilere ihtiyaç duyabilir. \(recoveryNote)")
    }

    private var recoveryNote: String {
        String(localized: "Gerekirse Çöp Sepeti’nden geri koyabilirsin.")
    }

    private var infoPopover: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            Text("Tarama kapsamı").font(.headline)
            Label("Taşınmış veya başka diskteki uygulamaların verileri de aday olarak görünebilir.", systemImage: "externaldrive.badge.questionmark")
            Label("“Üretici uygulaması kurulu” işaretli öğeler aynı üreticinin başka bir uygulaması tarafından kullanılıyor olabilir.", systemImage: "building.2")
            Label("Kullanıcı Library içindeki yedi konumun her birinde en fazla 10.000 doğrudan öğe incelenir; erişilemeyen klasörler atlanır.", systemImage: "folder.badge.questionmark")
            Label("Taşımadan önce envanter yeniden doğrulanır. Öğeler Çöp Sepeti’ne gider; Çöp Sepeti boşaltılana kadar geri koyabilirsin.", systemImage: "trash")
        }
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 340)
        .padding(PocketSpacing.l)
    }

    private var results: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            HStack(spacing: PocketSpacing.m) {
                PocketSearchField("Bundle kimliği veya konum ara…", text: $model.search, focus: $searchFocused)
                    .frame(maxWidth: 360)
                    .accessibilityLabel("Kalıntılarda ara")
                Spacer(minLength: PocketSpacing.s)
                Text("\(model.filtered.count) aday").font(.callout).foregroundStyle(.secondary).monospacedDigit()
            }
            Table(model.filtered, selection: $model.selection) {
                TableColumn("Bundle kimliği") { item in
                    Text(item.bundleID).lineLimit(1).help(item.bundleID)
                }
                .width(min: 200, ideal: 300)
                TableColumn("Tür") { item in
                    Text(item.category).foregroundStyle(.secondary)
                }
                .width(min: 90, ideal: 130)
                TableColumn("Durum") { item in
                    if item.sharedVendor {
                        PocketStatusBadge(text: "Üretici uygulaması kurulu" as LocalizedStringKey, systemImage: "building.2", tone: .warning)
                            .help("Aynı üreticinin başka bir uygulaması kurulu; bu öğe hâlâ kullanılıyor olabilir.")
                    } else {
                        Text("Eşleşme yok").foregroundStyle(.secondary)
                    }
                }
                .width(min: 120, ideal: 190)
                TableColumn("Konum") { item in
                    Text(item.request.url.path).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle).help(item.request.url.path)
                }
            }
            .tableStyle(.inset)
            .disabled(model.busy)
            .overlay {
                if model.filtered.isEmpty && !model.busy {
                    if model.search.isEmpty {
                        ContentUnavailableView("Kalıntı adayı bulunamadı", systemImage: "checkmark.seal",
                                               description: Text("İncelenen konumlarda kurulu uygulamalarla eşleşmeyen öğe yok."))
                    } else {
                        ContentUnavailableView.search(text: model.search)
                    }
                }
            }
            HStack(spacing: PocketSpacing.s) {
                Text("\(model.selectedRows.count) seçili").font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                Spacer(minLength: PocketSpacing.s)
                Button("Finder’da Göster") {
                    NSWorkspace.shared.activateFileViewerSelecting(model.selectedRows.map(\.request.url))
                }
                .disabled(model.selection.isEmpty)
                .help("Seçili öğeleri Finder’da göster")
                Button("Çöp Sepeti’ne Taşı", role: .destructive) {
                    if PocketConfirmation.deleteLeftovers.isSkipped { model.trash() } else { confirm = true }
                }
                    .keyboardShortcut(.delete, modifiers: .command)
                    .disabled(model.selectedRows.isEmpty || model.busy)
                    .help("Seçili adayları kaldır (⌘⌫)")
            }
        }
    }
}

/// Scan and cancel buttons for the leftovers tab, shown in the Applications page heading.
struct ApplicationLeftoversActions: View {
    @ObservedObject var model: ApplicationLeftoversModel

    var body: some View {
        if model.busy {
            Button("İptal Et", role: .cancel) { model.cancel() }
                .keyboardShortcut(.cancelAction)
                .help("Süren işlemi durdur")
        } else if model.scanned {
            // Before the first scan the page's empty state offers Tara; one prominent action per page.
            Button { model.scan() } label: { Label("Yeniden Tara", systemImage: "arrow.clockwise") }
                .help("Library konumlarını yeniden tara")
        }
    }
}
