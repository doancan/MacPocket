import MacPocketCore
import MacPocketUI
import SwiftUI

/// Every option of one menu bar module, grouped by what it changes: data, look, graph, text and color.
struct MenuBarModuleInspector: View {
    /// The settings only this module has. What every module has (style, colour, size) is found once, on the page's
    /// own pane, which sets it for all of them.
    static func searchItems(for module: MenuBarModule) -> [SettingsSearchItem] {
        switch module {
        case .awake: [awakeSymbol, awakeRightClick]
        case .disk: [volume]
        case .power: [sensor]
        case .network: [vpn, publicIP]
        case .clock: [timeZone, worldClocks]
        case .weather: WeatherSourcePicker.searchItems + [cityName, colorfulWeather]
        case .bluetooth: BluetoothDataOptions.searchItems + BluetoothAlertCard.searchItems
        case .overview, .cpu, .gpu, .memory, .aiUsage, .display, .clipboard, .health, .timeline, .launcher, .sound: []
        }
    }
    private static let awakeSymbol = SettingsSearchItem("menuBar.awake.symbol", section: "Uyanık tut simgesi", title: "Simge",
                                                        keywords: "icon coffee cup")
    private static let awakeRightClick = SettingsSearchItem("menuBar.awake.rightClick", section: "Uyanık tut simgesi",
                                                            title: "Sağ tıkla aç/kapat", keywords: "right click toggle")
    private static let volume = SettingsSearchItem("menuBar.disk.volume", section: "Veri", title: "Disk bölümü", keywords: "volume partition")
    private static let sensor = SettingsSearchItem("menuBar.power.sensor", section: "Veri", title: "Sensör",
                                                   keywords: "temperature sensor sıcaklık")
    private static let vpn = SettingsSearchItem("menuBar.network.vpn", section: "Veri", title: "VPN bağlıyken kilit simgesi göster",
                                                keywords: "vpn lock")
    private static let publicIP = SettingsSearchItem("menuBar.network.publicIP", section: "Veri", title: "Genel IP adresini göster",
                                                     keywords: "public external ip address")
    private static let timeZone = SettingsSearchItem("menuBar.clock.zone", section: "Veri", title: "Menü çubuğunda gösterilen saat dilimi",
                                                     keywords: "time zone")
    private static let worldClocks = SettingsSearchItem("menuBar.clock.world", section: "Veri", title: "Dünya saatleri",
                                                        keywords: "world clocks city şehir")
    private static let cityName = SettingsSearchItem("menuBar.weather.city", section: "Simge ve metin", title: "Şehir adı",
                                                     keywords: "city name")
    private static let colorfulWeather = SettingsSearchItem("menuBar.weather.colorful", section: "Simge ve metin",
                                                            title: "Renkli hava simgesi", keywords: "colorful weather icon")

    var model: PocketModel
    let module: MenuBarModule
    let provider: MenuBarImageProvider
    let surface: MenuBarSurface
    @ObservedObject var store: MenuBarSettingsStore
    @ObservedObject private var modules = PocketModuleRuntime.shared
    @State private var confirmsReset = false
    @State private var confirmsApplyToAll = false

