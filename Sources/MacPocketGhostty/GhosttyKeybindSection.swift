import AppKit
import MacPocketCore
import MacPocketShared
import MacPocketUI
import SwiftUI

/// The person's shortcuts, then Ghostty's own, each of which can be changed or switched off.
struct GhosttyKeybindSection: View {
    private struct Editing: Identifiable {
        let id = UUID()
        var bind: GhosttyKeybind
        var replacing: GhosttyKeybind?
    }

    let model: GhosttyConfigModel
    @State private var search = ""
    @State private var editing: Editing?

    private func matches(_ bind: GhosttyKeybind) -> Bool {
        search.isEmpty || [bind.trigger, bind.action, bind.displayTrigger, GhosttyActionNames.title(bind.action) ?? ""].contains { $0.localizedStandardContains(search) }
    }

    var body: some View {
        let own = model.draft.keybinds
        let taken = Set(model.merged.keybinds.map(\.normalizedTrigger))
        GhosttyPage {
            HStack(spacing: PocketSpacing.m) {
                PocketSearchField("Kısayol veya eylem ara", text: $search).frame(maxWidth: 280)
                Spacer(minLength: 0)
                Button("Kısayol Ekle", systemImage: "plus") { editing = Editing(bind: GhosttyKeybind(trigger: "", action: "")) }
                    .buttonStyle(.pocketPrimary).disabled(!model.canEdit)
            }
            card("Senin kısayolların", icon: "person", count: own.count) {
                if own.isEmpty { Text("Henüz kendi kısayolun yok.").foregroundStyle(.secondary) }
                rows(own.filter(matches)) { bind in
                    Button("Düzenle") { editing = Editing(bind: bind, replacing: bind) }
                    Button("Sil", systemImage: "trash", role: .destructive) { model.remove(bind) }.labelStyle(.iconOnly).help("Sil")
                }
            }
            if !model.defaultKeybinds.isEmpty {
                card("Ghostty’nin kısayolları", icon: "terminal", count: model.defaultKeybinds.count) {
                    rows(model.defaultKeybinds.filter(matches), dimmed: taken) { bind in
                        if taken.contains(bind.normalizedTrigger) {
                            Text("Sen değiştirdin").font(.caption).foregroundStyle(.secondary)
                        } else {
                            Button("Düzenle") { editing = Editing(bind: GhosttyKeybind(trigger: bind.trigger, action: bind.action)) }
                            Button("Devre Dışı Bırak") { model.save(GhosttyKeybind(trigger: bind.trigger, action: "unbind"), replacing: nil) }
                        }
                    }
                }
            }
        }
        .sheet(item: $editing) { item in
            GhosttyKeybindEditor(model: model, bind: item.bind, replacing: item.replacing)
        }
    }

    private func card<Content: View>(_ title: LocalizedStringKey, icon: String, count: Int, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader(title, icon: icon) { Text(verbatim: "\(count)").monospacedDigit() }
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }

    private func rows<Actions: View>(_ binds: [GhosttyKeybind], dimmed: Set<String> = [], @ViewBuilder actions: @escaping (GhosttyKeybind) -> Actions) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(Array(binds.enumerated()), id: \.offset) { index, bind in
                if index > 0 { Divider() }
                HStack(spacing: PocketSpacing.m) {
                    Text(verbatim: bind.displayTrigger)
                        .font(.body.weight(.medium))
                        .frame(width: 130, alignment: .leading).lineLimit(1).truncationMode(.tail)
                        .help(bind.trigger)
                    VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                        Text(verbatim: GhosttyActionNames.title(bind.action) ?? bind.action)
                        if GhosttyActionNames.title(bind.action) != nil || !bind.chained.isEmpty {
                            Text(verbatim: ([bind.action] + bind.chained).joined(separator: " → ")).font(.caption.monospaced()).foregroundStyle(.secondary)
                                .lineLimit(1).truncationMode(.tail)
                        }
                    }
                    Spacer(minLength: PocketSpacing.m)
                    if bind.prefixes.contains(.global) { PocketStatusBadge(text: "Her yerde", systemImage: "globe", tone: .accent) }
                    if let table = bind.table { PocketStatusBadge(text: table) }
                    actions(bind).controlSize(.small).disabled(!model.canEdit)
                }
                .padding(.vertical, PocketSpacing.s)
                .opacity(dimmed.contains(bind.normalizedTrigger) ? 0.6 : 1)
            }
        }
    }
}

