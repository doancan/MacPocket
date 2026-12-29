import MacPocketCore
import AppKit
import Combine
import SwiftUI

/// Raw values are stable identifiers (stored as the launch page); show `localizedTitle` instead.
enum PocketPage: String, CaseIterable, Identifiable, Hashable {
    case overview = "Genel Bakış", performance = "Sistem İzleme", power = "Güç Merkezi"
    case menuBar = "İstatistik Çubuğu"
    case diskManager = "Disk Yöneticisi", applications = "Uygulamalar", tools = "Araçlar"
    case network = "Ağ Yönetimi"
    case ssh = "SSH Yöneticisi"
    // ⌘1…⌘9 go to the first nine cases in this order; later pages go after them, so they take no shortcut from
    // another page.
    case benchmark = "Performans"
    case developer = "Geliştirici"
    var id: String { rawValue }

    /// The digit of the page's ⌘ shortcut in the Git menu; pages after the ninth are listed without one.
    var menuShortcutKey: Character? {
        guard let index = Self.allCases.firstIndex(of: self), index < 9 else { return nil }
        return Character(String(index + 1))
    }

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
        case .developer: "chevron.left.forwardslash.chevron.right"
        }
    }

    /// A stored page name, including pages merged into Disk Yöneticisi: they open the tab they became.
    static func stored(_ value: String) -> (page: PocketPage, diskTab: DiskManagerTab?)? {
        if let page = PocketPage(rawValue: value) { return (page, nil) }
        switch value {
        case "Temizlik": return (.diskManager, .systemData)
        case "Disk Analizi": return (.diskManager, .overview)
        default: return nil
        }
    }
}

/// The tabs of Disk Yöneticisi. Raw values are stable identifiers (stored, and used as command-bar ids).
enum DiskManagerTab: String, CaseIterable, Identifiable, Hashable {
    // `systemData` is Disk Temizleyici. `lens` is the Alan Haritası tab; it kept its stored id when the file
    // lists were merged into it.
    case overview = "disk-overview", systemData = "system-data", lens = "space-lens"
    var id: String { rawValue }

    /// A stored or linked tab id, including retired ones: the Dosyalar tab became part of the map, and the
    /// quick cleaner (`system-junk`) became part of Disk Temizleyici.
    init?(stored value: String) {
        switch value {
        case "disk-files": self = .lens
        case "system-junk": self = .systemData
        default: self.init(rawValue: value)
        }
    }

    var symbol: String {
        switch self {
        case .overview: "internaldrive"
        case .systemData: "sparkles"
        case .lens: "square.grid.3x3.square"
        }
    }
    var localizedTitle: String {
        switch self {
        case .overview: String(localized: "Genel Bakış")
        case .systemData: String(localized: "Disk Temizleyici")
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

/// The tabs of Sistem İzleme. Raw values are stable identifiers (stored, also as the launch page setting).
enum PerformanceTab: String, CaseIterable, Identifiable, Hashable {
    case overview = "performance-overview", cpu = "performance-cpu", processes = "performance-processes"
    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .overview: "gauge.with.dots.needle.50percent"
        case .cpu: "cpu"
        case .processes: "list.bullet.rectangle"
        }
    }
    var localizedTitle: String {
        switch self {
        case .overview: String(localized: "Genel Bakış")
        case .cpu: String(localized: "İşlem Gücü")
        case .processes: String(localized: "Görev Yöneticisi")
        }
    }

    /// Tools that became part of Sistem İzleme: a stored or linked tool name opens the tab instead. Görev
    /// Yöneticisi became the Süreçler tab; the raw dumps of Sistem Raporları are shown structured on the overview.
    static func replacing(tool value: String) -> PerformanceTab? {
        switch value {
        case "Görev Yöneticisi": .processes
        case "Sistem Raporları": .overview
        default: nil
        }
    }
}

/// The tabs of Geliştirici. Raw values are stable identifiers (stored, and used as command-bar ids).
enum DeveloperTab: String, CaseIterable, Identifiable, Hashable {
    case storageLocation = "developer-storage-location", simulators = "developer-simulators", projects = "developer-projects"
    case containers = "developer-containers"
    case toolchain = "developer-toolchain", homebrew = "developer-homebrew"
    case ghostty = "developer-ghostty"
    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .storageLocation: "externaldrive"
        case .simulators: "iphone"
        case .projects: "folder"
        case .containers: "shippingbox"
        case .toolchain: "wrench.and.screwdriver"
        case .homebrew: "mug"
        case .ghostty: "terminal"
        }
    }
    var localizedTitle: String {
        switch self {
        case .storageLocation: String(localized: "Depolama Yeri")
        case .simulators: String(localized: "Simülatörler")
        case .projects: String(localized: "Projeler")
        case .containers: String(localized: "Konteynerler")
        case .toolchain: String(localized: "Araç Zinciri")
        case .homebrew: "Homebrew"
        case .ghostty: "Ghostty"
        }
    }
}

