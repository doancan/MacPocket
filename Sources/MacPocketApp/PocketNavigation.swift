import MacPocketCore
import AppKit
import SwiftUI

/// Raw values are stable identifiers (stored as the launch page); show `localizedTitle` instead.
enum PocketPage: String, CaseIterable, Identifiable, Hashable {
    case overview = "Genel Bakış", performance = "Sistem İzleme", power = "Güç Merkezi"
    case menuBar = "İstatistik Çubuğu"
    case diskManager = "Disk Yöneticisi", applications = "Uygulamalar", tools = "Araçlar"
    case network = "Ağ Yönetimi"
    case ssh = "SSH Yöneticisi"
    // ⌘1…⌘9 go to the first nine cases in this order; last, so it takes no shortcut from another page.
    case benchmark = "Performans"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .overview: "square.grid.2x2.fill"
        case .performance: "waveform.path.ecg"
        case .power: "bolt.fill"
        case .diskManager: "internaldrive.fill"
        case .applications: "app.badge.fill"
        case .tools: "wrench.and.screwdriver.fill"
        case .network: "network"
        case .ssh: "server.rack"
        case .menuBar: "menubar.rectangle"
        case .benchmark: "gauge.with.dots.needle.67percent"
        }
    }

    /// A stored page name, including pages merged into Disk Yöneticisi: they open the tab they became.
    static func stored(_ value: String) -> (page: PocketPage, diskTab: DiskManagerTab?)? {
        if let page = PocketPage(rawValue: value) { return (page, nil) }
        switch value {
        case "Temizlik": return (.diskManager, .cleanup)
        case "Disk Analizi": return (.diskManager, .overview)
        default: return nil
        }
    }
}

/// The tabs of Disk Yöneticisi. Raw values are stable identifiers (stored, and used as command-bar ids).
enum DiskManagerTab: String, CaseIterable, Identifiable, Hashable {
    // Disk Temizleyici is one tab with two modes: `cleanup` (Hızlı) and `systemData` (Derin Tarama).
    // `lens` is the Alan Haritası tab; it kept its stored id when the file lists were merged into it.
    case overview = "disk-overview", systemData = "system-data", cleanup = "system-junk", lens = "space-lens"
    var id: String { rawValue }

    /// A stored or linked tab id, including the retired Dosyalar tab, which became part of the map.
    init?(stored value: String) {
        if value == "disk-files" { self = .lens; return }
        self.init(rawValue: value)
    }

    /// The cleaner mode used last; the tab reopens in it, Hızlı at first.
    static let cleanerModeKey = "MacPocket.diskCleanerMode"

    /// The mode the cleaner tab opens in, from the stored value: Hızlı unless the other mode was used last.
    static func cleanerMode(stored: String?) -> DiskManagerTab {
        stored.flatMap(DiskManagerTab.init(rawValue:)).flatMap { $0.isCleaner ? $0 : nil } ?? .cleanup
    }

    /// The tab bar's entries; both cleaner modes share the Disk Temizleyici tab.
    static let tabs: [DiskManagerTab] = [.overview, .systemData, .lens]
    var isCleaner: Bool { self == .systemData || self == .cleanup }
    /// The entry in the tab bar this tab belongs to.
    var tab: DiskManagerTab { isCleaner ? .systemData : self }
    var tabTitle: String { isCleaner ? String(localized: "Disk Temizleyici") : localizedTitle }
    var symbol: String {
        switch self {
        case .overview: "internaldrive"
        case .cleanup: "sparkles"
        case .systemData: "chart.bar.doc.horizontal"
        case .lens: "square.grid.3x3.square"
        }
    }
    var localizedTitle: String {
        switch self {
        case .overview: String(localized: "Genel Bakış")
        case .cleanup: String(localized: "Hızlı Temizlik")
        case .systemData: String(localized: "Derin Tarama")
        case .lens: String(localized: "Alan Haritası")
        }
    }

    /// Tools that moved into Disk Yöneticisi: a stored or linked tool name opens its tab instead.
    static func replacing(tool value: String) -> DiskManagerTab? {
        switch value {
        case "Disk Sağlığı", "USB Çıkarma Yöneticisi": .overview
        case "Disk Röntgeni": .systemData
        default: nil
        }
    }
}

/// Raw values are stable identifiers; show `localizedTitle` instead.
enum PocketTool: String, Identifiable {
    case screenCleaning = "Ekran Temizleme"
    case practical = "Pratik Araçlar"
    case taskManager = "Görev Yöneticisi", diagnostics = "Sistem Raporları", windowSwitcher = "Pencere Geçişi"
    case hiddenSettings = "Gizli Ayarlar", clipboard = "Pano Geçmişi", windowLayout = "Pencere Yerleşimi"
    case quickActions = "Hızlı İşlemler"
    case quitGuard = "Kapatma Koruması", brightness = "Ekran Parlaklığı"
    case freezer = "Uygulama Dondurucu"
    case screenGrab = "Ekrandan Al"
    case mouseButtons = "Fare Tuşları"
    case mouseScroll = "Fare Kaydırma", audio = "Ses Çıkışı", mixer = "Ses Mikseri"
    case recorder = "Ekran Kaydı", screenshot = "Ekran Görüntüsü", bluetoothBattery = "Bluetooth Pilleri", displays = "Ekran Ayarları"
    case peripherals = "USB ve Thunderbolt"
    case powerSchedule = "Güç Zamanlaması"
    case startupItems = "Başlangıç Öğeleri", maintenance = "Bakım"
    case commandBar = "Komut Çubuğu"
    case shelf = "Dosya Rafı"
    case menuBarOrganizer = "Menü Çubuğu Düzenleyici"
    case cableImpact = "Kablo Etki Haritası"
    case dockPreview = "Dock Önizlemeleri"
    var id: String { rawValue }
}

