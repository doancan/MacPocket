import AppKit
import MacPocketCore
import MacPocketUI
import SwiftUI

@MainActor
final class PortManagerModel: ObservableObject {
    @Published private(set) var servers: [LocalServer] = []
    /// The rows: `servers` with each container engine's backend split into the containers it listens for.
    @Published private(set) var entries: [PortListEntry] = []
    /// The result of the last container stop or restart.
    @Published var notice: ContainersModel.Notice?
    /// Containers with a stop or restart in flight; their row is disabled so nothing is sent twice.
    @Published private(set) var busyContainers: Set<String> = []
    /// This Mac's address on its main network, for the address other devices open.
    @Published private(set) var lanAddress: String?
    /// `ps` could not be run, so no server kind is shown.
    @Published private(set) var kindsUnknown = false
    @Published private(set) var loading = false
    private var loadRequests = 0
    @Published private(set) var error: String?
    @Published private(set) var updatedAt: Date?
    static let refreshInterval: Duration = .seconds(5)
    static let includeUDPKey = "MacPocket.ports.includeUDP"
    private let scan: @Sendable (Bool) async throws -> LocalServerScan
    private let defaults: UserDefaults
    private let makeContainerClient: @Sendable () -> ContainerClient?
    /// Read on every refresh while an engine listens, so it gives up quickly; the engine's row stays as it is then.
    static let containerListTimeout: TimeInterval = 3

    init(scan: @escaping @Sendable (Bool) async throws -> LocalServerScan = { try await LocalServers.scan(includeUDP: $0) },
         defaults: UserDefaults = .standard,
         makeContainerClient: @escaping @Sendable () -> ContainerClient? = { DockerProcessRunner.located().map { ContainerClient(runner: $0) } }) {
        self.scan = scan
        self.defaults = defaults
        self.makeContainerClient = makeContainerClient
        includeUDP = defaults.bool(forKey: Self.includeUDPKey)
    }
    @Published var includeUDP: Bool {
        didSet {
            defaults.set(includeUDP, forKey: Self.includeUDPKey)
            Task { await load() }
        }
    }

    /// One read at a time. A read requested while one runs (after a stop, say) or a setting changed meanwhile makes
    /// it read once more, so the list never ends on a read that began before the change.
    func load() async {
        loadRequests += 1
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            var includedUDP: Bool
            var requestsSeen: Int
            var result: LocalServerScan
            repeat {
                includedUDP = includeUDP
                requestsSeen = loadRequests
                result = try await scan(includedUDP)
            } while (includedUDP != includeUDP || requestsSeen != loadRequests) && !Task.isCancelled
            let containers = result.servers.contains { $0.containerHost != nil } ? await listContainers() : nil
            servers = result.servers
            entries = ContainerPortAttribution.entries(result.servers, containers: containers)
            lanAddress = result.lanAddress
            kindsUnknown = result.kindsUnknown
            error = nil
            updatedAt = Date()
        } catch {
            // Hiding the window stops a running `lsof`; that is not a failure to show.
            guard !Task.isCancelled else { return }
            self.error = error.localizedDescription
        }
    }

    /// The engine's containers, or nil when docker is missing, slow or failing.
    private func listContainers() async -> [DockerContainer]? {
        guard let client = makeContainerClient() else { return nil }
        return try? await client.containers(timeout: Self.containerListTimeout)
    }

    /// Stops or restarts one container, never its engine; the ports are read again afterwards.
    func perform(_ action: ContainerAction, on container: DockerContainer) async {
        guard busyContainers.insert(container.id).inserted else { return }
        defer { busyContainers.remove(container.id) }
        guard let client = makeContainerClient() else {
            notice = .init(text: ContainerCommandError.dockerMissing.localizedDescription, tone: .warning)
            return
        }
        do {
            try await client.perform(action, on: [container])
            notice = .init(text: ContainersModel.success(action, subject: container.name, isProject: false), tone: .success)
        } catch .cancelled {
            return
        } catch {
            notice = .init(text: String(localized: "“\(container.name)”: \(error.localizedDescription)"), tone: .warning)
        }
        await load()
    }

    /// Reads the ports once, then every five seconds with automatic refresh on, while the window is on screen. A
    /// window shown again with automatic refresh on is read at once.
    func follow(visible: Bool, autoRefresh: Bool) async {
        guard visible else { return }
        if autoRefresh || updatedAt == nil { await load() }
        while autoRefresh, !Task.isCancelled {
            do { try await Task.sleep(for: Self.refreshInterval) } catch { return }
            await load()
        }
    }
}

