import AppKit
import MacPocketCore
import MacPocketUI
import ServiceManagement
import SwiftUI

@MainActor
final class StartupItemsModel: ObservableObject {
    typealias Loader = @Sendable () async -> StartupItems.Snapshot

    @Published private(set) var snapshot: StartupItems.Snapshot?
    @Published private(set) var loading = false
    /// Items with a change in flight; their controls are disabled so a second click can't start another.
    @Published private(set) var busy: Set<String> = []
    @Published private(set) var failure: String?
    let actions: StartupItemActions
    private let loader: Loader

    init(snapshot: StartupItems.Snapshot? = nil, actions: StartupItemActions = StartupItemActions(),
         loader: @escaping Loader = { await StartupItems.load() }) {
        self.snapshot = snapshot
        self.actions = actions
        self.loader = loader
    }

    func load() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        snapshot = await loader()
    }

    /// Applies the change, then reads the state back from macOS: the page shows what launchd reports, not what
    /// the command was meant to do.
    func setEnabled(_ enabled: Bool, _ item: StartupItem) async {
        await perform(item.id) {
            try await self.actions.setEnabled(enabled, item)
        } verify: { snapshot in
            guard let current = snapshot.items.first(where: { $0.id == item.id }), (current.state == .enabled) != enabled else { return nil }
            return String(localized: "macOS değişikliği uygulamadı; gösterilen durum macOS’tan yeniden okundu.")
        }
    }

    func remove(_ item: StartupItem) async {
        await perform(item.id) { try await self.actions.remove(item) } verify: { snapshot in
            snapshot.items.contains { $0.id == item.id } ? FileRemovalError.stillExists.localizedDescription : nil
        }
    }

    func remove(_ file: UnreadableStartupFile) async {
        await perform(file.id) { try await self.actions.remove(file) } verify: { snapshot in
            snapshot.unreadable.contains { $0.id == file.id } ? FileRemovalError.stillExists.localizedDescription : nil
        }
    }

    func dismissFailure() { failure = nil }

    /// Holds `loading` too, so a refresh and an action never overwrite each other's result.
    private func perform(_ id: String, _ action: @escaping () async throws -> Void,
                         verify: (StartupItems.Snapshot) -> String?) async {
        guard !busy.contains(id), !loading else { return }
        busy.insert(id)
        loading = true
        defer {
            busy.remove(id)
            loading = false
        }
        failure = nil
        do {
            try await action()
        } catch {
            failure = error.localizedDescription
        }
        let refreshed = await loader()
        snapshot = refreshed
        if failure == nil { failure = verify(refreshed) }
    }
}

/// Tools → Başlangıç Öğeleri: what starts by itself at login or startup, split into what the user can act on here
/// and what macOS or an app manages.
struct StartupItemsView: View {
    @StateObject private var model: StartupItemsModel
    @State private var search = ""
    @State private var showsReadOnly = false
    /// Only the items worth a look: unsigned or ad-hoc programs, scripts, unusual folders, leftovers.
    @State private var reviewOnly = false
    @State private var pendingChange: PendingChange?
    @State private var pendingRemoval: PendingRemoval?
    @FocusState private var searchFocused: Bool