/// Raw values are stable identifiers; show `localizedTitle` instead.
enum PocketTool: String, CaseIterable, Identifiable {
    case screenCleaning = "Ekran Temizleme"
    case practical = "Pratik Araçlar"
    case windowSwitcher = "Pencere Geçişi"
    case hiddenSettings = "Gizli Ayarlar", clipboard = "Pano Geçmişi", windowLayout = "Pencere Yerleşimi"
    case quickActions = "Hızlı İşlemler"
    case quitGuard = "Kapatma Koruması", brightness = "Ekran Parlaklığı"
    case freezer = "Uygulama Dondurucu"
    case screenGrab = "Ekrandan Al"
    case mouse = "Fare", trackpad = "Trackpad"
    case audio = "Ses Çıkışı", mixer = "Ses Mikseri"
    case recorder = "Ekran Kaydı", screenshot = "Ekran Görüntüsü", displays = "Ekran Ayarları"
    case peripherals = "USB ve Thunderbolt"
    case powerSchedule = "Güç Zamanlaması"
    case startupItems = "Başlangıç Öğeleri", maintenance = "Bakım"
    case securityCheckup = "Güvenlik Durumu"
    case commandBar = "Komut Çubuğu"
    case shelf = "Dosya Rafı"
    case menuBarOrganizer = "Menü Çubuğu Düzenleyici"
    case dockPreview = "Dock Önizlemeleri"
    case textSnippets = "Metin Kısayolları"
    var id: String { rawValue }

    /// A stored tool name, including the names of tools merged into another one ("Fare Tuşları" and "Fare
    /// Kaydırma" became Fare; Kablo Etki Haritası became USB ve Thunderbolt's inspector). Removed tools
    /// ("Bluetooth Pilleri", now in the Stats Bar) and tools that became a page tab ("Görev Yöneticisi",
    /// "Sistem Raporları"; see `PerformanceTab.replacing(tool:)`) give nil.
    static func stored(_ value: String) -> PocketTool? {
        switch value {
        case "Fare Tuşları", "Fare Kaydırma": .mouse
        case "Kablo Etki Haritası": .peripherals
        default: PocketTool(rawValue: value)
        }
    }
}

/// The tabs of the Fare tool. Raw values are stable identifiers.
enum MouseTab: String, CaseIterable, Identifiable, Sendable {
    case buttons, scrolling, pointer
    var id: String { rawValue }

    /// The tab a stored tool name or catalog id stands for (the former separate tools).
    static func replacing(tool value: String) -> MouseTab? {
        switch value {
        case "Fare Kaydırma", "mouse-scroll": .scrolling
        case "Fare Tuşları", "mouse-buttons": .buttons
        default: nil
        }
    }
}

/// What navigation needs to know about Settings › Modules. Injected so tests can switch modules without the app.
@MainActor
struct PocketModuleAccess {
    var available: () -> Set<PocketModule>
    /// Opens Settings › Modules on the module, in place of one of its destinations.
    var show: (PocketModule) -> Void
    var changes: AnyPublisher<Set<PocketModule>, Never>

    static var live: PocketModuleAccess {
        let runtime = PocketModuleRuntime.shared
        return PocketModuleAccess(available: { runtime.available }, show: { runtime.showInSettings($0) },
                                  changes: runtime.$available.dropFirst().removeDuplicates().eraseToAnyPublisher())
    }
}

