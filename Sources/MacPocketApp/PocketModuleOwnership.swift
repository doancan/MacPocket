import Foundation
import MacPocketCore

// Which module each page, tool and catalog entry belongs to. Lists leave out what belongs only to modules that are
// off (`ModuleVisibility`), and `PocketNavigation` sends a link to such a destination to Settings › Modules instead.

extension PocketPage {
    /// Empty for the core pages, which are always shown.
    var owners: Set<PocketModule> {
        switch self {
        case .ssh: [.ssh]
        case .developer: [.developer]
        case .benchmark: [.benchmark]
        case .network: [.networkTools]
        case .overview, .performance, .power, .menuBar, .diskManager, .applications, .tools: []
        }
    }
}

extension PocketTool {
    /// Empty for the tools that are part of the core app. Fare spans two modules and stays while either is on;
    /// each of its tabs shows its own module state.
    var owners: Set<PocketModule> {
        switch self {
        case .windowSwitcher: [.windowSwitcher]
        case .windowLayout: [.windowLayout]
        case .clipboard: [.clipboard]
        case .quitGuard: [.quitGuard]
        case .brightness, .displays: [.displays]
        case .freezer: [.freezer]
        case .screenGrab: [.screenGrab]
        case .screenshot: [.screenshot]
        case .mouse: [.mouseButtons, .mouseScroll]
        case .trackpad: [.trackpad]
        case .audio: [.audioOutput]
        case .mixer: [.mixer]
        case .recorder: [.recorder]
        case .commandBar: [.commandBar]
        case .shelf: [.shelf]
        case .dockPreview: [.dockPreview]
        case .textSnippets: [.textSnippets]
        case .menuBarOrganizer: [.menuBarOrganizer]
        case .screenCleaning, .practical, .hiddenSettings, .quickActions, .peripherals, .powerSchedule, .startupItems,
             .maintenance, .securityCheckup: []
        }
    }
}

/// Where a catalog id leads: the ids of the Tools hub, the sidebar search, the command bar, favorites, recents and
/// `--open-tool`. Retired ids keep leading where their tool went.
enum CatalogTarget: Equatable {
    case page(PocketPage)
    case tool(PocketTool)
    case mouse(MouseTab)
    case network(NetworkTab)
    case disk(DiskManagerTab)
    case performance(PerformanceTab)
    case developer(DeveloperTab)
    case applications(ApplicationsSection)
    case menuBar(MenuBarModule)
    /// Former file tools: the map tab opens on the view that did their job.
    case downloadsMap, duplicatesMap, staleFilesMap

    init?(catalogID id: String) {
        if let tab = NetworkTab(rawValue: id) { self = .network(tab); return }
        if let section = ApplicationsSection(rawValue: id) { self = .applications(section); return }
        if let tab = DiskManagerTab(stored: id) { self = .disk(tab); return }
        if let tab = DeveloperTab(rawValue: id) { self = .developer(tab); return }
        if let tab = PerformanceTab(rawValue: id) { self = .performance(tab); return }
        guard let target = Self.named[id] else { return nil }
        self = target
    }

    private static let named: [String: CatalogTarget] = [
        "keep-awake": .page(.power),
        "command-bar": .tool(.commandBar),
        "shelf": .tool(.shelf),
        "dock-preview": .tool(.dockPreview),
        "text-snippets": .tool(.textSnippets),
        "practical-tools": .tool(.practical),
        "screen-cleaning": .tool(.screenCleaning),
        "quick-actions": .tool(.quickActions),
        "quit-guard": .tool(.quitGuard),
        "brightness": .tool(.brightness),
        "freezer": .tool(.freezer),
        "screen-grab": .tool(.screenGrab),
        "mouse": .tool(.mouse),
        // Former separate mouse tools, now tabs of Fare; their ids stay valid for links, favorites and recents.
        "mouse-buttons": .mouse(.buttons),
        "mouse-scroll": .mouse(.scrolling),
        "trackpad": .tool(.trackpad),
        "audio": .tool(.audio),
        "mixer": .tool(.mixer),
        "recorder": .tool(.recorder),
        "screenshot": .tool(.screenshot),
        // The former Bluetooth Pilleri tool lives in the Stats Bar's Bluetooth module.
        "bluetooth-battery": .menuBar(.bluetooth),
        // Stats Bar modules that release notes name on their own.
        "weather": .menuBar(.weather),
        "ai-usage": .menuBar(.aiUsage),
        "displays": .tool(.displays),
        "menu-bar-organizer": .tool(.menuBarOrganizer),
        // The former Kablo Etki Haritası is the inspector of USB ve Thunderbolt.
        "peripherals": .tool(.peripherals),
        "cable-impact": .tool(.peripherals),
        // Former tools, now part of Disk Yöneticisi; their ids stay valid for links, favorites and recents.
        "usb-eject": .disk(.overview),
        "disk-health": .disk(.overview),
        "power-schedule": .tool(.powerSchedule),
        "startup-items": .tool(.startupItems),
        "maintenance": .tool(.maintenance),
        "security-checkup": .tool(.securityCheckup),
        "task-manager": .performance(.processes),
        // The former Sistem Raporları tool: Sistem İzleme shows the same data structured.
        "system-reports": .performance(.overview),
        "window-switcher": .tool(.windowSwitcher),
        "hidden-settings": .tool(.hiddenSettings),
        "clipboard": .tool(.clipboard),
        "window-layout": .tool(.windowLayout),
        "downloads": .downloadsMap,
        "duplicates": .duplicatesMap,
        "large-old": .staleFilesMap,
        "trash": .disk(.systemData),
    ]

    var owners: Set<PocketModule> {
        switch self {
        case .page(let page): page.owners
        case .tool(let tool): tool.owners
        case .mouse(let tab): tab == .buttons ? [.mouseButtons] : [.mouseScroll]
        case .network: PocketPage.network.owners
        case .developer: PocketPage.developer.owners
        case .menuBar(let module): module.owningModule.map { [$0] } ?? []
        case .disk, .performance, .applications, .downloadsMap, .duplicatesMap, .staleFilesMap: []
        }
    }

    /// The modules a catalog id belongs to; empty for an unknown id, which opens nothing anyway.
    static func owners(ofCatalogID id: String) -> Set<PocketModule> {
        CatalogTarget(catalogID: id)?.owners ?? []
    }
}
