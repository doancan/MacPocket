import AppKit
import MacPocketCore
import MacPocketUI
import SwiftUI

extension SimulatorDevice.Family {
    var symbol: String {
        switch self {
        case .iPhone: "iphone"
        case .iPad: "ipad"
        case .watch: "applewatch"
        case .tv: "appletv"
        case .vision: "visionpro"
        case .other: "macbook.and.iphone"
        }
    }
}

/// Geliştirici › Simülatörler heading buttons.
struct DeveloperSimulatorsActions: View {
    let model: SimulatorPanelModel
    @Environment(\.openCatalogTarget) private var openCatalogTarget

    var body: some View {
        HStack(spacing: PocketSpacing.s) {
            let unavailable = model.inventory.unavailable.count
            if unavailable > 0 {
                // Disk Temizleyici removes these (ADR 0016); this only takes the person to its row.
                Button { Self.showUnavailableInDiskCleaner(opening: openCatalogTarget) } label: {
                    Label("Kullanılamayanlar (\(unavailable))", systemImage: "arrow.up.forward.app")
                }
                .help("Çalışma zamanı kaldırılmış aygıtlar Disk Temizleyici’de kaldırılır")
            }
            if model.refreshing, !model.isLoading {
                ProgressView().controlSize(.small).accessibilityLabel("Yenileniyor")
            }
            Button { Task { await model.load() } } label: { Label("Yenile", systemImage: "arrow.clockwise") }
                .disabled(model.refreshing)
                .keyboardShortcut("r", modifiers: .command)
        }
    }
}

extension DeveloperSimulatorsActions {
    /// Disk Temizleyici's row for unavailable devices: the one place MacPocket removes them.
    static func showUnavailableInDiskCleaner(opening open: OpenCatalogTargetAction) {
        SystemDataRouting.show(search: SystemDataScanner.unavailableSimulatorsTitle, expanding: .simulators, opening: open)
    }
}

/// Geliştirici › Simülatörler: the standard device set grouped by runtime, with the everyday simctl actions.
struct DeveloperSimulatorsView: View {
    let model: SimulatorPanelModel
    @State private var pendingRemoval: PendingRemoval?
    @State private var openingURL: SimulatorDevice?
    @State private var pushing: SimulatorDevice?
    @State private var locating: SimulatorDevice?

    struct PendingRemoval: Identifiable {
        let device: SimulatorDevice
        let action: SimulatorAction
        var id: String { device.udid + (action == .erase ? "/erase" : "/delete") }
    }