/// What restarts the port page's reads.
private struct PortFollowing: Hashable {
    let visible: Bool
    let autoRefresh: Bool
}

/// Tools → Port Yöneticisi: who listens on which port, whether it is reachable from the network, and stop it.
struct PortManagerView: View {
    /// The rows Settings search finds; each row below takes its label from its item.
    static let searchItems = [udp]
    private static let udp = SettingsSearchItem("network.portsUDP", section: "", title: "UDP’yi de göster", keywords: "udp ports")

    var model: PocketModel
    @StateObject private var ports = PortManagerModel()
    @State private var search = ""
    @State private var exposedOnly = false
    @State private var autoRefresh = true
    @State private var windowVisible = false
    /// The last stop's outcome; this page's own, so a stop elsewhere never shows here.
    @State private var stopStatus: String?
    @State private var pending: LocalServer?
    /// What stopping a container engine ends, read before the confirmation opens.
    @State private var pendingConsequence: String?
    /// The lookup behind the latest Stop click; a newer click replaces it.
    @State private var stopRequest: Task<Void, Never>?
    @State private var sharing: SharedAddress?
    /// A container stop or restart waiting for its confirmation.
    @State private var pendingContainer: PendingContainerChange?
    @FocusState private var searchFocused: Bool

    private var visible: [PortListEntry] {
        ports.entries.filter { entry in
            (!exposedOnly || entry.isExposed) && (search.isEmpty || Self.searchText(entry).localizedCaseInsensitiveContains(search))
        }
    }

