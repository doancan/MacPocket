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
    @State private var trusted = AXIsProcessTrusted()
    /// The profile being edited; nil edits the global assignments.
    @State private var application: String?
    private static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.Trackpad-Settings.extension")
    /// The title column every gesture row shares, so pickers line up under each other.
    private static let titleColumnWidth: CGFloat = 230

    init(service: TrackpadGestureService = .shared, initialApplication: String? = nil) {
        self.service = service
        _application = State(initialValue: initialApplication)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.l) {
            PocketPageHeading(title: "Trackpad", subtitle: "Dokunma, döndürme, kıstırma ve kaydırmaya eylem ata; her uygulama için ayrı seç.",
                              icon: "rectangle.and.hand.point.up.left") {
                EmptyView()
            } summary: {
                if !trusted {
                    PocketPermissionCard.accessibility(granted: false, detail: "Hareketleri eyleme çevirmek için.")
                }
                deviceStatus
            }
            ScrollView {
                VStack(alignment: .leading, spacing: PocketSpacing.l) {
                    if !runtime.available.contains(.trackpad) {
                        PocketModuleOffCard(module: .trackpad)
                    } else {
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
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            trusted = AXIsProcessTrusted()
            service.refreshEnvironment()
        }
    }

    @ViewBuilder private var deviceStatus: some View {
        if devices.trackpads.isEmpty {
            PocketMessage("Trackpad bulunamadı. Ayarların kaydedilir ve bir trackpad bağlanınca uygulanır.", tone: .neutral)
        } else {
            VStack(alignment: .leading, spacing: PocketSpacing.s) {
                ForEach(devices.trackpads) { trackpad in
                    HStack(spacing: PocketSpacing.s) {
                        Image(systemName: "rectangle.and.hand.point.up.left").foregroundStyle(.secondary).accessibilityHidden(true)
                        Text(verbatim: trackpad.name)
                        Spacer(minLength: PocketSpacing.m)
                        PocketStatusBadge(text: "Bağlı", systemImage: "checkmark.circle", tone: .success)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .pocketCard(padding: PocketSpacing.m)
        }
    }

    @ViewBuilder private var gestures: some View {
        PocketFeatureSwitchCard(title: "Trackpad hareketlerini kullan",
                                detail: "Yalnız açtığın hareketler çalışır. Kaydırma, tıklama ve Pencere Geçişi hareketleri etkilenmez.",
                                isOn: $service.settings.enabled)
            .accessibilityIdentifier("trackpad.enabled")
        if !service.isAvailable {
            PocketMessage("Bu Mac’te dokunma algılama kullanılamıyor; trackpad dokunuşları okunamadı.", tone: .warning)
        }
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
                HStack { Text("Profil").frame(width: 130, alignment: .leading); profilePicker; Spacer(minLength: 4); profileButtons.fixedSize() }
                VStack(alignment: .leading) { Text("Profil"); profilePicker; profileButtons }
            }
            if let application {
                if service.settings.excludedBundleIDs.contains(application) {
                    Label("Bu uygulama hariç tutuluyor; kayıtlı atamalar uygulanmaz.", systemImage: "info.circle")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Text("Değiştirmediğin hareketler genel atamayı kullanır. Hassasiyet, parmak sayısı ve yöntem tüm uygulamalarda aynıdır.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }

    private var profilePicker: some View {
        Picker("Profil", selection: $application) {
            Text("Tüm uygulamalar").tag(nil as String?)
            ForEach(service.settings.profiles.keys.sorted(), id: \.self) { id in Text(verbatim: appName(id)).tag(Optional(id)) }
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
            ViewThatFits(in: .horizontal) {
                PocketSectionHeader(group.title, icon: group.icon) { if application == nil { primaryOption(for: group) } }
                VStack(alignment: .leading, spacing: PocketSpacing.s) {
                    PocketSectionHeader(group.title, icon: group.icon)
                    if application == nil { primaryOption(for: group) }
                }
            }
            let rows = rows(for: group)
            ForEach(rows) { row in
                gestureRow(row)
                if row.id != rows.last?.id { Divider() }
            }
            if application == nil { secondaryOptions(for: group) }
            footnote(for: group)
            ForEach(service.conflicts.filter { $0.group == group && $0.gesture == nil }.sorted { $0.rawValue < $1.rawValue }) { conflict in
                conflictNote(conflict)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }

    /// The option that shapes the whole group, beside its heading.
    @ViewBuilder private func primaryOption(for group: TrackpadGestureGroup) -> some View {
        switch group {
        case .tap:
            EmptyView()
        case .rotation:
            HStack(spacing: PocketSpacing.s) {
                Text("Hassasiyet").accessibilityHidden(true)
                Picker("Hassasiyet", selection: $service.settings.rotationSensitivity) {
                    ForEach(TrackpadRotationSensitivity.allCases) { Text($0.localizedTitle).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                .help(Text("Her adım için \(Int(service.settings.rotationSensitivity.degreesPerStep))° döndür."))
            }
        case .pinch:
            Picker("Parmak sayısı", selection: $service.settings.pinchFingers) {
                Text("İki parmak").tag(2)
                Text("Üç parmak").tag(3)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
        case .side:
            Picker("Yöntem", selection: $service.settings.sideGesture) {
                ForEach(TrackpadSideGesture.allCases) { Text($0.localizedTitle).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
        }
    }

    /// Fine-tuning switches, below the rows they change.
    @ViewBuilder private func secondaryOptions(for group: TrackpadGestureGroup) -> some View {
        switch group {
        case .rotation:
            Divider()
            optionSwitch("Çevirmeye devam ettikçe adım at", isOn: $service.settings.continuousRotation)
        case .side where service.settings.sideGesture == .swipe:
            Divider()
            optionSwitch("Yönü ters çevir", isOn: $service.settings.invertSwipe)
        default:
            EmptyView()
        }
    }

    private func optionSwitch(_ title: LocalizedStringKey, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) { Text(title) }
            .pocketSwitchRow()
            .accessibilityLabel(Text(title))
    }

    @ViewBuilder private func footnote(for group: TrackpadGestureGroup) -> some View {
        switch group {
        case .tap where service.settings.sideGesture == .halfTaps:
            note("Dört parmakla dokunma, “Sola ve sağa” bölümünde sol ve sağ yarıya ayrıldı.")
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

    private func note(_ text: LocalizedStringKey) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func conflictNote(_ conflict: TrackpadGestureConflict) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: PocketSpacing.s) {
                conflictLabel(conflict)
                Spacer(minLength: PocketSpacing.s)
                conflictButton(conflict)
            }
            VStack(alignment: .leading, spacing: PocketSpacing.xs) {
                conflictLabel(conflict)
                conflictButton(conflict)
            }
        }
    }

    private func conflictLabel(_ conflict: TrackpadGestureConflict) -> some View {
        // A warning to act on: full-contrast text (secondary measured 3.95:1 on the light card), calm icon.
        Label { Text(conflict.localizedMessage) } icon: { Image(systemName: "info.circle").foregroundStyle(.secondary) }
            .font(.caption).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func conflictButton(_ conflict: TrackpadGestureConflict) -> some View {
        if conflict.isSystemSetting {
            Button("Sistem Ayarları…") { if let url = Self.settingsURL { NSWorkspace.shared.open(url) } }
                .buttonStyle(.borderless).font(.caption)
        }
    }

    // MARK: - Rows

    private struct GestureRow: Identifiable {
        let gesture: TrackpadGesture
        let title: String
        let detail: String
        var id: TrackpadGesture { gesture }
    }

    private func rows(for group: TrackpadGestureGroup) -> [GestureRow] {
        let settings = service.settings
        let twoFingers = settings.pinchFingers == 2
        switch group {
        case .tap:
            let tap = String(localized: "Parmaklar kaymadan dokunup kaldır.")
            return [GestureRow(gesture: .threeFingerTap, title: String(localized: "Üç parmakla dokun"), detail: tap)]
                + (settings.isActive(.fourFingerTap) ? [GestureRow(gesture: .fourFingerTap, title: String(localized: "Dört parmakla dokun"), detail: tap)] : [])
        case .rotation:
            return [GestureRow(gesture: .rotateClockwise, title: String(localized: "Saat yönünde döndür"),
                               detail: String(localized: "İki parmağı saat yönünde çevir.")),
                    GestureRow(gesture: .rotateCounterClockwise, title: String(localized: "Saatin tersine döndür"),
                               detail: String(localized: "İki parmağı saatin tersine çevir."))]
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

    @ViewBuilder private func gestureRow(_ row: GestureRow) -> some View {
        let explicit = service.settings.explicitBinding(for: row.gesture, application: application)
        let inherited = service.settings.bindings[row.gesture.rawValue] ?? .init(.native)
        let effective = explicit ?? inherited
        // Globally a switch turns the gesture on with its suggested action and the picker appears; in a profile
        // the picker alone chooses between the global assignment, nothing and an action, as for mouse buttons.
        let isOn = application == nil && explicit.map { $0.action != .native } == true
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: PocketSpacing.m) {
                    rowTitle(row).frame(width: Self.titleColumnWidth, alignment: .leading)
                    if isOn || application != nil { actionPicker(row, explicit) }
                    Spacer(minLength: 0)
                    if application == nil { gestureSwitch(row, isOn: isOn) }
                }
                VStack(alignment: .leading, spacing: PocketSpacing.s) {
                    HStack(spacing: PocketSpacing.m) {
                        rowTitle(row)
                        Spacer(minLength: 0)
                        if application == nil { gestureSwitch(row, isOn: isOn) }
                    }
                    if isOn || application != nil { actionPicker(row, explicit) }
                }
            }
            if explicit?.action == .shortcut {
                KeyComboRecorder(combo: Binding(get: { service.settings.explicitBinding(for: row.gesture, application: application)?.shortcut }, set: {
                    service.settings.set(.init(.shortcut, shortcut: $0), for: row.gesture, application: application)
                }), allowsClearing: true, requiresModifier: false)
                .accessibilityLabel(Text("\(row.title) kısayolu"))
                if explicit?.isExecutable != true {
                    note("Kısayol kaydedilene kadar bu hareket bir şey yapmaz.")
                }
            }
            if application != nil && explicit == nil {
                note("Genel atama: \(inherited.action.localizedTitle)")
            }
            ForEach(service.conflicts.filter { $0.gesture == row.gesture }.sorted { $0.rawValue < $1.rawValue }) { conflict in
                conflictNote(conflict)
            }
            if effective.isExecutable, !service.actionAvailable(effective.action) {
                Label("Bu eylem şu anda kapalı. İlgili aracı veya modülü etkinleştir.", systemImage: "info.circle")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func gestureSwitch(_ row: GestureRow, isOn: Bool) -> some View {
        Toggle(isOn: Binding(get: { isOn }, set: { on in
            service.settings.set(on ? .init(row.gesture.suggestedAction) : nil, for: row.gesture, application: nil)
        })) { Text(verbatim: row.title) }
            .pocketSwitchRow().labelsHidden()
            .accessibilityLabel(Text(verbatim: row.title))
            .accessibilityIdentifier("trackpad.switch." + row.gesture.rawValue)
    }

    private func rowTitle(_ row: GestureRow) -> some View {
        VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
            Text(verbatim: row.title)
            Text(verbatim: row.detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func actionPicker(_ row: GestureRow, _ binding: MouseButtonBinding?) -> some View {
        InputActionPicker(label: Text("\(row.title) eylemi"), selection: Binding(get: { binding?.action }, set: { kind in
            let shortcut = service.settings.explicitBinding(for: row.gesture, application: application)?.shortcut
            // Globally "Değiştirme" is the switch turned off: the slot goes back to absent.
            let cleared = application == nil && (kind == nil || kind == .native)
            service.settings.set(cleared ? nil : kind.map { .init($0, shortcut: shortcut) }, for: row.gesture, application: application)
        }), inheritTitle: application == nil ? nil : "Genel atamayı kullan")
        .accessibilityLabel(Text("\(row.title) eylemi"))
        .accessibilityIdentifier("trackpad.action." + row.gesture.rawValue)
    }

    // MARK: - Exclusions

    private var exclusions: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            PocketSectionHeader("Dokunulmayacak uygulamalar", icon: "app.badge")
            ForEach(service.settings.excludedBundleIDs, id: \.self) { id in
                HStack {
                    Text(verbatim: appName(id))
                    Spacer()
                    Button { service.settings.excludedBundleIDs.removeAll { $0 == id } } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless).accessibilityLabel(Text("\(appName(id)) hariç tutmasını kaldır"))
                }
            }
            Button("Uygulama Ekle…") {
                for id in chooseApps(multiple: true) where !service.settings.excludedBundleIDs.contains(id) { service.settings.excludedBundleIDs.append(id) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }

    private func appName(_ id: String) -> String {
        if id == Bundle.main.bundleIdentifier { return Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "MacPocket" }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? id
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

private extension TrackpadGestureGroup {
    var title: LocalizedStringKey {
        switch self {
        case .tap: "Dokunma"
        case .rotation: "Döndürme"
        case .pinch: "Kıstırma"
        case .side: "Sola ve sağa"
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