/// Navigation changes are independent of the live monitoring publisher.
@MainActor
final class PocketNavigation: ObservableObject {
    /// Starts on the page chosen in Settings → General, or where the person left off.
    @Published private(set) var page: PocketPage { didSet { rememberIfChanged(oldValue != page) } }
    @Published var tool: PocketTool? { didSet { rememberIfChanged(oldValue != tool) } }
    /// The module the Menü Çubuğu page selects when it next appears (e.g. from a tool page's "Menü Çubuğu
    /// Ayarları…").
    @Published var menuBarModule: MenuBarModule?
    /// The tab the Ağ Yönetimi page shows; kept while the person visits other pages.
    @Published var networkTab: NetworkTab { didSet { rememberIfChanged(oldValue != networkTab) } }
    /// The tab Disk Yöneticisi shows; kept while the person visits other pages.
    @Published var diskTab: DiskManagerTab { didSet { rememberIfChanged(oldValue != diskTab) } }

    init(launch: LaunchDestination = .atLaunch()) {
        page = launch.page
        tool = launch.tool
        networkTab = launch.networkTab ?? .diagnosis
        diskTab = launch.diskTab ?? .overview
    }

    private func rememberIfChanged(_ changed: Bool) {
        guard changed else { return }
        LaunchDestination(page: page, tool: tool, networkTab: networkTab, diskTab: diskTab).remember()
    }
    var title: String { page == .tools ? tool?.localizedTitle ?? page.localizedTitle : page.localizedTitle }
    func select(_ page: PocketPage) {
        guard self.page != page || tool != nil else { return }
        tool = nil
        self.page = page
    }
    func openMenuBar(module: MenuBarModule? = nil) {
        menuBarModule = module
        select(.menuBar)
    }
    func open(_ tab: NetworkTab) {
        networkTab = tab
        tool = nil
        page = .network
    }
    func open(_ tool: PocketTool) {
        page = .tools
        self.tool = tool
    }
    func open(_ tab: DiskManagerTab) {
        diskTab = tab
        tool = nil
        page = .diskManager
    }
}

@MainActor
final class PocketOperationState {
    static let shared = PocketOperationState()
    var preventTermination = false
}

/// Where the main window opens: a fixed page from Settings, or the page, tool and network tab last visited.
struct LaunchDestination: Equatable {
    var page: PocketPage
    var tool: PocketTool?
    var networkTab: NetworkTab?
    var diskTab: DiskManagerTab?

    /// Stored in the launch page setting instead of a page name.
    static let lastVisitedSetting = "lastVisited"
    static let lastPageKey = "MacPocket.lastPage"
    static let lastToolKey = "MacPocket.lastTool"
    static let lastNetworkTabKey = "MacPocket.lastNetworkTab"
    static let lastDiskTabKey = "MacPocket.lastDiskTab"

    static func atLaunch(from defaults: UserDefaults = .standard) -> LaunchDestination {
        let setting = defaults.string(forKey: PocketPreferenceKey.launchPage)
        let rememberedDiskTab = defaults.string(forKey: lastDiskTabKey).flatMap(DiskManagerTab.init(stored:))
        guard setting == lastVisitedSetting else {
            let stored = setting.flatMap(PocketPage.stored)
            return LaunchDestination(page: stored?.page ?? .overview, diskTab: stored?.diskTab ?? rememberedDiskTab)
        }
        // Pages and tools removed in later versions fall back to the overview; merged ones open where they went.
        guard let stored = defaults.string(forKey: lastPageKey).flatMap(PocketPage.stored) else {
            return LaunchDestination(page: .overview)
        }
        let toolName = stored.page == .tools ? defaults.string(forKey: lastToolKey) : nil
        if let toolName, let tab = DiskManagerTab.replacing(tool: toolName) {
            return LaunchDestination(page: .diskManager, diskTab: tab)
        }
        return LaunchDestination(page: stored.page,
                                 tool: toolName.flatMap(PocketTool.init(rawValue:)),
                                 networkTab: defaults.string(forKey: lastNetworkTabKey).flatMap(NetworkTab.init(rawValue:)),
                                 diskTab: stored.diskTab ?? rememberedDiskTab)
    }

    func remember(in defaults: UserDefaults = .standard) {
        defaults.set(page.rawValue, forKey: Self.lastPageKey)
        if let tool { defaults.set(tool.rawValue, forKey: Self.lastToolKey) } else { defaults.removeObject(forKey: Self.lastToolKey) }
        if let networkTab { defaults.set(networkTab.rawValue, forKey: Self.lastNetworkTabKey) }
        if let diskTab { defaults.set(diskTab.rawValue, forKey: Self.lastDiskTabKey) }
    }

    /// Rewrites a launch-page setting that names a page merged into Disk Yöneticisi, so Settings shows it
    /// selected; the tab it became is remembered, so later launches still open there.
    static func migrateMergedPages(in defaults: UserDefaults = .standard) {
        guard let setting = defaults.string(forKey: PocketPreferenceKey.launchPage), PocketPage(rawValue: setting) == nil,
              let stored = PocketPage.stored(setting) else { return }
        defaults.set(stored.page.rawValue, forKey: PocketPreferenceKey.launchPage)
        if let tab = stored.diskTab { defaults.set(tab.rawValue, forKey: lastDiskTabKey) }
    }
}