    private static func searchText(_ entry: PortListEntry) -> String {
        let sockets = entry.sockets
        var words = [sockets.map { String($0.port) }.joined(separator: " "), sockets.compactMap(\.serviceName).joined(separator: " ")]
        switch entry {
        case .server(let server):
            words += [server.owner.command, String(server.owner.pid), server.kind?.displayName ?? "",
                      server.workingDirectory.map { ($0 as NSString).lastPathComponent } ?? ""]
        case .container(let container, _, let engine):
            words += [container.name, container.image, container.composeProject ?? "", container.composeService ?? "",
                      engine.containerHost?.displayName ?? "", "docker"]
        }
        return words.joined(separator: " ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.l) {
            PocketPageHeading(title: "Port Yöneticisi",
                              subtitle: "Bu Mac’te bağlantı bekleyen süreçleri, dinledikleri portları ve ağa açık olup olmadıklarını gör; gerekirse durdur.",
                              icon: "network") {
                Button { Task { await ports.load() } } label: { Label("Yenile", systemImage: "arrow.clockwise") }
                    .disabled(ports.loading)
            }
            if let error = ports.error { PocketMessage(error, tone: .warning) }
            if ports.kindsUnknown { PocketMessage(String(localized: "Süreçlerin komut satırı okunamadı; sunucu türleri gösterilmiyor."), tone: .neutral) }
            if let stopStatus { PocketMessage(stopStatus, tone: .neutral) }
            if let notice = ports.notice { PocketMessage(notice.text, tone: notice.tone).dismissible { ports.notice = nil } }
            controls
            list
        }
        .pocketPage()
        .background { MainWindowVisibility(changed: { windowVisible = $0 }) }
        .task(id: PortFollowing(visible: windowVisible, autoRefresh: autoRefresh)) {
            await ports.follow(visible: windowVisible, autoRefresh: autoRefresh)
        }
        .sheet(item: $sharing) { SharedAddressSheet(address: $0) }
        // A success needs no action and goes away on its own; a warning stays until it is closed.
        .task(id: ports.notice) {
            guard let notice = ports.notice, notice.tone == .success else { return }
            try? await Task.sleep(for: DeveloperContainersView.successNoticeLifetime)
            guard !Task.isCancelled, ports.notice == notice else { return }
            ports.notice = nil
        }
        .pocketConfirmation(Text(pendingContainer?.title ?? ""), isPresented: Binding(
            get: { pendingContainer != nil }, set: { if !$0 { pendingContainer = nil } }), skip: .changeContainers) {
            if let change = pendingContainer {
                Button(change.action == .stop ? String(localized: "Durdur") : String(localized: "Containers.restart", defaultValue: "Yeniden Başlat"),
                       role: change.action == .stop ? .destructive : nil) { run(change) }
            }
            Button("Vazgeç", role: .cancel) {}
        } message: {
            if let change = pendingContainer { Text(change.message) }
        }
        .confirmationDialog(pending.map { String(localized: "\($0.owner.command) durdurulsun mu?") } ?? "", isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } })) {
            if let server = pending {
                Button(String(localized: "PortManager.stop.confirm", defaultValue: "Sonlandır")) { stop(server, force: false) }
                Button("Zorla sonlandır", role: .destructive) { stop(server, force: true) }
            }
        } message: {
            if let server = pending {
                let owner = server.owner
                let consequence = pendingConsequence ?? ""
                let subject = server.stopSubject.map { "\($0) · " } ?? ""
                Text("\(subject)PID \(String(owner.pid)) · port \(owner.ports.map(String.init).joined(separator: ", ")). \(consequence) Sistem için kritik süreçler sonlandırılmaz.")
            }
        }
    }

    private var controls: some View {
        HStack(spacing: PocketSpacing.m) {
            PocketSearchField("Süreç, port veya servis ara…", text: $search, focus: $searchFocused).frame(maxWidth: 280)
            Toggle("Yalnız ağa açık olanlar", isOn: $exposedOnly).toggleStyle(.checkbox)
            Toggle(Self.udp.title, isOn: $ports.includeUDP).toggleStyle(.checkbox)
                .settingsSearchAnchor(Self.udp)
            Toggle("Otomatik yenile", isOn: $autoRefresh).toggleStyle(.checkbox)
            Spacer(minLength: PocketSpacing.s)
            if let updatedAt = ports.updatedAt {
                Text(updatedAt.dayAndTime(date: .omitted, time: .standard)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
        }
    }

    @ViewBuilder private var list: some View {
        if ports.servers.isEmpty && !ports.loading {
            ContentUnavailableView("Dinleyen port yok", systemImage: "network.slash",
                                   description: Text("Kendi kullanıcının süreçlerinden hiçbiri bağlantı beklemiyor."))
                .frame(maxWidth: .infinity, minHeight: 240)
                .pocketCard()
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(visible.enumerated()), id: \.element.id) { index, entry in
                        if index > 0 { Divider() }
                        switch entry {
                        case .server(let server):
                            PortOwnerRow(server: server, lanAddress: ports.lanAddress, stop: { requestStop(server) },
                                         share: { sharing = $0 })
                        case .container(let container, let sockets, let engine):
                            ContainerPortRow(container: container, sockets: sockets, engine: engine,
                                             busy: ports.busyContainers.contains(container.id),
                                             change: { requestContainerChange($0, container, engine) },
                                             stopEngine: { requestStop(engine) },
                                             showInContainers: { model.navigation.open(DeveloperTab.containers) })
                        }
                    }
                }
                .padding(.horizontal, PocketSpacing.l)
                .padding(.vertical, PocketSpacing.s)
            }
            .pocketCard(padding: 0)
            Text("\(visible.filter(\.isExposed).count) süreç ağdan gelen bağlantılara açık; diğerleri yalnız bu Mac’ten erişilebilir.")
                .font(.subheadline).foregroundStyle(.secondary)
        }
    }

    /// Opens the confirmation. A container engine's own list of running containers is read first (a few seconds at
    /// most) so the dialog can say what stops with it.
    private func requestStop(_ server: LocalServer) {
        stopRequest?.cancel()
        stopRequest = Task {
            let consequence = await LocalServerStopping.consequence(of: server)
            guard !Task.isCancelled else { return }
            pendingConsequence = consequence
            pending = server
        }
    }

    /// Stopping or restarting a container is confirmed unless the person turned that off, like on the Konteynerler tab.
    private func requestContainerChange(_ action: ContainerAction, _ container: DockerContainer, _ engine: LocalServer) {
        let change = PendingContainerChange(action: action, container: container, engine: engine.containerHost?.displayName ?? "Docker")
        if PocketConfirmation.changeContainers.isSkipped { run(change) } else { pendingContainer = change }
    }

    private func run(_ change: PendingContainerChange) {
        pendingContainer = nil
        Task { await ports.perform(change.action, on: change.container) }
    }

    private func stop(_ server: LocalServer, force: Bool) {
        pending = nil
        Task {
            let result = await LocalServerStopping.stop(server, force: force, model: model)
            if let status = result.status { stopStatus = status }
            switch result.outcome {
            case .unidentified: return
            case .gone, .reused: break
            case .signalled: try? await Task.sleep(for: .milliseconds(800))
            }
            await ports.load()
        }
    }
}

struct PortOwnerRow: View {
    let server: LocalServer
    let lanAddress: String?
    let stop: () -> Void
    let share: (SharedAddress) -> Void
    @State private var hovering = false

