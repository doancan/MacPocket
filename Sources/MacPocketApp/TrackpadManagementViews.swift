import AppKit
import MacPocketCore
import MacPocketUI
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Pause

/// Shown while every gesture is paused: what is paused, until when, and the way back. Hidden while the main switch
/// is off: nothing runs then anyway, and "Sürdür" would not bring anything back.
struct TrackpadPauseBanner: View {
    @ObservedObject var service: TrackpadGestureService

    var body: some View {
        if let pause = service.pause, service.settings.enabled {
            HStack(alignment: .center, spacing: PocketSpacing.m) {
                Image(systemName: "pause.circle.fill").font(.title3).foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                    Text("Trackpad hareketleri duraklatıldı").font(.headline)
                    detail(pause).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: PocketSpacing.s)
                Button("Sürdür") { service.resume() }
                    .accessibilityIdentifier("trackpad.resume")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .pocketCard()
            .accessibilityElement(children: .contain)
        }
    }

    /// The remaining minutes change once a minute; the end time is fixed, so nothing redraws every second. The
    /// schedule's first date is the start of the current minute, already past, so the count reads the clock itself.
    @ViewBuilder private func detail(_ pause: TrackpadGesturePause) -> some View {
        if let end = pause.end {
            TimelineView(.everyMinute) { context in
                let remaining = TrackpadGesturePause.remainingText(until: end, now: max(context.date, .now))
                Text("Kalan süre: \(remaining) · Bitiş: \(end.formatted(date: .omitted, time: .shortened))")
            }
        } else {
            Text("Sen sürdürene dek hiçbir hareket çalışmaz.")
        }
    }
}

// MARK: - General

/// Options that concern every gesture, and the tool as a whole: haptics, pausing, the recommended set, reset,
/// import and export. Lives outside the part the main switch dims: the recommended set turns the switch on, and
/// a reset or an import does not need it.
struct TrackpadGeneralCard: View {
    @ObservedObject var service: TrackpadGestureService
    @Environment(\.undoManager) private var undoManager
    @State private var confirmingReset = false
    @State private var importError: TrackpadGestureImportError?
    @State private var exportError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("Genel", icon: "slider.horizontal.3")
            Toggle(isOn: $service.settings.hapticFeedback) {
                VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                    Text("Dokunsal geri bildirim").foregroundStyle(service.settings.enabled ? .primary : .secondary)
                    Text("Döndürme, kıstırma ve kaydırma eylemini çalıştırınca trackpad hafifçe tıklar.")
                        .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .pocketSwitchRow()
            .disabled(!service.settings.enabled)
            .accessibilityLabel(Text("Dokunsal geri bildirim"))
            .accessibilityHint(Text("Döndürme, kıstırma ve kaydırma eylemini çalıştırınca trackpad hafifçe tıklar."))
            Divider()
            ViewThatFits(in: .horizontal) {
                HStack(spacing: PocketSpacing.s) {
                    pauseMenu
                    recommendedButton
                    Spacer(minLength: PocketSpacing.s)
                    moreMenu
                }
                VStack(alignment: .leading, spacing: PocketSpacing.s) {
                    HStack(spacing: PocketSpacing.s) { pauseMenu; recommendedButton }
                    moreMenu
                }
            }
            Text("Önerilen ayarlar: üç parmakla dokunma orta tıklar, döndürme sekme değiştirir, parmakları birleştirmek sekmeyi kapatır, ayırmak kapatılanı geri açar ya da yeni sekme açar, dört parmak kenar çubuklarını açar.")
                .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
        .alert(Text("Trackpad ayarları varsayılanlara dönsün mü?"), isPresented: $confirmingReset) {
            Button("Varsayılanlara Dön", role: .destructive) { reset() }
            Button("Vazgeç", role: .cancel) {}
        } message: {
            // The defaults have the main switch off, so a reset turns gestures off too; said only when they are on.
            if service.settings.enabled {
                Text("Tüm hareket atamaları, uygulama profilleri ve kapalı uygulamalar silinir; Trackpad hareketleri de kapanır. Düzen › Geri Al ile geri alabilirsin.")
            } else {
                Text("Tüm hareket atamaları, uygulama profilleri ve kapalı uygulamalar silinir. Düzen › Geri Al ile geri alabilirsin.")
            }
        }
        .alert(Text("Ayarlar içe aktarılamadı"), isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
            Button("Tamam") {}.keyboardShortcut(.defaultAction)
        } message: {
            Text(verbatim: importError?.localizedMessage ?? "")
        }
        .alert(Text("Ayarlar dışa aktarılamadı"), isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
            Button("Tamam") {}.keyboardShortcut(.defaultAction)
        } message: {
            Text(verbatim: exportError ?? "")
        }
    }

