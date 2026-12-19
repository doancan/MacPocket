import AppKit
import MacPocketCore
import MacPocketUI
import SwiftUI

/// Geliştirici › Konteynerler heading button.
struct DeveloperContainersActions: View {
    let model: ContainersModel

    var body: some View {
        HStack(spacing: PocketSpacing.s) {
            if model.refreshing, !model.isLoading {
                ProgressView().controlSize(.small).accessibilityLabel("Yenileniyor")
            }
            Button { Task { await model.load() } } label: { Label("Yenile", systemImage: "arrow.clockwise") }
                .disabled(model.refreshing || model.startingEngine != nil)
                .keyboardShortcut("r", modifiers: .command)
        }
    }
}

/// Geliştirici › Konteynerler: the containers of the engine the docker command line tool points at (Docker Desktop,
/// OrbStack, Colima), grouped by compose project, with start, stop, restart and the last log lines. Nothing here
/// removes a container, an image or a volume.
struct DeveloperContainersView: View {
    let model: ContainersModel
    @State private var pending: ContainersModel.PendingChange?
    @State private var showingLogs: DockerContainer?

    static let successNoticeLifetime: Duration = .seconds(6)

    var body: some View {
        content
            .task { await model.load() }
            .onChange(of: model.notice) { _, notice in
                if let notice { AccessibilityNotification.Announcement(notice.text).post() }
            }
            // A success needs no action and goes away on its own; a warning stays until it is closed.
            .task(id: model.notice) {
                guard let notice = model.notice, notice.tone == .success else { return }
                try? await Task.sleep(for: Self.successNoticeLifetime)
                guard !Task.isCancelled, model.notice == notice else { return }
                withAnimation(.easeOut(duration: 0.2)) { model.dismissNotice() }
            }
            .pocketConfirmation(Text(pending.map(confirmationTitle) ?? ""), isPresented: Binding(
                get: { pending != nil }, set: { if !$0 { pending = nil } }), skip: .changeContainers) {
                if let pending {
                    Button(pending.action == .stop ? String(localized: "Durdur") : String(localized: "Containers.restart", defaultValue: "Yeniden Başlat"),
                           role: pending.action == .stop ? .destructive : nil) { run(pending) }
                }
                Button("Vazgeç", role: .cancel) {}
            } message: {
                if let pending { Text(confirmationMessage(pending)) }
            }
            .sheet(item: $showingLogs) { container in
                ContainerLogsSheet(container: container, model: model)
            }
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .idle, .loading:
            PocketProgressRow(message: "Konteynerler okunuyor…")
                .frame(maxWidth: .infinity, alignment: .leading)
                .pocketCard(padding: PocketSpacing.m, radius: PocketRadius.medium)
        case .dockerMissing:
            PocketEmptyState(title: "Docker bulunamadı", systemImage: "shippingbox",
                             detail: "Konteynerler docker komut satırı aracıyla okunur. Docker Desktop, OrbStack ya da Colima kurulunca burada görünürler.") {
                Button("Yeniden Denetle") { Task { await model.load() } }
            }
        case .engineStopped(let host):
            engineStopped(host)
        case .failed(let message):
            VStack(alignment: .leading, spacing: PocketSpacing.m) {
                PocketMessage(message, tone: .warning)
                Button("Yeniden Dene") { Task { await model.load() } }
            }
        case .loaded:
            VStack(alignment: .leading, spacing: PocketSpacing.m) {
                // Pinned above the list, so the result of an action on a container far down is still seen.
                if let notice = model.notice {
                    PocketMessage(notice.text, tone: notice.tone)
                        .dismissible { withAnimation(.easeOut(duration: 0.2)) { model.dismissNotice() } }
                        .transition(.opacity)
                }
                if model.groups.isEmpty {
                    PocketEmptyState(title: "Konteyner yok", systemImage: "shippingbox",
                                     detail: "Motor çalışıyor ama hiç konteyner yok. docker run ya da docker compose up ile başlattıkların burada görünür.") {
                        EmptyView()
                    }
                } else {
                    list
                }
            }
        }
    }

    @ViewBuilder private func engineStopped(_ host: ContainerHost?) -> some View {
        let name = host?.displayName ?? String(localized: "Konteyner motoru")
        VStack(spacing: PocketSpacing.m) {
            PocketEmptyState(title: "\(name) çalışmıyor", systemImage: "shippingbox",
                             detail: host == .colima
                                 ? "Colima komut satırından başlatılır (colima start). Başladığında Yeniden Dene’ye bas."
                                 : "docker komutu çalışan bir konteyner motoruna ulaşamadı. Motor başlayınca konteynerler burada görünür.") {
                if let starting = model.startingEngine {
                    PocketProgressRow(message: String(localized: "\(starting.displayName) başlatılıyor…"))
                } else {
                    HStack {
                        if let engine = model.engineToOpen {
                            Button("Motoru Başlat") { Task { await model.startEngine(engine) } }
                                .buttonStyle(.pocketPrimary)
                                .help(Text("\(engine.displayName) uygulamasını açar ve motorun yanıt vermesini bekler."))
                        }
                        Button("Yeniden Dene") { Task { await model.load() } }
                    }
                    .fixedSize()
                }
            }
            if let notice = model.notice {
                PocketMessage(notice.text, tone: notice.tone).dismissible { model.dismissNotice() }
            }
        }
    }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PocketSpacing.l) {
                ForEach(model.groups) { group in
                    VStack(alignment: .leading, spacing: PocketSpacing.s) {
                        ContainerGroupHeader(group: group, model: model, request: request)
                        VStack(spacing: 0) {
                            ForEach(Array(group.containers.enumerated()), id: \.element.id) { index, container in
                                if index > 0 { Divider() }
                                ContainerRow(container: container, usage: model.usage[container.id], model: model,
                                             request: request, showLogs: { showingLogs = container })
                            }
                        }
                        .padding(.horizontal, PocketSpacing.l)
                        .padding(.vertical, PocketSpacing.xs)
                        .pocketCard(padding: 0)
                    }
                }
            }
            .padding(.bottom, PocketSpacing.l)
        }
        .scrollIndicators(.automatic)
    }

    /// Start runs at once; Stop and Restart end what the containers are doing, so they are confirmed first unless the
    /// person turned that off.
    private func request(_ change: ContainersModel.PendingChange) {
        if change.action == .start || PocketConfirmation.changeContainers.isSkipped {
            run(change)
        } else {
            pending = change
        }
    }

    private func run(_ change: ContainersModel.PendingChange) {
        pending = nil
        Task { await model.perform(change.action, on: change.containers, subject: change.subject, isProject: change.isProject) }
    }

    private func confirmationTitle(_ change: ContainersModel.PendingChange) -> String {
        switch (change.action, change.isProject) {
        case (.restart, false): String(localized: "“\(change.subject)” yeniden başlatılsın mı?")
        case (.restart, true): String(localized: "“\(change.subject)” projesinin konteynerleri yeniden başlatılsın mı?")
        case (_, false): String(localized: "“\(change.subject)” durdurulsun mu?")
        case (_, true): String(localized: "“\(change.subject)” projesinin konteynerleri durdurulsun mu?")
        }
    }

    private func confirmationMessage(_ change: ContainersModel.PendingChange) -> String {
        let names = change.isProject ? change.containers.map(\.name).joined(separator: ", ") + "\n\n" : ""
        return change.action == .restart
            ? names + String(localized: "İçindeki süreçler kapanıp yeniden açılır; açık bağlantılar kopar.")
            : names + String(localized: "İçindeki süreçler kapanır; yazılmamış veriler kaybolabilir. Konteyner silinmez, yeniden başlatabilirsin.")
    }
}

