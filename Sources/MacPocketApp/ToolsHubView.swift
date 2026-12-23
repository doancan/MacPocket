import MacPocketCore
import MacPocketUI
import SwiftUI

@MainActor
struct ToolsHubView: View {
    var model: PocketModel
    var openTool: (String) -> Void = { _ in }
    @AppStorage(HubTool.favoritesKey) private var favorites = ""
    @State private var search = ""
    @FocusState private var searchFocused: Bool
    @State private var category: HubCategory = .all
    @State private var favoritesOnly = false
    /// Tools of modules that are off are left out.
    @ObservedObject private var modules = PocketModuleRuntime.shared

    var body: some View {
        let tools = visibleTools
        let favoriteIDs = favoriteIDs
        ScrollView {
            VStack(alignment: .leading, spacing: PocketSpacing.l) {
                PocketPageHeading(title: "Araçlar",
                                  subtitle: "Kategorilerine göre araçlarını bul, favorilerine hızlıca ulaş.",
                                  icon: "square.grid.2x2") {
                    PocketStatusBadge(text: "\(shownCatalog.count) araç · \(HubCategory.groups.count) kategori" as LocalizedStringKey)
                } summary: {
                    filters
                }
                .pocketPageSections(HubCategory.allCases.map { GlassTab(id: $0, title: $0.title, symbol: $0.icon, tint: $0.tint) },
                                    selection: $category, label: "Araç kategorisi", tinted: false)
                if tools.isEmpty {
                    emptyState(favoriteIDs: favoriteIDs)
                } else {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: PocketSpacing.l, alignment: .top)],
                              alignment: .leading, spacing: PocketSpacing.l) {
                        ForEach(HubCategory.groups) { group in
                            let groupTools = tools.filter { $0.category == group }
                            if !groupTools.isEmpty {
                                categorySection(group, tools: groupTools, favoriteIDs: favoriteIDs)
                            }
                        }
                    }
                }
            }
            .padding(PocketSpacing.page)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .onReceive(NotificationCenter.default.publisher(for: .pocketFind)) { _ in searchFocused = true }
    }

    #if DEBUG
    static var diagnosticCatalogIDs: [String] { HubTool.catalog.map(\.id) }
    #endif

    // MARK: - Sections

    private var filters: some View {
        HStack(spacing: PocketSpacing.m) {
            PocketSearchField("Araç ara…", text: $search, focus: $searchFocused)
                .frame(maxWidth: 320)
                .accessibilityLabel("Araç ara")
            Spacer(minLength: 0)
            // Tools of modules that are off are not listed; this is the way back to them.
            Button { PocketModuleRuntime.shared.showInSettings() } label: {
                Label("Modülleri Yönet", systemImage: "square.grid.2x2")
            }
            .help("Ayarlar › Modüller: kullanmadığın araçları kapat, kapattıklarını geri aç")
            Toggle(isOn: $favoritesOnly) {
                Label("Favoriler", systemImage: favoritesOnly ? "star.fill" : "star")
            }
            .toggleStyle(.button)
            .help("Yalnızca favori araçları göster")
        }
    }

    private func emptyState(favoriteIDs: Set<String>) -> some View {
        let noFavorites = favoritesOnly && favoriteIDs.isEmpty
        return ContentUnavailableView {
            Label(noFavorites ? "Henüz favori eklemedin" : "Araç bulunamadı",
                  systemImage: favoritesOnly ? "star" : "magnifyingglass")
        } description: {
            Text(noFavorites
                 ? "Yıldızladığın araçlar kenar çubuğunda Favoriler altında görünür."
                 : "Aramayı veya kategori seçimini değiştir.")
        } actions: {
            Button("Tüm Araçları Göster") {
                search = ""
                category = .all
                favoritesOnly = false
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, PocketSpacing.xxl)
    }

    private func categorySection(_ group: HubCategory, tools: [HubTool], favoriteIDs: Set<String>) -> some View {
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader(group.title, icon: group.icon) {
                Text("\(tools.count)")
                    .monospacedDigit()
                    .accessibilityLabel("\(tools.count) araç")
            }
            .environment(\.pocketTint, group.tint)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 180, maximum: 260), spacing: PocketSpacing.s)],
                      alignment: .leading, spacing: PocketSpacing.s) {
                ForEach(tools) { tool in
                    HubToolTile(tool: tool,
                                isFavorite: favoriteIDs.contains(tool.id),
                                open: { open(tool) },
                                toggleFavorite: { toggleFavorite(tool.id) })
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .pocketCard()
    }

    // MARK: - Data

    /// The favorites the hub shows: stored favorites of tools whose module is on.
    private var favoriteIDs: Set<String> {
        HubTool.favoriteIDs(in: favorites).intersection(shownCatalog.map(\.id))
    }

    private var shownCatalog: [HubTool] { HubTool.shown(available: modules.available) }

    private var visibleTools: [HubTool] {
        HubTool.filtered(shownCatalog, category: category, favoritesOnly: favoritesOnly, favorites: favoriteIDs, query: search)
    }

    private func open(_ tool: HubTool) { openTool(tool.id) }

    private func toggleFavorite(_ id: String) {
        favorites = HubTool.togglingFavorite(id, in: favorites)
    }
}

