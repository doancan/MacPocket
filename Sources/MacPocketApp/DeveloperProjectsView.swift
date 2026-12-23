import AppKit
import MacPocketCore
import MacPocketUI
import SwiftUI

/// Geliştirici › Projeler heading button.
struct DeveloperProjectsActions: View {
    static let searchItems = ProjectRootsMenu.searchItems

    let model: ProjectsBoardModel

    var body: some View {
        HStack(spacing: PocketSpacing.s) {
            ProjectRootsMenu(model: model)
            Button { Task { await model.load(force: true) } } label: { Label("Yenile", systemImage: "arrow.clockwise") }
                .disabled(model.reading)
                .keyboardShortcut("r", modifiers: .command)
        }
    }
}

/// The folders the person added to the search: each with how it reads now, a way to add one and to take one out.
private struct ProjectRootsMenu: View {
    /// The rows Settings search finds; each row below takes its label from its item.
    static let searchItems = [folders]
    private static let folders = SettingsSearchItem("developer.projects.roots", section: "", title: "Klasörler",
                                                    keywords: "project folders search roots proje klasörü")

    let model: ProjectsBoardModel

    var body: some View {
        Menu {
            Button("Klasör Ekle…", systemImage: "folder.badge.plus") { Task { await model.chooseRoot() } }
            if !model.customRoots.isEmpty {
                Section("Eklediğin klasörler") {
                    ForEach(model.customRoots) { root in
                        Menu {
                            Button("Finder’da Göster", systemImage: "folder") {
                                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: root.path)])
                            }
                            .disabled(root.state == .missing)
                            Button("Aramadan Çıkar", systemImage: "minus.circle") { Task { await model.removeRoot(root.path) } }
                        } label: {
                            Label(title(of: root), systemImage: symbol(of: root.state))
                        }
                    }
                }
            }
        } label: {
            Label(Self.folders.title, systemImage: "folder.badge.gearshape")
        }
        .fixedSize()
        .disabled(model.reading)
        .help("Aramaya kendi proje klasörlerini ekle")
        .settingsSearchAnchor(Self.folders)
    }

    private func title(of root: ProjectsBoardModel.ProjectRoot) -> String {
        let path = (root.path as NSString).abbreviatingWithTildeInPath
        return switch root.state {
        case .readable(let resolved?): String(localized: "\(path) → \((resolved as NSString).abbreviatingWithTildeInPath)")
        case .readable: path
        case .missing: String(localized: "\(path) (bulunamadı)")
        case .notAFolder: String(localized: "\(path) (klasör değil)")
        case .unreadable: String(localized: "\(path) (izin yok)")
        }
    }

    private func symbol(of state: GitSearchRootState) -> String {
        switch state {
        case .readable(let resolved): resolved == nil ? "folder" : "arrow.turn.up.right"
        case .missing, .notAFolder: "questionmark.folder"
        case .unreadable: "lock"
        }
    }
}

/// Geliştirici › Projeler: every git repository under the project folders, read-only, with what each still needs.
struct DeveloperProjectsView: View {
    let model: ProjectsBoardModel
    /// Stops a development server's process after the person confirmed: `LocalServerStopping` on the app's process list.
    let stopServer: @MainActor (LocalServer) async -> (LocalServerStopping.Outcome, String?)
    @FocusState private var searchFocused: Bool

    var body: some View {
        content
            .task { await model.load() }
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .idle, .searching:
            HStack(spacing: PocketSpacing.s) {
                ProgressView().controlSize(.small)
                Text("Projeler aranıyor…").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .pocketCard(padding: PocketSpacing.m, radius: PocketRadius.medium)
        case .toolMissing:
            PocketEmptyState(title: "git bulunamadı", systemImage: "hammer",
                             detail: "Projelerin git durumu için Xcode’u ya da komut satırı araçlarını kur (xcode-select --install), sonra yenile.")
        case .loaded where model.results.isEmpty:
            VStack(alignment: .leading, spacing: PocketSpacing.m) {
                searchNotes
                PocketEmptyState(title: "Git projesi bulunamadı", systemImage: "folder.badge.questionmark",
                                 detail: "Ev klasöründeki Developer, Projects, Code, src ve benzeri klasörlerde arandı. Projelerin başka bir yerdeyse klasörünü ekle.") {
                    Button("Klasör Ekle…") { Task { await model.chooseRoot() } }
                }
            }
        case .loaded:
            VStack(alignment: .leading, spacing: PocketSpacing.m) {
                controls
                searchNotes
                if let notice = model.notice {
                    PocketMessage(notice.text, tone: notice.tone).dismissible { model.notice = nil }
                }
                LocalhostCard(model: model, stopServer: stopServer)
                list
            }
        }
    }