// MARK: - Editor

private struct GhosttyKeybindEditor: View {
    let model: GhosttyConfigModel
    let replacing: GhosttyKeybind?
    @State private var bind: GhosttyKeybind
    @State private var name: String
    @State private var parameter: String
    @State private var recorded: KeyCombo?
    @State private var search = ""
    @Environment(\.dismiss) private var dismiss

    init(model: GhosttyConfigModel, bind: GhosttyKeybind, replacing: GhosttyKeybind?) {
        self.model = model
        self.replacing = replacing
        _bind = State(initialValue: bind)
        _name = State(initialValue: bind.actionName)
        _parameter = State(initialValue: bind.parameter ?? "")
    }

    private var result: GhosttyKeybind {
        var copy = bind
        copy.trigger = bind.trigger.trimmingCharacters(in: .whitespaces)
        copy.action = name + (parameter.isEmpty ? "" : ":" + parameter)
        return copy
    }

    private var clash: GhosttyKeybind? {
        guard !bind.trigger.isEmpty else { return nil }
        let keys = result.normalizedTrigger
        return model.draft.keybinds.first { $0.normalizedTrigger == keys && $0.lines != replacing?.lines }
            ?? model.defaultKeybinds.first { $0.normalizedTrigger == keys && $0.action != result.action }
    }

    /// Ghostty refuses a sequence that should work everywhere.
    private var isSequenceEverywhere: Bool { bind.trigger.contains(">") && (bind.prefixes.contains(.global) || bind.prefixes.contains(.all)) }

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.l) {
            Text(replacing == nil ? "Kısayol ekle" : "Kısayolu düzenle").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
            keys
            action
            HStack {
                Spacer()
                Button("Vazgeç", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(replacing == nil ? "Ekle" : "Tamam") {
                    model.save(result, replacing: replacing)
                    dismiss()
                }
                .buttonStyle(.pocketPrimary)
                .keyboardShortcut(.defaultAction)
                .disabled(GhosttyKeybind(result.text) == nil || isSequenceEverywhere)
            }
        }
        .padding(PocketSpacing.xl)
        .frame(width: 560, height: 620)
    }

    private var keys: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            HStack(spacing: PocketSpacing.m) {
                KeyComboRecorder(combo: Binding(get: { recorded }, set: { combo in
                    recorded = combo
                    if let combo, let trigger = GhosttyKeyNaming.trigger(for: combo) { bind.trigger = trigger }
                }), requiresModifier: false, placeholder: "Tuşlara bas", accessibilityTitle: Text("Kısayolu kaydet"), noticeAlignment: .leading)
                TextField(text: $bind.trigger, prompt: Text(verbatim: "cmd+shift+d")) { Text("Tuş birleşimi") }
                    .labelsHidden().pocketRoundedTextField().font(.body.monospaced())
            }
            Text("Arka arkaya basılan tuşlar için araya > yaz: ctrl+a>n").font(.caption).foregroundStyle(.secondary)
            Toggle(isOn: prefix(.global)) {
                VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                    Text("Ghostty önde değilken de çalışsın")
                    Text("Ghostty’ye Erişilebilirlik izni gerekir.").font(.caption).foregroundStyle(.secondary)
                }
            }
            .pocketSwitchRow()
            Toggle("Yalnızca yapılabiliyorsa tuşu yakala", isOn: prefix(.performable)).pocketSwitchRow()
            if isSequenceEverywhere {
                PocketMessage("Ardışık tuşlar Ghostty önde değilken çalışamaz.", tone: .warning)
            } else if let clash {
                PocketMessage("Bu tuşlar şu anda \(GhosttyActionNames.title(clash.action) ?? clash.action) için kullanılıyor; seninki onun yerine geçer.", tone: .accent)
            }
        }
    }

    private func prefix(_ prefix: GhosttyKeybind.Prefix) -> Binding<Bool> {
        Binding(get: { bind.prefixes.contains(prefix) }, set: { if $0 { bind.prefixes.insert(prefix) } else { bind.prefixes.remove(prefix) } })
    }

    private var actions: [GhosttyAction] {
        let all = model.actions.isEmpty ? GhosttyActionNames.known.map { GhosttyAction(name: $0, documentation: "") } : model.actions
        let found = all.filter {
            search.isEmpty || $0.name.localizedStandardContains(search) || (GhosttyActionNames.title($0.name) ?? "").localizedStandardContains(search)
        }
        // The everyday ones first.
        return found.filter { GhosttyActionNames.title($0.name) != nil } + found.filter { GhosttyActionNames.title($0.name) == nil }
    }

    private var action: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            PocketSearchField("Eylem ara", text: $search)
            List(selection: Binding(get: { name }, set: { if let new = $0, new != name { name = new; parameter = "" } })) {
                ForEach(actions) { item in
                    HStack {
                        Text(verbatim: GhosttyActionNames.title(item.name) ?? item.name)
                        Spacer()
                        Text(verbatim: item.name).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                    .tag(item.name)
                }
            }
            .frame(minHeight: 130)
            .accessibilityLabel("Eylemler")
            HStack(spacing: PocketSpacing.m) {
                Text("Değer")
                TextField(text: $parameter, prompt: Text(verbatim: GhosttyActionNames.example(name) ?? "")) { Text("Değer") }
                    .labelsHidden().pocketRoundedTextField().font(.body.monospaced())
            }
            if let documentation = model.actions.first(where: { $0.name == name })?.documentation, !documentation.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: PocketSpacing.xs) {
                        Text("Ghostty’nin açıklaması (İngilizce)").font(.caption.weight(.medium))
                        Text(verbatim: documentation).font(.caption).textSelection(.enabled)
                    }
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 90)
            }
        }
    }
}