    private var owner: PortOwner { server.owner }
    private var localURL: URL? { server.webSocket?.localURL }
    private var networkURL: URL? { owner.sockets.lazy.compactMap { $0.networkURL(lanAddress: lanAddress) }.first }
    /// Opening a page is offered up front for servers that serve pages; any other TCP port has it in the menu.
    private var opensPages: Bool { server.servesPages }
    private var reachableFromNetwork: Bool { server.kind?.isReachableFromNetwork == true }

    private func sharedAddress(_ url: URL) -> SharedAddress {
        SharedAddress(url: url, name: server.kind?.displayName ?? owner.command, opensInBrowser: server.kind?.hasBrowserPage == true)
    }

    var body: some View {
        let application = NSRunningApplication(processIdentifier: owner.pid)
        HStack(alignment: .center, spacing: PocketSpacing.m) {
            Group {
                if let icon = application?.icon {
                    Image(nsImage: icon).resizable()
                } else {
                    Image(systemName: "terminal").font(.system(size: 16)).foregroundStyle(.secondary)
                }
            }
            .frame(width: 28, height: 28)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: PocketSpacing.s) {
                    Text(application?.localizedName ?? owner.command).font(.body.weight(.medium))
                    if let kind = server.kind { DevServerTag(kind: kind) }
                    Text("PID \(String(owner.pid))").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
                if let folder = server.workingDirectory {
                    Label { Text(verbatim: (folder as NSString).abbreviatingWithTildeInPath) } icon: { Image(systemName: "folder") }
                        .font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                        .help(folder)
                        .accessibilityLabel(Text("Proje klasörü: \(folder)"))
                }
                PocketFlowLayout {
                    ForEach(owner.sockets, id: \.self) { socket in PortChip(socket: socket) }
                }
            }
            Spacer(minLength: PocketSpacing.m)
            if owner.isExposed {
                PocketStatusBadge(text: "Ağa açık", systemImage: "globe", tone: .warning)
                    .help("Diğer cihazlar bu portlara bağlanabilir (güvenlik duvarı izin veriyorsa).")
            } else {
                PocketStatusBadge(text: "Yalnız bu Mac", systemImage: "lock", tone: .success)
            }
            if opensPages, let localURL {
                Button { NSWorkspace.shared.open(localURL) } label: { Label("Aç", systemImage: "safari") }
                    .controlSize(.small)
                    .help(Text(verbatim: localURL.absoluteString))
                    .accessibilityLabel(Text("\(server.kind?.displayName ?? owner.command) tarayıcıda aç"))
            }
            if reachableFromNetwork, let networkURL {
                Button { share(sharedAddress(networkURL)) } label: {
                    Label("Ağ adresini göster", systemImage: "qrcode").labelStyle(.iconOnly)
                }
                .controlSize(.small)
                .help("Ağ adresini ve QR kodunu göster; telefondan açmak için")
                .accessibilityLabel(Text("\(server.kind?.displayName ?? owner.command) ağ adresini göster"))
            }
            Button(action: stop) { Label("Durdur", systemImage: "stop.circle") }
                .controlSize(.small)
                .opacity(hovering ? 1 : 0.6)
        }
        .padding(.vertical, PocketSpacing.s)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .contextMenu {
            if let localURL, server.kind?.hasBrowserPage != false {
                Button("Tarayıcıda aç (\(localURL.host() ?? ""):\(localURL.port ?? 0))") { NSWorkspace.shared.open(localURL) }
            }
            if let networkURL {
                Button("Ağ adresini göster…") { share(sharedAddress(networkURL)) }
            }
            Button("Portu kopyala") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(owner.ports.map(String.init).joined(separator: ", "), forType: .string)
            }
            if let folder = server.workingDirectory {
                Button("Proje klasörünü Finder’da göster") { NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: folder)]) }
            }
            if let url = application?.bundleURL {
                Button("Finder’da göster") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
            Divider()
            Button("Durdur…", role: .destructive, action: stop)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct PortChip: View {
    let socket: ListeningSocket

    var body: some View {
        HStack(spacing: 3) {
            Text(verbatim: "\(socket.port)").monospacedDigit().fontWeight(.semibold)
            if let name = socket.serviceName { Text(verbatim: name).foregroundStyle(.secondary) }
            if socket.transport == .udp { Text(verbatim: "UDP").foregroundStyle(.secondary) }
        }
        .font(.caption)
        .padding(.horizontal, 7).padding(.vertical, 2)
        .background(Color.primary.opacity(0.07), in: Capsule())
        .help(Text(verbatim: "\(socket.transport.rawValue) \(socket.address):\(socket.port)"))
    }
}

/// A container stop or restart from the port list, with what it leaves running.
private struct PendingContainerChange {
    let action: ContainerAction
    let container: DockerContainer
    /// The engine's name; it keeps running.
    let engine: String

    var title: String {
        action == .restart ? String(localized: "“\(container.name)” yeniden başlatılsın mı?")
            : String(localized: "“\(container.name)” durdurulsun mu?")
    }

    var message: String {
        action == .restart
            ? String(localized: "Yalnız bu konteyner yeniden başlar; \(engine) ve diğer konteynerler etkilenmez. Açık bağlantılar kopar.")
            : String(localized: "Yalnız bu konteyner durur; \(engine) ve diğer konteynerler çalışmaya devam eder. Yazılmamış veriler kaybolabilir.")
    }
}

/// A port a container publishes, listed under the container instead of the engine process that holds the socket.
/// Stop stops the container; stopping the engine itself stays in the context menu.
struct ContainerPortRow: View {
    let container: DockerContainer
    let sockets: [ListeningSocket]
    let engine: LocalServer
    var busy = false
    let change: (ContainerAction) -> Void
    let stopEngine: () -> Void
    let showInContainers: () -> Void
    @State private var hovering = false

    private var engineName: String { engine.containerHost?.displayName ?? engine.owner.command }
    private var isExposed: Bool { sockets.contains { !$0.isLocalOnly } }

    /// "shop (compose) · postgres:18-alpine · Docker Desktop"
    private var detail: String {
        [container.composeProject.map { "\($0) (compose)" }, container.image, engineName].compactMap { $0 }.filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    var body: some View {
        HStack(alignment: .center, spacing: PocketSpacing.m) {
            Image(systemName: "shippingbox.fill").font(.system(size: 16)).foregroundStyle(.tint)
                .frame(width: 28, height: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: PocketSpacing.s) {
                    Text(verbatim: container.name).font(.body.weight(.medium))
                    if container.isUnhealthy {
                        PocketStatusBadge(text: "Sağlıksız", systemImage: "exclamationmark.triangle", tone: .warning)
                            .help(Text(verbatim: container.status))
                    } else if container.state == .paused {
                        PocketStatusBadge(text: "Duraklatıldı", systemImage: "pause.fill", tone: .neutral)
                    }
                }
                Label { Text(verbatim: detail) } icon: { Image(systemName: "shippingbox") }
                    .font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
                    .help(Text("\(engineName) bu portları \(container.name) konteyneri için dinliyor."))
                PocketFlowLayout {
                    ForEach(sockets, id: \.self) { socket in PortChip(socket: socket) }
                }
            }
            Spacer(minLength: PocketSpacing.m)
            if isExposed {
                PocketStatusBadge(text: "Ağa açık", systemImage: "globe", tone: .warning)
                    .help("Diğer cihazlar bu portlara bağlanabilir (güvenlik duvarı izin veriyorsa).")
            } else {
                PocketStatusBadge(text: "Yalnız bu Mac", systemImage: "lock", tone: .success)
            }
            if busy {
                ProgressView().controlSize(.small).accessibilityLabel("İşlem sürüyor")
            }
            Button { change(.stop) } label: { Label("Durdur", systemImage: "stop.circle") }
                .controlSize(.small)
                .opacity(hovering ? 1 : 0.6)
                .disabled(busy)
                .help(Text("Yalnız \(container.name) konteynerini durdurur; \(engineName) çalışmaya devam eder."))
                .accessibilityLabel(Text("\(container.name) konteynerini durdur"))
        }
        .padding(.vertical, PocketSpacing.s)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .contextMenu {
            Button(String(localized: "Containers.restart.menu", defaultValue: "Yeniden Başlat…")) { change(.restart) }
                .disabled(busy)
            Button("Konteynerler’de Göster", action: showInContainers)
            Button("Portu kopyala") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(sockets.map { String($0.port) }.joined(separator: ", "), forType: .string)
            }
            Divider()
            Button("Konteyneri Durdur…", role: .destructive) { change(.stop) }
                .disabled(busy)
            Button("\(engineName) Motorunu Durdur…", role: .destructive, action: stopEngine)
        }
        .accessibilityElement(children: .combine)
        // The context menu's actions, for VoiceOver and keyboard users.
        .accessibilityAction(named: Text(String(localized: "Containers.restart.menu", defaultValue: "Yeniden Başlat…"))) { change(.restart) }
        .accessibilityAction(named: Text("Konteynerler’de Göster"), showInContainers)
        .accessibilityAction(named: Text("\(engineName) Motorunu Durdur…"), stopEngine)
    }
}