    private var pauseMenu: some View {
        Menu {
            ForEach(TrackpadGesturePauseDuration.allCases) { duration in
                Button(duration.localizedTitle) { service.pause(for: duration) }
            }
        } label: {
            Label("Duraklat", systemImage: "pause")
        }
        .fixedSize()
        .disabled(!service.settings.enabled || service.pause != nil)
        .help(Text("Tüm trackpad hareketlerini bir süre kapatır."))
        .accessibilityIdentifier("trackpad.pause")
    }

    private var recommendedButton: some View {
        Button("Önerilen Ayarlar") {
            var settings = service.settings
            settings.applyRecommended(systemSpacesSwipe: service.systemSpacesSwipeIsOn)
            let changed = SettingsUndo.trackpad.replace(service, with: settings, actionName: String(localized: "Önerilen Ayarlar"), undoManager: undoManager)
            showUndoable(String(localized: "Önerilen ayarlar uygulandı."), symbol: "checkmark.circle", actionName: String(localized: "Önerilen Ayarlar"),
                         changed: changed, over: NSApp.keyWindow)
        }
        .fixedSize()
        .accessibilityIdentifier("trackpad.recommended")
    }

    private var moreMenu: some View {
        Menu {
            Button("Dışa Aktar…") { exportSettings() }
            Button("İçe Aktar…") { importSettings() }
            Divider()
            Button("Varsayılanlara Dön…", role: .destructive) { confirmingReset = true }
        } label: {
            Label("Diğer", systemImage: "ellipsis.circle")
        }
        .fixedSize()
        .accessibilityIdentifier("trackpad.manage")
    }

    /// Over the settings window, with an Undo that takes back only this step; none when the step changed nothing
    /// and added no step. After any other change the history has ended or holds something else, and the button
    /// does nothing.
    private func showUndoable(_ text: String, symbol: String, actionName: String, changed: Bool, over window: NSWindow?) {
        guard changed else {
            PocketToast.show(text, symbol: symbol, over: window)
            return
        }
        let undoManager = undoManager
        let undo = PocketToast.Action(title: String(localized: "Toast.undo", defaultValue: "Geri Al")) {
            guard let undoManager, undoManager.canUndo, undoManager.undoActionName == actionName else { return }
            undoManager.undo()
        }
        PocketToast.show(text, symbol: symbol, over: window, action: undo)
    }

    private func reset() {
        SettingsUndo.trackpad.replace(service, with: TrackpadGestureSettings(), actionName: String(localized: "Varsayılanlara Dön"), undoManager: undoManager)
    }

    private func exportSettings() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = String(localized: "MacPocket Trackpad Ayarları") + "." + TrackpadGestureSettingsDocument.fileExtension
        let window = NSApp.keyWindow
        Task {
            guard await panel.present(attachedTo: window) == .OK, let url = panel.url else { return }
            do {
                try TrackpadGestureSettingsDocument.encode(service.settings).write(to: url, options: .atomic)
            } catch {
                exportError = error.localizedDescription
            }
        }
    }

    private func importSettings() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        let window = NSApp.keyWindow
        Task {
            guard await panel.present(attachedTo: window) == .OK, let url = panel.url else { return }
            importFile(at: url, window: window)
        }
    }

    /// `window` is the one the panel was attached to: once the sheet closes, the key window may still be the panel.
    private func importFile(at url: URL, window: NSWindow?) {
        do {
            let settings = try TrackpadSettingsFile.read(url)
            let changed = SettingsUndo.trackpad.replace(service, with: settings, actionName: String(localized: "İçe Aktar"), undoManager: undoManager)
            showUndoable(String(localized: "Trackpad ayarları içe aktarıldı."), symbol: "square.and.arrow.down", actionName: String(localized: "İçe Aktar"),
                         changed: changed, over: window)
        } catch {
            importError = error
        }
    }
}