/// A compose project's name with what runs in it, and the actions for all of its containers. The standalone group
/// has no actions of its own: its containers have nothing in common.
private struct ContainerGroupHeader: View {
    let group: ContainerGroup
    let model: ContainersModel
    let request: (ContainersModel.PendingChange) -> Void

    private var isBusy: Bool { group.containers.contains { model.busy.contains($0.id) } }

    var body: some View {
        if let project = group.project {
            PocketSectionHeader(project, icon: "square.stack.3d.up") {
                HStack(spacing: PocketSpacing.s) {
                    Text("\(group.runningCount)/\(group.containers.count) çalışıyor").monospacedDigit()
                    Group {
                        if !group.startable.isEmpty {
                            Button("Tümünü Başlat") { change(.start, group.startable, project) }
                                .accessibilityLabel(Text("\(project) projesinin tüm konteynerlerini başlat"))
                        }
                        if !group.stoppable.isEmpty {
                            Button("Tümünü Durdur") { change(.stop, group.stoppable, project) }
                                .accessibilityLabel(Text("\(project) projesinin tüm konteynerlerini durdur"))
                        }
                        Menu {
                            Button(String(localized: "Containers.restartAll", defaultValue: "Çalışanları Yeniden Başlat…"), systemImage: "arrow.clockwise") {
                                change(.restart, group.stoppable, project)
                            }
                            .disabled(group.stoppable.isEmpty)
                        } label: { Label("Proje işlemleri", systemImage: "ellipsis") }
                            .menuStyle(.button)
                            .menuIndicator(.hidden)
                            .labelStyle(.iconOnly)
                            .fixedSize()
                            .help("Proje işlemleri")
                            .accessibilityLabel(Text("\(project) projesi için diğer işlemler"))
                    }
                    .controlSize(.small)
                    .foregroundStyle(.primary)
                    .disabled(isBusy)
                }
            }
        } else {
            PocketSectionHeader("Tek Başına Konteynerler", icon: "shippingbox") {
                Text("\(group.runningCount)/\(group.containers.count) çalışıyor").monospacedDigit()
            }
        }
    }