    /// What the last search could not cover: it stopped at its limit, or some project folders could not be read.
    @ViewBuilder private var searchNotes: some View {
        if model.searchTruncated {
            PocketMessage(String(localized: "Arama sınıra ulaştı; ilk \(ProjectsBoardModel.repositoryLimit) depo gösteriliyor. Bazı projeler listede olmayabilir."),
                          tone: .neutral)
        }
        let lost = model.customRoots.filter { $0.state == .missing || $0.state == .notAFolder }
        if !lost.isEmpty {
            let folders = lost.map { ($0.path as NSString).abbreviatingWithTildeInPath }.formatted(.list(type: .and))
            PocketMessage(String(localized: "Eklediğin klasörler bulunamadı: \(folders). Disk takılı değilse tak; artık yoksa Klasörler menüsünden çıkar."),
                          tone: .warning)
        }
        if !model.unreadableRoots.isEmpty {
            let folders = model.unreadableRoots.map { ($0 as NSString).abbreviatingWithTildeInPath }.formatted(.list(type: .and))
            PocketMessage(String(localized: "Okunamayan klasörler: \(folders). MacPocket’e Sistem Ayarları › Gizlilik ve Güvenlik › Dosyalar ve Klasörler’den izin ver, sonra yenile."),
                          tone: .warning)
        }
    }

    /// On one row while everything fits; in a narrow window the summary goes under the search and the filter.
    private var controls: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: PocketSpacing.m) {
                searchAndFilter
                Spacer(minLength: PocketSpacing.s)
                summary
            }
            VStack(alignment: .leading, spacing: PocketSpacing.s) {
                HStack(spacing: PocketSpacing.m) { searchAndFilter }
                summary
            }
        }
    }

    @ViewBuilder private var searchAndFilter: some View {
        PocketSearchField("Proje, yol veya dal ara…", text: Bindable(model).search, focus: $searchFocused).frame(width: 260)
        Picker("Göster", selection: Bindable(model).filter) {
            Text("Tümü").tag(ProjectsBoardModel.Filter.all)
            Text("İlgi isteyenler").tag(ProjectsBoardModel.Filter.attention)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }

    private var summary: some View {
        let summary = model.summary
        return HStack(spacing: PocketSpacing.m) {
            if model.reading { ProgressView().controlSize(.small).accessibilityLabel("Okunuyor") }
            Text("Proje: \(summary.projects) · Değişiklikli: \(summary.dirty) · Push bekleyen: \(summary.unpushed)")
                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }
    }

    @ViewBuilder private var list: some View {
        let visible = model.visible
        if visible.isEmpty {
            PocketEmptyState(title: "Eşleşen proje yok", systemImage: "line.3.horizontal.decrease.circle",
                             detail: "Aramayı ya da filtreyi değiştir.")
        } else {
            // The card hugs its rows; only the page scrolls.
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(visible.enumerated()), id: \.element.id) { index, result in
                        if index > 0 { Divider() }
                        ProjectRow(result: result, buildBytes: model.buildBytes[result.path], report: { model.notice = .init(text: $0, tone: .warning) })
                    }
                }
                .padding(.horizontal, PocketSpacing.l)
                .padding(.vertical, PocketSpacing.xs)
                .pocketCard(padding: 0)
                .padding(.bottom, PocketSpacing.l)
            }
        }
    }
}

private struct ProjectRow: View {
    let result: GitProjectResult
    let buildBytes: Int64?
    /// Shows what went wrong opening the project.
    let report: @MainActor (String) -> Void
    @Environment(\.openCatalogTarget) private var openCatalogTarget

    private var name: String { (result.path as NSString).lastPathComponent }
    private var displayPath: String { (result.path as NSString).abbreviatingWithTildeInPath }

