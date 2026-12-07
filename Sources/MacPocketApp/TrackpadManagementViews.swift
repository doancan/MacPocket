import AppKit
import MacPocketCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Pause

/// Shown while every gesture is paused: what is paused, until when, and the way back.
struct TrackpadPauseBanner: View {
    @ObservedObject var service: TrackpadGestureService

    var body: some View {
        if let pause = service.pause {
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
                let minutes = TrackpadGesturePause.remainingMinutes(until: end, now: max(context.date, .now))
                Text("Kalan süre: \(minutes) dk · Bitiş: \(end.formatted(date: .omitted, time: .shortened))")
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
            Text("Tüm hareket atamaları, uygulama profilleri ve kapalı uygulamalar silinir. Düzen › Geri Al ile geri alabilirsin.")
        }
        .alert(Text("Ayarlar içe aktarılamadı"), isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
            Button("Tamam", role: .cancel) {}
        } message: {
            Text(verbatim: importError?.localizedMessage ?? "")
        }
        .alert(Text("Ayarlar dışa aktarılamadı"), isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
            Button("Tamam", role: .cancel) {}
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
            TrackpadSettingsUndo.replace(service, with: settings, actionName: String(localized: "Önerilen Ayarlar"), undoManager: undoManager)
            PocketToast.show(String(localized: "Önerilen ayarlar uygulandı."), symbol: "checkmark.circle")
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

    private func reset() {
        TrackpadSettingsUndo.replace(service, with: TrackpadGestureSettings(), actionName: String(localized: "Varsayılanlara Dön"), undoManager: undoManager)
    }

    private func exportSettings() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = String(localized: "MacPocket Trackpad Ayarları") + "." + TrackpadGestureSettingsDocument.fileExtension
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try TrackpadGestureSettingsDocument.encode(service.settings).write(to: url, options: .atomic)
        } catch {
            exportError = error.localizedDescription
        }
    }

    private func importSettings() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let settings = try TrackpadSettingsFile.read(url)
            TrackpadSettingsUndo.replace(service, with: settings, actionName: String(localized: "İçe Aktar"), undoManager: undoManager)
            PocketToast.show(String(localized: "Trackpad ayarları içe aktarıldı."), symbol: "square.and.arrow.down")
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

/// Whole-settings changes the person can take back with Undo: the recommended set, a reset, an import, removing
/// or copying a profile. Redo is registered by the undo itself. Each step restores a whole snapshot, so any other
/// change in between (a picker, a switch) ends the history: an undo never silently drops an edit made after it.
@MainActor enum TrackpadSettingsUndo {
    /// The settings the last undoable step (or its undo or redo) left; anything else is an edit the history
    /// does not cover.
    private static var applied: TrackpadGestureSettings?

    static func replace(_ service: TrackpadGestureService, with settings: TrackpadGestureSettings, actionName: String, undoManager: UndoManager?) {
        let previous = service.settings
        guard previous != settings else { return }
        apply(settings, to: service)
        register(service, restoring: previous, actionName: actionName, undoManager: undoManager)
    }

    /// Called whenever the service's settings change: an edit no step made clears the history for them.
    static func settingsChanged(_ service: TrackpadGestureService, undoManager: UndoManager?) {
        guard service.settings != applied else { return }
        applied = nil
        undoManager?.removeAllActions(withTarget: service)
    }

    private static func apply(_ settings: TrackpadGestureSettings, to service: TrackpadGestureService) {
        applied = settings
        service.settings = settings
    }

    private static func register(_ service: TrackpadGestureService, restoring settings: TrackpadGestureSettings, actionName: String, undoManager: UndoManager?) {
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: service) { [weak undoManager] service in
            MainActor.assumeIsolated {
                let current = service.settings
                apply(settings, to: service)
                register(service, restoring: current, actionName: actionName, undoManager: undoManager)
            }
        }
        undoManager.setActionName(actionName)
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
            Button("Değiştir", role: .destructive) { if let copyTarget { copy(to: copyTarget) } }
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
        let shown = listed.count >= Self.toolsThreshold
            ? service.settings.applications(filter, matching: query) { InstalledApp.named($0).name } : listed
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
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Uygulamalar"))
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
            PocketToast.show(String(localized: "En fazla 256 uygulamada hareketler kapatılabilir."), symbol: "exclamationmark.triangle")
            return
        }
        service.settings = settings
    }

    private var buttons: some View {
        PocketFlowLayout(spacing: PocketSpacing.s) {
            Button("Uygulama Profili Ekle…") {
                guard let id = InstalledApp.choose(multiple: false).first else { return }
                if service.settings.profiles[id] == nil { service.settings.profiles[id] = [:] }
                application = id
            }
            Button("Kapalı Uygulama Ekle…") { addSwitchedOff() }
                .help(Text("Seçtiğin uygulamalarda hiçbir hareket çalışmaz; örneğin kendi hareketlerini kullanan çizim ve harita uygulamaları."))
            if let application, service.settings.profiles[application] != nil {
                Button("Profili Kopyala…") { chooseCopyTarget() }
                    .help(Text("Bu profili başka bir uygulamaya kopyalar."))
                Button("Profili Kaldır…") { removing = application }
            }
        }
    }

    private func addSwitchedOff() {
        var settings = service.settings
        let chosen = InstalledApp.choose(multiple: true)
        let refused = chosen.filter { !settings.setGesturesEnabled(false, in: $0) }
        service.settings = settings
        if !refused.isEmpty {
            PocketToast.show(String(localized: "En fazla 256 uygulamada hareketler kapatılabilir."), symbol: "exclamationmark.triangle")
        }
    }

    private func chooseCopyTarget() {
        guard let source = application, let target = InstalledApp.choose(multiple: false).first, target != source else { return }
        if service.settings.profiles[target] != nil { copyTarget = target } else { copy(to: target) }
    }

    private func copy(to target: String) {
        guard let source = application else { return }
        var settings = service.settings
        guard settings.copyProfile(from: source, to: target) else {
            PocketToast.show(String(localized: "Profil kopyalanamadı; en fazla 128 uygulama profili olabilir."), symbol: "exclamationmark.triangle")
            return
        }
        TrackpadSettingsUndo.replace(service, with: settings, actionName: String(localized: "Profili Kopyala"), undoManager: undoManager)
        application = target
    }

    private func remove(_ id: String) {
        var settings = service.settings
        settings.profiles[id] = nil
        TrackpadSettingsUndo.replace(service, with: settings, actionName: String(localized: "Profili Kaldır"), undoManager: undoManager)
        // A switched-off app stays listed, and selected, without its profile.
        if application == id, settings.gesturesEnabled(in: id) { application = nil }
    }
}