    var body: some View {
        content
            .task { await model.load() }
            .onChange(of: model.recordings.lastEnded) { _, ended in
                if let ended { model.recordingEnded(ended) }
            }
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
            .confirmationDialog(removalTitle, isPresented: Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }),
                                presenting: pendingRemoval) { pending in
                Button(pending.action == .erase ? "Sil ve Sıfırla" : "Sil", role: .destructive) {
                    Task { await model.perform(pending.action, on: pending.device) }
                }
            } message: { pending in
                Text(removalMessage(pending))
            }
            .sheet(item: $openingURL) { device in
                SimulatorOpenURLSheet(device: device, model: model)
            }
            .sheet(item: $pushing) { device in
                SimulatorPushSheet(device: device, model: model)
            }
            .sheet(item: $locating) { device in
                SimulatorLocationSheet(device: device, model: model)
            }
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .idle, .loading:
            HStack(spacing: PocketSpacing.s) {
                ProgressView().controlSize(.small)
                Text("Simülatörler okunuyor…").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .pocketCard(padding: PocketSpacing.m, radius: PocketRadius.medium)
        case .toolMissing:
            PocketEmptyState(title: "Xcode bulunamadı", systemImage: "hammer",
                             detail: "Simülatörler Xcode ile gelir. Xcode’u kur, bir kez aç ve bu sayfayı yenile.")
        case .failed(let message):
            VStack(alignment: .leading, spacing: PocketSpacing.m) {
                PocketMessage(message, tone: .warning)
                Button("Yeniden Dene") { Task { await model.load() } }
            }
        case .loaded where model.inventory.groups.isEmpty:
            PocketEmptyState(title: "Simülatör yok", systemImage: "iphone.slash",
                             detail: "Xcode › Window › Devices and Simulators ile bir simülatör ekleyebilirsin.")
        case .loaded:
            VStack(alignment: .leading, spacing: PocketSpacing.m) {
                // Pinned above the list, so the result of an action on a device far down is still seen.
                if let notice = model.notice {
                    PocketMessage(notice.text, tone: notice.tone)
                        .dismissible { withAnimation(.easeOut(duration: 0.2)) { model.dismissNotice() } }
                        .transition(.opacity)
                }
                list
            }
        }
    }

    static let successNoticeLifetime: Duration = .seconds(6)

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PocketSpacing.l) {
                ForEach(model.inventory.groups) { group in
                    VStack(alignment: .leading, spacing: PocketSpacing.s) {
                        PocketSectionHeader(group.name) {
                            Text(groupSummary(group)).monospacedDigit()
                        }
                        VStack(spacing: 0) {
                            ForEach(Array(group.devices.enumerated()), id: \.element.id) { index, device in
                                if index > 0 { Divider() }
                                SimulatorDeviceRow(device: device, model: model,
                                                   openURL: { openingURL = device }, push: { pushing = device },
                                                   locate: { locating = device },
                                                   remove: { pendingRemoval = PendingRemoval(device: device, action: $0) })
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

    private func groupSummary(_ group: SimulatorRuntimeGroup) -> String {
        let count = String(localized: "\(group.devices.count) aygıt")
        return group.totalBytes > 0 ? "\(count) · \(pocketDiskBytes(group.totalBytes))" : count
    }

    private var removalTitle: String {
        guard let pending = pendingRemoval else { return "" }
        return pending.action == .erase ? String(localized: "“\(pending.device.name)” sıfırlansın mı?")
            : String(localized: "“\(pending.device.name)” silinsin mi?")
    }

    private func removalMessage(_ pending: PendingRemoval) -> String {
        let size = pending.device.dataSizeBytes.map(pocketDiskBytes) ?? String(localized: "bilinmeyen boyutta")
        return pending.action == .erase
            ? String(localized: "Bu cihazdaki uygulama verileri ve girişler geri gelmez (\(size)); aygıt fabrika durumuna döner.")
            : String(localized: "Bu cihazdaki uygulama verileri ve girişler geri gelmez (\(size)); aygıt listeden kalkar.")
    }
}

private struct SimulatorDeviceRow: View {
    let device: SimulatorDevice
    let model: SimulatorPanelModel
    let openURL: () -> Void
    let push: () -> Void
    let locate: () -> Void
    let remove: (SimulatorAction) -> Void
    @Environment(\.openCatalogTarget) private var openCatalogTarget

    private var isBusy: Bool { model.busy.contains(device.udid) }

    var body: some View {
        HStack(alignment: .center, spacing: PocketSpacing.m) {
            Image(systemName: device.family.symbol)
                .font(.title2)
                .foregroundStyle(device.isBooted ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .frame(width: PocketIconSize.compact, height: PocketIconSize.compact)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                HStack(spacing: PocketSpacing.s) {
                    Text(verbatim: device.name).font(.body.weight(.medium)).lineLimit(1)
                    if device.isBooted {
                        PocketStatusBadge(text: "Çalışıyor", systemImage: "play.fill", tone: .success)
                    } else if !device.isAvailable {
                        PocketStatusBadge(text: "Kullanılamaz", systemImage: "exclamationmark.triangle", tone: .warning)
                            .help("Bu aygıtın çalışma zamanı artık yüklü değil; açılamaz.")
                    }
                    if model.cleanStatusBar.contains(device.udid) {
                        PocketStatusBadge(text: "Temiz durum çubuğu", systemImage: "camera", tone: .accent)
                    }
                    if let recording = model.recordings.recording(device.udid) {
                        SimulatorRecordingBadge(started: recording.started)
                    }
                }
                Text(detail).font(.caption).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
            }
            Spacer(minLength: PocketSpacing.m)
            if isBusy {
                ProgressView().controlSize(.small).accessibilityLabel("İşlem sürüyor")
            }
            if device.isAvailable {
                Button {
                    Task { await model.perform(device.isBooted ? .shutdown : .boot, on: device) }
                } label: {
                    Label(device.isBooted ? String(localized: "Action.shutDown", defaultValue: "Kapat") : String(localized: "Başlat"), systemImage: device.isBooted ? "stop.fill" : "play.fill")
                }
                .controlSize(.small)
                .disabled(isBusy)
            }
            moreMenu
        }
        .padding(.vertical, PocketSpacing.s)
        .contentShape(Rectangle())
        .contextMenu { menuItems }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: device.name))
    }

    private var detail: String {
        var parts: [String] = []
        if let lastUsed = device.lastUsed {
            parts.append(String(localized: "Son kullanım \(lastUsed.formatted(.relative(presentation: .named).locale(pocketLocale)))"))
        }
        if let size = device.dataSizeBytes { parts.append(pocketDiskBytes(size)) }
        return parts.isEmpty ? String(localized: "Hiç açılmadı") : parts.joined(separator: " · ")
    }

    private var moreMenu: some View {
        Menu { menuItems } label: { Label("Diğer işlemler", systemImage: "ellipsis") }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .labelStyle(.iconOnly)
            .controlSize(.small)
            .fixedSize()
            .disabled(isBusy)
            .help("Diğer işlemler")
    }

    @ViewBuilder private var menuItems: some View {
        let apps = model.userApps(on: device)
        Section("Açık aygıtta") {
            Button("Bağlantı Aç…", systemImage: "link", action: openURL)
                .disabled(!device.isBooted)
            Button("Push Bildirimi Gönder…", systemImage: "bell.badge", action: push)
                .disabled(!device.isBooted || apps.isEmpty)
            Menu("Uygulama Verisini Aç", systemImage: "folder") {
                ForEach(apps) { app in
                    Button(app.name) { Task { await model.openDataFolder(of: app, on: device) } }
                }
            }
            .disabled(!device.isBooted || apps.isEmpty)
            Menu("Gizlilik İzinlerini Sıfırla", systemImage: "hand.raised") {
                Button("Tüm Uygulamalar") { Task { await model.perform(.resetPrivacy(bundleID: nil), on: device) } }
                if !apps.isEmpty { Divider() }
                ForEach(apps) { app in
                    Button(app.name) { Task { await model.perform(.resetPrivacy(bundleID: app.bundleID), on: device) } }
                }
            }
            .disabled(!device.isBooted)
            if model.cleanStatusBar.contains(device.udid) {
                Button("Durum Çubuğunu Geri Al", systemImage: "camera.badge.ellipsis") {
                    Task { await model.perform(.clearStatusBar, on: device) }
                }
            } else {
                Button("Ekran Görüntüsü için Temiz Durum Çubuğu", systemImage: "camera") {
                    Task { await model.perform(.overrideStatusBar, on: device) }
                }
                .disabled(!device.isBooted)
            }
        }
        Section("Ekran") {
            Button("Ekran Görüntüsü Al", systemImage: "camera.viewfinder") {
                Task { await model.takeScreenshot(of: device) }
            }
            .disabled(!device.isBooted)
            Button("Açık ve Koyu Ekran Görüntüsü Al", systemImage: "circle.lefthalf.filled") {
                Task { await model.takeLightAndDarkScreenshots(of: device) }
            }
            .disabled(!device.isBooted)
            if model.isRecording(device) {
                Button("Kaydı Durdur", systemImage: "stop.circle") { Task { await model.stopRecording(device) } }
            } else {
                Button("Ekran Kaydını Başlat", systemImage: "record.circle") { Task { await model.startRecording(device) } }
                    .disabled(!device.isBooted)
            }
            Menu("Görünüm", systemImage: "circle.lefthalf.filled") {
                Button(String(localized: "Appearance.light", defaultValue: "Açık")) { Task { await model.perform(.appearance(dark: false), on: device) } }
                Button("Koyu") { Task { await model.perform(.appearance(dark: true), on: device) } }
            }
            .disabled(!device.isBooted)
            Button("Konum Ayarla…", systemImage: "location", action: locate)
                .disabled(!device.isBooted)
            Button("Konumu Sıfırla", systemImage: "location.slash") { Task { await model.perform(.clearLocation, on: device) } }
                .disabled(!device.isBooted)
        }
        Section {
            Button("Aygıt Klasörünü Finder’da Göster", systemImage: "folder.badge.gearshape") { model.revealDeviceFolder(device) }
            Button("UDID’yi Kopyala", systemImage: "doc.on.doc") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(device.udid, forType: .string)
            }
        }
        Section {
            Button("Sil ve Sıfırla…", systemImage: "arrow.counterclockwise", role: .destructive) { remove(.erase) }
                .disabled(!device.isShutdown || !device.isAvailable)
            if device.isAvailable {
                Button("Aygıtı Sil…", systemImage: "trash", role: .destructive) { remove(.delete) }
                    .disabled(!device.isShutdown)
            } else {
                Button("Disk Temizleyici’de Kaldır", systemImage: "arrow.up.forward.app") {
                    DeveloperSimulatorsActions.showUnavailableInDiskCleaner(opening: openCatalogTarget)
                }
            }
        } footer: {
            if device.isBooted { Text("Silmek ya da sıfırlamak için önce kapat.") }
        }
    }
}

/// A running screen recording and how long it has run.
private struct SimulatorRecordingBadge: View {
    let started: Date

    var body: some View {
        PocketStatusBadge(Text("Kaydediliyor \(Text(timerInterval: started...Date.distantFuture, countsDown: false))"),
                          systemImage: "record.circle", tone: .critical)
            .monospacedDigit()
    }
}

/// Sets the simulated location of a booted device.
private struct SimulatorLocationSheet: View {
    let device: SimulatorDevice
    let model: SimulatorPanelModel
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @FocusState private var focused: Bool

    private var location: SimulatorLocation? { SimulatorLocation.parse(text) }

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            Text("Konum Ayarla").font(.headline)
            Text("“\(device.name)” uygulamalara bu konumdaymış gibi görünür. Enlem ve boylamı yaz.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            TextField("41.0082, 28.9784", text: $text)
                .textFieldStyle(.roundedBorder)
                .font(.body.monospaced())
                .focused($focused)
                .onSubmit(apply)
                .accessibilityLabel("Enlem ve boylam")
            if !text.isEmpty && location == nil {
                Text("Enlem -90 ile 90, boylam -180 ile 180 arasında iki sayı olmalı.")
                    .font(.caption).foregroundStyle(PocketTone.warning.readableTextColor)
            }
            HStack {
                Spacer()
                Button("Vazgeç") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Ayarla", action: apply).keyboardShortcut(.defaultAction).buttonStyle(.pocketPrimary).disabled(location == nil)
            }
        }
        .padding(PocketSpacing.xl)
        .frame(width: 420)
        .onAppear { focused = true }
    }

    private func apply() {
        guard location != nil else { return }
        dismiss()
        let text = text
        Task { await model.setLocation(text, on: device) }
    }
}