/// Navigation changes are independent of the live monitoring publisher. A page, tool or tab that belongs only to
/// modules that are off is not shown: asking for it opens Settings › Modules, and the page on screen when its
/// module is switched off gives way to the overview. Only a found setting opens such a page (`showingOffModules`),
/// which then says that its module is off.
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
    /// The tab Sistem İzleme shows; kept while the person visits other pages.
    @Published var performanceTab: PerformanceTab { didSet { rememberIfChanged(oldValue != performanceTab) } }
    /// The tab Geliştirici shows; kept while the person visits other pages.
    @Published var developerTab: DeveloperTab { didSet { rememberIfChanged(oldValue != developerTab) } }
    /// The tab the Fare tool shows; kept while the person visits other pages.
    @Published var mouseTab: MouseTab = .buttons

    private let modules: PocketModuleAccess
    private var moduleChanges: AnyCancellable?
    private var showsOffModules = false

    init(launch: LaunchDestination = .atLaunch(), modules: PocketModuleAccess = .live) {
        self.modules = modules
        // A remembered or chosen launch page whose module is now off opens the overview.
        let available = modules.available()
        let launchShown = ModuleVisibility.isVisible(owners: launch.page.owners.union(launch.tool?.owners ?? []), available: available)
        page = launchShown ? launch.page : .overview
        tool = launchShown ? launch.tool : nil
        networkTab = launch.networkTab ?? .overview
        diskTab = launch.diskTab ?? .overview
        performanceTab = launch.performanceTab ?? .overview
        developerTab = launch.developerTab ?? .simulators
        mouseTab = launch.mouseTab ?? .buttons
        moduleChanges = modules.changes.sink { [weak self] available in self?.leaveHiddenDestination(available: available) }
    }

    /// True when a destination owned by `owners` may open; otherwise opens Settings › Modules on its module.
    func admits(_ owners: Set<PocketModule>) -> Bool {
        guard !showsOffModules, let blocked = ModuleVisibility.blockingModule(owners: owners, available: modules.available()) else { return true }
        modules.show(blocked)
        return false
    }

    /// Lets `open` reach the page of a module that is off, where a card explains it and turns the module on.
    func showingOffModules(_ open: () -> Void) {
        showsOffModules = true
        defer { showsOffModules = false }
        open()
    }

    /// The page or tool on screen belongs only to modules that were just switched off: go to the overview.
    private func leaveHiddenDestination(available: Set<PocketModule>) {
        let shown = ModuleVisibility.isVisible(owners: page.owners, available: available)
            && ModuleVisibility.isVisible(owners: tool?.owners ?? [], available: available)
        guard !shown else { return }
        tool = nil
        page = .overview
    }

    private func rememberIfChanged(_ changed: Bool) {
        guard changed else { return }
        LaunchDestination(page: page, tool: tool, networkTab: networkTab, diskTab: diskTab, performanceTab: performanceTab,
                          developerTab: developerTab).remember()
    }
    var title: String { page == .tools ? tool?.localizedTitle ?? page.localizedTitle : page.localizedTitle }
    func select(_ page: PocketPage) {
        guard self.page != page || tool != nil, admits(page.owners) else { return }
        tool = nil
        self.page = page
    }
    func openMenuBar(module: MenuBarModule? = nil) {
        menuBarModule = module
        select(.menuBar)
    }
    func open(_ tab: NetworkTab) {
        guard admits(PocketPage.network.owners) else { return }
        networkTab = tab
        tool = nil
        page = .network
    }
    func open(_ tool: PocketTool) {
        guard admits(tool.owners) else { return }
        page = .tools
        self.tool = tool
    }
    func open(_ tab: MouseTab) {
        guard admits(CatalogTarget.mouse(tab).owners) else { return }
        mouseTab = tab
        open(.mouse)
    }
    func open(_ tab: PerformanceTab) {
        performanceTab = tab
        tool = nil
        page = .performance
    }
    func open(_ tab: DiskManagerTab) {
        diskTab = tab
        tool = nil
        page = .diskManager
    }
    func open(_ tab: DeveloperTab) {
        guard admits(PocketPage.developer.owners) else { return }
        developerTab = tab
        tool = nil
        page = .developer
    }
}

/// Operations MacPocket must not be quit or restarted in the middle of; read by the quit guard and the update cue.
@MainActor
@Observable
final class PocketOperationState {
    static let shared = PocketOperationState()
    private var tracker = BusyActivityTracker()

    var running: Set<BusyActivity> { tracker.running }