    private var settings: Binding<MenuBarModuleSettings> { store.settings(module) }
    private var current: MenuBarModuleSettings { MenuBarSharedThresholds.applied(module, store.preferences.settings(for: module)) }
    private var volumes: [VolumeSnapshot] { model.system?.volumes ?? [] }
    private var sensors: [TemperatureReading] {
        (model.system?.temperatures ?? []).filter { TemperatureGroup.classify($0.name) != nil }.sorted { $0.name < $1.name }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.l) {
            header
            if module == .bluetooth && !modules.available.contains(.bluetoothBattery) {
                BluetoothModuleOffCard(model: model)
            } else {
                options
            }
        }
        .confirmationDialog("Bu modülün görünümü varsayılana dönsün mü?", isPresented: $confirmsReset, titleVisibility: .visible) {
            Button("Varsayılana Dön", role: .destructive) { store.resetModule(module) }
        } message: { Text("Değer, görünüm, renk ve eşikler ilk haline döner. Modül açık ya da kapalı kalır.") }
        .confirmationDialog("Bu görünüm tüm öğelere uygulansın mı?", isPresented: $confirmsApplyToAll, titleVisibility: .visible) {
            Button("Tüm Öğelere Uygula") { store.preferences.applyPresentation(of: module) }
        } message: {
            Text("Stil, gösterilenler, konumlar, boyut, boşluklar, grafik ve renk diğer öğelere kopyalanır; bir öğenin almadığı seçenek değişmez. Her öğenin değeri, simgesi, etiketi ve eşikleri kendisinde kalır.")
        }
    }

    @ViewBuilder private var options: some View {
        if store.preferences.layout == .grouped { placementCard }
        if module == .aiUsage {
            StudioCard(title: "Hesaplar", icon: "person.2.fill") { AIUsageSettingsView(embedded: true) }
        }
        if hasDataOptions { dataCard }
        if module == .bluetooth {
            BluetoothDevicesCard()
            BluetoothAlertCard()
        }
        if module == .awake { awakeCard }
        if store.preferences.iconsOnly {
            PocketMessage("“Yalnız simgeler” açık: bu öğe şu an yalnız simgesini gösteriyor. Aşağıdaki görünüm, o ayar kapanınca geri gelir.",
                          tone: .neutral)
        }
        appearanceCard
        if current.style == .graph { graphCard }
        if drawsOwnImage {
            PocketMessage("Hesap kotaları kendi düzeniyle çizilir; simge ve metin seçenekleri “Yalnız simge” görünümünde geçerlidir.", tone: .neutral)
        } else if current.style != .icon || takesCustomSymbol {
            contentCard
        }
        if visibilityChoices.count > 1 { visibilityCard }
        colorCard
        resetRow
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: PocketSpacing.m) {
            PocketIconTile(symbol: module.symbol, tint: module.tint, size: PocketIconSize.feature).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: PocketSpacing.xxs) {
                Text(module.title).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Text(provider.readingText(module).nonEmpty.map { String(localized: "Şu an: \($0)") } ?? "")
                    .font(.callout).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
            }
            Spacer(minLength: PocketSpacing.m)
            Toggle("Menü çubuğunda", isOn: store.enabled(module)).pocketSwitch()
        }
        .pocketCard()
    }

    /// Grouped layout: each module lives in the grouped icon's popover, and can also get an item of its own.
    private var placementCard: some View {
        let ownItem = store.ownItem(module)
        return StudioCard(title: "Yerleşim", icon: "rectangle.3.group",
                          footer: ownItem.wrappedValue
                            ? "Modül menü çubuğunda kendi öğesiyle görünür; gruplu simgenin açılır penceresinde de sekmesi kalır."
                            : "Modül yalnız gruplu simgenin açılır penceresinde, kendi sekmesinde görünür. Aşağıdaki görünüm ayarları ayrı öğe için geçerlidir.") {
            Picker("Yerleşim", selection: ownItem) {
                Label("Grupta", systemImage: "square.stack").tag(false)
                Label("Ayrı öğe", systemImage: "rectangle.split.3x1").tag(true)
            }
            .pickerStyle(.segmented).labelsHidden()
            .disabled(!store.preferences.enabled.contains(module))
        }
    }

    // MARK: Keep awake

    private var awakeCard: some View {
        StudioCard(title: "Uyanık tut simgesi", icon: "cup.and.saucer",
                   footer: "Kapalıyken içi boş, Mac uyanık tutulurken dolu çizilir. Rengini aşağıdaki Renk bölümünden seçebilirsin.") {
            StudioRow(title: Self.awakeSymbol.titleKey) {
                Picker(Self.awakeSymbol.title, selection: $store.preferences.awakeSymbol) {
                    ForEach(MenuBarAwakeSymbol.allCases) { symbol in
                        Label(symbol.title, systemImage: symbol.on).tag(symbol)
                    }
                }
                .labelsHidden().pocketMenuPicker().fixedSize()
            }
            .settingsSearchAnchor(Self.awakeSymbol)
            Divider()
            StudioToggle(title: Self.awakeRightClick.titleKey,
                         detail: "Öğeye sağ tıklamak uyanık tutmayı son seçtiğin süreyle başlatır ya da durdurur; hızlı menü yerine geçer.",
                         isOn: $store.preferences.awakeRightClickToggles)
                .settingsSearchAnchor(Self.awakeRightClick)
        }
    }

    // MARK: Data

    private var hasDataOptions: Bool {
        module.valueOptions.count > 1 || [.weather, .disk, .network, .bluetooth, .clock].contains(module)
            || (module == .power && current.value == .powerTemperature)
    }

    private var dataCard: some View {
        StudioCard(title: "Veri", icon: "chart.xyaxis.line") {
            if module == .weather {
                WeatherLocationPicker()
                WeatherSourcePicker()
                Divider()
            }
            if module.valueOptions.count > 1 {
                StudioRow(title: "Gösterilen değer") {
                    Picker("Değer", selection: settings.value) {
                        ForEach(module.valueOptions) { Text($0.title).tag($0) }
                    }
                    .labelsHidden().pocketMenuPicker().fixedSize()
                }
            }
            if module == .disk {
                StudioRow(title: Self.volume.titleKey) {
                    Picker(Self.volume.title, selection: settings.volumePath) {
                        Text("Başlangıç diski").tag("")
                        if !current.volumePath.isEmpty, !volumes.contains(where: { $0.path == current.volumePath }) {
                            Text("\(current.volumePath) (bağlı değil)").tag(current.volumePath)
                        }
                        ForEach(volumes, id: \.path) { Text($0.name).tag($0.path) }
                    }
                    .labelsHidden().pocketMenuPicker().fixedSize()
                }
                .settingsSearchAnchor(Self.volume)
            }
            if module == .power && current.value == .powerTemperature {
                StudioRow(title: Self.sensor.titleKey) {
                    Picker(Self.sensor.title, selection: settings.sensorName) {
                        Text("En sıcak sensör").tag("")
                        if !current.sensorName.isEmpty, !sensors.contains(where: { $0.name == current.sensorName }) {
                            Text("\(current.sensorName) (şu an yok)").tag(current.sensorName)
                        }
                        ForEach(sensors, id: \.name) { sensor in
                            Text(verbatim: "\(sensor.name) · \(MenuBarFormatter.number(sensor.celsius, fractionDigits: 0))°").tag(sensor.name)
                        }
                    }
                    .labelsHidden().pocketMenuPicker().fixedSize()
                }
                .settingsSearchAnchor(Self.sensor)
            }
            if module == .clock { clockOptions }
            if module == .network {
                StudioToggle(title: Self.vpn.titleKey, isOn: settings.showVPN)
                    .settingsSearchAnchor(Self.vpn)
                StudioToggle(title: Self.publicIP.titleKey,
                             detail: "Açılır pencere açıkken en fazla 10 dakikada bir, alınamazsa dakikada bir api.ipify.org’a HTTPS isteği gönderilir; bu hizmet IP adresini görür.",
                             isOn: settings.showPublicIP)
                    .settingsSearchAnchor(Self.publicIP)
                if current.value == .networkPing {
                    note("Gecikme her 10 saniyede 1.1.1.1’e tek bir ping paketiyle ölçülür; bu değer seçili değilken hiç paket gönderilmez.")
                }
            }
            if module == .bluetooth { BluetoothDataOptions(settings: settings) }
        }
    }

    // MARK: Clock

    private var clockOptions: some View {
        Group {
            StudioRow(title: Self.timeZone.titleKey) {
                Picker("Saat dilimi", selection: settings.timeZoneID) {
                    Text("Bu Mac’in saat dilimi").tag("")
                    ForEach(zoneChoices(including: current.timeZoneID), id: \.self) { Text(verbatim: MenuBarFormatter.cityName($0)).tag($0) }
                }
                .labelsHidden().pocketMenuPicker().fixedSize()
            }
            .settingsSearchAnchor(Self.timeZone)
            Divider()
            VStack(alignment: .leading, spacing: PocketSpacing.s) {
                HStack {
                    Text(Self.worldClocks.title)
                    Spacer()
                    Menu("Şehir Ekle", systemImage: "plus") {
                        ForEach(MenuBarFormatter.commonTimeZones.filter { !current.worldClocks.contains($0) }, id: \.self) { zone in
                            Button(MenuBarFormatter.cityName(zone)) { settings.wrappedValue.worldClocks.append(zone) }
                        }
                    }
                    .menuStyle(.button).tint(.primary).fixedSize()
                    .disabled(current.worldClocks.count >= 8)
                }
                if current.worldClocks.isEmpty {
                    note("Açılır pencerede listelenecek şehirleri ekle; en fazla sekiz.")
                }
                ForEach(current.worldClocks, id: \.self) { zone in
                    HStack {
                        Label { Text(verbatim: MenuBarFormatter.cityName(zone)) } icon: { Image(systemName: "globe") }
                        Spacer()
                        Text(verbatim: MenuBarFormatter.clockReading(value: .clockTime, zoneID: zone).lines.first ?? "")
                            .monospacedDigit().foregroundStyle(.secondary)
                        Button { settings.wrappedValue.worldClocks.removeAll { $0 == zone } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                            .accessibilityLabel(Text("Kaldır"))
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .settingsSearchAnchor(Self.worldClocks)
        }
    }

    /// The common zones, plus the current choice when it is not among them (a hand-edited preference).
    private func zoneChoices(including selected: String) -> [String] {
        selected.isEmpty || MenuBarFormatter.commonTimeZones.contains(selected) ? MenuBarFormatter.commonTimeZones
            : [selected] + MenuBarFormatter.commonTimeZones
    }

    private func note(_ text: LocalizedStringKey) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Appearance

    private var appearanceCard: some View {
        StudioCard(title: "Görünüm", icon: "square.on.square.dashed", footer: appearanceFooter) {
            StyleGallery(choices: module.styleOptions.map { style in
                var variant = current
                variant.style = style
                return StyleChoice(id: style, title: Text(style.title), image: provider.image(module, settings: variant, demo: true, dark: surface.dark))
            }, selection: settings.style, surface: surface)
        }
    }

    private var appearanceFooter: LocalizedStringKey? {
        if !module.isSystemMetric { return "Bu modül her düzende kendi menü çubuğu öğesinde gösterilir." }
        return nil
    }

    // MARK: Graph

    private var graphCard: some View {
        StudioCard(title: "Grafik", icon: "waveform.path.ecg") {
            StyleGallery(choices: MenuBarGraphKind.allCases.map { kind in
                var variant = current
                variant.graphKind = kind
                return StyleChoice(id: kind, title: Text(kind.title), image: provider.image(module, settings: variant, dark: surface.dark))
            }, selection: settings.graphKind, surface: surface, minimumWidth: 150)
            StudioSegmented(title: "Genişlik", detail: "Geniş grafik daha uzun bir geçmişi gösterir.",
                            selection: settings.graphWidth) { Text($0.title) }
        }
    }

    // MARK: Text

    /// AI quotas in the value style are drawn by their own renderer, which takes none of the text options.
    private var drawsOwnImage: Bool { module == .aiUsage && current.style == .value }

    /// The Keep Awake symbol comes in pairs (off and running), chosen in its own card. A level style draws its
    /// graphic in the symbol's place, so it has no symbol to choose unless every item shows only its symbol.
    private var takesCustomSymbol: Bool {
        module != .awake && (!current.style.drawsLevel || store.preferences.iconsOnly)
    }

    private var contentCard: some View {
        let layout = current.layout(lineCount: current.value == .networkUpDown || current.value == .diskReadWrite ? 2 : 1)
        return StudioCard(title: "Simge ve metin", icon: "textformat") {
            if current.style != .icon {
                ItemPartsPicker(settings: settings)
                Divider()
            }
            // Weather's condition symbol is the item's icon; the place's name can follow the temperature.
            if module == .weather && current.style == .value && layout.value {
                StudioToggle(title: Self.cityName.titleKey, isOn: settings.showCity)
                    .settingsSearchAnchor(Self.cityName)
                Divider()
            }
            if module == .weather && layout.icon {
                StudioToggle(title: Self.colorfulWeather.titleKey, isOn: settings.colorfulSymbol)
                    .settingsSearchAnchor(Self.colorfulWeather)
                Divider()
            }
            if takesCustomSymbol {
                ItemSymbolButton(symbol: settings.customSymbol, module: module,
                                 moduleSymbol: MenuBarRenderer.symbol(for: module, value: current.value, snapshot: model.system))
            }
            if current.style != .icon {
                if layout.label != nil {
                    ItemLabelField(label: settings.customLabel, placeholder: module.shortLabel(for: current.value))
                        .id(module)
                }
                Divider()
                if layout.label != nil && layout.value && !(current.value == .networkUpDown || current.value == .diskReadWrite) {
                    StudioSegmented(title: "Etiket konumu", selection: settings.labelPosition) { Text($0.title) }
                }
                if layout.icon && (layout.label != nil || layout.value || layout.graphic) {
                    StudioSegmented(title: "Simge konumu", selection: settings.iconPosition) { Text($0.title) }
                }
                if layout.label == .stacked || current.value == .networkUpDown || current.value == .diskReadWrite {
                    StudioSegmented(title: "Hizalama", detail: "Üst üste duran etiket ve değer, iki satırlı değerler aynı kenara hizalanır.",
                                    selection: settings.textAlignment) { Text($0.title) }
                }
                StudioSegmented(title: "Boyut", selection: settings.textSize) { Text($0.title) }
                StudioSegmented(title: "Boşluklar", detail: "Sıkı: parçalar arası boşluk yarıya iner, rakamlar dar yazılır; menü çubuğuna daha çok öğe sığar.",
                                selection: settings.density) { Text($0.title) }
                if current.value.isNetworkRate {
                    StudioSegmented(title: "Hız birimi", selection: settings.rateUnit) { Text($0.title) }
                }
                // Clock text has no decimals; battery levels are whole percents.
                if layout.value && module != .clock && module != .bluetooth {
                    StudioToggle(title: "Ondalık", isOn: settings.decimals)
                }
            }
        }
    }

    // MARK: Visibility

    private var visibilityChoices: [MenuBarItemVisibility] {
        MenuBarItemVisibility.allCases.filter { $0.applies(to: current.value) }
    }

    private var visibilityCard: some View {
        StudioCard(title: "Görünürlük", icon: "eye", footer: visibilityFooter) {
            StudioSegmented(title: "Menü çubuğunda", selection: settings.visibility, options: visibilityChoices) { Text($0.title) }
        }
    }

    private var visibilityFooter: LocalizedStringKey {
        switch current.visibility {
        case .always: "Öğe her zaman menü çubuğunda durur."
        case .whenActive: "Öğe trafik saniyede 64 KB’ı geçince görünür, 10 saniye sakin kalınca gizlenir. Gizliyken de burada ayarlanır."
        case .onAlert: "Öğe değer uyarı eşiğini geçince görünür, 10 saniye normal kalınca gizlenir. Eşikler Renk bölümündedir."
        }
    }

    // MARK: Color

    private var colorCard: some View {
        StudioCard(title: "Renk", icon: "paintpalette", footer: colorFooter) {
            if current.value.thresholdUnit != nil {
                StudioSegmented(title: "Renk kuralı", selection: settings.colorMode) { Text($0.title) }
            }
            // The detail line is always there (the color's name once one is picked), so the swatches never
            // jump.
            StudioRow(title: "Vurgu rengi", detail: current.accent == .automatic ? "Menü çubuğunun rengini izler." : LocalizedStringKey(current.accent.title)) {
                EmptyView()
            }
            AccentSwatches(selection: settings.accent)
            if current.value.thresholdUnit != nil, current.colorMode == .thresholds || current.visibility == .onAlert {
                Divider()
                switch module {
                case .bluetooth: note("Renk eşiği Pil uyarısı bölümündeki eşiği izler.")
                case .aiUsage: ThresholdEditor(settings: MenuBarSharedThresholds.aiUsageBinding(settings), currentValue: provider.thresholdValue(module))
                default: ThresholdEditor(settings: settings, currentValue: provider.thresholdValue(module))
                }
            }
        }
    }

    private var colorFooter: LocalizedStringKey? {
        guard current.accent != .automatic else { return nil }
        return current.colorMode == .thresholds
            ? "Vurgu rengi, açık ve koyu menü çubuğuna göre tonunu ayarlar. Eşik aşılınca öğe turuncuya ya da kırmızıya döner."
            : "Vurgu rengi, açık ve koyu menü çubuğuna göre tonunu ayarlar."
    }

    // MARK: Reset

    private var resetRow: some View {
        HStack {
            Button("Görünümü Tüm Öğelere Uygula…") { confirmsApplyToAll = true }
                .buttonStyle(.bordered)
            Spacer()
            Button("Bu Modülü Varsayılana Döndür…", role: .destructive) { confirmsReset = true }
                .buttonStyle(.bordered).tint(.red)
        }
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