/// Opens a URL (a deep link or a web page) on a booted device.
private struct SimulatorOpenURLSheet: View {
    let device: SimulatorDevice
    let model: SimulatorPanelModel
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @FocusState private var focused: Bool

    private var url: String? { SimulatorInput.url(text) }

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            Text("Bağlantı Aç").font(.headline)
            Text("“\(device.name)” üzerinde bir deep link ya da web adresi açar.").font(.callout).foregroundStyle(.secondary)
            TextField("ornek://urun/42 veya https://…", text: $text)
                .textFieldStyle(.roundedBorder)
                .font(.body.monospaced())
                .focused($focused)
                .onSubmit(open)
                .accessibilityLabel("Bağlantı")
            if !text.isEmpty && url == nil {
                Text("Şemasıyla birlikte tam bir adres yaz (örneğin myapp://…).").font(.caption).foregroundStyle(PocketTone.warning.readableTextColor)
            }
            if !model.recentURLs.isEmpty {
                VStack(alignment: .leading, spacing: PocketSpacing.xs) {
                    HStack {
                        Text("Son kullanılanlar").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                        Spacer()
                        Button("Temizle") { model.forgetRecentURLs() }.buttonStyle(.link).font(.caption)
                    }
                    ForEach(model.recentURLs, id: \.self) { recent in
                        Button { text = recent } label: {
                            Text(verbatim: recent).font(.callout.monospaced()).lineLimit(1).truncationMode(.middle)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                        .help(recent)
                    }
                }
            }
            HStack {
                Spacer()
                Button("Vazgeç") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Aç", action: open).keyboardShortcut(.defaultAction).buttonStyle(.pocketPrimary).disabled(url == nil)
            }
        }
        .padding(PocketSpacing.xl)
        .frame(width: 460)
        .onAppear { focused = true }
    }

    private func open() {
        guard let url else { return }
        dismiss()
        Task { await model.perform(.openURL(url), on: device) }
    }
}

