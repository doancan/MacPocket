import AppKit
import MacPocketCore
import SwiftUI

@MainActor
final class PortManagerModel: ObservableObject {
    @Published private(set) var servers: [LocalServer] = []
    /// This Mac's address on its main network, for the address other devices open.
    @Published private(set) var lanAddress: String?
    /// `ps` could not be run, so no server kind is shown.
    @Published private(set) var kindsUnknown = false
    @Published private(set) var loading = false
    @Published private(set) var error: String?
    @Published private(set) var updatedAt: Date?
    static let refreshInterval: Duration = .seconds(5)
    private let scan: @Sendable (Bool) async throws -> LocalServerScan

    init(scan: @escaping @Sendable (Bool) async throws -> LocalServerScan = { try await LocalServers.scan(includeUDP: $0) }) {
        self.scan = scan
    }
    @Published var includeUDP = UserDefaults.standard.bool(forKey: "MacPocket.ports.includeUDP") {
        didSet {
            UserDefaults.standard.set(includeUDP, forKey: "MacPocket.ports.includeUDP")
            Task { await load() }
        }
    }

    func load() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            let result = try await scan(includeUDP)
            servers = result.servers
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
    var model: PocketModel
    @StateObject private var ports = PortManagerModel()
    @State private var search = ""
    @State private var exposedOnly = false
    @State private var autoRefresh = true
    @State private var windowVisible = false
    @State private var pending: LocalServer?
    /// What stopping a container engine ends, read before the confirmation opens.
    @State private var pendingConsequence: String?
    /// The lookup behind the latest Stop click; a newer click replaces it.
    @State private var stopRequest: Task<Void, Never>?
    @State private var sharing: SharedAddress?
    @FocusState private var searchFocused: Bool

    private var visible: [LocalServer] {
        ports.servers.filter { server in
            let owner = server.owner
            let words = [owner.command, String(owner.pid), owner.ports.map(String.init).joined(separator: " "),
                         owner.sockets.compactMap(\.serviceName).joined(separator: " "), server.kind?.displayName ?? "",
                         server.workingDirectory.map { ($0 as NSString).lastPathComponent } ?? ""]
            return (!exposedOnly || owner.isExposed) && (search.isEmpty || words.joined(separator: " ").localizedCaseInsensitiveContains(search))
        }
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
            if let status = model.signalStatus { PocketMessage(status, tone: .neutral) }
            controls
            list
        }
        .pocketPage()
        .background { MainWindowVisibility(changed: { windowVisible = $0 }) }
        .task(id: PortFollowing(visible: windowVisible, autoRefresh: autoRefresh)) {
            await ports.follow(visible: windowVisible, autoRefresh: autoRefresh)
        }
        .sheet(item: $sharing) { SharedAddressSheet(address: $0) }
        .confirmationDialog(pending.map { String(localized: "\($0.owner.command) durdurulsun mu?") } ?? "", isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } })) {
            if let server = pending {
                Button(String(localized: "PortManager.stop.confirm", defaultValue: "Sonlandır")) { stop(server, force: false) }
                Button("Zorla sonlandır", role: .destructive) { stop(server, force: true) }
            }
        } message: {
            if let server = pending {
                let owner = server.owner
                let consequence = pendingConsequence ?? server.kind?.stopConsequence ?? String(localized: "Kaydedilmemiş veriler kaybolabilir.")
                let subject = server.stopSubject.map { "\($0) · " } ?? ""
                Text("\(subject)PID \(owner.pid) · port \(owner.ports.map(String.init).joined(separator: ", ")). \(consequence) Sistem için kritik süreçler sonlandırılmaz.")
            }
        }
    }

    private var controls: some View {
        HStack(spacing: PocketSpacing.m) {
            PocketSearchField("Süreç, port veya servis ara…", text: $search, focus: $searchFocused).frame(maxWidth: 280)
            Toggle("Yalnız ağa açık olanlar", isOn: $exposedOnly).toggleStyle(.checkbox)
            Toggle("UDP’yi de göster", isOn: $ports.includeUDP).toggleStyle(.checkbox)
            Toggle("Otomatik yenile", isOn: $autoRefresh).toggleStyle(.checkbox)
            Spacer(minLength: PocketSpacing.s)
            if let updatedAt = ports.updatedAt {
                Text(updatedAt.formatted(date: .omitted, time: .standard)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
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
                    ForEach(Array(visible.enumerated()), id: \.element.id) { index, server in
                        if index > 0 { Divider() }
                        PortOwnerRow(server: server, lanAddress: ports.lanAddress, stop: { requestStop(server) },
                                     share: { sharing = $0 })
                    }
                }
                .padding(.horizontal, PocketSpacing.l)
                .padding(.vertical, PocketSpacing.s)
            }
            .pocketCard(padding: 0)
            Text("\(visible.filter(\.owner.isExposed).count) süreç ağdan gelen bağlantılara açık; diğerleri yalnız bu Mac’ten erişilebilir.")
                .font(.subheadline).foregroundStyle(.secondary)
        }
    }

    /// Opens the confirmation. A container engine's own list of running containers is read first (a few seconds at
    /// most) so the dialog can say what stops with it.
    private func requestStop(_ server: LocalServer) {
        stopRequest?.cancel()
        guard let host = server.containerHost else {
            pendingConsequence = nil
            pending = server
            return
        }
        stopRequest = Task {
            let containers = await LocalServerStopNotice.runningContainers()
            guard !Task.isCancelled else { return }
            pendingConsequence = LocalServerStopNotice.consequence(of: host, containers: containers)
            pending = server
        }
    }

    private func stop(_ server: LocalServer, force: Bool) {
        pending = nil
        let owner = server.owner
        Task {
            await model.refresh(includeProcesses: true)
            guard let entry = model.processes.first(where: { $0.pid == owner.pid }) else {
                model.signalStatus = String(localized: "PID \(owner.pid) artık çalışmıyor veya başka bir kullanıcıya ait.")
                await ports.load()
                return
            }
            // The PID must still name the process that was listed: a PID can be reused after a process exits.
            guard server.stamp != nil else {
                model.signalStatus = String(localized: "PID \(owner.pid) sürecinin kimliği okunamadı; durdurulmadı.")
                return
            }
            guard LocalServers.isSameProcess(listed: server.stamp, startSeconds: entry.identity.startSeconds,
                                             startMicroseconds: entry.identity.startMicroseconds) else {
                model.signalStatus = String(localized: "PID \(owner.pid) artık başka bir süreç; durdurulmadı. Liste yenilendi.")
                await ports.load()
                return
            }
            await model.terminate(entry, force: force)
            try? await Task.sleep(for: .milliseconds(800))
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
                    Text("PID \(owner.pid)").font(.caption).foregroundStyle(.secondary).monospacedDigit()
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