    /// The badges stand beside the name; where they do not fit on one line there, they go under it.
    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(badgesBelow: false)
            row(badgesBelow: true)
        }
        .padding(.vertical, PocketSpacing.s)
        .contentShape(Rectangle())
        .contextMenu { menuItems }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: name))
    }

    private func row(badgesBelow: Bool) -> some View {
        HStack(alignment: .center, spacing: PocketSpacing.m) {
            Image(systemName: "folder.fill")
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: PocketIconSize.compact, height: PocketIconSize.compact)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                HStack(spacing: PocketSpacing.s) {
                    Text(verbatim: name).font(.body.weight(.medium)).lineLimit(1)
                    if case .read(let status) = result { BranchChip(status: status) }
                }
                HStack(spacing: PocketSpacing.s) {
                    Text(verbatim: displayPath).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    if case .read(let status) = result, let identity = status.identity { IdentityLabel(identity: identity) }
                }
                if badgesBelow { badges }
            }
            .layoutPriority(1)
            Spacer(minLength: PocketSpacing.m)
            if !badgesBelow { badges }
            Text(trailingDetail).font(.caption).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                .frame(minWidth: 90, alignment: .trailing)
            openMenu
        }
    }

    @ViewBuilder private var badges: some View {
        switch result {
        case .unreadable(_, let reason):
            PocketStatusBadge(text: "Okunamadı", systemImage: "exclamationmark.triangle", tone: .warning)
                .help(reason)
                .accessibilityValue(Text(verbatim: reason))
        case .skipped(_, let reason):
            PocketStatusBadge(text: "Taranmadı", systemImage: "lock.shield", tone: .neutral)
                .help(reason.localizedDescription)
                .accessibilityValue(Text(verbatim: reason.localizedDescription))
        case .read(let status):
            // Badges wrap to another line in a narrow window; in a plain row their words break letter by letter.
            PocketFlowLayout {
                if status.isClean && status.isPushed && status.mergedWorktrees.isEmpty {
                    PocketStatusBadge(text: "Temiz", systemImage: "checkmark", tone: .success)
                }
                if !status.isClean {
                    PocketStatusBadge(text: "\(status.changedFiles + status.untrackedFiles) değişiklik", systemImage: "pencil", tone: .warning)
                        .help("Değişmiş dosya: \(status.changedFiles) · İzlenmeyen dosya: \(status.untrackedFiles)")
                }
                if !status.hasRemote {
                    PocketStatusBadge(text: "Uzak depo yok", systemImage: "icloud.slash", tone: .warning)
                        .help("Bu deponun hiçbir uzak deposu yok; içindeki her şey yalnız bu Mac’te.")
                }
                if !status.unpushedBranches.isEmpty {
                    PocketStatusBadge(text: "\(status.unpushedBranches.count) push bekleyen dal", systemImage: "arrow.up.circle", tone: .warning)
                        .help(status.unpushedBranches.joined(separator: ", "))
                }
                if status.hasDetachedCommits {
                    PocketStatusBadge(text: "Dalsız commit", systemImage: "exclamationmark.triangle", tone: .warning)
                        .help("HEAD bir dala bağlı değil ve hiçbir dalda olmayan commit’ler içeriyor; bunlar yalnız bu Mac’te.")
                }
                // Merged branches are only ever found against a known default branch.
                if let base = status.defaultBranch, !status.mergedBranches.isEmpty {
                    PocketStatusBadge(text: "\(status.mergedBranches.count) birleşmiş dal", systemImage: "arrow.triangle.merge", tone: .neutral)
                        .help(String(localized: "Değişiklikleri \(base) içinde (squash ya da rebase ile birleşmiş); silinirse iş kaybolmaz: \(status.mergedBranches.joined(separator: ", "))"))
                }
                if status.hasStash {
                    PocketStatusBadge(text: "Stash", systemImage: "tray.full", tone: .neutral)
                        .help("Kaydedilmiş bir stash var; yalnız bu Mac’te duruyor.")
                }
                if !status.mergedWorktrees.isEmpty {
                    PocketStatusBadge(text: "\(status.mergedWorktrees.count) birleşmiş worktree", systemImage: "arrow.triangle.merge", tone: .accent)
                        .help(status.mergedWorktrees.map { ($0.path as NSString).abbreviatingWithTildeInPath }.joined(separator: "\n"))
                }
            }
        }
    }

    private var trailingDetail: String {
        guard case .read(let status) = result else { return "" }
        var parts: [String] = []
        if let buildBytes { parts.append(String(localized: "Build \(pocketDiskBytes(buildBytes))")) }
        if let last = status.lastActivity { parts.append(last.formatted(.relative(presentation: .named).locale(pocketLocale))) }
        return parts.joined(separator: " · ")
    }

    private var openMenu: some View {
        Menu { menuItems } label: { Label("Aç", systemImage: "arrow.up.forward.app") }
            .menuStyle(.button)
            .controlSize(.small)
            .fixedSize()
            .help("Finder’da, terminalde ya da düzenleyicide aç")
    }

    @ViewBuilder private var menuItems: some View {
        Button("Finder’da Göster", systemImage: "folder") {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: result.path, isDirectory: true)])
        }
        let terminals = ProjectOpener.installedTerminals
        if !terminals.isEmpty {
            Section("Terminalde Aç") {
                ForEach(terminals) { opener in Button(opener.name) { opener.open(result.path, failed: report) } }
            }
        }
        let editors = ProjectOpener.installedEditors
        if !editors.isEmpty {
            Section("Düzenleyicide Aç") {
                ForEach(editors) { opener in Button(opener.name) { opener.open(result.path, failed: report) } }
            }
        }
        Divider()
        Button("Yolu Kopyala", systemImage: "doc.on.doc") { copy(result.path) }
        if buildBytes != nil {
            // The sizes are Disk Temizleyici's; its Projeler tab removes them (ADR 0016).
            Button("Build Klasörlerini Disk Temizleyici’de Göster", systemImage: "arrow.up.forward.app") {
                // The plain path, not with a trailing slash: the project's DerivedData rows match only by project.
                SystemDataRouting.show(search: result.path, tab: .projects, opening: openCatalogTarget)
            }
        }
        if case .read(let status) = result, !status.mergedWorktrees.isEmpty {
            Section("Birleşmiş worktree’ler") {
                ForEach(status.mergedWorktrees) { tree in
                    Button(String(localized: "Kaldırma komutunu kopyala: \(tree.branch ?? (tree.path as NSString).lastPathComponent)")) {
                        copy("git -C \(shellQuoted(result.path)) worktree remove \(shellQuoted(tree.path))")
                    }
                }
            }
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// A path as one shell word, for the commands copied to the clipboard.
    private func shellQuoted(_ path: String) -> String { "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'" }
}