    init(model: @autoclosure @escaping () -> StartupItemsModel = StartupItemsModel()) {
        _model = StateObject(wrappedValue: model())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.l) {
            PocketPageHeading(title: "Başlangıç Öğeleri",
                              subtitle: "Oturum açıldığında ya da Mac başladığında kendiliğinden çalışan öğeler ve sahipleri.",
                              icon: "power") {
                Button { Task { await model.load() } } label: { Label("Yenile", systemImage: "arrow.clockwise") }
                    .disabled(model.loading || !model.busy.isEmpty)
            }
            if let failure = model.failure {
                HStack(alignment: .firstTextBaseline) {
                    PocketMessage(failure, tone: .warning)
                    Button("Kapat") { model.dismissFailure() }.controlSize(.small)
                }
            }
            if let snapshot = model.snapshot {
                if !snapshot.stateKnown {
                    PocketMessage("Açık/kapalı durumu macOS’tan okunamadı; yalnız dosyaların kendi bilgisi gösteriliyor.", tone: .warning)
                }
                content(snapshot)
            } else {
                PocketProgressRow(message: "Başlangıç öğeleri okunuyor…")
            }
        }
        .pocketPage()
        .task { await model.load() }
        .onReceive(NotificationCenter.default.publisher(for: .pocketFind)) { _ in searchFocused = true }
        .pocketConfirmation(Text(pendingChange?.title ?? ""), isPresented: presented($pendingChange), skip: .changeStartupItems) {
            Button(pendingChange?.enable == true ? String(localized: "StartupItems.turnOn", defaultValue: "Aç")
                                                 : String(localized: "StartupItems.turnOff", defaultValue: "Kapat")) {
                if let change = pendingChange { Task { await model.setEnabled(change.enable, change.item) } }
            }
            Button("Vazgeç", role: .cancel) {}
        } message: {
            Text(pendingChange?.enable == true
                 ? "macOS bunu yeniden yükler; plist’inde tanımlı zamanlarda, örneğin oturum açılışında, çalıştırır."
                 : "macOS bunu durdurur ve sonraki oturumlarda da başlatmaz. İstediğin zaman yeniden açabilirsin.")
        }
        .pocketConfirmation(Text(pendingRemoval?.title ?? ""), isPresented: presented($pendingRemoval), skip: .removeStartupItems) {
            Button("Çöp Sepeti’ne Taşı", role: .destructive) {
                if let removal = pendingRemoval { Task { await remove(removal) } }
            }
            Button("Vazgeç", role: .cancel) {}
        } message: {
            Text("Öğe durdurulur ve dosyası Çöp Sepeti’ne taşınır; gerekirse oradan geri alabilirsin.")
        }
    }

    // MARK: Content

    @ViewBuilder
    private func content(_ snapshot: StartupItems.Snapshot) -> some View {
        let query = search.trimmingCharacters(in: .whitespaces)
        let matching = query.isEmpty ? snapshot.items : snapshot.items.filter {
            $0.label.localizedCaseInsensitiveContains(query) || $0.displayName.localizedCaseInsensitiveContains(query)
        }
        let items = reviewOnly ? matching.filter(\.needsReview) : matching
        let unreadable = reviewOnly ? [] : query.isEmpty ? snapshot.unreadable
            : snapshot.unreadable.filter { $0.url.lastPathComponent.localizedCaseInsensitiveContains(query) }
        let filtering = !query.isEmpty || reviewOnly
        let reviewCount = snapshot.items.filter(\.needsReview).count
        let yours = items.filter { $0.kind == .direct }
        let yourFiles = unreadable.filter { model.actions.canRemove($0) }
        let otherFiles = unreadable.filter { !model.actions.canRemove($0) }
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            HStack(spacing: PocketSpacing.m) {
                PocketSearchField("Başlangıç öğesi ara", text: $search, focus: $searchFocused).frame(maxWidth: 320)
                Toggle(isOn: $reviewOnly) { Text("Göz atılması gerekenler (\(reviewCount))") }
                    .toggleStyle(.checkbox)
                    .help("Yalnız imzası kimseyi göstermeyen, komut dosyası çalıştıran, olağan dışı bir klasörden çalışan ya da programı silinmiş öğeler")
                Spacer(minLength: PocketSpacing.m)
                if model.loading { ProgressView().controlSize(.small).accessibilityLabel(Text("Yenileniyor")) }
                Text(summary(snapshot)).font(.callout).foregroundStyle(.secondary).monospacedDigit()
            }
            ScrollView {
                VStack(alignment: .leading, spacing: PocketSpacing.xl) {
                    if items.isEmpty && unreadable.isEmpty && filtering {
                        ContentUnavailableView("Öğe bulunamadı", systemImage: reviewOnly ? "checkmark.shield" : "magnifyingglass",
                                               description: Text(reviewOnly ? "Göz atılması gereken başlangıç öğesi yok."
                                                                            : "Bu aramayla eşleşen başlangıç öğesi yok."))
                            .frame(maxWidth: .infinity, minHeight: 200)
                    } else {
                        yourGroup(yours, files: yourFiles, searching: filtering)
                        managedGroup(items.filter { $0.kind != .direct }, files: otherFiles, searching: filtering)
                    }
                }
                .padding(.bottom, PocketSpacing.l)
            }
        }
    }

    private func summary(_ snapshot: StartupItems.Snapshot) -> String {
        let leftovers = snapshot.items.filter(\.isLeftover).count
        var parts = [String(localized: "\(snapshot.items.count) öğe")]
        if leftovers > 0 { parts.append(String(localized: "\(leftovers) kalıntı")) }
        if !snapshot.unreadable.isEmpty { parts.append(String(localized: "\(snapshot.unreadable.count) okunamayan dosya")) }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func yourGroup(_ items: [StartupItem], files: [UnreadableStartupFile], searching: Bool) -> some View {
        if !(searching && items.isEmpty && files.isEmpty) {
            VStack(alignment: .leading, spacing: PocketSpacing.s) {
                PocketSectionHeader("Senin yönetebileceklerin", icon: "person.crop.circle")
                Text("Kendi kullanıcı klasöründeki öğeler. Buradan açıp kapatabilir, programı silinmiş olanları Çöp Sepeti’ne taşıyabilirsin.")
                    .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                VStack(spacing: 0) {
                    if items.isEmpty && files.isEmpty {
                        Label("Kendi klasöründe kendiliğinden başlayan öğe yok.", systemImage: "checkmark.circle")
                            .foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, PocketSpacing.xs)
                    }
                    rows(items, files: files)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .pocketCard()
            }
        }
    }

    @ViewBuilder
    private func managedGroup(_ items: [StartupItem], files: [UnreadableStartupFile], searching: Bool) -> some View {
        if !(searching && items.isEmpty && files.isEmpty) {
            VStack(alignment: .leading, spacing: PocketSpacing.s) {
                PocketSectionHeader("macOS ve uygulamaların yönettikleri", icon: "building.columns") {
                    Button { SMAppService.openSystemSettingsLoginItems() } label: {
                        Label("Giriş Öğeleri Ayarları", systemImage: "gearshape")
                    }
                    .controlSize(.small)
                }
                Text("Bunları uygulamanın kendisi, Giriş Öğeleri ayarları ya da yönetici değiştirir. Programı silinmiş olanlar için Terminal komutu verilir.")
                    .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                ForEach([StartupClass.appManaged, .systemManaged, .readOnly]) { kind in
                    let group = items.filter { $0.kind == kind }
                    if !group.isEmpty { classCard(kind, group, searching: searching) }
                }
                if !files.isEmpty {
                    card(title: Text("Okunamayan dosyalar"), detail: Text("Başlangıç klasörlerinde olan ama macOS’un çalıştırmadığı dosyalar."),
                         count: Text("\(files.count) dosya")) {
                        rows([], files: files)
                    }
                }
                if items.isEmpty && files.isEmpty {
                    Label("Uygulamaların ya da tüm kullanıcılar için kurulmuş başlangıç öğesi bulunamadı.", systemImage: "checkmark.circle")
                        .foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).pocketCard()
                }
                Label("Oturum açılışında açılan uygulamalar ve bazı arka plan görevleri yalnız Giriş Öğeleri ayarlarında listelenir; macOS bunları başka uygulamalara göstermez.",
                      systemImage: "info.circle")
                    .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func classCard(_ kind: StartupClass, _ items: [StartupItem], searching: Bool) -> some View {
        let collapsible = kind == .readOnly && !searching
        card(title: Text(kind.title), detail: Text(kind.detail), count: Text("\(items.count) öğe")) {
            if collapsible {
                Button(showsReadOnly ? "Gizle" : "Göster") { showsReadOnly.toggle() }.controlSize(.small)
            }
        } content: {
            if !collapsible || showsReadOnly { rows(items, files: []) }
        }
    }

    private func card<Content: View>(title: Text, detail: Text, count: Text, @ViewBuilder content: () -> Content) -> some View {
        card(title: title, detail: detail, count: count, trailing: { EmptyView() }, content: content)
    }

    private func card<Trailing: View, Content: View>(title: Text, detail: Text, count: Text, @ViewBuilder trailing: () -> Trailing,
                                                      @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                    title.font(.headline).accessibilityAddTraits(.isHeader)
                    detail.font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: PocketSpacing.m)
                count.font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                trailing()
            }
            VStack(spacing: 0) { content() }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }

    @ViewBuilder
    private func rows(_ items: [StartupItem], files: [UnreadableStartupFile]) -> some View {
        ForEach(items) { item in
            StartupItemRow(item: item, canChange: model.actions.canChange(item), canRemove: model.actions.canRemove(item),
                           command: model.actions.administratorCommand(for: item), busy: model.busy.contains(item.id) || model.loading,
                           onToggle: { request(PendingChange(item: item, enable: $0)) },
                           onRemove: { request(.item(item)) })
            if item.id != items.last?.id || !files.isEmpty { Divider() }
        }
        ForEach(files) { file in
            UnreadableStartupFileRow(file: file, canRemove: model.actions.canRemove(file),
                                     command: model.actions.administratorCommand(for: file), busy: model.busy.contains(file.id) || model.loading,
                                     onRemove: { request(.file(file)) })
            if file.id != files.last?.id { Divider() }
        }
    }

    // MARK: Confirmations

    private func request(_ change: PendingChange) {
        if PocketConfirmation.changeStartupItems.isSkipped {
            Task { await model.setEnabled(change.enable, change.item) }
        } else {
            pendingChange = change
        }
    }

    private func request(_ removal: PendingRemoval) {
        if PocketConfirmation.removeStartupItems.isSkipped { Task { await remove(removal) } } else { pendingRemoval = removal }
    }

    private func remove(_ removal: PendingRemoval) async {
        switch removal {
        case .item(let item): await model.remove(item)
        case .file(let file): await model.remove(file)
        }
    }

    private func presented<Value>(_ value: Binding<Value?>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
    }
}

