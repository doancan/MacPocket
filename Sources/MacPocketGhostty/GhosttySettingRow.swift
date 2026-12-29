import MacPocketShared
import MacPocketUI
import SwiftUI

extension GhosttySetting.Group {
    var title: LocalizedStringKey {
        switch self {
        case .colors: "Renkler"
        case .transparency: "Saydamlık"
        case .cursor: "Terminal imleci"
        case .fontShape: "Yazı"
        case .fontSpacing: "Aralıklar"
        case .window: "Pencere"
        case .tabs: "Sekmeler ve bölmeler"
        case .quickTerminal: "Hızlı terminal"
        case .scrolling: "Kaydırma"
        case .clipboard: "Pano"
        case .mouse: "Fare"
        case .keyboard: "Klavye"
        case .shell: "Kabuk"
        case .notifications: "Bildirimler"
        case .closing: "Kapatma ve güncelleme"
        }
    }

    var symbol: String {
        switch self {
        case .colors: "paintpalette"
        case .transparency: "square.on.square.dashed"
        case .cursor: "character.cursor.ibeam"
        case .fontShape: "textformat"
        case .fontSpacing: "arrow.up.and.down.text.horizontal"
        case .window: "macwindow"
        case .tabs: "rectangle.split.2x1"
        case .quickTerminal: "bolt"
        case .scrolling: "scroll"
        case .clipboard: "clipboard"
        case .mouse: "computermouse"
        case .keyboard: "keyboard"
        case .shell: "terminal"
        case .notifications: "bell"
        case .closing: "power"
        }
    }
}

/// One card of related settings.
struct GhosttySettingsCard<Header: View>: View {
    let model: GhosttyConfigModel
    let group: GhosttySetting.Group
    @ViewBuilder let header: Header

    var body: some View {
        let settings = model.settings(in: group)
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader(group.title, icon: group.symbol)
            header
            ForEach(Array(settings.enumerated()), id: \.element.id) { index, setting in
                if index > 0 { Divider() }
                GhosttySettingRow(model: model, setting: setting)
            }
        }
        .pocketCard()
    }
}

extension GhosttySettingsCard where Header == EmptyView {
    init(model: GhosttyConfigModel, group: GhosttySetting.Group) {
        self.init(model: model, group: group) { EmptyView() }
    }
}

/// A setting's title, what it needs to take effect, and its control.
struct GhosttySettingRow: View {
    let model: GhosttyConfigModel
    let setting: GhosttySetting

