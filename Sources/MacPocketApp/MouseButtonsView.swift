import AppKit
import MacPocketCore
import MacPocketUI
import SwiftUI
import UniformTypeIdentifiers

struct MouseButtonsView: View {
    /// The rows Settings search finds; each row below takes its label from its item.
    static let searchItems = [enabled, assignmentsItem] + buttonItems
    private static let enabled = SettingsSearchItem("mouse.buttons.enabled", section: "", title: "Tuş atamalarını kullan",
                                                    keywords: "side buttons remap yan tuş")
    private static let assignmentsItem = SettingsSearchItem("mouse.buttons.assignments", section: "", title: "Tuş atamaları",
                                                            keywords: "remap actions eylem")
    /// The buttons every mouse can have and the Logitech ones with a name of their own; a row that needs a connected
    /// mouse is found without it, too.
    private static let buttonItems = (MouseButtonInput.common + LogitechControlName.named.compactMap(MouseButtonInput.init(logitechControl:)))
        .map { input in
            SettingsSearchItem("mouse.buttons." + input.key, section: "Tuş atamaları", title: input.titleResource,
                               keywords: input.logitechControl == nil ? "button action eylem" : "button action eylem logitech")
        }

    @ObservedObject private var service: MouseButtonService
    @ObservedObject private var logitech: LogitechDeviceService
    /// Both tabs' settings: an app may leave the list through the other tab's part, such as by an import.
    @ObservedObject private var profiles: MouseAppProfiles
    @Binding private var application: String?
    @State private var extra = MouseButtonInput(rawValue: 5)!
    @Environment(\.undoManager) private var undoManager
    /// `application` is the profile being edited, shared with the Kaydırma tab.
    init(profiles: MouseAppProfiles = .shared, application: Binding<String?> = .constant(nil)) {
        self.profiles = profiles
        service = profiles.buttons
        logitech = profiles.buttons.logitech
        _application = application
    }

