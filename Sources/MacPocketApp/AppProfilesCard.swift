import AppKit
import MacPocketCore
import MacPocketUI
import SwiftUI

/// The app the person used last, MacPocket left out: while a MacPocket page is open MacPocket is frontmost, so the
/// profile lists mark the profile that acts in the app the person came from. Started at launch.
@MainActor final class LastUsedApplication: ObservableObject {
    static let shared = LastUsedApplication()
    @Published private(set) var bundleID: String?
    private var observer: NSObjectProtocol?

    func start() {
        guard observer == nil else { return }
        record(NSWorkspace.shared.frontmostApplication)
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] notification in
            let application = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { self?.record(application) }
        }
    }

    private func record(_ application: NSRunningApplication?) {
        guard let application, application.activationPolicy == .regular, let id = application.bundleIdentifier,
              id != Bundle.main.bundleIdentifier, id != bundleID else { return }
        bundleID = id
    }

#if DEBUG
    /// For renders: the app to mark as the last used.
    func showForRendering(_ bundleID: String?) { self.bundleID = bundleID }
#endif
}

/// The wording that differs between the pages that list app profiles (Trackpad gestures, mouse buttons, scrolling).
struct AppProfilesCardText<Settings> {
    /// Shown while no app is listed.
    let empty: LocalizedStringKey
    /// Under the list while a switched-off app is selected.
    let switchedOff: LocalizedStringKey
    /// Under the list while an app is selected.
    let inheritance: LocalizedStringKey
    /// The detail of the row for all apps, and of a listed app without a profile.
    let general: String
    /// A row's detail: what the app changes; nil while its profile changes nothing.
    let detail: (Settings, String) -> String?
    /// The help of an app's switch while it is on, and while it is off.
    let switchOffHelp: LocalizedStringKey
    let switchOnHelp: LocalizedStringKey
    /// The switch's VoiceOver label for an app.
    let switchLabel: (String) -> String
    /// Said when the excluded list is full.
    let excludedLimit: String
    let addSwitchedOffHelp: LocalizedStringKey
    /// What the confirmations say about removing a profile and about replacing one with a copy.
    let removal: LocalizedStringKey
    let replacement: LocalizedStringKey
    /// Accessibility identifiers start with it ("trackpad", "mouse-buttons").
    let identifierPrefix: String
}

extension AppProfilesCardText where Settings: AppProfileSettings {
    static var profileLimit: String { String(localized: "En fazla \(Settings.maximumProfiles) uygulama profili olabilir.") }
}

/// Every app MacPocket treats differently, in one list: apps with their own assignments and apps where nothing acts.
/// "Tüm uygulamalar" edits the global assignments. An app's switch is its place on the excluded list; switching it
/// off keeps its profile, so switching it back on brings the same assignments back. The profile that acts in the
/// app used last carries a "Şu an" badge.
struct AppProfilesCard<Owner: ObservableObject, Settings: AppProfileSettings & Equatable>: View {
    @ObservedObject var owner: Owner
    let settings: ReferenceWritableKeyPath<Owner, Settings>
    let undo: SettingsSnapshotUndo<Owner, Settings>
    let text: AppProfilesCardText<Settings>
    @Binding var application: String?
    @ObservedObject private var lastUsed = LastUsedApplication.shared
    @Environment(\.undoManager) private var undoManager
    @State private var removing: String?
    @State private var copyTarget: String?
    @State private var query = ""
    @State private var filter = AppProfileFilter.all

    /// Below this many apps the list fits at a glance, so search and filter would only add weight.
    private static var toolsThreshold: Int { 4 }

    private var current: Settings { owner[keyPath: settings] }