/// Turkish titles for the actions people bind most; the rest show Ghostty's own name.
enum GhosttyActionNames {
    static let known = ["new_split", "goto_split", "toggle_split_zoom", "equalize_splits", "resize_split", "new_tab", "new_window", "next_tab", "previous_tab",
                        "goto_tab", "close_surface", "close_tab", "toggle_quick_terminal", "toggle_command_palette", "toggle_fullscreen", "copy_to_clipboard",
                        "paste_from_clipboard", "increase_font_size", "decrease_font_size", "reset_font_size", "clear_screen", "start_search", "jump_to_prompt",
                        "scroll_to_top", "scroll_to_bottom", "scroll_page_up", "scroll_page_down", "reload_config", "open_config", "text", "unbind", "ignore"]

    static func title(_ action: String) -> String? {
        let name = String(action.prefix { $0 != ":" }), parameter = action.contains(":") ? String(action.drop { $0 != ":" }.dropFirst()) : ""
        return switch (name, parameter) {
        case ("new_split", "right"): String(localized: "Sağa böl")
        case ("new_split", "down"): String(localized: "Aşağı böl")
        case ("new_split", "left"): String(localized: "Sola böl")
        case ("new_split", "up"): String(localized: "Yukarı böl")
        case ("new_split", _): String(localized: "Terminali böl")
        case ("goto_split", _): String(localized: "Başka bölmeye geç")
        case ("toggle_split_zoom", _): String(localized: "Bölmeyi büyüt veya küçült")
        case ("equalize_splits", _): String(localized: "Bölmeleri eşitle")
        case ("resize_split", _): String(localized: "Bölmeyi yeniden boyutlandır")
        case ("new_tab", _): String(localized: "Yeni sekme")
        case ("new_window", _): String(localized: "Yeni pencere")
        case ("next_tab", _): String(localized: "Sonraki sekme")
        case ("previous_tab", _): String(localized: "Önceki sekme")
        case ("goto_tab", _): String(localized: "Numaralı sekmeye geç")
        case ("close_surface", _): String(localized: "Terminali kapat")
        case ("close_tab", _): String(localized: "Sekmeyi kapat")
        case ("toggle_quick_terminal", _): String(localized: "Hızlı terminali aç veya kapat")
        case ("toggle_command_palette", _): String(localized: "Komut paletini aç")
        case ("toggle_fullscreen", _): String(localized: "Tam ekran")
        case ("copy_to_clipboard", _): String(localized: "Kopyala")
        case ("paste_from_clipboard", _): String(localized: "Yapıştır")
        case ("increase_font_size", _): String(localized: "Yazıyı büyüt")
        case ("decrease_font_size", _): String(localized: "Yazıyı küçült")
        case ("reset_font_size", _): String(localized: "Yazı boyutunu sıfırla")
        case ("clear_screen", _): String(localized: "Ekranı temizle")
        case ("start_search", _): String(localized: "Terminalde ara")
        case ("jump_to_prompt", _): String(localized: "Önceki veya sonraki komuta atla")
        case ("scroll_to_top", _): String(localized: "En başa kaydır")
        case ("scroll_to_bottom", _): String(localized: "En sona kaydır")
        case ("scroll_page_up", _): String(localized: "Bir sayfa yukarı")
        case ("scroll_page_down", _): String(localized: "Bir sayfa aşağı")
        case ("reload_config", _): String(localized: "Config’i yeniden yükle")
        case ("open_config", _): String(localized: "Config’i aç")
        case ("text", _): String(localized: "Metin yaz")
        case ("unbind", _): String(localized: "Kısayol kapalı")
        case ("ignore", _): String(localized: "Tuşu yok say")
        default: nil
        }
    }

