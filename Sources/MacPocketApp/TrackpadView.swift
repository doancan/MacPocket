import AppKit
import MacPocketCore
import SwiftUI

/// Tools → Trackpad: actions for taps, rotation, pinch and four-finger swipes, per app like the mouse buttons.
/// Pointer speed and acceleration stay in System Settings: trackpad services refuse those properties without an
/// Apple entitlement.
struct TrackpadView: View {
    @ObservedObject private var service: TrackpadGestureService
    @ObservedObject private var devices = PointerDeviceMonitor.shared
    @ObservedObject private var runtime = PocketModuleRuntime.shared
    @State private var interest = PointerDeviceInterest()
    /// The profile being edited; nil edits the global assignments.
    @State private var application: String?
    private static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.Trackpad-Settings.extension")
    /// The title column every row of a card shares, so pickers and what belongs to them line up.
    private static let titleColumnWidth: CGFloat = 230

    init(service: TrackpadGestureService = .shared, initialApplication: String? = nil) {
        self.service = service
        _application = State(initialValue: initialApplication)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.l) {
            PocketPageHeading(title: "Trackpad", subtitle: "Dokunma, döndürme, kıstırma ve kaydırmaya eylem ata; her uygulama için ayrı seç.",
                              icon: "rectangle.and.hand.point.up.left") {
                deviceBadge
            } summary: {
                if !service.trusted {
                    PocketPermissionCard.accessibility(granted: false, detail: "Hareketleri eyleme çevirmek için.")
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: PocketSpacing.l) {
                    if !runtime.available.contains(.trackpad) {
                        PocketModuleOffCard(module: .trackpad)
                    } else {
                        if devices.trackpads.isEmpty {
                            PocketMessage("Trackpad bulunamadı. Ayarların kaydedilir ve bir trackpad bağlanınca uygulanır.", tone: .neutral)
                        }
                        gestures
                    }
                    pointerNote
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
        .pocketPage()
        .onAppear {
            interest.begin()
            service.refreshEnvironment()
        }
        .onDisappear { interest.end() }
    }

    /// The same badge as Fare's heading.
    @ViewBuilder private var deviceBadge: some View {
        switch devices.trackpads.count {
        case 0: PocketStatusBadge(text: "Trackpad bağlı değil", tone: .neutral)
        case 1: PocketStatusBadge(text: devices.trackpads[0].name, systemImage: "rectangle.and.hand.point.up.left", tone: .success)
        default: PocketStatusBadge(text: String(localized: "\(devices.trackpads.count) trackpad"), systemImage: "rectangle.and.hand.point.up.left", tone: .success)
        }
    }

    @ViewBuilder private var gestures: some View {
        PocketFeatureSwitchCard(title: "Trackpad hareketlerini kullan",
                                detail: "Yalnızca eylem seçtiğin hareketler çalışır. Kaydırma, sıradan tıklamalar ve Pencere Geçişi hareketleri etkilenmez.",
                                isOn: $service.settings.enabled)
            .accessibilityIdentifier("trackpad.enabled")
        if !service.isAvailable {
            PocketMessage("Bu Mac’te dokunma algılama kullanılamıyor; trackpad dokunuşları okunamadı.", tone: .warning)
        }
        TrackpadPlaygroundView(service: service)
        Group {
            profileCard
            ForEach(TrackpadGestureGroup.allCases) { group in groupCard(group) }
            exclusions
        }
        .disabled(!service.settings.enabled)
    }

    // MARK: - Profile

    private var profileCard: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: PocketSpacing.m) {
                    Text("Profil").frame(width: Self.titleColumnWidth, alignment: .leading)
                    profilePicker
                    Spacer(minLength: 4)
                    profileButtons.fixedSize()
                }
                VStack(alignment: .leading, spacing: PocketSpacing.s) {
                    HStack(spacing: PocketSpacing.m) {
                        Text("Profil").frame(width: Self.titleColumnWidth, alignment: .leading)
                        profilePicker
                    }
                    profileButtons.fixedSize().padding(.leading, Self.titleColumnWidth + PocketSpacing.m)
                }
                VStack(alignment: .leading) { Text("Profil"); profilePicker; profileButtons }
            }
            if let application {
                if service.settings.excludedBundleIDs.contains(application) {
                    notice("Bu uygulama hariç tutuluyor; kayıtlı atamalar uygulanmaz.")
                }
                note("Değiştirmediğin hareketler genel atamayı kullanır. Hassasiyet, parmak sayısı ve hareket türü tüm uygulamalarda aynıdır.")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }

    private var profilePicker: some View {
        Picker("Profil", selection: $application) {
            Text("Tüm uygulamalar").tag(nil as String?)
            ForEach(service.settings.profiles.keys.sorted(), id: \.self) { id in Text(verbatim: InstalledApp.named(id).name).tag(Optional(id)) }
        }.labelsHidden().frame(maxWidth: 280, alignment: .leading)
            .pocketMenuPicker()
    }

    private var profileButtons: some View {
        HStack {
            Button("Uygulama Profili Ekle…") {
                guard let id = chooseApps(multiple: false).first else { return }
                if service.settings.profiles[id] == nil { service.settings.profiles[id] = [:] }
                application = id
            }
            if let application {
                Button("Profili Kaldır") { service.settings.profiles[application] = nil; self.application = nil }
            }
        }
    }

    // MARK: - Gesture groups

    private func groupCard(_ group: TrackpadGestureGroup) -> some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader(group.title, icon: group.icon)
            if group == .tap { note("Parmakları kaydırmadan dokun ve kaldır.") }
            if application == nil { primaryOption(for: group) }
            let rows = rows(for: group)
            ForEach(rows) { row in
                gestureRow(row)
                if row.id != rows.last?.id { Divider() }
            }
            if application == nil { secondaryOptions(for: group) }
            // Warnings first, then what an action means.
            ForEach(service.conflicts.filter { $0.group == group && $0.gesture == nil }.sorted { $0.rawValue < $1.rawValue }) { conflict in
                conflictNote(conflict)
            }
            footnote(for: group)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }

    /// The option that shapes the whole group, as a labelled row in the title column.
    @ViewBuilder private func primaryOption(for group: TrackpadGestureGroup) -> some View {
        switch group {
        case .tap:
            EmptyView()
        case .rotation:
            optionRow("Hassasiyet") {
                Picker("Hassasiyet", selection: $service.settings.rotationSensitivity) {
                    ForEach(TrackpadRotationSensitivity.allCases) { Text($0.localizedTitle).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                .help(Text("Her adım için \(Int(service.settings.rotationSensitivity.degreesPerStep))° döndür."))
            }
        case .pinch:
            optionRow("Parmak sayısı") {
                Picker("Parmak sayısı", selection: $service.settings.pinchFingers) {
                    Text("İki parmak").tag(2)
                    Text("Üç parmak").tag(3)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
        case .side:
            optionRow("Hareket türü") {
                Picker("Hareket türü", selection: $service.settings.sideGesture) {
                    ForEach(TrackpadSideGesture.allCases) { Text($0.localizedTitle).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
        }
    }

    private func optionRow(_ title: LocalizedStringKey, @ViewBuilder control: () -> some View) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: PocketSpacing.m) {
                Text(title).frame(width: Self.titleColumnWidth, alignment: .leading).accessibilityHidden(true)
                control()
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: PocketSpacing.s) {
                Text(title).accessibilityHidden(true)
                control()
            }
        }
    }

    /// Fine-tuning switches, below the rows they change; dimmed while none of those rows has an action.
    @ViewBuilder private func secondaryOptions(for group: TrackpadGestureGroup) -> some View {
        switch group {
        case .rotation:
            Divider()
            optionSwitch("Döndürdükçe tekrarla", isOn: $service.settings.continuousRotation, enabled: service.settings.isAssigned(.rotation))
        case .pinch where service.settings.pinchFingers == 2:
            Divider()
            optionSwitch("macOS’in yakınlaştırmasını engelle",
                         detail: "İki yöne de eylem atadığın uygulamalarda. Hareketi ⌘ basılıyken başlatırsan eylem yerine macOS yakınlaştırır.",
                         isOn: $service.settings.blockSystemZoom, enabled: service.settings.isAssigned(.pinch))
            motionTapNotice(.zoom)
        case .side where service.settings.sideGesture == .swipe:
            let swipes = service.settings.isAssigned(.swipeLeft) || service.settings.isAssigned(.swipeRight)
            Divider()
            optionSwitch("Yönü ters çevir", isOn: $service.settings.invertSwipe, enabled: swipes)
            Divider()
            optionSwitch("macOS’in masaüstü geçişini engelle",
                         detail: "İki yöne de eylem atadığın uygulamalarda. Hareketi ⌘ basılıyken başlatırsan eylem yerine macOS masaüstü değiştirir.",
                         isOn: $service.settings.blockSystemSpacesSwipe, enabled: swipes)
            motionTapNotice(.spacesSwipe)
        default:
            EmptyView()
        }
    }

    /// The system refused the tap that holds back macOS's own motion.
    @ViewBuilder private func motionTapNotice(_ motion: TrackpadSystemMotion) -> some View {
        if service.motionTapFailed, service.settings.blockedSystemMotions.contains(motion) {
            notice("macOS’in hareketi engellenemedi. Erişilebilirlik iznini kontrol edip yeniden dene.")
        }
    }

    @ViewBuilder
    private func optionSwitch(_ title: LocalizedStringKey, detail: LocalizedStringKey? = nil, isOn: Binding<Bool>, enabled: Bool) -> some View {
        let toggle = Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                Text(title).foregroundStyle(enabled ? .primary : .secondary)
                if let detail {
                    Text(detail).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .pocketSwitchRow()
        .disabled(!enabled)
        .accessibilityLabel(Text(title))
        if let detail { toggle.accessibilityHint(Text(detail)) } else { toggle }
    }

    @ViewBuilder private func footnote(for group: TrackpadGestureGroup) -> some View {
        switch group {
        case .tap where service.settings.sideGesture == .halfTaps:
            note("Dört parmakla dokunma, “Dört parmakla sola ve sağa” bölümünde sol ve sağ yarıya ayrıldı.")
        case .tap where shows([.middleClick], in: group):
            note("Orta tıklama, Dock Önizlemeleri’nde pencereyi kapatır ve tarayıcılarda bağlantıyı yeni sekmede açar.")
        case .side where shows([.leftSidebar, .rightSidebar], in: group):
            note("Kenar çubuğu eylemleri uygulamanın kendi menü komutunu kullanır.")
        default:
            EmptyView()
        }
    }

    /// Whether a row of the group, as edited now, is set to one of `actions`; explains an action only where it is used.
    private func shows(_ actions: Set<MouseButtonAction>, in group: TrackpadGestureGroup) -> Bool {
        rows(for: group).contains { row in
            let explicit = service.settings.explicitBinding(for: row.gesture, application: application)
            let effective = explicit ?? (application == nil ? nil : service.settings.bindings[row.gesture.rawValue])
            return effective.map { actions.contains($0.action) } ?? false
        }
    }

    /// Explanation: secondary, at the size the Fare pages use.
    private func note(_ text: LocalizedStringKey) -> some View {
        Text(text).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    /// Something does not work as set: full-contrast text, calm icon.
    private func notice(_ text: LocalizedStringKey) -> some View {
        Label { Text(text) } icon: { Image(systemName: "info.circle").foregroundStyle(.secondary) }
            .font(.subheadline).fixedSize(horizontal: false, vertical: true)
    }

    private func conflictNote(_ conflict: TrackpadGestureConflict) -> some View {
        VStack(alignment: .leading, spacing: PocketSpacing.xs) {
            Label { Text(conflict.localizedMessage) } icon: { Image(systemName: "info.circle").foregroundStyle(.secondary) }
                .font(.subheadline).fixedSize(horizontal: false, vertical: true)
            if conflict.isSystemSetting {
                Button("Sistem Ayarları…") { if let url = Self.settingsURL { NSWorkspace.shared.open(url) } }
                    .buttonStyle(.link).font(.subheadline)
                    .frame(minHeight: 20)
                    .contentShape(Rectangle())
                    // Indented under the text, past the icon.
                    .padding(.leading, 22)
                    .accessibilityLabel(Text("Trackpad ayarlarını aç"))
                    .accessibilityHint(Text(conflict.localizedMessage))
            }
        }
    }

    // MARK: - Rows

    private struct GestureRow: Identifiable {
        let gesture: TrackpadGesture
        let title: String
        let detail: String?
        var id: TrackpadGesture { gesture }
    }

    private func rows(for group: TrackpadGestureGroup) -> [GestureRow] {
        let settings = service.settings
        let twoFingers = settings.pinchFingers == 2
        switch group {
        case .tap:
            return [GestureRow(gesture: .threeFingerTap, title: String(localized: "Üç parmakla dokun"), detail: nil),
                    GestureRow(gesture: .threeFingerClick, title: String(localized: "Üç parmakla tıkla"),
                               detail: String(localized: "Üç parmakla trackpad’e bastır."))]
                + (settings.isActive(.fourFingerTap) ? [GestureRow(gesture: .fourFingerTap, title: String(localized: "Dört parmakla dokun"), detail: nil)] : [])
        case .rotation:
            return [GestureRow(gesture: .rotateClockwise, title: String(localized: "Saat yönünde döndür"),
                               detail: String(localized: "İki parmağı saat yönünde döndür.")),
                    GestureRow(gesture: .rotateCounterClockwise, title: String(localized: "Saatin tersine döndür"),
                               detail: String(localized: "İki parmağı saatin tersine döndür."))]
        case .pinch:
            return [GestureRow(gesture: .pinchClose, title: String(localized: "Parmakları birleştir"),
                               detail: twoFingers ? String(localized: "İki parmağı birbirine yaklaştır.") : String(localized: "Üç parmağı birbirine yaklaştır.")),
                    GestureRow(gesture: .pinchOpen, title: String(localized: "Parmakları ayır"),
                               detail: twoFingers ? String(localized: "İki parmağı birbirinden uzaklaştır.") : String(localized: "Üç parmağı birbirinden uzaklaştır."))]
        case .side where settings.sideGesture == .halfTaps:
            return [GestureRow(gesture: .fourFingerTapLeftHalf, title: String(localized: "Sol yarıya dokun"),
                               detail: String(localized: "Dört parmakla trackpad’in sol yarısına dokun.")),
                    GestureRow(gesture: .fourFingerTapRightHalf, title: String(localized: "Sağ yarıya dokun"),
                               detail: String(localized: "Dört parmakla trackpad’in sağ yarısına dokun."))]
        case .side:
            // Rows follow the physical direction; reversing the direction swaps the slots behind them.
            return [GestureRow(gesture: settings.swipeGesture(for: .left), title: String(localized: "Sola kaydır"),
                               detail: String(localized: "Dört parmağı birlikte sola kaydır.")),
                    GestureRow(gesture: settings.swipeGesture(for: .right), title: String(localized: "Sağa kaydır"),
                               detail: String(localized: "Dört parmağı birlikte sağa kaydır."))]
        }
    }

    /// Title and motion on the left; the picker and everything about it in the column the pickers share.
    private func gestureRow(_ row: GestureRow) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: PocketSpacing.m) {
                rowTitle(row).frame(width: Self.titleColumnWidth, alignment: .leading)
                rowAssignment(row)
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: PocketSpacing.s) {
                rowTitle(row)
                rowAssignment(row)
            }
        }
    }

    private func rowTitle(_ row: GestureRow) -> some View {
        VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
            Text(verbatim: row.title)
            if let detail = row.detail {
                Text(verbatim: detail).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .leadingGestureGlyph(row.gesture, settings: service.settings, application: application)
        // The picker carries the title and motion for VoiceOver, so the row is read once.
        .accessibilityHidden(true)
    }

    @ViewBuilder private func rowAssignment(_ row: GestureRow) -> some View {
        let explicit = service.settings.explicitBinding(for: row.gesture, application: application)
        let inherited = service.settings.bindings[row.gesture.rawValue] ?? .init(.native)
        let effective = explicit ?? inherited
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            actionPicker(row, explicit)
            if explicit?.action == .shortcut {
                KeyComboRecorder(combo: Binding(get: { service.settings.explicitBinding(for: row.gesture, application: application)?.shortcut }, set: {
                    service.settings.set(.init(.shortcut, shortcut: $0), for: row.gesture, application: application)
                }), allowsClearing: true, requiresModifier: false)
                .accessibilityLabel(Text("\(row.title) kısayolu"))
                if explicit?.isExecutable != true {
                    notice("Kısayol kaydedilene kadar bu hareket bir şey yapmaz.")
                }
            }
            if application != nil && explicit == nil {
                note("Genel atama: \(inherited.action.localizedTitle)")
            }
            if effective.isExecutable, !service.actionAvailable(effective.action) {
                notice("Bu eylem şu anda kapalı. İlgili aracı veya modülü etkinleştir.")
            }
            if row.gesture == .threeFingerClick, service.clickTapFailed {
                notice("Trackpad tıklamaları alınamadı. Erişilebilirlik iznini kontrol edip yeniden dene.")
            }
            ForEach(service.conflicts.filter { $0.gesture == row.gesture }.sorted { $0.rawValue < $1.rawValue }) { conflict in
                conflictNote(conflict)
            }
        }
    }

    /// "Değiştirme" is the gesture turned off, as on Fare › Tuşlar; a profile adds the global assignment.
    private func actionPicker(_ row: GestureRow, _ binding: MouseButtonBinding?) -> some View {
        InputActionPicker(label: Text(verbatim: row.title), selection: Binding(get: { binding?.action ?? (application == nil ? .native : nil) }, set: { kind in
            let shortcut = service.settings.explicitBinding(for: row.gesture, application: application)?.shortcut
            service.settings.set(kind.map { .init($0, shortcut: shortcut) }, for: row.gesture, application: application)
        }), inheritTitle: application == nil ? nil : "Genel atamayı kullan")
        .accessibilityLabel(Text(verbatim: row.title))
        .accessibilityHint(Text(verbatim: row.detail ?? ""))
        .accessibilityIdentifier("trackpad.action." + row.gesture.rawValue)
    }

    // MARK: - Exclusions

    /// The same list as Fare › Kaydırma.
    private var exclusions: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            PocketSectionHeader("Dokunulmayacak uygulamalar", icon: "app.badge")
            ForEach(service.settings.excludedBundleIDs, id: \.self) { bundleID in
                let app = InstalledApp.named(bundleID)
                HStack(spacing: PocketSpacing.s) {
                    PocketAppIcon(url: app.url, size: 18)
                    Text(verbatim: app.name)
                    Spacer()
                    Button { service.settings.excludedBundleIDs.removeAll { $0 == bundleID } } label: {
                        Image(systemName: "minus.circle").frame(width: 28, height: 28).contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .help(Text("\(app.name) hariç tutmasını kaldır"))
                    .accessibilityLabel(Text("\(app.name) hariç tutmasını kaldır"))
                }
            }
            Button {
                let added = chooseApps(multiple: true).filter { !service.settings.excludedBundleIDs.contains($0) }
                // Sorted like the stored list, so the order never jumps after a relaunch.
                service.settings.excludedBundleIDs = (service.settings.excludedBundleIDs + added).sorted()
            } label: { Label("Uygulama Ekle…", systemImage: "plus") }
            Text("Örneğin kendi hareketlerini kullanan çizim ve harita uygulamaları.").font(.subheadline).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }

    private func chooseApps(multiple: Bool) -> [String] {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = multiple
        return panel.runModal() == .OK ? panel.urls.compactMap { Bundle(url: $0)?.bundleIdentifier } : []
    }

    // MARK: - Pointer

    private var pointerNote: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            PocketSectionHeader("İmleç", icon: "cursorarrow.motionlines")
            Text("Trackpad’in imleç hızı ve ivmesi yalnız Sistem Ayarları’ndan değişir; macOS bu ayarları başka uygulamalara açmıyor.")
                .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button("Sistem Ayarları…") { if let url = Self.settingsURL { NSWorkspace.shared.open(url) } }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }
}

/// An app's display name and location, looked up once per bundle identifier: the page redraws often and
/// Launch Services lookups are not free.
@MainActor private enum InstalledApp {
    struct Entry { let name: String; let url: URL? }
    private static var cache: [String: Entry] = [:]

    static func named(_ bundleID: String) -> Entry {
        if let entry = cache[bundleID] { return entry }
        let entry: Entry
        if bundleID == Bundle.main.bundleIdentifier {
            entry = Entry(name: Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "MacPocket", url: Bundle.main.bundleURL)
        } else {
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
            entry = Entry(name: url.map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? bundleID, url: url)
        }
        cache[bundleID] = entry
        return entry
    }
}

private extension TrackpadGestureGroup {
    var title: LocalizedStringKey {
        switch self {
        case .tap: "Dokunma"
        case .rotation: "Döndürme"
        case .pinch: "Kıstırma"
        case .side: "Dört parmakla sola ve sağa"
        }
    }

    var icon: String {
        switch self {
        case .tap: "hand.tap"
        case .rotation: "rotate.right"
        case .pinch: "hand.pinch"
        case .side: "arrow.left.and.right"
        }
    }
}