    var body: some View {
        let listed = current.listedApplications
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            PocketSectionHeader("Uygulamalar", icon: "app.badge")
            if listed.isEmpty {
                Text(text.empty)
                    .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                row(nil)
            } else {
                if listed.count >= Self.toolsThreshold { searchAndFilter }
                list(listed)
            }
            buttons
            if let application {
                if !current.appEnabled(in: application) {
                    Label { Text(text.switchedOff) } icon: {
                        Image(systemName: "info.circle").foregroundStyle(.secondary)
                    }
                    .font(.subheadline).fixedSize(horizontal: false, vertical: true)
                }
                Text(text.inheritance)
                    .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
        .alert(Text(verbatim: removalTitle), isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Profili Kaldır", role: .destructive) { if let removing { remove(removing) } }
            Button("Vazgeç", role: .cancel) {}
        } message: {
            Text(text.removal)
        }
        .alert(Text(verbatim: replaceTitle), isPresented: Binding(get: { copyTarget != nil }, set: { if !$0 { copyTarget = nil } })) {
            Button("Değiştir", role: .destructive) { if let copyTarget { copy(to: copyTarget, window: NSApp.keyWindow) } }
            Button("Vazgeç", role: .cancel) {}
        } message: {
            Text(text.replacement)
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
            ForEach(AppProfileFilter.allCases) { Text($0.localizedTitle).tag($0) }
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
        .accessibilityLabel(Text("Uygulama filtresi"))
    }

    /// Searching and filtering apply only once the tools show; "Tüm uygulamalar" stays while nothing narrows the list.
    @ViewBuilder private func list(_ listed: [String]) -> some View {
        let usesTools = listed.count >= Self.toolsThreshold
        let narrowed = usesTools && (filter != .all || !query.trimmingCharacters(in: .whitespaces).isEmpty)
        let shown = current.applications(usesTools ? filter : .all, matching: usesTools ? query : "") { InstalledApp.named($0).name }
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
        let enabled = id.map(current.appEnabled(in:)) ?? true
        let actsNow = lastUsed.bundleID != nil && current.governingApplication(for: lastUsed.bundleID) == id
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
                    if actsNow { nowBadge }
                    Spacer(minLength: PocketSpacing.s)
                    Text(verbatim: rowDetail(id, enabled: enabled))
                        .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    Image(systemName: "checkmark").font(.subheadline.weight(.semibold)).foregroundStyle(Color.accentColor)
                        .opacity(selected ? 1 : 0).accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            // VoiceOver on macOS does not read the trait on a button; the value says which profile is shown and
            // which one acts in the app used last.
            .accessibilityValue(Text(verbatim: [selected ? String(localized: "Seçili") : nil,
                                                actsNow ? nowDescription : nil].compactMap { $0 }.joined(separator: ", ")))
            .accessibilityIdentifier(text.identifierPrefix + ".profile." + (id ?? "all"))
            if let id {
                Toggle(isOn: Binding(get: { current.appEnabled(in: id) }, set: { setEnabled($0, in: id) })) {
                    Text(verbatim: name)
                }
                .labelsHidden()
                .pocketSwitch()
                .help(Text(enabled ? text.switchOffHelp : text.switchOnHelp))
                .accessibilityLabel(Text(verbatim: text.switchLabel(name)))
                .accessibilityIdentifier(text.identifierPrefix + ".appSwitch." + id)
            } else {
                // Keeps the global row's checkmark in the column the switches share; `hidden()` would lay it out wider.
                Toggle(isOn: .constant(true)) { Text(verbatim: name) }.labelsHidden().pocketSwitch()
                    .opacity(0).allowsHitTesting(false).disabled(true).accessibilityHidden(true)
            }
        }
        .padding(.horizontal, PocketSpacing.s)
        .frame(minHeight: 32)
        .background(selected ? Color.accentColor.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: PocketRadius.small, style: .continuous))
        .contextMenu {
            if let id, current.profiles[id] != nil {
                Button("Profili Kopyala…") { Task { await chooseCopyTarget(from: id) } }
                Button("Profili Kaldır…") { removing = id }
            }
        }
    }

    private var nowBadge: some View {
        PocketStatusBadge(text: "Şu an", tone: .success)
            .help(Text(verbatim: nowDescription))
            .accessibilityHidden(true)
    }

    private var nowDescription: String {
        let name = lastUsed.bundleID.map { InstalledApp.named($0).name } ?? ""
        return String(localized: "\(name) uygulamasında şu an bu ayarlar geçerli")
    }