    private var inputs: [MouseButtonInput] {
        let profile = application.flatMap { service.settings.profiles[$0] } ?? [:]
        let keys = Array(service.settings.bindings.keys) + Array(profile.keys)
        return Array(Set(MouseButtonInput.common + logitech.inputs + keys.compactMap { Int($0).flatMap(MouseButtonInput.init(rawValue:)) }
                         + (service.detected.map { [$0] } ?? []))).sorted { $0.rawValue < $1.rawValue }
    }
    /// Tab content of Fare → Tuşlar; the page supplies the heading, the scroll view and the module, permission and
    /// device states.
    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.l) {
            PocketFeatureSwitchCard(title: Self.enabled.titleKey,
                                    detail: "Yan tuşlara ve yan tekere eylem ata; her uygulama için ayrı seçim yap. Sol ve sağ tıklama değişmez.",
                                    isOn: $service.settings.enabled)
                .accessibilityIdentifier("mouse-buttons.enabled")
                .settingsSearchAnchor(Self.enabled)
            if let failure = service.failure {
                VStack(alignment: .leading, spacing: PocketSpacing.s) {
                    PocketMessage(failure, tone: .warning)
                    Button("Yeniden Dene") { service.refreshPermission() }
                }
            }
            Group {
                AppProfilesCard(owner: profiles, settings: \.forButtons, undo: SettingsUndo.mouseButtons, text: .mouseButtons,
                                application: $application)
                assignments
            }
            .disabled(!service.settings.enabled)
            LogitechDevicesCard(service: logitech)
            MouseClickFilterCard()
        }
        .onChange(of: service.settings) { SettingsUndo.mouseButtons.settingsChanged(profiles, undoManager: undoManager) }
        .onChange(of: profiles.forButtons.listedApplications) { _, listed in
            // An undo or an import may remove the app being edited; its rows would otherwise bring the profile back.
            if let application, !listed.contains(application) { self.application = nil }
        }
        .onAppear { service.pageVisible = true }
        .onDisappear {
            service.pageVisible = false
            service.stopCapture()
            service.recordingShortcut = false
            SettingsUndo.mouseButtons.pageLeft(profiles, undoManager: undoManager)
        }
    }

    private var assignments: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            assignmentsHeader
            ForEach(inputs) { input in
                // By name: several Logitech controls are the same button to people.
                bindingRow(input).settingsSearchAnchor(Self.buttonItems.first { $0.title == input.localizedTitle })
                if input != inputs.last { Divider() }
            }
            HStack {
                rowLabel("Ek tuş")
                Picker("Ek tuş", selection: $extra) {
                    ForEach(MouseButtonInput.allCases.filter { !MouseButtonInput.common.contains($0) }) { input in
                        Text(input.localizedTitle).tag(input)
                    }
                }.labelsHidden().frame(maxWidth: 280, alignment: .leading)
                    .pocketMenuPicker()
                Button("Satır Ekle") { service.settings.set(.init(.native), for: extra, application: application) }
                    .disabled(inputs.contains(extra))
                Spacer(minLength: 0)
            }
            HStack {
                Button(service.capturing ? "Algılamayı İptal Et" : "Tuşu Algıla…") {
                    service.capturing ? service.stopCapture() : service.beginCapture()
                }
                if service.capturing { Text("10 saniye içinde bu pencerenin üzerinde bir yan tuşa bas veya yan tekeri çevir.").font(.caption).foregroundStyle(.secondary) }
                else if let detected = service.detected { Text(detected.localizedTitle).font(.caption).foregroundStyle(.secondary) }
            }
            Text("Kapalı MacPocket modüllerinin eylemleri uygulanmaz; o tuşun normal davranışı korunur. Geri ve ileri, uygulamanın Geri ve İleri menü komutlarını kullanır; olmayan uygulamada farenin geri ve ileri tuşu gibi davranır. Yan teker, hareket serisi başına bir kez tetikler.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading).pocketCard()
    }
    /// Names the profile the rows below edit; the list above chooses it.
    private var assignmentsHeader: some View {
        HStack(alignment: .firstTextBaseline, spacing: PocketSpacing.s) {
            PocketSectionHeader(Self.assignmentsItem.titleKey, icon: "cursorarrow.click")
                .settingsSearchAnchor(Self.assignmentsItem)
            Spacer(minLength: PocketSpacing.s)
            EditedProfileLabel(application: application)
        }
    }

    /// The label column every row of the card shares, so pickers line up under each other.
    private func rowLabel(_ title: LocalizedStringKey) -> some View {
        Text(title).frame(width: 130, alignment: .leading)
    }
    @ViewBuilder private func bindingRow(_ input: MouseButtonInput) -> some View {
        let explicit = service.settings.explicitBinding(for: input, application: application)
        let inherited = service.settings.bindings[input.key] ?? .init(.native)
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            ViewThatFits(in: .horizontal) {
                HStack { Text(input.localizedTitle).frame(width: 130, alignment: .leading); actionPicker(input, explicit); Spacer(minLength: 4); removeRow(input) }
                VStack(alignment: .leading) { Text(input.localizedTitle); HStack { actionPicker(input, explicit); removeRow(input) } }
            }
            if explicit?.action == .shortcut {
                KeyComboRecorder(combo: Binding(get: { service.settings.explicitBinding(for: input, application: application)?.shortcut }, set: {
                    service.settings.set(.init(.shortcut, shortcut: $0), for: input, application: application)
                }), allowsClearing: true, requiresModifier: false, recording: { service.recordingShortcut = $0 })
                .accessibilityLabel(Text("\(input.localizedTitle) kısayolu"))
                if explicit?.isExecutable != true { Text("Kısayol kaydedilene kadar bu tuş değiştirilmez.").font(.caption).foregroundStyle(.secondary) }
            }
            if application != nil {
                // Which rows the profile changes and which it takes from the global assignments.
                if explicit == nil {
                    Label("Genel atamadan: \(inherited.action.localizedTitle)", systemImage: "arrow.turn.down.right")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Label("Bu uygulamaya özel · genel atama: \(inherited.action.localizedTitle)", systemImage: "pencil")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            let effective = explicit ?? inherited
            if !service.actionAvailable(effective.action) {
                Label("Bu eylem şu anda kapalı. İlgili aracı veya modülü etkinleştir.", systemImage: "info.circle").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    private func actionPicker(_ input: MouseButtonInput, _ binding: MouseButtonBinding?) -> some View {
        InputActionPicker(label: Text("\(input.localizedTitle) eylemi"), selection: Binding(get: { binding?.action ?? (application == nil ? .native : nil) }, set: { kind in
            let shortcut = service.settings.explicitBinding(for: input, application: application)?.shortcut
            service.settings.set(kind.map { .init($0, shortcut: shortcut) }, for: input, application: application)
        }), inheritTitle: application == nil ? nil : "Genel atamayı kullan")
        .accessibilityLabel(Text("\(input.localizedTitle) eylemi"))
        .accessibilityIdentifier("mouse-buttons.action." + input.key)
    }
    @ViewBuilder private func removeRow(_ input: MouseButtonInput) -> some View {
        if !MouseButtonInput.common.contains(input), service.settings.explicitBinding(for: input, application: application) != nil || service.detected == input {
            Button {
                service.settings.set(nil, for: input, application: application)
                service.clearDetected(input)
            } label: { Image(systemName: "minus.circle") }
                .buttonStyle(.borderless).accessibilityLabel(Text("\(input.localizedTitle) atamasını kaldır"))
        }
    }
}