/// Sends a push notification payload to an app on a booted device.
private struct SimulatorPushSheet: View {
    let device: SimulatorDevice
    let model: SimulatorPanelModel
    @Environment(\.dismiss) private var dismiss
    @State private var bundleID: String
    @State private var payload = SimulatorPanelModel.defaultPayload

    init(device: SimulatorDevice, model: SimulatorPanelModel) {
        self.device = device
        self.model = model
        _bundleID = State(initialValue: model.userApps(on: device).first?.bundleID ?? "")
    }

    private var problem: SimulatorInput.PushPayloadProblem? {
        if case .failure(let problem) = SimulatorInput.pushPayload(payload) { return problem }
        return nil
    }

    var body: some View {
        let apps = model.userApps(on: device)
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            Text("Push Bildirimi Gönder").font(.headline)
            Text("“\(device.name)” üzerindeki bir uygulamaya test bildirimi gönderir.").font(.callout).foregroundStyle(.secondary)
            Picker("Uygulama", selection: $bundleID) {
                ForEach(apps) { app in Text(verbatim: "\(app.name) — \(app.bundleID)").tag(app.bundleID) }
            }
            HStack {
                Text("İçerik (JSON)").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                if !model.savedPayloads.isEmpty {
                    Menu("Kayıtlı") {
                        ForEach(model.savedPayloads, id: \.self) { saved in
                            Button(summary(of: saved)) { payload = saved }
                        }
                    }
                    .fixedSize()
                    .controlSize(.small)
                }
                Button("Örneği Yükle") { payload = SimulatorPanelModel.defaultPayload }.controlSize(.small)
            }
            TextEditor(text: $payload)
                .font(.callout.monospaced())
                .frame(height: 170)
                .scrollContentBackground(.hidden)
                .padding(PocketSpacing.xs)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: PocketRadius.small, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: PocketRadius.small, style: .continuous)
                        .strokeBorder(problem == nil ? Color.secondary.opacity(0.3) : PocketTone.warning.color, lineWidth: problem == nil ? 0.5 : 1)
                }
                .accessibilityLabel("Bildirim içeriği")
            if let problem {
                Text(message(for: problem)).font(.caption).foregroundStyle(PocketTone.warning.readableTextColor)
            }
            HStack {
                Spacer()
                Button("Vazgeç") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Gönder", action: send).keyboardShortcut(.defaultAction).buttonStyle(.pocketPrimary)
                    .disabled(problem != nil || !SimulatorInput.isBundleID(bundleID))
            }
        }
        .padding(PocketSpacing.xl)
        .frame(width: 520)
    }

    private func send() {
        let text = payload, bundle = bundleID
        dismiss()
        Task { await model.sendPush(text, bundleID: bundle, to: device) }
    }

    private func summary(of saved: String) -> String {
        let compact = saved.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return compact.count > 60 ? String(compact.prefix(60)) + "…" : compact
    }

    private func message(for problem: SimulatorInput.PushPayloadProblem) -> String {
        switch problem {
        case .notJSON: String(localized: "Geçerli bir JSON değil.")
        case .notAnObject: String(localized: "İçerik bir JSON nesnesi olmalı: { … }")
        case .missingAPS: String(localized: "İçerikte bir “aps” nesnesi olmalı.")
        case .tooLarge(let bytes): String(localized: "İçerik \(bytes) bayt; en fazla \(SimulatorInput.maximumPushPayloadBytes) bayt olabilir.")
        }
    }
}