    private func rowDetail(_ id: String?, enabled: Bool) -> String {
        guard let id else { return text.general }
        if !enabled { return String(localized: "Dokunulmuyor") }
        return text.detail(current, id) ?? (current.profiles[id] == nil ? text.general : String(localized: "Henüz değişiklik yok"))
    }

    private func setEnabled(_ enabled: Bool, in id: String) {
        guard current.appEnabled(in: id) != enabled else { return }
        var settings = current
        guard settings.setAppEnabled(enabled, in: id) else {
            PocketToast.show(text.excludedLimit, symbol: "exclamationmark.triangle", over: NSApp.keyWindow)
            return
        }
        owner[keyPath: self.settings] = settings
    }

    private var buttons: some View {
        PocketFlowLayout(spacing: PocketSpacing.s) {
            RunningAppsMenu(listed: Set(current.profiles.keys), lastUsed: lastUsed.bundleID, identifier: text.identifierPrefix + ".addRunningApp",
                            choose: addProfile)
            Button("Uygulama Profili Ekle…") {
                let window = NSApp.keyWindow
                Task {
                    guard let id = await InstalledApp.choose(multiple: false, attachedTo: window).first else { return }
                    addProfile(id)
                }
            }
            Button("Kapalı Uygulama Ekle…") { Task { await addSwitchedOff() } }
                .help(Text(text.addSwitchedOffHelp))
            if let application, current.profiles[application] != nil {
                Button("Profili Kopyala…") { Task { await chooseCopyTarget(from: application) } }
                    .help(Text("Bu profili başka bir uygulamaya kopyalar."))
                Button("Profili Kaldır…") { removing = application }
            }
        }
    }

    private func addProfile(_ id: String) {
        var settings = current
        guard settings.addProfile(for: id) else {
            PocketToast.show(AppProfilesCardText<Settings>.profileLimit, symbol: "exclamationmark.triangle", over: NSApp.keyWindow)
            return
        }
        owner[keyPath: self.settings] = settings
        application = id
    }

    private func addSwitchedOff() async {
        // Captured before the panel: once the sheet closes, the key window may still be the panel.
        let window = NSApp.keyWindow
        let chosen = await InstalledApp.choose(multiple: true, attachedTo: window)
        // Read after the panel: the settings may have changed while it was open.
        var settings = current
        let refused = chosen.filter { !settings.setAppEnabled(false, in: $0) }
        owner[keyPath: self.settings] = settings
        if !refused.isEmpty {
            PocketToast.show(text.excludedLimit, symbol: "exclamationmark.triangle", over: window)
        }
    }

    private func chooseCopyTarget(from source: String) async {
        let window = NSApp.keyWindow
        guard let target = await InstalledApp.choose(multiple: false, attachedTo: window).first, target != source,
              current.profiles[source] != nil else { return }
        application = source
        if current.profiles[target] != nil { copyTarget = target } else { copy(to: target, window: window) }
    }

    private func copy(to target: String, window: NSWindow?) {
        guard let source = application else { return }
        var settings = current
        guard settings.copyProfile(from: source, to: target) else {
            PocketToast.show(String(localized: "Profil kopyalanamadı; en fazla \(Settings.maximumProfiles) uygulama profili olabilir."), symbol: "exclamationmark.triangle", over: window)
            return
        }
        undo.replace(owner, with: settings, actionName: String(localized: "Profili Kopyala"), undoManager: undoManager)
        application = target
    }

    private func remove(_ id: String) {
        var settings = current
        settings.profiles[id] = nil
        undo.replace(owner, with: settings, actionName: String(localized: "Profili Kaldır"), undoManager: undoManager)
        // A switched-off app stays listed, and selected, without its profile.
        if application == id, settings.appEnabled(in: id) { application = nil }
    }
}

/// The apps open now, with their icons, for adding a profile without browsing for the app; the app used last comes
/// first. Follows launches and quits while shown.
private struct RunningAppsMenu: View {
    /// Apps that already have a profile; they are left out.
    let listed: Set<String>
    let lastUsed: String?
    let identifier: String
    let choose: (String) -> Void
    @State private var running: [RunningApp] = []

    private struct RunningApp: Identifiable {
        let id: String
        let name: String
        let icon: NSImage?
    }