// MARK: - Tile

/// A whole-card button with a secondary favorite control layered on top (never nested inside the button).
private struct HubToolTile: View {
    let tool: HubTool
    let isFavorite: Bool
    let open: () -> Void
    let toggleFavorite: () -> Void
    @State private var hovering = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Button(action: open) {
                VStack(alignment: .leading, spacing: PocketSpacing.s) {
                    PocketIconTile(symbol: tool.icon, tint: tool.category.tint, size: PocketIconSize.item)
                    Text(tool.title)
                        .font(.headline)
                        .lineLimit(2, reservesSpace: true)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .overlay(alignment: .bottomLeading) {
                            // A one-line title leaves its second line free: the Trackpad tile shows its state there,
                            // so the tile keeps its siblings' height and its whole description.
                            if tool.id == HubTool.trackpadID { TrackpadHubStatusLine() }
                        }
                    Text(tool.description)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(3, reservesSpace: true)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .padding(PocketSpacing.m)
                .frame(maxWidth: .infinity, minHeight: 124, alignment: .topLeading)
                .contentShape(RoundedRectangle(cornerRadius: PocketRadius.medium, style: .continuous))
            }
            .buttonStyle(HubTileButtonStyle(hovering: hovering))
            .accessibilityLabel(tool.title)
            .accessibilityHint(tool.description)
            // The button's label replaces its children's, so the Trackpad tile's state is read as its value.
            .modifier(HubToolAccessibilityValue(toolID: tool.id))

            Button(action: toggleFavorite) {
                Image(systemName: isFavorite ? "star.fill" : "star")
                    .font(.callout)
                    .foregroundStyle(isFavorite ? Color.yellow : .secondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(isFavorite || hovering ? 1 : 0.55)
            .padding(PocketSpacing.xs)
            .help(isFavorite ? "Favorilerden çıkar" : "Favorilere ekle")
            .accessibilityLabel(isFavorite ? "\(tool.title): favorilerden çıkar" : "\(tool.title): favorilere ekle")
        }
        .onHover { hovering = $0 }
        .help(tool.description)
    }
}

private struct HubToolAccessibilityValue: ViewModifier {
    let toolID: String

    func body(content: Content) -> some View {
        if toolID == HubTool.trackpadID { content.modifier(TrackpadStatusAccessibilityValue()) } else { content }
    }
}

private struct HubTileButtonStyle: ButtonStyle {
    let hovering: Bool
    @PocketReduceMotion private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: PocketRadius.medium, style: .continuous)
        configuration.label
            .foregroundStyle(.primary)
            .background {
                shape.fill(hovering || configuration.isPressed
                           ? Color.primary.opacity(configuration.isPressed ? 0.1 : 0.05)
                           : Color.clear)
            }
            .background(PocketTheme.raised, in: shape)
            .overlay {
                shape.strokeBorder(PocketTheme.line.opacity(hovering ? 1 : 0.6), lineWidth: 0.5)
            }
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovering)
    }
}

// MARK: - Catalog

