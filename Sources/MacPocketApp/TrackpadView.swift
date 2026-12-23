import AppKit
import MacPocketCore
import MacPocketUI
import SwiftUI

/// Tools → Trackpad: actions for taps, rotation, pinch and four-finger swipes, per app like the mouse buttons.
/// Pointer speed and acceleration stay in System Settings: trackpad services refuse those properties without an
/// Apple entitlement.
struct TrackpadView: View {
    /// The rows Settings search finds; each row below takes its label from its item.
    static let searchItems = [
        enabled, rotationSensitivity, repeatsRotation, pinchFingers, pinchDistance, blocksZoom, sideGesture, swipeDistance,
        invertsSwipe, blocksSpaces
    ]
        + TrackpadGestureGroup.allCases.map(\.item) + TrackpadGeneralCard.searchItems
    private static let enabled = SettingsSearchItem("trackpad.enabled", section: "", title: "Trackpad hareketlerini kullan",
                                                    keywords: "gestures hareket")
    private static let rotationSensitivity = SettingsSearchItem("trackpad.rotationSensitivity", section: "Döndürme", title: "Hassasiyet",
                                                                keywords: "rotate sensitivity")
    private static let repeatsRotation = SettingsSearchItem("trackpad.rotationRepeat", section: "Döndürme", title: "Döndürdükçe tekrarla",
                                                            keywords: "rotate continuous")
    private static let pinchFingers = SettingsSearchItem("trackpad.pinchFingers", section: "Kıstırma", title: "Parmak sayısı",
                                                         keywords: "pinch fingers two three iki üç")
    private static let pinchDistance = SettingsSearchItem("trackpad.pinchDistance", section: "Kıstırma", title: "Kıstırma mesafesi",
                                                          keywords: "pinch distance")
    private static let blocksZoom = SettingsSearchItem("trackpad.blockZoom", section: "Kıstırma",
                                                       title: "macOS’in yakınlaştırmasını engelle", keywords: "zoom block")
    private static let sideGesture = SettingsSearchItem("trackpad.side", section: "Dört parmakla sola ve sağa", title: "Hareket türü",
                                                        keywords: "four finger swipe tap dokunma kaydırma")
    private static let swipeDistance = SettingsSearchItem("trackpad.swipeDistance", section: "Dört parmakla sola ve sağa",
                                                          title: "Kaydırma mesafesi", keywords: "swipe distance")
    private static let invertsSwipe = SettingsSearchItem("trackpad.invert", section: "Dört parmakla sola ve sağa", title: "Yönü ters çevir",
                                                         keywords: "invert reverse direction")
    private static let blocksSpaces = SettingsSearchItem("trackpad.blockSpaces", section: "Dört parmakla sola ve sağa",
                                                         title: "macOS’in masaüstü geçişini engelle", keywords: "spaces swipe block")