private struct PendingChange {
    let item: StartupItem
    let enable: Bool

    var title: String {
        enable ? String(localized: "“\(item.displayName)” açılsın mı?") : String(localized: "“\(item.displayName)” kapatılsın mı?")
    }
}

private enum PendingRemoval {
    case item(StartupItem)
    case file(UnreadableStartupFile)

    var title: String {
        switch self {
        case .item(let item): String(localized: "“\(item.plistURL.lastPathComponent)” Çöp Sepeti’ne taşınsın mı?")
        case .file(let file): String(localized: "“\(file.url.lastPathComponent)” Çöp Sepeti’ne taşınsın mı?")
        }
    }
}

// MARK: - Rows

private struct StartupItemRow: View {
    let item: StartupItem
    let canChange: Bool
    let canRemove: Bool
    let command: String?
    let busy: Bool
    let onToggle: (Bool) -> Void
    let onRemove: () -> Void

    /// Under the name: what is wrong first, then the label (once the app's name is the title), else what runs.
    private var detail: String {
        if item.isLeftover, let missing = item.script ?? item.program {
            return String(localized: "Programı artık yok: \(missing)")
        }
        if item.owner != nil { return item.label }
        return item.script ?? item.program ?? item.plistURL.lastPathComponent
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.xs) {
            HStack(spacing: PocketSpacing.s) {
                StartupItemIcon(owner: item.owner, isScript: item.script != nil)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.displayName).lineLimit(1).truncationMode(.middle)
                    HStack(spacing: PocketSpacing.xs) {
                        Text(detail).lineLimit(1).truncationMode(.middle)
                        if let signer = item.signer {
                            Text(verbatim: "· \(signer.title)").lineLimit(1).fixedSize()
                                .help("Programı imzalayan")
                        }
                    }
                    .font(.subheadline).foregroundStyle(.secondary)
                    if let reason = item.reviewReason {
                        Label(reason, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption).foregroundStyle(PocketTone.warning.readableTextColor)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: PocketSpacing.s)
                if item.runsAtLoad { PocketStatusBadge(text: "Açılışta", systemImage: "play.fill", tone: .neutral) }
                if item.keepsAlive { PocketStatusBadge(text: "Sürekli çalışır", systemImage: "arrow.triangle.2.circlepath", tone: .neutral) }
                stateControl
                if canRemove {
                    Button("Çöp Sepeti’ne Taşı…", role: .destructive, action: onRemove)
                        .controlSize(.small)
                        .disabled(busy)
                        .accessibilityLabel(Text("\(item.displayName) Çöp Sepeti’ne taşı"))
                }
                FinderButton(url: item.plistURL, name: item.displayName)
            }
            if item.isLeftover, let command { CopyableCommand(command: command, name: item.displayName) }
        }
        .padding(.vertical, PocketSpacing.xs)
        .help(item.plistURL.path)
    }

    /// A leftover's state is moot: launchd tries to start a program that is gone. Removing it is the action.
    @ViewBuilder
    private var stateControl: some View {
        if item.isLeftover {
            PocketStatusBadge(text: "Kalıntı", systemImage: "exclamationmark.triangle", tone: .warning)
                .help("Programı silinmiş; macOS onu başlatmayı deniyor ama çalıştıramıyor.")
        } else if canChange, item.state != .notAllowed {
            if busy {
                ProgressView().controlSize(.small).frame(width: 38).accessibilityLabel(Text("\(item.displayName) değiştiriliyor"))
            } else {
                Toggle("", isOn: Binding(get: { item.state == .enabled }, set: { onToggle($0) }))
                    .labelsHidden()
                    .pocketSwitch()
                    .accessibilityLabel(Text("\(item.displayName) kendiliğinden başlasın"))
            }
        } else {
            StartupStateBadge(state: item.state)
        }
    }
}