enum HubCategory: String, CaseIterable, Identifiable {
    case all, desktop, media, input, system
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: String(localized: "Tümü")
        case .desktop: String(localized: "Masaüstü ve Verimlilik")
        case .media: String(localized: "Ekran ve Ses")
        case .input: String(localized: "Giriş ve Aygıtlar")
        case .system: String(localized: "Sistem ve Bakım")
        }
    }
    static var groups: [HubCategory] { allCases.filter { $0 != .all } }
    var icon: String {
        switch self {
        case .all: "square.grid.2x2"
        case .desktop: "rectangle.3.group"
        case .media: "play.rectangle.on.rectangle"
        case .input: "keyboard"
        case .system: "gearshape.2"
        }
    }
    /// Category color shared by its section header and tool icons.
    var tint: Color {
        switch self {
        case .all: PocketTheme.brand
        // Fixed, not the theme color: under some themes the brand color sits next to Ekran ve Ses's tone.
        case .desktop: Color(hex: 0x2563EB)
        case .media: Color(hex: 0xD9467A)
        case .input: Color(hex: 0x7A5AF8)
        case .system: Color(hex: 0x0087A8)
        }
    }
}

/// A tool on the Tools hub. Every catalog entry opens a working tool; its id is routed by
/// `PocketModel.openCatalogTool`.
struct HubTool: Identifiable {
    let id: String
    private let titleResource: LocalizedStringResource
    private let descriptionResource: LocalizedStringResource
    var title: String { String(localized: titleResource) }
    var description: String { String(localized: descriptionResource) }
    var searchKeywords: String { titleResource.bilingualSearchText }
    let icon: String
    let category: HubCategory

    init(id: String, title: LocalizedStringResource, description: LocalizedStringResource, icon: String, category: HubCategory) {
        self.id = id
        titleResource = title
        descriptionResource = description
        self.icon = icon
        self.category = category
    }

