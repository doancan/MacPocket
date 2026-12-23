import MacPocketCore
import MacPocketUI
import SwiftUI

struct SwitcherGlobalCardOptions: View {
    /// The rows Settings search finds; each row below takes its label from its item.
    static let searchItems = [title, truncationItem, status, spaces, actions, thumbnails]
        + SwitcherBadgeSettings.searchItems
    private static let title = SettingsSearchItem("switcher.card.title", section: "Kart ayrıntıları", title: "Başlık",
                                                  keywords: "window title pencere adı")
    private static let truncationItem = SettingsSearchItem("switcher.card.truncation", section: "Kart ayrıntıları", title: "Başlığı kısalt",
                                                           keywords: "truncate title")
    private static let status = SettingsSearchItem("switcher.card.status", section: "Kart ayrıntıları", title: "Durum simgeleri",
                                                   keywords: "status icons")
    private static let spaces = SettingsSearchItem("switcher.card.spaces", section: "Kart ayrıntıları", title: "Masaüstü numaraları",
                                                   keywords: "space desktop numbers")
    private static let actions = SettingsSearchItem("switcher.card.actions", section: "Kart ayrıntıları",
                                                    title: "Fare üzerindeyken pencere düğmeleri", keywords: "close minimize buttons kapat küçült")
    private static let thumbnails = SettingsSearchItem("switcher.card.thumbnails", section: "Kart ayrıntıları",
                                                       title: "Küçük resimleri göster", keywords: "previews önizleme")

    @AppStorage("switcher.titleMode") private var titleMode = SwitcherTitleMode.standard.rawValue
    @AppStorage("switcher.truncation") private var truncation = SwitcherTitleTruncation.tail.rawValue
    @AppStorage("switcher.showStatus") private var showStatus = true
    @AppStorage("switcher.showSpaces") private var showSpaces = false
    @AppStorage("switcher.showActions") private var showActions = true
    @AppStorage("switcher.showThumbnails") private var showThumbnails = true
    var body: some View {
        Picker(Self.title.title, selection: $titleMode) { ForEach(SwitcherTitleMode.allCases, id: \.self) { Text($0.localizedTitle).tag($0.rawValue) } }
            .pocketMenuPicker()
            .settingsSearchAnchor(Self.title)
        Picker(Self.truncationItem.title, selection: $truncation) { ForEach(SwitcherTitleTruncation.allCases, id: \.self) { Text($0.localizedTitle).tag($0.rawValue) } }
            .pocketMenuPicker()
            .settingsSearchAnchor(Self.truncationItem)
        Toggle(Self.status.title, isOn: $showStatus)
            .settingsSearchAnchor(Self.status)
        Toggle(Self.spaces.title, isOn: $showSpaces)
            .settingsSearchAnchor(Self.spaces)
        SwitcherBadgeSettings()
        Toggle(Self.actions.title, isOn: $showActions)
            .settingsSearchAnchor(Self.actions)
        Toggle(Self.thumbnails.title, isOn: $showThumbnails)
            .settingsSearchAnchor(Self.thumbnails)
        SwitcherCardOptionsNote()
    }
}

struct SwitcherGlobalPlacementOptions: View {
    /// The rows Settings search finds; each row below takes its label from its item.
    static let searchItems = [screenItem, delayItem]
    private static let screenItem = SettingsSearchItem("switcher.placement.screen", section: "Panelin yeri ve gecikme",
                                                       title: "Paneli göster", keywords: "screen display monitor ekran")
    private static let delayItem = SettingsSearchItem("switcher.placement.delay", section: "Panelin yeri ve gecikme",
                                                      title: "Açılma gecikmesi", keywords: "delay milliseconds")