    private func change(_ action: ContainerAction, _ containers: [DockerContainer], _ project: String) {
        request(.init(action: action, containers: containers, subject: project, isProject: true))
    }
}

private struct ContainerRow: View {
    let container: DockerContainer
    let usage: ContainerUsage?
    let model: ContainersModel
    let request: (ContainersModel.PendingChange) -> Void
    let showLogs: () -> Void

    private var isBusy: Bool { model.busy.contains(container.id) }
    private var isUp: Bool { container.state == .running || container.state == .restarting }

    var body: some View {
        HStack(alignment: .center, spacing: PocketSpacing.m) {
            Image(systemName: isUp ? "shippingbox.fill" : "shippingbox")
                .font(.title2)
                .foregroundStyle(isUp ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .frame(width: PocketIconSize.compact, height: PocketIconSize.compact)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                HStack(spacing: PocketSpacing.s) {
                    Text(verbatim: container.name).font(.body.weight(.medium)).lineLimit(1).truncationMode(.middle)
                    ContainerStateBadge(container: container)
                }
                Text(verbatim: detail).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    .lineLimit(1).truncationMode(.middle)
                    .help(Text(verbatim: detail))
            }
            Spacer(minLength: PocketSpacing.m)
            if isBusy {
                ProgressView().controlSize(.small).accessibilityLabel("İşlem sürüyor")
            }
            if container.canStop {
                Button { change(.stop) } label: { Label("Durdur", systemImage: "stop.fill") }
                    .controlSize(.small)
                    .disabled(isBusy)
                    .accessibilityLabel(Text("\(container.name) durdur"))
            } else if container.canStart {
                Button { change(.start) } label: { Label("Başlat", systemImage: "play.fill") }
                    .controlSize(.small)
                    .disabled(isBusy)
                    .accessibilityLabel(Text("\(container.name) başlat"))
            }
            Menu { menuItems } label: { Label("Diğer işlemler", systemImage: "ellipsis") }
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .labelStyle(.iconOnly)
                .controlSize(.small)
                .fixedSize()
                .help("Diğer işlemler")
                .accessibilityLabel(Text("\(container.name) için diğer işlemler"))
        }
        .padding(.vertical, PocketSpacing.s)
        .contentShape(Rectangle())
        .contextMenu { menuItems }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: container.name))
    }

    /// Image, published ports, CPU and memory; the parts that are unknown are left out.
    private var detail: String {
        var parts = [container.image]
        let ports = container.ports.map { port in
            let mapping = port.hostPort == port.containerPort ? "\(port.hostPort)" : "\(port.hostPort)→\(port.containerPort)"
            return port.transport == .tcp ? mapping : mapping + "/" + port.transport.rawValue
        }
        if !ports.isEmpty { parts.append(ports.joined(separator: ", ")) }
        if container.canStop, let usage {
            parts.append(String(localized: "CPU \(pocketPercent(usage.cpuPercent, decimals: true))"))
            parts.append(pocketBytes(usage.memoryBytes))
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private var menuItems: some View {
        if container.canStop {
            Button(String(localized: "Containers.restart.menu", defaultValue: "Yeniden Başlat…"), systemImage: "arrow.clockwise") { change(.restart) }
                .disabled(isBusy)
        }
        Button("Son Günlükler…", systemImage: "text.alignleft", action: showLogs)
        let webPorts = container.ports.filter { $0.transport == .tcp }
        if container.state == .running, !webPorts.isEmpty {
            Section {
                ForEach(webPorts, id: \.self) { port in
                    Button("localhost:\(String(port.hostPort)) Tarayıcıda Aç", systemImage: "safari") {
                        if let url = URL(string: "http://localhost:\(port.hostPort)") { NSWorkspace.shared.open(url) }
                    }
                }
            }
        }
        Section {
            Button("Adı Kopyala", systemImage: "doc.on.doc") { copy(container.name) }
            Button("Kimliği Kopyala", systemImage: "number") { copy(container.id) }
        }
    }

    private func change(_ action: ContainerAction) {
        request(.init(action: action, containers: [container], subject: container.name, isProject: false))
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

/// The container's state in words; the colour is on the symbol only. Docker's own status sentence is the tooltip.
private struct ContainerStateBadge: View {
    let container: DockerContainer

    var body: some View {
        badge.help(Text(verbatim: container.status))
    }

    @ViewBuilder private var badge: some View {
        switch container.state {
        case .running where container.isUnhealthy:
            PocketStatusBadge(text: "Sağlıksız", systemImage: "exclamationmark.triangle", tone: .warning)
        case .running: PocketStatusBadge(text: "Çalışıyor", systemImage: "play.fill", tone: .success)
        case .paused: PocketStatusBadge(text: "Duraklatıldı", systemImage: "pause.fill", tone: .neutral)
        case .restarting: PocketStatusBadge(text: "Yeniden başlıyor", systemImage: "arrow.clockwise", tone: .warning)
        case .created: PocketStatusBadge(text: "Oluşturuldu", systemImage: "circle.dashed", tone: .neutral)
        case .exited: PocketStatusBadge(text: "Durdu", systemImage: "stop.fill", tone: .neutral)
        case .dead: PocketStatusBadge(text: "Bozuk", systemImage: "xmark.octagon", tone: .critical)
        case .removing: PocketStatusBadge(text: "Siliniyor", systemImage: "trash", tone: .neutral)
        case .other(let text): PocketStatusBadge(text: text, systemImage: "questionmark.circle", tone: .neutral)
        }
    }
}

/// The last lines a container wrote, read-only, read again on demand.
private struct ContainerLogsSheet: View {
    let container: DockerContainer
    let model: ContainersModel
    @Environment(\.dismiss) private var dismiss
    @State private var lines: [ContainerLogLine] = []
    @State private var loading = true
    @State private var error: String?
    @State private var reloads = 0

    var body: some View {
        ContainerLogsContent(container: container, lines: lines, loading: loading, error: error,
                             reload: { reloads += 1 }, close: { dismiss() })
            .task(id: reloads) { await read() }
    }

    private func read() async {
        loading = true
        defer { loading = false }
        do {
            lines = try await model.logs(of: container)
            error = nil
        } catch .cancelled {
            return
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// What the log sheet shows for one state of the read.
struct ContainerLogsContent: View {
    let container: DockerContainer
    let lines: [ContainerLogLine]
    let loading: Bool
    let error: String?
    let reload: () -> Void
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                    Text("Son Günlükler").font(.headline)
                    Text("“\(container.name)” konteynerinin son \(ContainerParsers.logTail) satırı.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button(action: reload) { Label("Yenile", systemImage: "arrow.clockwise") }
                    .disabled(loading)
                Button(action: copyAll) { Label("Tümünü Kopyala", systemImage: "doc.on.doc") }
                    .disabled(lines.isEmpty)
            }
            logView
            HStack {
                Spacer()
                Button("Kapat", action: close).keyboardShortcut(.cancelAction)
            }
        }
        .padding(PocketSpacing.xl)
        .frame(minWidth: 640, idealWidth: 760, minHeight: 420, idealHeight: 520)
    }

    @ViewBuilder private var logView: some View {
        if let error {
            PocketMessage(error, tone: .warning)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        } else if lines.isEmpty {
            Group {
                if loading {
                    PocketProgressRow(message: "Günlükler okunuyor…")
                } else {
                    ContentUnavailableView("Günlük yok", systemImage: "text.alignleft",
                                           description: Text("Bu konteyner henüz bir şey yazmadı."))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(lines) { line in
                        HStack(alignment: .firstTextBaseline, spacing: PocketSpacing.s) {
                            Text(verbatim: line.date.map(Self.time) ?? "")
                                .foregroundStyle(.secondary)
                                .frame(minWidth: 64, alignment: .leading)
                            Text(verbatim: line.text).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .font(.callout.monospaced())
                .textSelection(.enabled)
                .padding(PocketSpacing.m)
            }
            .defaultScrollAnchor(.bottom)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: PocketRadius.medium))
            .overlay { RoundedRectangle(cornerRadius: PocketRadius.medium).strokeBorder(.separator) }
            .opacity(loading ? 0.6 : 1)
            .accessibilityLabel(Text("Günlük satırları"))
        }
    }

    private func copyAll() {
        let text = lines.map { line in line.date.map { Self.time($0) + "  " + line.text } ?? line.text }.joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// The line's local time, 24-hour with seconds, whatever the system clock setting is.
    static func time(_ date: Date) -> String {
        date.formatted(.verbatim("\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\(second: .twoDigits)",
                                 locale: Locale(identifier: "en_US_POSIX"), timeZone: .current, calendar: .current))
    }
}