    /// The one tile that shows its tool's state.
    static let trackpadID = "trackpad"
    static let catalog: [HubTool] = [
        .init(id: "practical-tools", title: "Pratik Araçlar", description: "JSON, Base64, URL, JWT, hash, UUID, parola, Unix zamanı, metin karşılaştırma ve QR; çevrimdışı çalışır.", icon: "curlybraces", category: .desktop),
        .init(id: "menu-bar-organizer", title: "Menü Çubuğu Düzenleyici", description: "Diğer uygulamaların menü çubuğu simgelerini sırala, gizle ve yeniden aç.", icon: "menubar.rectangle", category: .desktop),
        .init(id: "dock-preview", title: "Dock Önizlemeleri", description: "Dock simgesinde bekle; uygulamanın pencerelerini gör, seç ve yerleştir.", icon: "dock.rectangle", category: .desktop),
        .init(id: "shelf", title: "Dosya Rafı", description: "Dosya, metin ve bağlantıları topla; başka uygulamalara birlikte taşı.", icon: "tray.2", category: .desktop),
        .init(id: "command-bar", title: "Komut Çubuğu", description: "Araçlar, uygulamalar, pencereler ve pano tek aramada; kısayolla her yerden aç.", icon: "command", category: .desktop),
        .init(id: "quick-actions", title: "Hızlı İşlemler", description: "Ekranı kilitle, Mac’i uyut, görünümü değiştir, diskleri çıkar veya Çöp Sepeti’ni boşalt; tek tıkla.", icon: "bolt.circle", category: .system),
        .init(id: "maintenance", title: "Bakım", description: "Önbellekleri sıfırla, başlangıç diskini doğrula, DNS’i temizle; yönetici gerektirenler tek parolayla çalışır.", icon: "wrench.and.screwdriver", category: .system),
        .init(id: "startup-items", title: "Başlangıç Öğeleri", description: "Oturum açılışında ve Mac başlarken kendiliğinden çalışan öğeleri, sahipleriyle ve durumlarıyla gör.", icon: "power", category: .system),
        .init(id: "security-checkup", title: "Güvenlik Durumu", description: "FileVault, güvenlik duvarı, güncellemeler, uzaktan erişim ve Time Machine yedeği tek bakışta; hiçbir ayar değiştirilmez.", icon: "lock.shield", category: .system),
        .init(id: "power-schedule", title: "Güç Zamanlaması", description: "Mac’in belirli saatlerde uyanmasını, açılmasını, uyumasını veya kapanmasını planla.", icon: "calendar.badge.clock", category: .system),
        .init(id: "peripherals", title: "USB ve Thunderbolt", description: "Takılı aygıtları, bağlantı hızlarını ve gücü gör; bir kabloyu çekmeden önce neyin etkileneceğini öğren.", icon: "cable.connector", category: .input),
        .init(id: "hidden-settings", title: "Gizli Ayarlar", description: "Sistem Ayarları’nda olmayan Dock, Finder, ekran görüntüsü ve klavye ayarlarını Terminal’e girmeden değiştir.", icon: "terminal", category: .system),
        .init(id: "freezer", title: "Uygulama Dondurucu", description: "Arka planda bekleyen uygulamaları dondurup işlemci ve pili koru; öne geldiklerinde anında çözülsünler.", icon: "snowflake", category: .system),
        .init(id: "displays", title: "Ekran Ayarları", description: "Çözünürlük, yenileme hızı, ana ekran ve yansıtma; gizli keskin HiDPI modları dahil, 15 sn onaylı.", icon: "display.2", category: .media),
        .init(id: "screenshot", title: "Ekran Görüntüsü", description: "Alan, pencere ya da tam ekran çek; önizlemeden kopyala, kaydet, sürükle; ok, vurgulayıcı, pikselleştirme ve metinle işaretle.", icon: "camera.viewfinder", category: .media),
        .init(id: "recorder", title: "Ekran Kaydı", description: "Ekranı sistem sesi ve mikrofonla birlikte kaydet; kısayolla başlat, glass göstergeyle durdur.", icon: "record.circle", category: .media),
        .init(id: "screen-grab", title: "Ekrandan Al", description: "Ekrandaki metni oku, QR kodunu çöz, rengi HEX/RGB/HSL/SwiftUI olarak al; hepsi bu Mac’te, kısayolla.", icon: "text.viewfinder", category: .media),
        .init(id: "mixer", title: "Ses Mikseri", description: "Her uygulamanın sesini ayrı ayarla, sustur ya da %150’ye kadar yükselt; sürücü gerekmez.", icon: "slider.vertical.3", category: .media),
        .init(id: "audio", title: "Ses Çıkışı", description: "Hoparlör, kulaklık ve monitör arasında kısayolla geç; kulaklık ayrılınca ses kendiliğinden kısılsın.", icon: "hifispeaker.2", category: .media),
        .init(id: "mouse", title: "Fare", description: "Yan tuşlara ve tekerleğe eylem ata, kaydırmanın yönünü ve hızını ayarla, imleç hızını ve ivmesini değiştir.", icon: "computermouse", category: .input),
        .init(id: trackpadID, title: "Trackpad", description: "Dokunma, döndürme, kıstırma ve kaydırmaya eylem ata: sekmeler, kenar çubukları, orta tıklama ya da kendi kısayolun.", icon: "rectangle.and.hand.point.up.left", category: .input),
        .init(id: "brightness", title: "Ekran Parlaklığı", description: "Harici monitörleri klavyenin parlaklık tuşlarıyla ayarla: DDC ile gerçek arka ışık, desteklemeyen ekranlarda yazılımsal karartma.", icon: "sun.max.fill", category: .media),
        .init(id: "quit-guard", title: "Kapatma Koruması", description: "⌘Q ve ⌘W yanlışlıkla basılınca uygulama kapanmasın: basılı tutma veya çift basış iste, uygulama bazında ayarla.", icon: "hand.raised.fill", category: .input),
        .init(id: "text-snippets", title: "Metin Kısayolları", description: "Kısa bir tetikleyici yaz, her uygulamada uzun metne dönüşsün; tarih, saat, pano ve imleç yeri yer tutucularıyla.", icon: "text.badge.plus", category: .input),
        .init(id: "clipboard", title: "Pano Geçmişi", description: "Kopyaladıklarını ara, sabitle, düz metin olarak yapıştır; bağlantılardaki izleme parametrelerini temizle.", icon: "doc.on.clipboard", category: .desktop),
        .init(id: "window-layout", title: "Pencere Yerleşimi", description: "Pencereleri kısayollarla yarıya, çeyreğe, üçte bire veya başka ekrana yerleştir; aralığı ve kısayolları özelleştir.", icon: "rectangle.split.2x1", category: .desktop),
        .init(id: "window-switcher", title: "Pencere Geçişi", description: "Açık pencereler arasında klavyeyle geçiş yap.", icon: "macwindow.on.rectangle", category: .desktop),
        .init(id: "screen-cleaning", title: "Ekran Temizleme Modu", description: "Ekranları kısa süre karart; MacPocket içindeki yanlış girişleri önle. Escape veya iki saniye basılı tutarak çık.", icon: "display", category: .media),
    ]
}