private struct BranchChip: View {
    let status: GitRepositoryStatus

    var body: some View {
        HStack(spacing: PocketSpacing.xs) {
            Image(systemName: "arrow.triangle.branch").accessibilityHidden(true)
            Text(verbatim: status.branch ?? String(localized: "ayrık HEAD")).lineLimit(1).truncationMode(.middle)
            if status.ahead > 0 { Text(verbatim: "↑\(status.ahead)").monospacedDigit() }
            if status.behind > 0 { Text(verbatim: "↓\(status.behind)").monospacedDigit() }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, PocketSpacing.s).padding(.vertical, PocketSpacing.xxs)
        .background(Color.primary.opacity(0.07), in: Capsule())
        .frame(maxWidth: 220, alignment: .leading)
        .help(status.upstream.map { String(localized: "Uzak dal: \($0)") } ?? String(localized: "Uzak dalı yok"))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "Dal \(status.branch ?? String(localized: "ayrık HEAD")), \(status.ahead) önde, \(status.behind) geride"))
    }
}

/// Who the repository's next commit is made as, and whether it is signed.
private struct IdentityLabel: View {
    let identity: GitIdentity

    var body: some View {
        HStack(spacing: PocketSpacing.xs) {
            Image(systemName: identity.signsCommits ? "checkmark.seal" : "person.crop.circle")
                .accessibilityHidden(true)
            if let email = identity.email {
                Text(verbatim: email).lineLimit(1).truncationMode(.middle)
            } else {
                Text("E-posta ayarlı değil").foregroundStyle(PocketTone.warning.readableTextColor)
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .help(identity.signsCommits ? String(localized: "Commit’ler bu e-postayla yapılır ve imzalanır.")
                                    : String(localized: "Commit’ler bu e-postayla yapılır; imzalanmaz."))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        let email = identity.email ?? String(localized: "E-posta ayarlı değil")
        return identity.signsCommits ? String(localized: "Commit kimliği \(email), imzalı") : String(localized: "Commit kimliği \(email), imzasız")
    }
}

/// Development servers running now, one compact line each: what it is, its port, the project, and a way to open it.
private struct LocalhostCard: View {
    let model: ProjectsBoardModel
    let stopServer: @MainActor (LocalServer) async -> (LocalServerStopping.Outcome, String?)
    @ObservedObject private var modules = PocketModuleRuntime.shared
    @Environment(\.openCatalogTarget) private var openCatalogTarget
    @State private var sharing: SharedAddress?
    @State private var pending: LocalServer?
    @State private var pendingConsequence = ""
    @State private var stopRequest: Task<Void, Never>?

    var body: some View {
        if let error = model.serverError {
            PocketMessage(String(localized: "Çalışan sunucular listelenemedi: \(error)"), tone: .warning)
        } else if !model.localServers.isEmpty {
            VStack(alignment: .leading, spacing: PocketSpacing.s) {
                HStack {
                    Label("Localhost", systemImage: "network").font(.headline)
                    Spacer()
                    if modules.available.contains(.networkTools) {
                        Button("Portlar’da Aç") { openCatalogTarget(.network(.ports)) }
                            .buttonStyle(.link)
                            .font(.callout)
                            .help("Ağ › Portlar: bu Mac’te bağlantı bekleyen tüm süreçler")
                    }
                    Button { Task { await model.loadServers() } } label: {
                        Label("Sunucuları Yenile", systemImage: "arrow.clockwise").labelStyle(.iconOnly)
                    }
                    .buttonStyle(.borderless)
                    .help("Çalışan sunucuları yeniden listele")
                }
                ForEach(model.localServers) { server in
                    LocalhostRow(server: server, project: LocalServers.project(of: server, among: model.results.map(\.path)),
                                 lanAddress: model.lanAddress, share: { sharing = $0 }, stop: { requestStop(server) })
                }
            }
            .pocketCard(padding: PocketSpacing.m, radius: PocketRadius.medium)
            .sheet(item: $sharing) { SharedAddressSheet(address: $0) }
            .pocketConfirmation(confirmationTitle, isPresented: presenting(plain: false), skip: .stopLocalServer) {
                confirmationActions
            } message: {
                confirmationMessage
            }
            // A container engine takes its containers down with it: that is always asked, "Don't ask again" or not.
            .alert(confirmationTitle, isPresented: presenting(plain: true)) {
                confirmationActions
            } message: {
                confirmationMessage
            }
        }
    }

    private var confirmationTitle: Text {
        Text(pending.map { String(localized: "\($0.kind?.displayName ?? $0.owner.command) durdurulsun mu?") } ?? "")
    }

    @ViewBuilder private var confirmationActions: some View {
        if let server = pending {
            Button("Durdur", role: .destructive) { stop(server) }
        }
        Button("Vazgeç", role: .cancel) {}
    }

    @ViewBuilder private var confirmationMessage: some View {
        if let server = pending {
            Text("PID \(String(server.owner.pid)) · port \(server.owner.ports.map(String.init).joined(separator: ", ")). \(pendingConsequence)")
        }
    }

    private func presenting(plain: Bool) -> Binding<Bool> {
        Binding(get: { pending.map { ($0.containerHost != nil) == plain } ?? false }, set: { if !$0 { pending = nil } })
    }

    private func requestStop(_ server: LocalServer) {
        stopRequest?.cancel()
        if PocketConfirmation.stopLocalServer.isSkipped, server.containerHost == nil {
            stop(server)
            return
        }
        stopRequest = Task {
            let consequence = await LocalServerStopping.consequence(of: server)
            guard !Task.isCancelled else { return }
            pendingConsequence = consequence
            pending = server
        }
    }

    private func stop(_ server: LocalServer) {
        pending = nil
        Task {
            await model.stopServer(server, using: stopServer)
        }
    }
}

private struct LocalhostRow: View {
    let server: LocalServer
    let project: String?
    let lanAddress: String?
    let share: (SharedAddress) -> Void
    let stop: () -> Void

    private var name: String { server.kind?.displayName ?? server.owner.command }

    var body: some View {
        HStack(spacing: PocketSpacing.s) {
            if let kind = server.kind { DevServerTag(kind: kind) } else { Text(verbatim: server.owner.command).font(.callout) }
            if let socket = server.webSocket {
                Text(verbatim: "localhost:\(socket.port)").font(.system(.callout, design: .monospaced)).fontWeight(.medium)
            }
            if let folder = project ?? server.workingDirectory {
                Text(verbatim: (folder as NSString).lastPathComponent)
                    .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    .help(folder)
            }
            Spacer(minLength: PocketSpacing.s)
            if let url = server.webSocket?.networkURL(lanAddress: lanAddress), server.kind?.isReachableFromNetwork == true {
                Button { share(SharedAddress(url: url, name: name, opensInBrowser: server.kind?.hasBrowserPage == true)) } label: { Label("Ağ adresini göster", systemImage: "qrcode").labelStyle(.iconOnly) }
                    .buttonStyle(.borderless)
                    .help("Ağ adresini ve QR kodunu göster; telefondan açmak için")
            }
            if server.servesPages, let url = server.webSocket?.localURL {
                Button("Aç") { NSWorkspace.shared.open(url) }
                    .controlSize(.small)
                    .help(Text(verbatim: url.absoluteString))
                    .accessibilityLabel(Text("\(name) tarayıcıda aç"))
            }
            Button { stop() } label: { Label("Durdur", systemImage: "stop.circle").labelStyle(.iconOnly) }
                .buttonStyle(.borderless)
                .help("Sunucuyu durdur")
                .accessibilityLabel(Text("\(name) durdur"))
        }
        .contextMenu {
            if let folder = project ?? server.workingDirectory {
                Button("Proje klasörünü Finder’da göster") { NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: folder)]) }
            }
            Button("Durdur…", action: stop)
        }
    }
}