private struct UnreadableStartupFileRow: View {
    let file: UnreadableStartupFile
    let canRemove: Bool
    let command: String?
    let busy: Bool
    let onRemove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.xs) {
            HStack(spacing: PocketSpacing.s) {
                Image(systemName: "doc.badge.ellipsis").font(.system(size: 15)).foregroundStyle(.secondary)
                    .frame(width: 24, height: 24).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(file.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                    Text(file.problem.localizedDescription).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer(minLength: PocketSpacing.s)
                PocketStatusBadge(text: "Okunamadı", systemImage: "questionmark.folder", tone: .warning)
                if canRemove {
                    Button("Çöp Sepeti’ne Taşı…", role: .destructive, action: onRemove)
                        .controlSize(.small)
                        .disabled(busy)
                        .accessibilityLabel(Text("\(file.url.lastPathComponent) Çöp Sepeti’ne taşı"))
                }
                FinderButton(url: file.url, name: file.url.lastPathComponent)
            }
            if let command { CopyableCommand(command: command, name: file.url.lastPathComponent) }
        }
        .padding(.vertical, PocketSpacing.xs)
        .help(file.url.path)
    }
}

private struct FinderButton: View {
    let url: URL
    let name: String

    var body: some View {
        Button { NSWorkspace.shared.activateFileViewerSelecting([url]) } label: { Image(systemName: "magnifyingglass") }
            .buttonStyle(.borderless)
            .help("Finder’da göster")
            .accessibilityLabel(Text("\(name) Finder’da göster"))
    }
}