    @AppStorage("switcher.screen") private var screen = SwitcherScreenPolicy.pointer.rawValue
    @AppStorage("switcher.openingDelayMilliseconds") private var delay = 110
    var body: some View {
        Picker(Self.screenItem.title, selection: $screen) { ForEach(SwitcherScreenPolicy.allCases, id: \.self) { Text($0.localizedTitle).tag($0.rawValue) } }
            .pocketMenuPicker()
            .settingsSearchAnchor(Self.screenItem)
        let bounded = SwitcherPresentation.boundedDelay(Double(delay))
        Stepper("Açılma gecikmesi: \(bounded) ms", value: Binding(get: { SwitcherPresentation.boundedDelay(Double(delay)) },
            set: { delay = SwitcherPresentation.boundedDelay(Double($0)) }), in: 0...900, step: 10)
            .settingsSearchAnchor(Self.delayItem)
        SwitcherPlacementNote()
    }
}

struct SwitcherGlobalMotionOptions: View {
    /// The rows Settings search finds; each row below takes its label from its item.
    static let searchItems = [openingItem, closingItem, selectionItem, previewItem]
    private static let openingItem = SettingsSearchItem("switcher.motion.opening", section: "Animasyonlar", title: "Panel açılışı",
                                                        keywords: "animation")
    private static let closingItem = SettingsSearchItem("switcher.motion.closing", section: "Animasyonlar", title: "Panel kapanışı",
                                                        keywords: "animation")
    private static let selectionItem = SettingsSearchItem("switcher.motion.selection", section: "Animasyonlar", title: "Seçim animasyonu",
                                                          keywords: "animation")
    private static let previewItem = SettingsSearchItem("switcher.motion.preview", section: "Animasyonlar",
                                                        title: "Tam boy önizleme girişi", keywords: "animation")

    @AppStorage("switcher.animateOpening") private var opening = true
    @AppStorage("switcher.animateClosing") private var closing = false
    @AppStorage("switcher.animateSelection") private var selection = true
    @AppStorage("switcher.animatePreview") private var preview = false
    var body: some View {
        Toggle(Self.openingItem.title, isOn: $opening)
            .settingsSearchAnchor(Self.openingItem)
        Toggle(Self.closingItem.title, isOn: $closing)
            .settingsSearchAnchor(Self.closingItem)
        Toggle(Self.selectionItem.title, isOn: $selection)
            .settingsSearchAnchor(Self.selectionItem)
        Toggle(Self.previewItem.title, isOn: $preview)
            .settingsSearchAnchor(Self.previewItem)
        SwitcherMotionNote()
    }
}

struct SwitcherCardOptionsNote: View {
    var body: some View {
        Text("Küçük resimler kapalıysa küçük resim stili uygulama simgelerini gösterir ve küçük resim yakalamaz. Tam boy önizleme ayarı ayrıdır. Tam adlar yardım metninde ve erişilebilirlik adında korunur.")
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
struct SwitcherPlacementNote: View {
    var body: some View {
        Text("Öndeki pencerenin ekranı belirlenemezse farenin ekranı kullanılır. Ekran filtresi panelin gösterildiği ekrana bağlıdır. Gecikme yalnız basılı tutarak açılışı bekletir; hızlı bırakma seçimi bekletmez.")
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
struct SwitcherMotionNote: View {
    var body: some View {
        Text("Hareketi azalt açıkken bu animasyonlar kullanılmaz. Seçim ve klavye işlemleri animasyonun bitmesini beklemez.")
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

struct SwitcherBadgeNote: View {
    var body: some View {
        Text("Rozet uygulamanın Dock etiketidir; pencereye özel okunmamış sayısı değildir. Panel açıkken yenilenir. Dock etiketi veya Erişilebilirlik izni yoksa rozet gösterilmez. Uzun etiketin tamamı yardım metninde ve erişilebilirlik açıklamasındadır.")
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false,vertical: true)
    }
}

struct SwitcherBadgeSettings: View {
    /// The rows Settings search finds; each row below takes its label from its item.
    static let searchItems = [badges]
    private static let badges = SettingsSearchItem("switcher.card.badges", section: "Kart ayrıntıları", title: "Dock bildirim rozetleri",
                                                   keywords: "badge notification")

    @AppStorage private var enabled: Bool
    init(defaults: UserDefaults = .standard) { _enabled = AppStorage(wrappedValue: true,"switcher.showBadges",store: defaults) }
    var body: some View {
        Toggle(Self.badges.title,isOn: $enabled)
            .settingsSearchAnchor(Self.badges)
        SwitcherBadgeNote()
    }
}