    static func example(_ name: String) -> String? {
        ["new_split": "right", "goto_split": "left", "resize_split": "up,10", "goto_tab": "1", "increase_font_size": "1", "decrease_font_size": "1",
         "copy_to_clipboard": "mixed", "jump_to_prompt": "-1", "text": "\\x15", "close_tab": "this"][name]
    }
}

/// A recorded combination in Ghostty's words.
enum GhosttyKeyNaming {
    private static let special: [UInt16: String] = [
        36: "enter", 48: "tab", 49: "space", 51: "backspace", 53: "escape", 117: "delete", 123: "arrow_left", 124: "arrow_right", 125: "arrow_down",
        126: "arrow_up", 115: "home", 119: "end", 116: "page_up", 121: "page_down", 122: "f1", 120: "f2", 99: "f3", 118: "f4", 96: "f5", 97: "f6",
        98: "f7", 100: "f8", 101: "f9", 109: "f10", 103: "f11", 111: "f12",
    ]

    /// `character` is what the key types on the current layout without modifiers: Ghostty matches on that.
    static func trigger(for combo: KeyCombo, character: (UInt16) -> String? = typed) -> String? {
        guard let key = special[combo.keyCode] ?? character(combo.keyCode) else { return nil }
        let modifiers: [(KeyCombo.Modifiers, String)] = [(.control, "ctrl"), (.option, "alt"), (.shift, "shift"), (.command, "cmd")]
        return (modifiers.filter { combo.modifiers.contains($0.0) }.map(\.1) + [key]).joined(separator: "+")
    }

    static func typed(_ keyCode: UInt16) -> String? {
        guard let event = CGEvent(keyboardEventSource: CGEventSource(stateID: .privateState), virtualKey: keyCode, keyDown: true),
              let text = NSEvent(cgEvent: event)?.charactersIgnoringModifiers, text.count == 1, let first = text.unicodeScalars.first,
              first.value > 0x20, first.value != 0x7F, !(0xF700...0xF8FF).contains(first.value) else { return nil }
        // `>` separates the steps of a sequence.
        return text == ">" ? nil : text
    }
}
