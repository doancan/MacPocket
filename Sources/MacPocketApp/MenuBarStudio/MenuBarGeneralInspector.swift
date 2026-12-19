import MacPocketCore
import MacPocketUI
import SwiftUI

/// Layout-wide options in four compact groups: the menu bar, every item at once, the grouped icon and its panel.
/// One line per option with a pop-up menu or a switch; explanations live in the tooltips.
struct MenuBarGeneralInspector: View {
    @Bindable var model: PocketModel
    let provider: MenuBarImageProvider
    let surface: MenuBarSurface
    @ObservedObject var store: MenuBarSettingsStore
    @State private var confirmsReset = false

    private var preferences: MenuBarPreferences { store.preferences }

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            menuBarGroup
            allItemsGroup
            if preferences.layout == .grouped {
                groupedIconGroup
                panelGroup
            }
            HStack {
                Spacer()
                Button("Tüm Ayarları Sıfırla…", role: .destructive) { confirmsReset = true }
                    .controlSize(.small)
            }
        }
        .confirmationDialog("Menü çubuğu ayarları sıfırlansın mı?", isPresented: $confirmsReset, titleVisibility: .visible) {
            Button("Hepsini Sıfırla", role: .destructive) { store.resetAll() }
        } message: { Text("Düzen, sıra, açık modüller ve her modülün görünümü varsayılana döner. Menü çubuğu görünürlüğü korunur.") }
    }

    // MARK: Menu bar

    private var menuBarGroup: some View {
        CompactGroup(title: "Menü çubuğu", icon: "menubar.rectangle") {
            CompactRow("Menü çubuğunda göster") {
                Toggle("Menü çubuğunda göster", isOn: $store.preferences.visible).pocketSwitch().labelsHidden()
            }
            CompactRow("Yerleşim", help: preferences.layout == .grouped
                       ? LocalizedStringKey("Tek simge; modüller açılır panelin sekmelerinde. İstediğin modül kendi öğesini de alabilir.")
                       : LocalizedStringKey("Her etkin modül kendi menü çubuğu öğesinde, kendi paneliyle.")) {
                Picker("Yerleşim", selection: $store.preferences.layout) {
                    ForEach(MenuBarLayout.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden().pocketMenuPicker().fixedSize()
            }
            CompactRow("Yalnız simgeler", help: "Menü çubuğundaki her öğe ve açılır paneldeki sekmeler (CPU, Bellek, Disk…) yalnızca simge gösterir. Kendi görünümleri saklanır; kapatınca geri gelir.") {
                Toggle("Yalnız simgeler", isOn: $store.preferences.iconsOnly).pocketSwitch().labelsHidden()
            }
            CompactRow("Yenileme", help: "Daha kısa aralık daha canlı grafik, biraz daha fazla işlemci kullanımı demektir.") {
                Picker("Yenileme", selection: $model.refreshSeconds) {
                    Text("1 sn").tag(1.0)
                    Text("2 sn").tag(2.0)
                    Text("5 sn").tag(5.0)
                    Text("10 sn").tag(10.0)
                }
                .labelsHidden().pocketMenuPicker().fixedSize()
            }
            CompactRow("Boyut birimi", help: "Ağ hızları ve aktarılan veri her yerde bu birimle yazılır. Disk boyutları Finder gibi ondalıktır.") {
                Picker("Boyut birimi", selection: $store.preferences.binaryUnits) {
                    Text("İkili (1024)").tag(true)
                    Text("Ondalık (1000)").tag(false)
                }
                .labelsHidden().pocketMenuPicker().fixedSize()
            }
        }
    }

    // MARK: Every item

    private var allItemsGroup: some View {
        CompactGroup(title: "Tüm öğeler", icon: "slider.horizontal.3",
                     footer: "Her öğeye birden uygulanır; bir modülün kendi ayarından sonra yine değiştirebilirsin.") {
            BulkPicker(title: "Yazı boyutu", store: store, key: \.textSize, options: MenuBarTextSize.allCases) { Text($0.title) }
            BulkPicker(title: "Etiket", store: store, key: \.labelShown, options: [true, false]) { Text($0 ? "Göster" : "Gizle") }
            BulkPicker(title: "Simge", store: store, key: \.iconShown, options: [true, false]) { Text($0 ? "Göster" : "Gizle") }
            BulkPicker(title: "Renk kuralı", store: store, key: \.colorMode, options: MenuBarColorMode.allCases) { Text($0.title) }
            BulkPicker(title: "Vurgu rengi", store: store, key: \.accent, options: MenuBarAccent.allCases) { Text($0.title) }
            BulkPicker(title: "Ondalık", store: store, key: \.decimals, options: [false, true]) { Text($0 ? "Göster" : "Gizle") }
        }
    }

    // MARK: Grouped icon

    private var groupedIconGroup: some View {
        CompactGroup(title: "Gruplu simge", icon: "gauge.with.dots.needle.50percent") {
            CompactRow("Stil", helpText: groupedHelp) {
                HStack(spacing: PocketSpacing.s) {
                    Image(nsImage: surface.flatten(provider.grouped())).accessibilityHidden(true)
                    Picker("Stil", selection: $store.preferences.groupedStyle) {
                        ForEach(MenuBarGroupedStyle.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden().pocketMenuPicker().fixedSize()
                    .disabled(preferences.iconsOnly)
                }
            }
            if preferences.displayedGroupedStyle == .symbol {
                GroupedSymbolRow(selection: $store.preferences.groupedSymbol)
            }
            if preferences.displayedGroupedStyle.isLive && preferences.displayedGroupedStyle != .bars {
                CompactRow("İzlenen değer") {
                    Picker("İzlenen değer", selection: $store.preferences.groupedMetric) {
                        ForEach(MenuBarModule.allCases.filter(\.isSystemMetric)) { module in
                            Label(module.title, systemImage: module.symbol).tag(module)
                        }
                    }
                    .labelsHidden().pocketMenuPicker().fixedSize()
                }
            }
            CompactRow("Renk") {
                Picker("Renk", selection: $store.preferences.groupedAccent) {
                    ForEach(MenuBarAccent.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden().pocketMenuPicker().fixedSize()
            }
            CompactRow("Uyarı noktası", help: "Genel Bakış ve Sağlık bir sorun gördüğünde (yoğun işlemci, bellek baskısı, ısı, takas, azalan disk) veya pil bildirim eşiğinin altına indiğinde simgenin köşesinde nokta belirir; nedeni ipucunda yazar.") {
                Toggle("Uyarı noktası", isOn: $store.preferences.groupedBadge).pocketSwitch().labelsHidden()
            }
        }
    }

    private var groupedHelp: String {
        if preferences.iconsOnly { return String(localized: "“Yalnız simgeler” açıkken gruplu öğe seçtiğin simgeyi gösterir.") }
        switch preferences.groupedStyle {
        case .symbol: return String(localized: "Sabit bir simge; değer göstermez.")
        case .bars: return String(localized: "Üç çubuk sırasıyla CPU, bellek ve başlangıç diskinin doluluğunu gösterir.")
        case .dial, .ring, .sparkline, .value:
            return String(localized: "Gösterge, modülün kendi ayarlarında seçili değeri izler; eşiğe göre renk açıksa simge de renklenir.")
        }
    }

    // MARK: Panel

    private var panelGroup: some View {
        CompactGroup(title: "Açılır panel", icon: "rectangle.topthird.inset.filled") {
            CompactRow("Sekmeler", help: preferences.iconsOnly ? LocalizedStringKey("“Yalnız simgeler” açıkken sekmeler de yalnız simge gösterir.") : nil) {
                Picker("Sekmeler", selection: $store.preferences.panelTabStyle) {
                    ForEach(MenuBarPanelTabStyle.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden().pocketMenuPicker().fixedSize()
                .disabled(preferences.iconsOnly)
            }
            CompactRow("Görünen sekmeler", help: "Bir sekmeyi gizlemek modülün menü çubuğu öğesini kapatmaz; ⌘1–⌘9 kısayolları görünen sekmeleri izler.") {
                Menu {
                    ForEach(preferences.enabledModules.filter(\.isRuntimeAvailable)) { module in
                        Toggle(isOn: panelShows(module)) { Label(module.title, systemImage: module.symbol) }
                    }
                } label: {
                    Text(visibleTabsSummary)
                }
                .menuStyle(.borderlessButton).tint(.primary).fixedSize()
            }
            CompactRow("Yükseklik") {
                Picker("Yükseklik", selection: $store.preferences.panelHeight) {
                    ForEach(MenuBarPanelHeight.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden().pocketMenuPicker().fixedSize()
            }
            CompactRow("Açılış sekmesi") {
                Picker("Açılış sekmesi", selection: $store.preferences.panelOpensOnLastTab) {
                    Text("Son açılan").tag(true)
                    Text("İlk sekme").tag(false)
                }
                .labelsHidden().pocketMenuPicker().fixedSize()
            }
        }
    }

    private var visibleTabsSummary: String {
        let all = preferences.enabledModules.filter(\.isRuntimeAvailable).count
        let shown = preferences.panelTabs(available: \.isRuntimeAvailable).count
        return shown == all ? String(localized: "Tümü (\(all))") : String(localized: "\(shown)/\(all) sekme")
    }

    /// Shown in the panel unless hidden; the last visible tab can't be hidden, so the panel never opens empty.
    private func panelShows(_ module: MenuBarModule) -> Binding<Bool> {
        Binding(get: { !preferences.panelHiddenTabs.contains(module) }, set: { shown in
            if shown { store.preferences.panelHiddenTabs.remove(module); return }
            let visible = preferences.panelTabs(available: \.isRuntimeAvailable)
            guard visible.count > 1 || !visible.contains(module) else { return }
            store.preferences.panelHiddenTabs.insert(module)
        })
    }
}

// MARK: - Compact building blocks

/// A titled group of one-line rows, tighter than `StudioCard`: the General page reads as a settings list.
private struct CompactGroup<Content: View>: View {
    let title: LocalizedStringKey
    let icon: String
    var footer: LocalizedStringKey?
    @ViewBuilder var content: Content
    @Environment(\.pocketTint) private var tint

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.xs) {
            Label { Text(title) } icon: { Image(systemName: icon).foregroundStyle(tint) }
                .font(.subheadline.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, PocketSpacing.xxs)
            content
            if let footer {
                Text(footer).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(PocketSpacing.m)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: PocketRadius.medium, style: .continuous))
    }
}

/// Title on the leading side, its control on the trailing side, one line high; the explanation is the tooltip.
private struct CompactRow<Control: View>: View {
    let title: LocalizedStringKey
    var help: Text?
    @ViewBuilder var control: Control

    /// `help` is a localized literal, like the title.
    init(_ title: LocalizedStringKey, help: LocalizedStringKey? = nil, @ViewBuilder control: () -> Control) {
        self.title = title
        self.help = help.map { Text($0) }
        self.control = control()
    }

    /// `helpText` is already localized (built at run time).
    init(_ title: LocalizedStringKey, helpText: String, @ViewBuilder control: () -> Control) {
        self.title = title
        self.help = Text(verbatim: helpText)
        self.control = control()
    }

    var body: some View {
        HStack(spacing: PocketSpacing.m) {
            Text(title)
            if help != nil {
                Image(systemName: "info.circle").font(.caption).foregroundStyle(.tertiary).accessibilityHidden(true)
            }
            Spacer(minLength: PocketSpacing.m)
            control
        }
        .frame(minHeight: 26)
        .help(help ?? Text(verbatim: ""))
        .accessibilityElement(children: .combine)
        .accessibilityHint(help ?? Text(verbatim: ""))
    }
}

/// One option set on every module at once; reads "Karışık" while the modules differ.
private struct BulkPicker<Value: Hashable>: View {
    let title: LocalizedStringKey
    @ObservedObject var store: MenuBarSettingsStore
    let key: WritableKeyPath<MenuBarModuleSettings, Value>
    let options: [Value]
    let label: (Value) -> Text

    var body: some View {
        let shared = store.preferences.sharedValue(key)
        CompactRow(title) {
            Picker(title, selection: Binding<Value?>(get: { shared }, set: { value in
                if let value { store.preferences.setForAllModules(key, value) }
            })) {
                if shared == nil { Text("Karışık").tag(Value?.none) }
                ForEach(options, id: \.self) { label($0).tag(Value?.some($0)) }
            }
            .labelsHidden().pocketMenuPicker().fixedSize()
        }
    }
}

/// The grouped item's own symbol: a pop-up of common symbols, or any SF Symbol name typed in.
private struct GroupedSymbolRow: View {
    @Binding var selection: String
    @State private var typed = ""
    @State private var showsCustom = false

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.xs) {
            CompactRow("Simge") {
                HStack(spacing: PocketSpacing.s) {
                    Picker("Simge", selection: $selection) {
                        ForEach(MenuBarPreferences.groupedSymbolChoices, id: \.self) { name in
                            Label { Text(verbatim: name) } icon: { Image(systemName: name) }.tag(name)
                        }
                        if !MenuBarPreferences.groupedSymbolChoices.contains(selection) {
                            Label { Text(verbatim: selection) } icon: { Image(systemName: selection) }.tag(selection)
                        }
                    }
                    .labelsHidden().pocketMenuPicker().fixedSize()
                    Button(showsCustom ? "Kapat" : "Özel…") { showsCustom.toggle() }.controlSize(.small)
                }
            }
            if showsCustom {
                HStack(spacing: PocketSpacing.s) {
                    TextField("SF Symbol adı", text: $typed, prompt: Text(verbatim: "bolt.horizontal.circle"))
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(apply)
                    Button("Uygula", action: apply).disabled(!canApply)
                }
                .controlSize(.small)
                if !typed.isEmpty && !canApply {
                    Text("Bu adla bir SF Symbol bulunamadı.").font(.caption).foregroundStyle(.orange)
                }
            }
        }
    }

    private var trimmed: String { typed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
    private var canApply: Bool {
        MenuBarPreferences.isValidSymbolName(trimmed) && MenuBarRenderer.existingSymbol(trimmed) != nil
    }

    private func apply() {
        guard canApply else { return }
        selection = trimmed
        showsCustom = false
    }
}
