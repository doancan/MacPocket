import AppKit
import MacPocketCore
import ServiceManagement
import SwiftUI

@MainActor
final class StartupItemsModel: ObservableObject {
    typealias Loader = @Sendable () async -> StartupItems.Snapshot

    @Published private(set) var snapshot: StartupItems.Snapshot?
    @Published private(set) var loading = false
    private let loader: Loader

    init(snapshot: StartupItems.Snapshot? = nil, loader: @escaping Loader = { await StartupItems.load() }) {
        self.snapshot = snapshot
        self.loader = loader
    }

    func load() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        snapshot = await loader()
    }
}

/// Tools → Başlangıç Öğeleri: every launchd job that starts by itself, grouped by who may change it.
struct StartupItemsView: View {
    @StateObject private var model: StartupItemsModel
    @State private var search = ""
    @State private var showsReadOnly = false
    @FocusState private var searchFocused: Bool

    init(model: @autoclosure @escaping () -> StartupItemsModel = StartupItemsModel()) {
        _model = StateObject(wrappedValue: model())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.l) {
            PocketPageHeading(title: "Başlangıç Öğeleri",
                              subtitle: "Oturum açıldığında ya da Mac başladığında kendiliğinden çalışan öğeleri gör; kime ait olduklarını ve açık mı kapalı mı olduklarını öğren.",
                              icon: "power") {
                HStack(spacing: PocketSpacing.s) {
                    Button { SMAppService.openSystemSettingsLoginItems() } label: {
                        Label("Giriş Öğeleri Ayarları", systemImage: "gearshape")
                    }
                    Button { Task { await model.load() } } label: { Label("Yenile", systemImage: "arrow.clockwise") }
                        .disabled(model.loading)
                }
            }
            if model.loading, model.snapshot != nil { PocketProgressRow(message: "Başlangıç öğeleri yenileniyor…") }
            if let snapshot = model.snapshot {
                if !snapshot.stateKnown {
                    PocketMessage("Açık/kapalı durumu macOS’tan okunamadı; yalnız dosyaların kendi bilgisi gösteriliyor.", tone: .warning)
                }
                content(snapshot.items, unreadable: snapshot.unreadable)
            } else {
                PocketProgressRow(message: "Okunuyor…")
            }
        }
        .pocketPage()
        .task { await model.load() }
        .onReceive(NotificationCenter.default.publisher(for: .pocketFind)) { _ in searchFocused = true }
    }

    private func content(_ all: [StartupItem], unreadable: [UnreadableStartupFile]) -> some View {
        let query = search.trimmingCharacters(in: .whitespaces)
        let items = query.isEmpty ? all : all.filter {
            $0.label.localizedCaseInsensitiveContains(query) || $0.displayName.localizedCaseInsensitiveContains(query)
        }
        return VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSearchField("Başlangıç öğesi ara", text: $search, focus: $searchFocused).frame(maxWidth: 320)
            ScrollView {
                VStack(alignment: .leading, spacing: PocketSpacing.l) {
                    ForEach(StartupClass.allCases) { kind in
                        let group = items.filter { $0.kind == kind }
                        if !group.isEmpty { section(kind, group) }
                    }
                    if !unreadable.isEmpty, query.isEmpty { UnreadableStartupFilesSection(files: unreadable) }
                    if items.isEmpty {
                        ContentUnavailableView("Öğe bulunamadı", systemImage: "power",
                                               description: Text("Bu aramayla eşleşen başlangıç öğesi yok."))
                            .frame(maxWidth: .infinity, minHeight: 200)
                    }
                    Label("Öğeleri açıp kapatmak için Giriş Öğeleri ayarlarını kullan; bu sayfa yalnız gösterir.", systemImage: "info.circle")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                .padding(.bottom, PocketSpacing.l)
            }
        }
    }

    @ViewBuilder
    private func section(_ kind: StartupClass, _ items: [StartupItem]) -> some View {
        let collapsed = kind == .readOnly && !showsReadOnly && search.isEmpty
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                    Text(kind.title).font(.headline)
                    Text(kind.detail).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: PocketSpacing.m)
                Text("\(items.count) öğe").font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                if kind == .readOnly, search.isEmpty {
                    Button(showsReadOnly ? "Gizle" : "Göster") { showsReadOnly.toggle() }.controlSize(.small)
                }
            }
            if !collapsed {
                VStack(spacing: 0) {
                    ForEach(items) { item in
                        StartupItemRow(item: item)
                        if item.id != items.last?.id { Divider() }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }
}

private struct StartupItemRow: View {
    let item: StartupItem

    /// The owner's label once the app's name is the title; otherwise the script or program launchd runs.
    private var detail: String {
        if item.owner != nil { return item.label }
        return item.script ?? item.program ?? item.plistURL.lastPathComponent
    }

    var body: some View {
        HStack(spacing: PocketSpacing.s) {
            StartupItemIcon(owner: item.owner, isScript: item.script != nil)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.displayName).lineLimit(1).truncationMode(.middle)
                Text(detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: PocketSpacing.s)
            if item.runsAtLoad { PocketStatusBadge(text: "Açılışta", systemImage: "play.fill", tone: .neutral) }
            if item.keepsAlive { PocketStatusBadge(text: "Sürekli çalışır", systemImage: "arrow.triangle.2.circlepath", tone: .neutral) }
            StartupStateBadge(state: item.state)
            Button { NSWorkspace.shared.activateFileViewerSelecting([item.plistURL]) } label: { Image(systemName: "magnifyingglass") }
                .buttonStyle(.borderless)
                .help("Finder’da göster")
                .accessibilityLabel(Text("\(item.displayName) Finder’da göster"))
        }
        .padding(.vertical, PocketSpacing.xs)
        .help(item.plistURL.path)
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
        }
    }
}

/// Plists macOS skips: broken, empty, without a label or readable only by an administrator. An uninstalled app
/// often leaves them behind.
private struct UnreadableStartupFilesSection: View {
    let files: [UnreadableStartupFile]

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                    Text("Okunamayan dosyalar").font(.headline)
                    Text("Başlangıç klasörlerinde olan ama macOS’un çalıştırmadığı dosyalar.").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: PocketSpacing.m)
                Text("\(files.count) dosya").font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
            }
            VStack(spacing: 0) {
                ForEach(files) { file in
                    HStack(spacing: PocketSpacing.s) {
                        Image(systemName: "doc.badge.ellipsis").font(.system(size: 15)).foregroundStyle(.secondary)
                            .frame(width: 24, height: 24).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(file.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                            Text(file.problem.localizedDescription).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                        }
                        Spacer(minLength: PocketSpacing.s)
                        Button { NSWorkspace.shared.activateFileViewerSelecting([file.url]) } label: { Image(systemName: "magnifyingglass") }
                            .buttonStyle(.borderless)
                            .help("Finder’da göster")
                            .accessibilityLabel(Text("\(file.url.lastPathComponent) Finder’da göster"))
                    }
                    .padding(.vertical, PocketSpacing.xs)
                    .help(file.url.path)
                    if file.id != files.last?.id { Divider() }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }
}