    private var value: String { model.value(of: setting) }
    private var binding: Binding<String> { Binding(get: { value }, set: { model.set(setting, to: $0) }) }

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            if case .features(let features) = setting.control {
                label
                VStack(alignment: .leading, spacing: PocketSpacing.s) { ForEach(features) { featureToggle($0) } }
                    .padding(.leading, PocketSpacing.m)
            } else {
                HStack(alignment: .center, spacing: PocketSpacing.m) {
                    label
                    Spacer(minLength: PocketSpacing.m)
                    control
                    resetButton
                }
            }
            if let other = model.overridingFile(setting.key) {
                Label("Bu ayarı daha sonra okunan \(other.url.lastPathComponent) belirliyor; buradaki değişiklik etkisiz kalır.", systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.secondary)
                    .help(other.url.path)
            }
        }
        .disabled(!model.canEdit)
    }

    private var label: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
            HStack(spacing: PocketSpacing.s) {
                Text(verbatim: setting.title)
                if model.isChanged(setting.key) {
                    Circle().fill(PocketTheme.accent).frame(width: 6, height: 6).accessibilityLabel("Kaydedilmedi")
                }
            }
            if let detail = setting.detail { caption(Text(verbatim: detail)) }
            switch setting.effect {
            case .now: EmptyView()
            case .newTerminals: caption(Text("Yeni açılan terminallerde geçerli olur."))
            case .restart: caption(Text("Ghostty yeniden başlayınca geçerli olur."))
            }
        }
        .help(setting.key)
    }

    private func caption(_ text: Text) -> some View {
        text.font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var control: some View {
        let title = Text(verbatim: setting.title)
        switch setting.control {
        case .toggle:
            Toggle(isOn: Binding(get: { value == "true" }, set: { model.set(setting, to: $0 ? "true" : "false") })) { title }
                .labelsHidden().pocketSwitch()
        case .choice(let choices):
            Picker(selection: binding) {
                ForEach(choices) { Text(verbatim: $0.title).tag($0.value) }
                // A value written by hand stays selectable as it is.
                if !choices.contains(where: { $0.value == value }) { Text(verbatim: value).tag(value) }
            } label: { title }
                .labelsHidden().fixedSize()
        case .slider(let scale): GhosttySlider(title: title, scale: scale, text: binding)
        case .text(let prompt): GhosttyTextField(title: title, prompt: prompt, value: binding).frame(width: 140)
        case .color: colorControl(title)
        case .features: EmptyView()
        }
    }

    @ViewBuilder private func colorControl(_ title: Text) -> some View {
        let shown = GhosttyColor(value)
        if shown == nil { (value.isEmpty ? Text("Temadan") : Text(verbatim: value)).font(.callout).foregroundStyle(.secondary) }
        ColorPicker(selection: Binding(get: { (shown ?? themeColor).color }, set: { picked in
            guard let color = NSColor(picked).usingColorSpace(.sRGB) else { return }
            func byte(_ part: CGFloat) -> UInt32 { UInt32((min(max(part, 0), 1) * 255).rounded()) }
            let new = GhosttyColor(hex: byte(color.redComponent) << 16 | byte(color.greenComponent) << 8 | byte(color.blueComponent))
            if new != (shown ?? themeColor) { model.set(setting, to: new.text) }
        }), supportsOpacity: false) { title }
            .labelsHidden()
    }

    private var themeColor: GhosttyColor {
        let theme = model.appliedTheme(dark: true)
        return switch setting.key {
        case "background": theme.background
        case "selection-background": theme.selection ?? theme.foreground
        case "cursor-color": theme.cursor ?? theme.foreground
        case "selection-foreground": theme.background
        default: theme.foreground
        }
    }

    private func featureToggle(_ feature: GhosttySetting.Feature) -> some View {
        Toggle(isOn: Binding(get: { GhosttyFeatureList.isOn(feature.name, in: model.value(setting.key), default: feature.isOnByDefault) },
                             set: { model.set(setting, to: GhosttyFeatureList.setting(feature.name, to: $0, in: model.value(setting.key))) })) {
            Text(verbatim: feature.title)
        }
        .pocketSwitchRow()
        .help(feature.name)
    }

    private var resetButton: some View {
        Button("Varsayılana dön", systemImage: "arrow.uturn.backward") { model.reset(setting.key) }
            .labelStyle(.iconOnly).buttonStyle(.borderless)
            .help("Varsayılana dön")
            .opacity(model.draft.contains(setting.key) ? 1 : 0)
            .disabled(!model.draft.contains(setting.key))
            .accessibilityHidden(!model.draft.contains(setting.key))
    }
}

/// A slider that writes only values a person would type, without a tick mark per step.
private struct GhosttySlider: View {
    let title: Text
    let scale: GhosttySetting.Scale
    @Binding var text: String

    var body: some View {
        let number = scale.number(text)
        HStack(spacing: PocketSpacing.s) {
            Slider(value: Binding(get: { min(max(number ?? scale.range.lowerBound, scale.range.lowerBound), scale.range.upperBound) }, set: { value in
                let new = scale.text((value / scale.step).rounded() * scale.step)
                if new != text { text = new }
            }), in: scale.range) { title }
                .labelsHidden().frame(width: 150)
            // What the file says, also when the slider cannot show it ("2,4").
            Text(verbatim: scale.unit.isEmpty ? text : "\(text) \(scale.unit)")
                .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                .frame(minWidth: 52, alignment: .trailing)
        }
    }
}

/// Saves on Return or when the field loses focus, so half-typed values never reach the draft.
struct GhosttyTextField: View {
    let title: Text
    let prompt: String
    @Binding var value: String
    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField(text: $text, prompt: Text(verbatim: prompt)) { title }
            .labelsHidden()
            .pocketRoundedTextField()
            .focused($isFocused)
            .onAppear { text = value }
            .onChange(of: value) { _, new in if !isFocused || new != text { text = new } }
            .onSubmit(commit)
            .onChange(of: isFocused) { _, focused in if !focused { commit() } }
    }

    private func commit() {
        let new = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if new != value { value = new }
    }
}
