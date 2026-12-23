import AppKit
import MacPocketCore
import MacPocketUI
import SwiftUI
import UniformTypeIdentifiers

struct MouseButtonsView: View {
    @ObservedObject private var service: MouseButtonService
    @State private var application: String?
    @State private var extra = MouseButtonInput(rawValue: 5)!
    @Environment(\.undoManager) private var undoManager
    init(service: MouseButtonService = .shared, initialApplication: String? = nil) {
        self.service = service
        _application = State(initialValue: initialApplication)
    }

    private var inputs: [MouseButtonInput] {
        let profile = application.flatMap { service.settings.profiles[$0] } ?? [:]
        let keys = Array(service.settings.bindings.keys) + Array(profile.keys)
        return Array(Set(MouseButtonInput.common + keys.compactMap { Int($0).flatMap(MouseButtonInput.init(rawValue:)) }
                         + (service.detected.map { [$0] } ?? []))).sorted { $0.rawValue < $1.rawValue }
    }
    /// Tab content of Fare → Tuşlar; the page supplies the heading, the scroll view and the module, permission and
    /// device states.
    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.l) {
            PocketFeatureSwitchCard(title: "Tuş atamalarını kullan",
                                    detail: "Yan tuşlara ve yan tekere eylem ata; her uygulama için ayrı seçim yap. Sol ve sağ tıklama değişmez.",
                                    isOn: $service.settings.enabled)
                .accessibilityIdentifier("mouse-buttons.enabled")
            if let failure = service.failure {
                VStack(alignment: .leading, spacing: PocketSpacing.s) {
                    PocketMessage(failure, tone: .warning)
                    Button("Yeniden Dene") { service.refreshPermission() }
                }
            }
            Group {
                assignments
                exclusions
            }
            .disabled(!service.settings.enabled)
            MouseClickFilterCard()
        }
        .onChange(of: service.settings) { SettingsUndo.mouseButtons.settingsChanged(service, undoManager: undoManager) }
        .onDisappear {
            service.stopCapture()
            service.recordingShortcut = false
            SettingsUndo.mouseButtons.pageLeft(service, undoManager: undoManager)
        }
    }

    private var assignments: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("Tuş atamaları", icon: "cursorarrow.click")
            ViewThatFits(in: .horizontal) {
                HStack { rowLabel("Profil"); profilePicker; Spacer(minLength: 4); profileButtons }
                VStack(alignment: .leading) { Text("Profil"); profilePicker; profileButtons }
            }
            if let application, service.settings.excludedBundleIDs.contains(application) {
                Label("Bu uygulama hariç tutuluyor; kayıtlı atamalar uygulanmaz.", systemImage: "info.circle").font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(inputs) { input in
                bindingRow(input)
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
            Text("Uygulama profilleri, değiştirmediğin tuşlarda genel atamaları kullanır. Kapalı MacPocket modüllerinin eylemleri uygulanmaz; o tuşun normal davranışı korunur. Geri ve ileri, uygulamanın Geri ve İleri menü komutlarını kullanır; olmayan uygulamada farenin geri ve ileri tuşu gibi davranır. Yan teker, hareket serisi başına bir kez tetikler.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading).pocketCard()
    }
    /// The label column every row of the card shares, so pickers line up under each other.
    private func rowLabel(_ title: LocalizedStringKey) -> some View {
        Text(title).frame(width: 130, alignment: .leading)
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
                Button("Profili Kaldır") { removeProfile(application) }
            }
        }
    }
    /// Undoable with ⌘Z like the Trackpad page's profile removal; the undo brings the profile back unselected.
    private func removeProfile(_ application: String) {
        var settings = service.settings
        settings.profiles[application] = nil
        self.application = nil
        SettingsUndo.mouseButtons.replace(service, with: settings, actionName: String(localized: "Profili Kaldır"), undoManager: undoManager)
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
            if application != nil && explicit == nil {
                Text("Genel atama: \(inherited.action.localizedTitle)").font(.caption).foregroundStyle(.secondary)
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
    private var exclusions: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            PocketSectionHeader("Dokunulmayacak uygulamalar", icon: "app.badge")
            ForEach(service.settings.excludedBundleIDs, id: \.self) { id in
                HStack {
                    Text(verbatim: InstalledApp.named(id).name)
                    Spacer()
                    Button { service.settings.excludedBundleIDs.removeAll { $0 == id } } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless).accessibilityLabel(Text("\(InstalledApp.named(id).name) hariç tutmasını kaldır"))
                }
            }
            Button("Uygulama Ekle…") {
                for id in chooseApps(multiple: true) where !service.settings.excludedBundleIDs.contains(id) { service.settings.excludedBundleIDs.append(id) }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).pocketCard()
    }
    private func chooseApps(multiple: Bool) -> [String] {
        service.stopCapture()
        return InstalledApp.choose(multiple: multiple)
    }
}