    var body: some View {
        let shown = running.filter { !listed.contains($0.id) }
        let first = shown.first { $0.id == lastUsed }
        Menu("Açık Uygulamadan Ekle") {
            if shown.isEmpty {
                Text("Eklenecek açık uygulama yok")
            }
            if let first {
                Section("Son kullanılan") { item(first) }
            }
            ForEach(shown.filter { $0.id != first?.id }) { item($0) }
        }
        .fixedSize()
        .help(Text("Şu anda açık bir uygulamaya profil ekler."))
        .accessibilityIdentifier(identifier)
        .onAppear(perform: refresh)
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in refresh() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in refresh() }
    }

    private func item(_ app: RunningApp) -> some View {
        Button { choose(app.id) } label: {
            if let icon = app.icon {
                Label { Text(verbatim: app.name) } icon: { Image(nsImage: icon) }
            } else {
                Text(verbatim: app.name)
            }
        }
    }

    /// Regular apps only (no agents or helpers), MacPocket left out, one entry per app, by name. Icons are drawn at
    /// menu size once here, not for every redraw of the page.
    private func refresh() {
        var seen = Set<String>()
        running = NSWorkspace.shared.runningApplications.compactMap { app -> RunningApp? in
            guard app.activationPolicy == .regular, let id = app.bundleIdentifier, id != Bundle.main.bundleIdentifier,
                  seen.insert(id).inserted else { return nil }
            let icon = app.icon.map { image -> NSImage in
                let sized = image.copy() as? NSImage ?? image
                sized.size = NSSize(width: 16, height: 16)
                return sized
            }
            return RunningApp(id: id, name: app.localizedName ?? InstalledApp.named(id).name, icon: icon)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

extension AppProfilesCardText where Settings == TrackpadGestureSettings {
    static var trackpad: Self {
        Self(empty: "Bir uygulamada hareketlerin başka bir şey yapmasını istersen ona bir profil ekle; hiç dokunulmamasını istersen kapalı olarak ekle.",
             switchedOff: "Bu uygulamada hareketler kapalı; kayıtlı atamalar saklanır ama uygulanmaz.",
             inheritance: "Değiştirmediğin hareketler genel atamayı kullanır. Hassasiyet, parmak sayısı ve hareket türü tüm uygulamalarda aynıdır.",
             general: String(localized: "Genel atamalar"),
             detail: { settings, id in
                 let count = settings.overriddenCount(for: id)
                 return count == 0 ? nil : String(localized: "\(count) hareket bu uygulamaya özel")
             },
             switchOffHelp: "Bu uygulamada hareketleri kapat",
             switchOnHelp: "Bu uygulamada hareketleri aç",
             switchLabel: { String(localized: "\($0) için hareketler") },
             excludedLimit: String(localized: "En fazla 256 uygulamada hareketler kapatılabilir."),
             addSwitchedOffHelp: "Seçtiğin uygulamalarda hiçbir hareket çalışmaz; örneğin kendi hareketlerini kullanan çizim ve harita uygulamaları.",
             removal: "Bu uygulamaya özel atamalar silinir; uygulama genel atamaları kullanır. Atamaları saklayıp yalnızca durdurmak için uygulamanın anahtarını kapat.",
             replacement: "O uygulamanın kendi atamaları, kopyalanan profille değiştirilir.",
             identifierPrefix: "trackpad")
    }
}

/// The mouse's two tabs list the same apps with the same profiles; only the switches and what they stop differ.
extension AppProfilesCardText where Settings == MouseProfileSettings {
    static var mouseButtons: Self {
        Self(empty: "Bir uygulamada tuşların başka bir şey yapmasını istersen ona bir profil ekle; tuşlara hiç dokunulmamasını istersen kapalı olarak ekle.",
             switchedOff: "Bu uygulamada tuş atamaları kapalı; kayıtlı atamalar saklanır ama uygulanmaz.",
             inheritance: "Değiştirmediğin tuşlar genel atamayı kullanır. Uygulamanın kaydırma ayarları Kaydırma bölümündedir.",
             general: String(localized: "Genel ayarlar"),
             detail: mouseDetail,
             switchOffHelp: "Bu uygulamada tuş atamalarını kapat",
             switchOnHelp: "Bu uygulamada tuş atamalarını aç",
             switchLabel: { String(localized: "\($0) için tuş atamaları") },
             excludedLimit: String(localized: "En fazla 256 uygulamada tuş atamaları kapatılabilir."),
             addSwitchedOffHelp: "Seçtiğin uygulamalarda tuşlar hep kendi işini yapar; örneğin kendi tuş ayarları olan oyunlar.",
             removal: mouseRemoval, replacement: mouseReplacement, identifierPrefix: "mouse-buttons")
    }

    static var mouseScrolling: Self {
        Self(empty: "Bir uygulamada kaydırmanın farklı çalışmasını istersen ona bir profil ekle; kaydırmaya hiç dokunulmamasını istersen kapalı olarak ekle.",
             switchedOff: "Bu uygulamada kaydırma yönü ve tekerlek ayarları uygulanmaz; kayıtlı ayarlar saklanır.",
             inheritance: "Değiştirmediğin ayarlar genel ayarı kullanır. Uygulamanın tuş atamaları Tuşlar bölümündedir.",
             general: String(localized: "Genel ayarlar"),
             detail: mouseDetail,
             switchOffHelp: "Bu uygulamada kaydırma ayarlarını kapat",
             switchOnHelp: "Bu uygulamada kaydırma ayarlarını aç",
             switchLabel: { String(localized: "\($0) için kaydırma ayarları") },
             excludedLimit: String(localized: "En fazla 256 uygulamada kaydırma ayarları kapatılabilir."),
             addSwitchedOffHelp: "Seçtiğin uygulamalarda kaydırma macOS’in ayarıyla çalışır; örneğin kendi kaydırma ayarı olan oyunlar ve tasarım uygulamaları.",
             removal: mouseRemoval, replacement: mouseReplacement, identifierPrefix: "mouse-scrolling")
    }

    /// What the profile changes on both tabs, and whether the other tab's part is switched off.
    private static func mouseDetail(_ settings: MouseProfileSettings, _ id: String) -> String? {
        let buttons = settings.buttons.overriddenCount(for: id), scrolling = settings.scrolling.overriddenCount(for: id)
        var parts: [String] = []
        if buttons > 0 { parts.append(String(localized: "\(buttons) özel tuş")) }
        if scrolling > 0 { parts.append(String(localized: "\(scrolling) özel kaydırma ayarı")) }
        switch settings.area {
        case .buttons: if !settings.scrolling.appEnabled(in: id) { parts.append(String(localized: "Kaydırmaya dokunulmuyor")) }
        case .scrolling: if !settings.buttons.appEnabled(in: id) { parts.append(String(localized: "Tuşlara dokunulmuyor")) }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private static var mouseRemoval: LocalizedStringKey {
        "Bu uygulamaya özel tuş atamaları ve kaydırma ayarları silinir; uygulama genel ayarları kullanır. Saklayıp yalnızca durdurmak için Tuşlar ve Kaydırma bölümlerinde uygulamanın anahtarını kapat."
    }
    private static var mouseReplacement: LocalizedStringKey {
        "O uygulamanın kendi tuş atamaları ve kaydırma ayarları, kopyalanan profille değiştirilir."
    }
}

/// Names the profile the settings below the list belong to.
struct EditedProfileLabel: View {
    let application: String?

    var body: some View {
        if let application {
            // One line whatever the name's length, so the card's heading stays where it is.
            Label { Text(verbatim: InstalledApp.named(application).name).lineLimit(1).truncationMode(.middle) } icon: {
                PocketAppIcon(url: InstalledApp.named(application).url, size: 16)
            }
            .font(.subheadline).foregroundStyle(.secondary)
            .help(Text(verbatim: InstalledApp.named(application).name))
            .accessibilityLabel(Text("Düzenlenen profil: \(InstalledApp.named(application).name)"))
        } else {
            Text("Tüm uygulamalar").font(.subheadline).foregroundStyle(.secondary)
                .accessibilityLabel(Text("Düzenlenen profil: Tüm uygulamalar"))
        }
    }
}
