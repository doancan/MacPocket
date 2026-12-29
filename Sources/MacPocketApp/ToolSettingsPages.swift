import MacPocketClipboard
import MacPocketCore
import MacPocketHomebrew
import MacPocketMenuBarOrganizer
import MacPocketProcesses

/// The main window's pages, tools and tabs as the Settings search sees them: what each is called there and the
/// settings it lists next to its rows. `PocketModel.open(_:)` opens them.
extension CatalogTarget {
    /// Every page, tool and tab, in the order of the sidebar and the Tools page. Not every one has settings.
    static let settingsPages: [CatalogTarget] =
        [.page(.overview)] + PerformanceTab.allCases.map(performance)
        + [.page(.benchmark), .page(.power), .page(.menuBar)] + MenuBarModule.allCases.map(menuBar)
        + DiskManagerTab.allCases.map(disk) + ApplicationsSection.allCases.map(applications)
        + PocketTool.allCases.flatMap { $0 == .mouse ? MouseTab.allCases.map(mouse) : [.tool($0)] }
        + DeveloperTab.allCases.map(developer) + NetworkTab.allCases.map(network) + [.page(.ssh)]

    /// The names a result's path starts with, outermost first.
    var settingsTitles: [String] {
        switch self {
        case .page(let page): [page.localizedTitle]
        case .tool(let tool): [tool.localizedTitle]
        case .mouse(let tab): [PocketTool.mouse.localizedTitle, tab.localizedTitle]
        case .network(let tab): [PocketPage.network.localizedTitle, tab.tabTitle]
        case .disk(let tab): [PocketPage.diskManager.localizedTitle, tab.localizedTitle]
        case .performance(let tab): [PocketPage.performance.localizedTitle, tab.localizedTitle]
        case .developer(let tab): [PocketPage.developer.localizedTitle, tab.localizedTitle]
        case .applications(let section): [PocketPage.applications.localizedTitle, section.title]
        case .menuBar(let module): [PocketPage.menuBar.localizedTitle, module.title]
        case .downloadsMap, .duplicatesMap, .staleFilesMap: CatalogTarget.disk(.lens).settingsTitles
        }
    }

    var settingsSymbol: String {
        switch self {
        case .page(let page): page.icon
        case .tool(let tool): HubTool.catalog.first { $0.pocketTool == tool }?.icon ?? PocketPage.tools.icon
        case .mouse: CatalogTarget.tool(.mouse).settingsSymbol
        case .network(let tab): tab.symbol
        case .disk(let tab): tab.symbol
        case .performance(let tab): tab.symbol
        case .developer(let tab): tab.symbol
        case .applications(let section): section.symbol
        case .menuBar(let module): module.symbol
        case .downloadsMap, .duplicatesMap, .staleFilesMap: CatalogTarget.disk(.lens).settingsSymbol
        }
    }

    /// The settings a search finds on this page, listed by the page itself next to its rows. Empty for a page without
    /// settings; `ToolSettingsSearchTests` names each of those with the reason.
    @MainActor var searchItems: [SettingsSearchItem] {
        switch self {
        case .page(let page): page.settingsSearchItems
        case .tool(let tool): tool.settingsSearchItems
        case .mouse(.buttons): MouseButtonsView.searchItems + MouseClickFilterCard.searchItems
        case .mouse(.scrolling): MouseScrollView.searchItems
        case .mouse(.pointer): MousePointerView.searchItems
        case .network(let tab): tab.settingsSearchItems
        case .disk(.systemData): SystemDataView.searchItems
        case .disk(.lens): RemovalModePicker.searchItems
        case .disk(.overview): []
        case .performance(.processes): ProcessesView.searchItems
        case .performance(.overview), .performance(.cpu): []
        case .developer(.homebrew): DeveloperHomebrewView.searchItems
        case .developer(.storageLocation): DeveloperStorageLocationView.searchItems
        case .developer(.projects): DeveloperProjectsActions.searchItems
        case .developer(.simulators), .developer(.containers), .developer(.toolchain), .developer(.ghostty): []
        case .applications(.updates): ApplicationUpdateSourcesView.searchItems
        case .applications(.installed), .applications(.leftovers): []
        case .menuBar(let module): MenuBarModuleInspector.searchItems(for: module)
        case .downloadsMap, .duplicatesMap, .staleFilesMap: []
        }
    }
}

private extension PocketPage {
    @MainActor var settingsSearchItems: [SettingsSearchItem] {
        switch self {
        case .power: PowerManagementView.searchItems
        case .menuBar: MenuBarGeneralInspector.searchItems
        // Tabbed pages list their settings per tab, above.
        case .overview, .performance, .benchmark, .diskManager, .applications, .tools, .developer, .network, .ssh: []
        }
    }
}

private extension PocketTool {
    @MainActor var settingsSearchItems: [SettingsSearchItem] {
        switch self {
        case .screenCleaning: ScreenCleaningView.searchItems
        case .windowSwitcher: SwitcherSettingsForm.searchItems
        case .hiddenSettings: HiddenSettingsView.searchItems
        case .clipboard: ClipboardHistoryView.searchItems
        case .windowLayout: WindowLayoutView.searchItems
        case .quitGuard: QuitGuardView.searchItems
        case .brightness: DisplayBrightnessView.searchItems
        case .freezer: AppFreezerView.searchItems
        case .screenGrab: ScreenGrabView.searchItems
        case .trackpad: TrackpadView.searchItems
        case .audio: AudioOutputView.searchItems
        case .mixer: MonitorVolumeCard.searchItems
        case .recorder: ScreenRecorderView.searchItems
        case .screenshot: ScreenshotView.searchItems
        case .displays: DisplaySettingsView.searchItems
        case .powerSchedule: PowerScheduleView.searchItems
        case .commandBar: CommandBarSettingsView.searchItems
        case .shelf: ShelfSettingsView.searchItems
        case .dockPreview: DockPreviewSettingsView.searchItems
        case .textSnippets: TextSnippetsView.searchItems
        case .menuBarOrganizer: MenuBarOrganizerView.searchItems
        // Fare lists its settings per tab, above.
        case .mouse, .practical, .quickActions, .peripherals, .startupItems, .maintenance, .securityCheckup: []
        }
    }
}

private extension NetworkTab {
    @MainActor var settingsSearchItems: [SettingsSearchItem] {
        switch self {
        case .overview: ConnectionOutageCard.searchItems
        case .traffic: NetworkTrafficView.searchItems
        case .wifi: WiFiView.searchItems
        case .localNetwork: LANScannerView.searchItems
        case .speedTest: SpeedTestView.searchItems
        case .ports: PortManagerView.searchItems
        case .hosts, .internetControl: []
        }
    }
}