extension HubTool {
    /// The search entry the sidebar and the hub share, so both find a tool by the same Turkish, English and
    /// ASCII spellings.
    var searchEntry: CommandSearchEntry {
        .init(id: "tool:" + id, title: title, subtitle: category.title, keywords: searchKeywords + " " + description, kind: .tool)
    }

    /// The catalog without the tools of modules that are off.
    static func shown(available: Set<PocketModule>) -> [HubTool] {
        ModuleVisibility.visible(catalog, available: available) { CatalogTarget.owners(ofCatalogID: $0.id) }
    }

    /// The tools the hub shows for its filters, in catalog order. The query goes through the same matcher as the
    /// sidebar and the command bar; a blank query matches every tool.
    static func filtered(_ tools: [HubTool] = catalog, category: HubCategory, favoritesOnly: Bool,
                         favorites: Set<String>, query: String) -> [HubTool] {
        let candidates = tools.filter { tool in
            (category == .all || tool.category == category) && (!favoritesOnly || favorites.contains(tool.id))
        }
        let entries = candidates.map(\.searchEntry)
        let matches = Set(CommandSearch.results(entries, query: query, limit: entries.count).map(\.id))
        return zip(candidates, entries).filter { matches.contains($0.1.id) }.map(\.0)
    }

    /// Where the starred tools are stored: catalog ids, comma separated, in the order they were starred (the
    /// sidebar's Favoriler section shows them in this order).
    static let favoritesKey = "MacPocket.tools.favorites"

    /// The stored favorites that are still in the catalog, in stored order without repeats; ids of merged tools
    /// count as the tool they became.
    static func favoriteOrder(in stored: String) -> [String] {
        let known = Set(catalog.map(\.id))
        var seen = Set<String>()
        return stored.split(separator: ",").map { canonicalID(String($0)) }
            .filter { known.contains($0) && seen.insert($0).inserted }
    }

    static func favoriteIDs(in stored: String) -> Set<String> { Set(favoriteOrder(in: stored)) }

    /// The stored favorites with `id` starred (added last) or unstarred. Favorites of tools whose module is off are
    /// kept, so they come back when the module is turned on again; only tools that left the catalog are dropped.
    static func togglingFavorite(_ id: String, in stored: String) -> String {
        var ids = favoriteOrder(in: stored)
        if let index = ids.firstIndex(of: id) { ids.remove(at: index) } else { ids.append(id) }
        return ids.joined(separator: ",")
    }

    /// The favorite tools the sidebar lists, in stored order, without tools whose module is off. Each opens a
    /// tool page, so its row can be selected.
    static func sidebarFavorites(in stored: String, available: Set<PocketModule>) -> [HubTool] {
        let shown = Dictionary(uniqueKeysWithValues: shown(available: available).filter { $0.pocketTool != nil }.map { ($0.id, $0) })
        return favoriteOrder(in: stored).compactMap { shown[$0] }
    }

    /// The stored favorites after a drag in the sidebar, which lists only `visible` of them: the visible ones take
    /// their new order and the hidden ones keep their places.
    static func movingFavorites(fromOffsets source: IndexSet, toOffset destination: Int, visible: [String],
                                in stored: String) -> String {
        var moved = visible
        moved.move(fromOffsets: source, toOffset: destination)
        var next = moved.makeIterator()
        let visibleSet = Set(visible)
        return favoriteOrder(in: stored).map { visibleSet.contains($0) ? next.next() ?? $0 : $0 }.joined(separator: ",")
    }

    /// The tool a catalog id opens on the Tools page, if it opens one.
    var pocketTool: PocketTool? {
        if case .tool(let tool) = CatalogTarget(catalogID: id) { tool } else { nil }
    }

    /// The id a tool is known by now: ids of tools merged into another one map to it, so stored favorites,
    /// recents and links keep working.
    static func canonicalID(_ id: String) -> String {
        switch id {
        case "mouse-buttons", "mouse-scroll": "mouse"
        case "cable-impact": "peripherals"
        default: id
        }
    }
}

extension LocalizedStringResource {
    /// The English and Turkish forms together, so search finds an entry whatever the app language is.
    var bilingualSearchText: String {
        var english = self
        english.locale = Locale(identifier: "en")
        var turkish = self
        turkish.locale = Locale(identifier: "tr")
        return String(localized: english) + " " + String(localized: turkish)
    }
}