/// Reads an exported file without loading more than the limit allows.
enum TrackpadSettingsFile {
    static func read(_ url: URL) throws(TrackpadGestureImportError) -> TrackpadGestureSettings {
        let data: Data
        do {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            // One byte past the limit is enough to know the file is too large.
            data = try handle.read(upToCount: TrackpadGestureSettingsDocument.maximumBytes + 1) ?? Data()
        } catch {
            throw .unreadable
        }
        return try TrackpadGestureSettingsDocument.decode(data)
    }
}

// MARK: - Apps

/// Every app MacPocket treats differently, in one list: apps with their own assignments and apps where gestures
/// are switched off. "Tüm uygulamalar" edits the global assignments. An app's switch is its place on the excluded
/// list; switching it off keeps its profile, so switching it back on brings the same assignments back.
struct TrackpadProfilesCard: View {
    @ObservedObject var service: TrackpadGestureService
    @Binding var application: String?
    @Environment(\.undoManager) private var undoManager
    @State private var removing: String?
    @State private var copyTarget: String?
    @State private var query = ""
    @State private var filter = TrackpadAppFilter.all

    /// Below this many apps the list fits at a glance, so search and filter would only add weight.
    private static let toolsThreshold = 4

    var body: some View {
        let listed = service.settings.listedApplications
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            PocketSectionHeader("Uygulamalar", icon: "app.badge")
            if listed.isEmpty {
                Text("Bir uygulamada hareketlerin başka bir şey yapmasını istersen ona bir profil ekle; hiç dokunulmamasını istersen kapalı olarak ekle.")
                    .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                if listed.count >= Self.toolsThreshold { searchAndFilter }
                list(listed)
            }
            buttons
            if let application {
                if !service.settings.gesturesEnabled(in: application) {
                    Label { Text("Bu uygulamada hareketler kapalı; kayıtlı atamalar saklanır ama uygulanmaz.") } icon: {
                        Image(systemName: "info.circle").foregroundStyle(.secondary)
                    }
                    .font(.subheadline).fixedSize(horizontal: false, vertical: true)
                }
                Text("Değiştirmediğin hareketler genel atamayı kullanır. Hassasiyet, parmak sayısı ve hareket türü tüm uygulamalarda aynıdır.")
                    .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
        .alert(Text(verbatim: removalTitle), isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Profili Kaldır", role: .destructive) { if let removing { remove(removing) } }
            Button("Vazgeç", role: .cancel) {}
        } message: {
            Text("Bu uygulamaya özel atamalar silinir; uygulama genel atamaları kullanır. Atamaları saklayıp yalnızca durdurmak için uygulamanın anahtarını kapat.")
        }
        .alert(Text(verbatim: replaceTitle), isPresented: Binding(get: { copyTarget != nil }, set: { if !$0 { copyTarget = nil } })) {
            Button("Değiştir", role: .destructive) { if let copyTarget { copy(to: copyTarget, window: NSApp.keyWindow) } }
            Button("Vazgeç", role: .cancel) {}
        } message: {
            Text("O uygulamanın kendi atamaları, kopyalanan profille değiştirilir.")
        }
    }

    private var searchAndFilter: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: PocketSpacing.m) {
                PocketSearchField("Uygulama ara", text: $query).frame(maxWidth: 260)
                filterPicker
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: PocketSpacing.s) {
                PocketSearchField("Uygulama ara", text: $query)
                filterPicker
            }
        }
    }

    private var filterPicker: some View {
        Picker("Göster", selection: $filter) {
            ForEach(TrackpadAppFilter.allCases) { Text($0.localizedTitle).tag($0) }
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
        .accessibilityLabel(Text("Uygulama filtresi"))
    }

    /// Searching and filtering apply only once the tools show; "Tüm uygulamalar" stays while nothing narrows the list.
    @ViewBuilder private func list(_ listed: [String]) -> some View {
        let narrowed = listed.count >= Self.toolsThreshold && (filter != .all || !query.trimmingCharacters(in: .whitespaces).isEmpty)
        let usesTools = listed.count >= Self.toolsThreshold
        let shown = service.settings.applications(usesTools ? filter : .all, matching: usesTools ? query : "") { InstalledApp.named($0).name }
        VStack(spacing: PocketSpacing.xxs) {
            if !narrowed { row(nil) }
            ForEach(shown, id: \.self) { id in row(id) }
            if shown.isEmpty {
                Text(query.isEmpty ? "Bu filtrede uygulama yok." : "Aramayla eşleşen uygulama yok.")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                    .padding(.horizontal, PocketSpacing.s)
            }
        }
        // No label of its own: the section heading above already says "Uygulamalar".
        .accessibilityElement(children: .contain)
    }

    private var removalTitle: String {
        removing.map { String(localized: "“\(InstalledApp.named($0).name)” profili kaldırılsın mı?") } ?? ""
    }

    private var replaceTitle: String {
        copyTarget.map { String(localized: "“\(InstalledApp.named($0).name)” için zaten bir profil var. Değiştirilsin mi?") } ?? ""
    }

    /// Selecting and switching are side by side, never one control inside the other.
    private func row(_ id: String?) -> some View {
        let selected = application == id
        let app = id.map(InstalledApp.named)
        let name = app?.name ?? String(localized: "Tüm uygulamalar")
        let enabled = id.map(service.settings.gesturesEnabled(in:)) ?? true
        return HStack(spacing: PocketSpacing.s) {
            Button { application = id } label: {
                HStack(spacing: PocketSpacing.s) {
                    if let app {
                        PocketAppIcon(url: app.url, size: 20).opacity(enabled ? 1 : 0.5)
                    } else {
                        Image(systemName: "square.grid.2x2").frame(width: 20, height: 20).foregroundStyle(.secondary)
                    }
                    Text(verbatim: name).lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(enabled ? .primary : .secondary)
                    Spacer(minLength: PocketSpacing.s)
                    rowDetail(id, enabled: enabled)
                        .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    Image(systemName: "checkmark").font(.subheadline.weight(.semibold)).foregroundStyle(Color.accentColor)
                        .opacity(selected ? 1 : 0).accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            // VoiceOver on macOS does not read the trait on a button; the value says which profile is shown.
            .accessibilityValue(selected ? Text("Seçili") : Text(verbatim: ""))
            .accessibilityIdentifier("trackpad.profile." + (id ?? "all"))
            if let id {
                Toggle(isOn: Binding(get: { service.settings.gesturesEnabled(in: id) }, set: { setEnabled($0, in: id) })) {
                    Text(verbatim: name)
                }
                .labelsHidden()
                .pocketSwitch()
                .help(Text(enabled ? "Bu uygulamada hareketleri kapat" : "Bu uygulamada hareketleri aç"))
                .accessibilityLabel(Text("\(name) için hareketler"))
                .accessibilityIdentifier("trackpad.appSwitch." + id)
            } else {
                // Keeps the global row's checkmark in the column the switches share.
                Toggle("", isOn: .constant(true)).labelsHidden().pocketSwitch().hidden().accessibilityHidden(true)
            }
        }
        .padding(.horizontal, PocketSpacing.s)
        .frame(minHeight: 32)
        .background(selected ? Color.accentColor.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: PocketRadius.small, style: .continuous))
        .contextMenu {
            if let id, service.settings.profiles[id] != nil {
                Button("Profili Kaldır…") { removing = id }
            }
        }
    }

    @ViewBuilder private func rowDetail(_ id: String?, enabled: Bool) -> some View {
        if let id {
            let count = service.settings.overriddenGestureCount(for: id)
            if !enabled { Text("Dokunulmuyor") }
            else if service.settings.profiles[id] == nil { Text("Genel atamalar") }
            else if count == 0 { Text("Henüz değişiklik yok") }
            else { Text("\(count) hareket bu uygulamaya özel") }
        } else {
            Text("Genel atamalar")
        }
    }

    private func setEnabled(_ enabled: Bool, in id: String) {
        guard service.settings.gesturesEnabled(in: id) != enabled else { return }
        var settings = service.settings
        guard settings.setGesturesEnabled(enabled, in: id) else {
            PocketToast.show(String(localized: "En fazla 256 uygulamada hareketler kapatılabilir."), symbol: "exclamationmark.triangle", over: NSApp.keyWindow)
            return
        }
        service.settings = settings
    }

    private var buttons: some View {
        PocketFlowLayout(spacing: PocketSpacing.s) {
            Button("Uygulama Profili Ekle…") {
                let window = NSApp.keyWindow
                Task {
                    guard let id = await InstalledApp.choose(multiple: false, attachedTo: window).first else { return }
                    addProfile(id)
                }
            }
            TrackpadRunningAppsMenu(listed: Set(service.settings.profiles.keys), choose: addProfile)
            Button("Kapalı Uygulama Ekle…") { Task { await addSwitchedOff() } }
                .help(Text("Seçtiğin uygulamalarda hiçbir hareket çalışmaz; örneğin kendi hareketlerini kullanan çizim ve harita uygulamaları."))
            if let application, service.settings.profiles[application] != nil {
                Button("Profili Kopyala…") { Task { await chooseCopyTarget() } }
                    .help(Text("Bu profili başka bir uygulamaya kopyalar."))
                Button("Profili Kaldır…") { removing = application }
            }
        }
    }

    private func addProfile(_ id: String) {
        if service.settings.profiles[id] == nil { service.settings.profiles[id] = [:] }
        application = id
    }

    private func addSwitchedOff() async {
        // Captured before the panel: once the sheet closes, the key window may still be the panel.
        let window = NSApp.keyWindow
        let chosen = await InstalledApp.choose(multiple: true, attachedTo: window)
        // Read after the panel: the settings may have changed while it was open.
        var settings = service.settings
        let refused = chosen.filter { !settings.setGesturesEnabled(false, in: $0) }
        service.settings = settings
        if !refused.isEmpty {
            PocketToast.show(String(localized: "En fazla 256 uygulamada hareketler kapatılabilir."), symbol: "exclamationmark.triangle", over: window)
        }
    }

    private func chooseCopyTarget() async {
        let window = NSApp.keyWindow
        guard let source = application,
              let target = await InstalledApp.choose(multiple: false, attachedTo: window).first,
              target != source, application == source else { return }
        if service.settings.profiles[target] != nil { copyTarget = target } else { copy(to: target, window: window) }
    }

    private func copy(to target: String, window: NSWindow?) {
        guard let source = application else { return }
        var settings = service.settings
        guard settings.copyProfile(from: source, to: target) else {
            PocketToast.show(String(localized: "Profil kopyalanamadı; en fazla 128 uygulama profili olabilir."), symbol: "exclamationmark.triangle", over: window)
            return
        }
        SettingsUndo.trackpad.replace(service, with: settings, actionName: String(localized: "Profili Kopyala"), undoManager: undoManager)
        application = target
    }

    private func remove(_ id: String) {
        var settings = service.settings
        settings.profiles[id] = nil
        SettingsUndo.trackpad.replace(service, with: settings, actionName: String(localized: "Profili Kaldır"), undoManager: undoManager)
        // A switched-off app stays listed, and selected, without its profile.
        if application == id, settings.gesturesEnabled(in: id) { application = nil }
    }
}

/// The apps open now, for adding a profile without browsing for the app; follows launches and quits while shown.
private struct TrackpadRunningAppsMenu: View {
    /// Apps that already have a profile; they are left out.
    let listed: Set<String>
    let choose: (String) -> Void
    @State private var running: [RunningApp] = []

    private struct RunningApp: Identifiable {
        let id: String
        let name: String
    }

    var body: some View {
        let shown = running.filter { !listed.contains($0.id) }
        Menu("Açık Uygulamadan Ekle") {
            if shown.isEmpty {
                Text("Eklenecek açık uygulama yok")
            }
            ForEach(shown) { app in
                Button { choose(app.id) } label: { Text(verbatim: app.name) }
            }
        }
        .fixedSize()
        .help(Text("Şu anda açık bir uygulamaya profil ekler."))
        .accessibilityIdentifier("trackpad.addRunningApp")
        .onAppear(perform: refresh)
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in refresh() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in refresh() }
    }

    /// Regular apps only (no agents or helpers), MacPocket left out, one entry per app, by name.
    private func refresh() {
        var seen = Set<String>()
        running = NSWorkspace.shared.runningApplications.compactMap { app -> RunningApp? in
            guard app.activationPolicy == .regular, let id = app.bundleIdentifier, id != Bundle.main.bundleIdentifier,
                  seen.insert(id).inserted else { return nil }
            return RunningApp(id: id, name: app.localizedName ?? InstalledApp.named(id).name)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