    @ObservedObject private var service: TrackpadGestureService
    @ObservedObject private var devices = PointerDeviceMonitor.shared
    @ObservedObject private var runtime = PocketModuleRuntime.shared
    @State private var interest = PointerDeviceInterest()
    /// The profile being edited; nil edits the global assignments.
    @State private var application: String?
    /// What the shown profile's tab and sidebar commands run in its app; loaded only while a profile is shown.
    @State private var commandPreviews: (request: PreviewRequest, previews: [AppCommand: TrackpadCommandPreviewState])?
    /// Counts app launches and quits while the page is shown, so a profile's previews follow its app opening.
    @State private var applicationsChanged = 0
    @Environment(\.undoManager) private var undoManager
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
                    // Belongs to the Fare Kaydırma ve İmleç module, so it shows whatever this page's module does.
                    ScrollDirectionCard()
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
        // The options are shown beside the assignments for all apps only.
        .onSettingsSearch(of: Self.searchItems) { _ in application = nil }
        .onAppear {
            interest.begin()
            service.refreshEnvironment()
        }
        .onDisappear {
            interest.end()
            SettingsUndo.trackpad.pageLeft(service, undoManager: undoManager)
        }
        .task(id: PreviewLoad(request: previewRequest, applicationsChanged: applicationsChanged)) { await loadCommandPreviews(previewRequest) }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in
            if application != nil { applicationsChanged += 1 }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in
            if application != nil { applicationsChanged += 1 }
        }
        .onChange(of: service.settings) { SettingsUndo.trackpad.settingsChanged(service, undoManager: undoManager) }
        .onChange(of: service.settings.listedApplications) { _, listed in
            // An undo or an import may remove the app being edited.
            if let application, !listed.contains(application) { self.application = nil }
        }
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
        PocketFeatureSwitchCard(title: Self.enabled.titleKey,
                                detail: "Yalnızca eylem seçtiğin hareketler çalışır. Kaydırma, sıradan tıklamalar ve Pencere Geçişi hareketleri etkilenmez.",
                                isOn: $service.settings.enabled)
            .accessibilityIdentifier("trackpad.enabled")
            .settingsSearchAnchor(Self.enabled)
        if service.settings.enabled, !service.trusted { accessibilityWarning }
        if !service.isAvailable {
            PocketMessage("Bu Mac’te dokunma algılama kullanılamıyor; trackpad dokunuşları okunamadı.", tone: .warning)
        }
        TrackpadPauseBanner(service: service)
        TrackpadGeneralCard(service: service)
        TrackpadPlaygroundView(service: service)
        Group {
            AppProfilesCard(owner: service, settings: \.settings, undo: SettingsUndo.trackpad, text: .trackpad, application: $application)
            ForEach(TrackpadGestureGroup.allCases) { group in groupCard(group) }
        }
        .disabled(!service.settings.enabled)
    }

    /// The switch is on but nothing can run: said next to the switch, not only in the heading's permission card.
    private var accessibilityWarning: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            PocketMessage("Erişilebilirlik izni olmadan hiçbir hareket çalışmaz ve uygulama komutları gösterilemez.", tone: .warning)
            Button("Erişilebilirlik Ayarlarını Aç…") {
                if let url = URL(string: PocketPermissionCard.accessibilitySettingsURL) { NSWorkspace.shared.open(url) }
            }
            .help(Text("Sistem Ayarları › Gizlilik ve Güvenlik › Erişilebilirlik’i açar."))
            .accessibilityIdentifier("trackpad.openAccessibility")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Gesture groups

    private func groupCard(_ group: TrackpadGestureGroup) -> some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader(group.item.titleKey, icon: group.icon).settingsSearchAnchor(group.item)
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
            optionRow(Self.rotationSensitivity.titleKey) {
                Picker(Self.rotationSensitivity.title, selection: $service.settings.rotationSensitivity) {
                    ForEach(TrackpadRotationSensitivity.allCases) { Text($0.localizedTitle).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                .help(Text("Her adım için \(Int(service.settings.rotationSensitivity.degreesPerStep))° döndür."))
            }
            .settingsSearchAnchor(Self.rotationSensitivity)
        case .pinch:
            optionRow(Self.pinchFingers.titleKey) {
                Picker(Self.pinchFingers.title, selection: $service.settings.pinchFingers) {
                    Text("İki parmak").tag(2)
                    Text("Üç parmak").tag(3)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            .settingsSearchAnchor(Self.pinchFingers)
            optionRow(Self.pinchDistance.titleKey) {
                distancePicker(Self.pinchDistance.titleKey, selection: $service.settings.pinchDistance)
                    .help(Text("Parmakların ne kadar yaklaşıp uzaklaşınca kıstırma sayılacağı."))
            }
            .settingsSearchAnchor(Self.pinchDistance)
        case .side:
            optionRow(Self.sideGesture.titleKey) {
                Picker(Self.sideGesture.title, selection: $service.settings.sideGesture) {
                    ForEach(TrackpadSideGesture.allCases) { Text($0.localizedTitle).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            .settingsSearchAnchor(Self.sideGesture)
            if service.settings.sideGesture == .swipe {
                optionRow(Self.swipeDistance.titleKey) {
                    distancePicker(Self.swipeDistance.titleKey, selection: $service.settings.swipeDistance)
                        .help(Text("Dört parmağın ne kadar kayınca kaydırma sayılacağı."))
                }
                .settingsSearchAnchor(Self.swipeDistance)
            }
        }
    }

    private func distancePicker(_ title: LocalizedStringKey, selection: Binding<TrackpadGestureDistance>) -> some View {
        Picker(title, selection: selection) {
            ForEach(TrackpadGestureDistance.allCases) { Text($0.localizedTitle).tag($0) }
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
        .accessibilityLabel(Text(title))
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
            optionSwitch(Self.repeatsRotation.titleKey, isOn: $service.settings.continuousRotation, enabled: service.settings.isAssigned(.rotation))
                .settingsSearchAnchor(Self.repeatsRotation)
        case .pinch where service.settings.pinchFingers == 2:
            Divider()
            optionSwitch(Self.blocksZoom.titleKey,
                         detail: "İki yöne de eylem atadığın uygulamalarda. Hareketi ⌘ basılıyken başlatırsan eylem yerine macOS yakınlaştırır.",
                         isOn: $service.settings.blockSystemZoom, enabled: service.settings.isAssigned(.pinch))
                .settingsSearchAnchor(Self.blocksZoom)
            motionTapNotice(.zoom)
        case .side where service.settings.sideGesture == .swipe:
            let swipes = service.settings.isAssigned(.swipeLeft) || service.settings.isAssigned(.swipeRight)
            Divider()
            optionSwitch(Self.invertsSwipe.titleKey, isOn: $service.settings.invertSwipe, enabled: swipes)
                .settingsSearchAnchor(Self.invertsSwipe)
            Divider()
            optionSwitch(Self.blocksSpaces.titleKey,
                         detail: "İki yöne de eylem atadığın uygulamalarda. Hareketi ⌘ basılıyken başlatırsan eylem yerine macOS masaüstü değiştirir.",
                         isOn: $service.settings.blockSystemSpacesSwipe, enabled: swipes)
                .settingsSearchAnchor(Self.blocksSpaces)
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
                    // The message is read just before; no hint repeats it.
                    .accessibilityLabel(Text("Trackpad ayarlarını aç"))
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
                }), allowsClearing: true, requiresModifier: false, placeholder: "Kısayol kaydet",
                   accessibilityTitle: Text("\(row.title) kısayolu"))
                if explicit?.isExecutable != true {
                    notice("Kısayol kaydedilene kadar bu hareket bir şey yapmaz.")
                }
            }
            if application != nil && explicit == nil {
                note("Genel atama: \(inherited.action.localizedTitle)")
            }
            commandPreviewLine(for: effective)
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

    // MARK: - Command preview

    private struct PreviewRequest: Equatable {
        let application: String
        let commands: Set<AppCommand>
    }

    private struct PreviewLoad: Equatable {
        let request: PreviewRequest?
        let applicationsChanged: Int
    }

    /// The shown profile and the app commands its rows run there; nil while the global assignments are shown.
    private var previewRequest: PreviewRequest? {
        guard let application else { return nil }
        let commands = TrackpadGesture.allCases.compactMap { gesture -> AppCommand? in
            guard service.settings.isActive(gesture),
                  case .appCommand(let command) = service.settings.assignedBinding(for: gesture, application: application).effect else { return nil }
            return command
        }
        return PreviewRequest(application: application, commands: Set(commands))
    }

    private func loadCommandPreviews(_ request: PreviewRequest?) async {
        guard let request else {
            commandPreviews = nil
            return
        }
        let previews = await service.commandPreviewer.previews(for: request.application, commands: request.commands)
        guard !Task.isCancelled else { return }
        commandPreviews = (request, previews)
    }

    /// In a profile: what a tab or sidebar command runs in that app.
    @ViewBuilder private func commandPreviewLine(for binding: MouseButtonBinding) -> some View {
        // Answers belong to the app they were read for: another profile's never show while this one's load.
        if let application, case .appCommand(let command) = binding.effect,
           let text = commandPreview(command, in: application)?.localizedText {
            Label { Text(verbatim: text) } icon: { Image(systemName: "arrow.turn.down.right") }
                .labelStyle(.titleAndIcon)
                .font(.subheadline).foregroundStyle(.secondary)
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(Text("Bu uygulamada: \(text)"))
        }
    }

    /// Without Accessibility no menu can be read, so the row says why instead of staying empty.
    private func commandPreview(_ command: AppCommand, in application: String) -> TrackpadCommandPreviewState? {
        guard service.trusted else { return .needsAccessibility }
        guard let loaded = commandPreviews, loaded.request.application == application else { return nil }
        return loaded.previews[command]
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
    /// The group's card in Settings search: its rows, where an action is chosen, have changing names.
    var item: SettingsSearchItem {
        switch self {
        case .tap: SettingsSearchItem("trackpad.tap", section: "", title: "Dokunma", keywords: "tap click three four fingers üç dört parmakla dokun tıkla eylem")
        case .rotation: SettingsSearchItem("trackpad.rotation", section: "", title: "Döndürme", keywords: "rotate saat yönünde döndür eylem")
        case .pinch: SettingsSearchItem("trackpad.pinch", section: "", title: "Kıstırma", keywords: "pinch parmakları birleştir ayır eylem")
        case .side: SettingsSearchItem("trackpad.sideGestures", section: "", title: "Dört parmakla sola ve sağa", keywords: "swipe four fingers kaydır eylem")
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