/// The Terminal command that removes an item installed for every user. Shown in full so the user sees exactly what
/// it does; MacPocket never runs it.
private struct CopyableCommand: View {
    let command: String
    let name: String
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.xs) {
            HStack(alignment: .firstTextBaseline, spacing: PocketSpacing.s) {
                Text("Kaldırmak için Terminal’de çalıştır (yönetici parolası ister):").font(.subheadline).foregroundStyle(.secondary)
                Spacer(minLength: PocketSpacing.s)
                copyButton
            }
            Text(verbatim: command).font(.system(.subheadline, design: .monospaced)).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, PocketSpacing.s).padding(.vertical, PocketSpacing.xs)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: PocketRadius.small, style: .continuous))
        }
        .padding(.leading, 24 + PocketSpacing.s)
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }

    private var copyButton: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(command, forType: .string)
            copied = true
        } label: {
            Label(copied ? "Kopyalandı" : "Komutu Kopyala", systemImage: copied ? "checkmark" : "doc.on.doc")
        }
        .controlSize(.small)
        .accessibilityLabel(Text("\(name) için kaldırma komutunu kopyala"))
    }
}

private struct StartupItemIcon: View {
    let owner: StartupOwner?
    let isScript: Bool

    var body: some View {
        if let bundleURL = owner?.bundleURL {
            PocketAppIcon(url: bundleURL, size: 24)
        } else {
            Image(systemName: isScript ? "terminal" : "gearshape.2")
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 24)
                .accessibilityHidden(true)
        }
    }
}

private struct StartupStateBadge: View {
    let state: StartupState

    var body: some View {
        switch state {
        case .enabled:
            PocketStatusBadge(text: "Açık", systemImage: "checkmark.circle", tone: .success)
        case .disabled:
            PocketStatusBadge(text: "Kapalı", systemImage: "pause.circle", tone: .warning)
        case .notAllowed:
            PocketStatusBadge(text: "İzin verilmedi", systemImage: "hand.raised", tone: .warning)
                .help("Giriş Öğeleri ayarlarında arka planda çalışmasına izin verilmemiş; macOS başlatmıyor.")
        case .notLoaded:
            PocketStatusBadge(text: "Kayıtlı değil", systemImage: "minus.circle", tone: .neutral)
                .help("Uygulama bunu başlangıçta çalışacak biçimde açmamış ya da Giriş Öğeleri ayarlarında kapatılmış.")
        }
    }
}