    /// Every `begin` needs exactly one `end`, also when the operation fails or is cancelled.
    func begin(_ activity: BusyActivity) { tracker.begin(activity) }
    func end(_ activity: BusyActivity) { tracker.end(activity) }
}

/// Where the main window opens: a fixed page from Settings, or the page, tool and network tab last visited.
struct LaunchDestination: Equatable {
    var page: PocketPage
    var tool: PocketTool?
    var networkTab: NetworkTab?
    var diskTab: DiskManagerTab?
    var performanceTab: PerformanceTab?
    var developerTab: DeveloperTab?
    /// Set when the remembered tool was one of the former mouse tools, so Fare opens on its tab.
    var mouseTab: MouseTab?

    /// Stored in the launch page setting instead of a page name.
    static let lastVisitedSetting = "lastVisited"
    static let lastPageKey = "MacPocket.lastPage"
    static let lastToolKey = "MacPocket.lastTool"
    static let lastNetworkTabKey = "MacPocket.lastNetworkTab"
    static let lastDiskTabKey = "MacPocket.lastDiskTab"
    static let lastPerformanceTabKey = "MacPocket.lastPerformanceTab"
    static let lastDeveloperTabKey = "MacPocket.lastDeveloperTab"

    static func atLaunch(from defaults: UserDefaults = .standard) -> LaunchDestination {
        let setting = defaults.string(forKey: PocketPreferenceKey.launchPage)
        let rememberedDiskTab = defaults.string(forKey: lastDiskTabKey).flatMap(DiskManagerTab.init(stored:))
        let rememberedPerformanceTab = defaults.string(forKey: lastPerformanceTabKey).flatMap(PerformanceTab.init(rawValue:))
        let rememberedDeveloperTab = defaults.string(forKey: lastDeveloperTabKey).flatMap(DeveloperTab.init(rawValue:))
        guard setting == lastVisitedSetting else {
            // A chosen Sistem İzleme tab opens that tab; a chosen page opens its first tab, so the launch is the same
            // every time instead of depending on where the person last went.
            if let tab = setting.flatMap(PerformanceTab.init(rawValue:)) { return LaunchDestination(page: .performance, performanceTab: tab) }
            let stored = setting.flatMap(PocketPage.stored)
            return LaunchDestination(page: stored?.page ?? .overview, diskTab: stored?.diskTab ?? rememberedDiskTab,
                                     developerTab: rememberedDeveloperTab)
        }
        // Pages and tools removed in later versions fall back to the overview; merged ones open where they went.
        guard let stored = defaults.string(forKey: lastPageKey).flatMap(PocketPage.stored) else {
            return LaunchDestination(page: .overview)
        }
        let toolName = stored.page == .tools ? defaults.string(forKey: lastToolKey) : nil
        if let toolName, let tab = DiskManagerTab.replacing(tool: toolName) {
            return LaunchDestination(page: .diskManager, diskTab: tab)
        }
        if let toolName, let tab = PerformanceTab.replacing(tool: toolName) {
            return LaunchDestination(page: .performance, performanceTab: tab)
        }
        return LaunchDestination(page: stored.page,
                                 tool: toolName.flatMap(PocketTool.stored),
                                 networkTab: defaults.string(forKey: lastNetworkTabKey).flatMap(NetworkTab.init(rawValue:)),
                                 diskTab: stored.diskTab ?? rememberedDiskTab,
                                 performanceTab: rememberedPerformanceTab,
                                 developerTab: rememberedDeveloperTab,
                                 mouseTab: toolName.flatMap(MouseTab.replacing(tool:)))
    }

    /// Writes only the values that changed: every write posts `UserDefaults.didChangeNotification` to the app's
    /// settings listeners, and a page change touches at most one or two of these.
    func remember(in defaults: UserDefaults = .standard) {
        func store(_ value: String?, _ key: String) {
            guard defaults.string(forKey: key) != value else { return }
            if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
        }
        store(page.rawValue, Self.lastPageKey)
        store(tool?.rawValue, Self.lastToolKey)
        if let networkTab { store(networkTab.rawValue, Self.lastNetworkTabKey) }
        if let diskTab { store(diskTab.rawValue, Self.lastDiskTabKey) }
        if let performanceTab { store(performanceTab.rawValue, Self.lastPerformanceTabKey) }
        if let developerTab { store(developerTab.rawValue, Self.lastDeveloperTabKey) }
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
