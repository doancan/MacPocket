import AppKit
import MacPocketClipboard
import MacPocketCore
import MacPocketMenuBarOrganizer
import MacPocketUI
import SwiftUI
import MacPocketShared
import MacPocketSSH

struct PocketRootView: View {
    let model: PocketModel
    @ObservedObject private var navigation: PocketNavigation
    @State private var columnVisibility = NavigationSplitViewVisibility.all
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @PocketReduceMotion private var reduceMotion
    /// Tools starred on the Tools page; their rows are selected while they are open.
    @AppStorage(HubTool.favoritesKey) private var favoriteTools = ""
    /// SwiftUI keeps a closed `Window`'s views alive, and they kept re-rendering every sample; the page is
    /// rebuilt when the window opens again.
    @State private var windowOpen = true
    @State private var sidebarSearch = ""
    @State private var sidebarSearchFocused = false
    @ObservedObject private var updates = UpdateService.shared
    /// Pages of modules that are off leave the sidebar.
    @ObservedObject private var modules = PocketModuleRuntime.shared

    private var destinationKey: String { navigation.page.rawValue + "/" + (navigation.tool?.rawValue ?? "") }

    /// Built once, not in `body`: a new closure on every update would count as a changed environment value and
    /// refresh every row that reads it.
    private let openCatalogTarget: OpenCatalogTargetAction

    init(model: PocketModel) {
        self.model = model
        navigation = model.navigation
        openCatalogTarget = OpenCatalogTargetAction { [model] in model.open($0) }
    }

    var body: some View {
        GeometryReader { bounds in
            NavigationSplitView(columnVisibility: $columnVisibility) {
                List(selection: sidebarSelection) {
                    if !sidebarSearch.isEmpty {
                        SidebarSearchResults(query: sidebarSearch, available: modules.available, open: openSearchResult)
                    } else {
                        PocketSidebarPages(navigation: navigation, available: modules.available)
                    }
                }
                .searchable(text: $sidebarSearch, isPresented: $sidebarSearchFocused, placement: .sidebar, prompt: Text("Sayfa veya araç ara"))
                // Return opens the top result, so a page is one search and one key away.
                .onSubmit(of: .search) {
                    if let destination = SidebarSearchIndex.shared.submitDestination(for: sidebarSearch, available: modules.available) {
                        openSearchResult(destination)
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: .pocketSidebarSearch)) { _ in
                    columnVisibility = .all
                    sidebarSearchFocused = true
                }
                .listStyle(.sidebar)
                .navigationTitle(PocketIdentity.displayName)
                .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 280)
                .safeAreaInset(edge: .bottom) {
                    VStack(spacing: PocketSpacing.s) {
                        UpdateIndicator(placement: .sidebar)
                        PocketSidebarSettingsButton()
                    }
                    .padding(.horizontal, 10).padding(.bottom, 10)
                }
            } detail: {
                // Outside the crossfade: a page fading out must not take the row meant for the one coming in.
                SettingsSearchReveal(isActive: windowOpen, accepts: { $0.toolPage != nil }) {
                    Group { if windowOpen { destination } else { Color.clear } }
                        // A short crossfade on page/tool changes only; nothing animates while a page is idle.
                        .id(destinationKey)
                        .transition(.opacity.combined(with: .offset(y: 6)))
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: destinationKey)
                }
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
                    .clipped()
                    // One button language everywhere; explicit styles (.plain, .pocketPrimary…) still win.
                    .buttonStyle(.pocketSecondary)
                    .background { PocketBackdrop(tint: navigation.page.tint) }
                    .environment(\.pocketTint, navigation.page.tint)
                    .onReceive(NotificationCenter.default.publisher(for: .pocketOpenTool)) { note in
                        if let id = note.object as? String { openCatalogTool(id) }
                    }
                    .navigationTitle(navigation.title)
                    // The page heading already names the page; the toolbar keeps only its buttons and the
                    // backdrop flows under it, so there is no separator line to misalign with the sidebar.
                    .modifier(PocketToolbarChrome())
                    .toolbar(id: "MacPocket.main") {
                        ToolbarItem(id: "back", placement: .navigation) {
                            if navigation.tool != nil {
                                Button { navigation.select(.tools) } label: { Label("Araçlara Dön", systemImage: "chevron.left") }
                                    .help("Araçlara dön (⌘[)")
                            }
                        }
                        if PocketToolbarPolicy.showsMonitoringControls(page: navigation.page, tool: navigation.tool) {
                            ToolbarItem(id: "refresh", placement: .primaryAction) { PocketRefreshButton(model: model) }
                            ToolbarItem(id: "pause", placement: .primaryAction) { PocketPauseButton(model: model) }
                            ToolbarItem(id: "interval", placement: .primaryAction) { PocketIntervalMenu(model: model) }
                            // Monitoring controls share one glass group; Settings, when shown, sits in its own.
                            if PocketToolbarPolicy.showsSettingsButton(sidebar: columnVisibility) {
                                ToolbarSpacer(.fixed, placement: .primaryAction)
                            }
                        }
                        if PocketToolbarPolicy.showsUpdateButton(sidebar: columnVisibility, phase: updates.phase) {
                            ToolbarItem(id: "update", placement: .primaryAction) { UpdateToolbarButton() }
                        }
                        if PocketToolbarPolicy.showsSettingsButton(sidebar: columnVisibility) {
                            ToolbarItem(id: "settings", placement: .primaryAction) {
                                SettingsLink { Label("Ayarlar", systemImage: "gearshape") }.help("Ayarlar (⌘,)")
                            }
                        }
                    }
            }
            .frame(width: bounds.size.width, height: bounds.size.height)
        }
        .frame(minWidth: 960, minHeight: 620)
        .background { MainWindowVisibility(changed: { model.setMainWindowVisible($0) }, opened: { windowOpen = $0 })
            .frame(width: 1, height: 1).allowsHitTesting(false) }
        .onAppear {
            if !PocketLaunch.handledFirstWindow {
                let closesWindow = PocketLaunch.closesLaunchWindow(startedInBackground: PocketLaunch.startedInBackground,
                                                                   windowRequested: PocketLaunch.windowRequested,
                                                                   showsWindow: PocketLaunch.showsWindow)
                if closesWindow, PocketLaunch.startedInBackground { dismissWindow(id: "main"); return }
                PocketLaunch.handledFirstWindow = true
                #if DEBUG
                if CommandLine.arguments.contains("--open-ai-usage") { openWindow(id: "ai-usage") }
                #endif
                // First run (or a relaunch in the middle of granting permissions): the setup wizard comes
                // first.
                if OnboardingRecord.needsPresentation() {
                    openWindow(id: "onboarding")
                    NSApp.activate(ignoringOtherApps: true)
                } else if WhatsNewModel.shared.takeLaunchWindow() {
                    // The person restarted into this update themselves: show what changed, once.
                    openWindow(id: "whats-new")
                    NSApp.activate(ignoringOtherApps: true)
                }
                // "Show main window at launch" off: SwiftUI always creates the window, so close it right
                // away. The open action `PocketCommands` captured keeps working for the menu bar and the Dock icon.
                if closesWindow { dismissWindow(id: "main"); return }
            }
            Task { await model.refresh() }
        }
        .onDisappear { model.setMainWindowVisible(false) }
        .environment(\.openCatalogTarget, openCatalogTarget)
    }

    /// The row that matches the destination on screen: a starred tool's own row while it is open, otherwise its page.
    private var sidebarSelection: Binding<PocketSidebarItem?> {
        Binding(get: {
            if navigation.page == .tools, let tool = navigation.tool,
               HubTool.sidebarFavorites(in: favoriteTools, available: modules.available).contains(where: { $0.pocketTool == tool }) {
                return .tool(tool)
            }
            return .page(navigation.page)
        }, set: { item in
            switch item {
            case .page(let page): navigation.select(page)
            case .tool(let tool): navigation.open(tool)
            case nil: break
            }
        })
    }

    @ViewBuilder private var destination: some View {
        // Only a setting found by a search opens the page of a module that is off.
        if let module = ModuleVisibility.blockingModule(owners: navigation.page.owners, available: modules.available) {
            DisabledModuleView(module: module)
        } else {
            page
        }
    }

    @ViewBuilder private var page: some View {
        switch navigation.page {
        case .overview: OverviewView(model: model, applications: model.applications, navigation: navigation)
        case .performance: PerformanceView(model: model)
        case .power: PowerManagementView(model: model)
        case .diskManager: DiskManagerView(model: model)
        case .applications: ApplicationsView(model: model.applications)
        case .ssh: SSHManagerView()
        case .menuBar: MenuBarStudioView(model: model)
        case .network: NetworkManagementView(model: model)
        case .benchmark: BenchmarkView(model: model)
        case .developer: DeveloperView(model: model)
        case .tools:
            if let tool = navigation.tool {
                ToolPage(tool: tool, navigation: navigation)
            } else {
                ToolsHubView(model: model, openTool: openCatalogTool)
            }
        }
    }

    private func openCatalogTool(_ id: String) { model.openCatalogTool(id) }

    private func openSearchResult(_ destination: SidebarDestination) {
        switch destination {
        case .page(let page): navigation.select(page)
        case .tool(let id): openCatalogTool(id)
        }
        sidebarSearch = ""
    }

}

/// The page of one tool, or the notice that its module is turned off. The window and the tool page images
/// (`ToolPageRenderTests`) draw from this one switch.
struct ToolPage: View {
    let tool: PocketTool
    @ObservedObject var navigation: PocketNavigation
    @ObservedObject private var modules = PocketModuleRuntime.shared

    var body: some View {
        // Navigation opens a tool of a module that is off only for a setting found by a search; this also covers a
        // page left open in a closed window.
        if let module = ModuleVisibility.blockingModule(owners: tool.owners, available: modules.available) {
            DisabledModuleView(module: module)
        } else {
            page
        }
    }

    @ViewBuilder private var page: some View {
        switch tool {
        case .practical:
            #if DEBUG
            PracticalToolsView(workspace: ToolUIAudit.practicalWorkspace ?? .shared)
            #else
            PracticalToolsView()
            #endif
        case .screenCleaning: ScreenCleaningView()
        case .windowSwitcher: WindowSwitcherView()
        case .hiddenSettings: HiddenSettingsView()
        case .clipboard: ClipboardHistoryView(service: .shared)
        case .windowLayout: WindowLayoutView()
        case .quickActions: QuickActionsView()
        case .quitGuard: QuitGuardView()
        case .brightness: DisplayBrightnessView()
        case .freezer: AppFreezerView()
        case .screenGrab: ScreenGrabView()
        case .mouse: MouseView(tab: $navigation.mouseTab)
        case .trackpad: TrackpadView()
        case .audio: AudioOutputView()
        case .mixer: VolumeMixerView()
        case .recorder: ScreenRecorderView()
        case .screenshot: ScreenshotView()
        case .displays: DisplaySettingsView()
        case .peripherals: PeripheralsView()
        case .powerSchedule: PowerScheduleView()
        case .startupItems: StartupItemsView()
        case .maintenance: MaintenanceView()
        case .securityCheckup: SecurityCheckupView()
        case .commandBar: CommandBarSettingsView()
        case .shelf: ShelfSettingsView()
        case .dockPreview: DockPreviewSettingsView()
        case .textSnippets: TextSnippetsView()
        case .menuBarOrganizer: MenuBarOrganizerView(service: .shared)
        }
    }
}

/// The SSH menu, while the SSH module is on; building it creates the SSH runtime.
struct PocketSSHCommands: Commands {
    @ObservedObject private var modules = PocketModuleRuntime.shared

    var body: some Commands {
        if modules.available.contains(.ssh) { SSHCommands() }
    }
}

/// The sidebar's rows: the tools starred on the Tools page, then the pages by section. The window and the sidebar
/// images (`SidebarFavoritesRenderTests`) draw from this view.
struct PocketSidebarPages: View {
    @ObservedObject var navigation: PocketNavigation
    let available: Set<PocketModule>
    @AppStorage(PocketPreferenceKey.sidebarIcons) private var sidebarIcons = PocketSidebarIconStyle.standard
    @AppStorage(HubTool.favoritesKey) private var favoriteTools = ""

    var body: some View {
        let favorites = HubTool.sidebarFavorites(in: favoriteTools, available: available)
        if !favorites.isEmpty {
            Section("Favoriler") {
                ForEach(favorites) { favoriteRow($0) }
                    .onMove { source, destination in
                        favoriteTools = HubTool.movingFavorites(fromOffsets: source, toOffset: destination,
                                                                visible: favorites.map(\.id), in: favoriteTools)
                    }
            }
        }
        ForEach(PocketSidebarSection.visible(available: available)) { section in
            Section(section.title) { ForEach(section.pages) { pageRow($0) } }
        }
    }

    @ViewBuilder private func favoriteRow(_ tool: HubTool) -> some View {
        if let pocketTool = tool.pocketTool {
            HStack(spacing: 10) {
                PocketSidebarIcon(symbol: tool.icon, tint: tool.category.tint, size: 24, style: sidebarIcons)
                Text(tool.title).font(.body)
            }
            .tag(PocketSidebarItem.tool(pocketTool)).padding(.vertical, 4)
            .contentShape(Rectangle())
            .contextMenu {
                Button("Favorilerden Çıkar") { unstar(tool) }
            }
            .accessibilityAction(named: Text("Favorilerden Çıkar")) { unstar(tool) }
        }
    }

    private func pageRow(_ page: PocketPage) -> some View {
        HStack(spacing: 10) {
            PocketSidebarIcon(symbol: page.icon, tint: page.tint, size: 24, style: sidebarIcons)
            Text(page.localizedTitle).font(.body)
        }
        .tag(PocketSidebarItem.page(page)).padding(.vertical, 4)
            .contentShape(Rectangle())
            .simultaneousGesture(TapGesture().onEnded { navigation.select(page) })
    }

    private func unstar(_ tool: HubTool) { favoriteTools = HubTool.togglingFavorite(tool.id, in: favoriteTools) }
}

/// A sidebar row: a page, or a tool starred on the Tools page.
enum PocketSidebarItem: Hashable {
    case page(PocketPage)
    case tool(PocketTool)
}

/// The sidebar's sections and the pages in each, in order. The window and the images of the public site
/// (`SiteScreenshotTests`) draw from this one list.
struct PocketSidebarSection: Identifiable {
    let id: String
    let title: LocalizedStringKey
    let pages: [PocketPage]

    static var all: [PocketSidebarSection] {
        [PocketSidebarSection(id: "mac", title: "Mac’in", pages: [.overview, .performance, .benchmark, .power, .menuBar]),
         PocketSidebarSection(id: "maintenance", title: "Bakım", pages: [.diskManager, .applications, .tools, .developer]),
         PocketSidebarSection(id: "connection", title: "Bağlantı", pages: [.network, .ssh])]
    }

    /// The sections without the pages of modules that are off; a section left empty goes too.
    static func visible(available: Set<PocketModule>) -> [PocketSidebarSection] {
        all.compactMap { section in
            let pages = ModuleVisibility.visible(section.pages, available: available, owners: \.owners)
            return pages.isEmpty ? nil : PocketSidebarSection(id: section.id, title: section.title, pages: pages)
        }
    }
}

/// A sidebar row's icon, following Ayarlar → Kenar çubuğu simgeleri.
struct PocketSidebarIcon: View {
    let symbol: String
    let tint: Color
    let size: CGFloat
    let style: PocketSidebarIconStyle

    var body: some View {
        switch style {
        case .colorful: PocketIconTile(symbol: symbol, tint: tint, size: size)
        case .monochrome:
            Image(systemName: symbol).font(.system(size: 14, weight: .medium))
                .foregroundStyle(.secondary).frame(width: size, height: size).accessibilityHidden(true)
        }
    }
}

/// Bottom of the sidebar: Settings, styled like a sidebar row.
private struct PocketSidebarSettingsButton: View {
    @AppStorage(PocketPreferenceKey.sidebarIcons) private var sidebarIcons = PocketSidebarIconStyle.standard
    @State private var hovering = false

    var body: some View {
        SettingsLink {
            HStack(spacing: PocketSpacing.s) {
                PocketSidebarIcon(symbol: "gearshape.fill", tint: Color(hex: 0x8E8E93), size: 22, style: sidebarIcons)
                Text("Ayarlar")
                Spacer(minLength: 0)
                Text("⌘,").font(.subheadline).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8).padding(.vertical, 7)
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .background(hovering ? Color.primary.opacity(0.07) : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Modülleri Yönet…") { PocketModuleRuntime.shared.showInSettings() }
        }
        .help("MacPocket ayarlarını aç (⌘,)")
    }
}

private struct PocketRefreshButton: View {
    var model: PocketModel
    @State private var refreshCount = 0
    @PocketReduceMotion private var reduceMotion

    var body: some View {
        Button {
            refreshCount += 1
            Task { await model.refresh() }
        } label: {
            Label("Şimdi Yenile", systemImage: "arrow.clockwise")
                .modifier(PocketRefreshSpin(trigger: refreshCount, enabled: !reduceMotion))
        }
        .help("Şimdi yenile (⌘R)")
    }
}

/// One clockwise turn of the refresh glyph per click .
private struct PocketRefreshSpin: ViewModifier {
    let trigger: Int
    let enabled: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content.symbolEffect(.rotate.clockwise, options: .speed(1.6), value: trigger)
        } else {
            content
        }
    }
}

private struct PocketPauseButton: View {
    var model: PocketModel
    var body: some View {
        Button { model.paused.toggle() } label: {
            Label(model.paused ? "İzlemeyi Sürdür" : "İzlemeyi Duraklat", systemImage: model.paused ? "play" : "pause")
                .contentTransition(.symbolEffect(.replace))
        }.help("İzlemeyi duraklat/sürdür (⇧⌘P)")
    }
}
private struct PocketIntervalMenu: View {
    @Bindable var model: PocketModel
    var body: some View {
        Menu {
            Picker("Yenileme Aralığı", selection: $model.refreshSeconds) {
                Text("1 saniye").tag(1.0)
                Text("2 saniye").tag(2.0)
                Text("5 saniye").tag(5.0)
                Text("10 saniye").tag(10.0)
            }
        } label: { Label("Yenileme Aralığı", systemImage: "timer") }.help("Yenileme aralığı: \(Int(model.refreshSeconds)) saniye")
    }
}

struct PocketCommands: Commands {
    @Bindable var model: PocketModel
    @ObservedObject private var navigation: PocketNavigation
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @AppStorage("MacPocket.showMenuBar") private var showMenuBar = true
    @ObservedObject private var updates = UpdateService.shared
    /// Menu items of modules that are off are left out.
    @ObservedObject private var modules = PocketModuleRuntime.shared
    init(model: PocketModel) { self.model = model; navigation = model.navigation }

    /// The menu bar item, the Dock icon and links open windows through the model. The menus exist from the start of
    /// every launch, a window only when one is shown. Nothing observes these properties, so setting them here
    /// invalidates no view.
    private func captureWindowActions() {
        let windowAction = openWindow, settingsAction = openSettings
        AIUsageIntegration.openSettingsWindow = {
            windowAction(id: "ai-usage")
            NSApp.activate(ignoringOtherApps: true)
        }
        model.openMainWindow = { showPocketWindow(windowAction) }
        model.openSettingsWindow = { settingsAction(); NSApp.activate(ignoringOtherApps: true) }
    }

    var body: some Commands {
        let _ = captureWindowActions()
        SidebarCommands()
        ToolbarCommands()
        CommandGroup(replacing: .newItem) {
            Button("MacPocket Penceresini Göster") { showPocketWindow(openWindow) }.keyboardShortcut(PocketMenuShortcut.showWindow.keyboardShortcut)
        }
        CommandGroup(after: .appInfo) {
            // Check stays in the menu whatever was found before: it reads the feed again.
            Button("Güncellemeleri Denetle…") { updates.checkForUpdates() }
                .disabled(!updates.canCheck || updates.phase.isUnderway)
            switch updates.phase {
            case .available:
                Button("Güncelle ve Yeniden Başlat") { updates.installUpdate() }
                    .disabled(!updates.canCheck)
            case .ready:
                Button("Güncellemeyi Kur ve Yeniden Başlat") { updates.restartToInstall() }
                    .disabled(PocketActivity.blocker != nil)
            case .idle, .downloading, .preparing, .installing:
                EmptyView()
            }
            Button("Yenilikler…") { showWhatsNew(since: nil, openWindow: openWindow) }
        }
        CommandGroup(after: .appSettings) {
            if modules.available.contains(.aiUsage) {
                Button("AI Kullanımı…") { openWindow(id: "ai-usage"); NSApp.activate(ignoringOtherApps: true) }
            }
            Button("Modülleri Yönet…") { PocketModuleRuntime.shared.showInSettings() }
            Button("Kurulum Sihirbazı…") { openWindow(id: "onboarding"); NSApp.activate(ignoringOtherApps: true) }
        }
        CommandGroup(after: .textEditing) {
            Button("Ara…") { NotificationCenter.default.post(name: .pocketFind, object: nil) }
                .keyboardShortcut(PocketMenuShortcut.find.keyboardShortcut)
            Button("Sayfa veya Araç Ara…") {
                showPocketWindow(openWindow)
                NotificationCenter.default.post(name: .pocketSidebarSearch, object: nil)
            }
            .keyboardShortcut(PocketMenuShortcut.sidebarSearch.keyboardShortcut)
        }
        CommandGroup(replacing: .help) {
            Button("MacPocket Yardımı") { NSWorkspace.shared.open(PocketLinks.help) }
            Button("Değişiklik Günlüğü") { NSWorkspace.shared.open(PocketLinks.changelog) }
            Divider()
            Button("Sorun Bildir…") { NSWorkspace.shared.open(PocketLinks.issues) }
        }
        CommandMenu("Git") {
            if modules.available.contains(.shelf) {
                Button("Dosya Rafı’nı Aç") { ShelfService.shared.show() }
            }
            if modules.available.contains(.commandBar) {
                Button("Komut Çubuğu’nu Aç") { CommandBarService.shared.show() }
                    .keyboardShortcut(PocketMenuShortcut.commandBar.keyboardShortcut)
            }
            Divider()
            Button("Hızlı Bakışı Göster") { NotificationCenter.default.post(name: .pocketQuickLook, object: nil) }
                .keyboardShortcut(PocketMenuShortcut.quickLook.keyboardShortcut).disabled(!showMenuBar)
            Divider()
            // A page of a module that is off leaves its number unused, so the others keep theirs.
            ForEach(PocketPage.allCases) { page in
                if ModuleVisibility.isVisible(owners: page.owners, available: modules.available) {
                    Button(page.localizedTitle) { navigation.select(page); showPocketWindow(openWindow) }
                        .keyboardShortcut(page.menuShortcutKey.map { KeyboardShortcut(KeyEquivalent($0), modifiers: .command) })
                }
            }
            Divider()
            Button("Görev Yöneticisi") { navigation.open(PerformanceTab.processes); showPocketWindow(openWindow) }
                .keyboardShortcut(PocketMenuShortcut.taskManager.keyboardShortcut)
            Button("Araçlara Dön") { navigation.select(.tools) }.keyboardShortcut(PocketMenuShortcut.backToTools.keyboardShortcut).disabled(navigation.tool == nil)
        }
        CommandMenu("İzleme") {
            Button("Şimdi Yenile") { Task { await model.refresh() } }.keyboardShortcut(PocketMenuShortcut.refresh.keyboardShortcut)
            Button(model.paused ? "İzlemeyi Sürdür" : "İzlemeyi Duraklat") { model.paused.toggle() }
                .keyboardShortcut(PocketMenuShortcut.pauseMonitoring.keyboardShortcut)
            Divider()
            Picker("Yenileme Aralığı", selection: $model.refreshSeconds) {
                Text("1 saniye").tag(1.0)
                Text("2 saniye").tag(2.0)
                Text("5 saniye").tag(5.0)
                Text("10 saniye").tag(10.0)
            }
            Divider()
            Toggle("Menü Çubuğunda Göster", isOn: $showMenuBar)
        }
    }
}

private struct PocketToolbarChrome: ViewModifier {
    func body(content: Content) -> some View {
        content
            .toolbar(removing: .title)
            .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
    }
}

/// Public pages the Help menu opens.
enum PocketLinks {
    static let repository = URL(string: "https://github.com/doancan/MacPocket")!
    static let site = URL(string: "https://macpocket.app/")!
    static let issues = repository.appending(path: "issues/new")

    /// The website's home page in the app's language: what MacPocket does and how to use each page.
    static var help: URL { help(language: Bundle.main.preferredLocalizations.first) }

    static func help(language: String?) -> URL {
        switch ReleaseNotes.Language(appLanguage: language) {
        case .turkish: site.appending(path: "tr/")
        case .english: site
        }
    }

    /// The site's changelog in the app's language: released versions only, unlike CHANGELOG.md on GitHub, which
    /// also carries the unreleased section.
    static var changelog: URL { changelog(language: Bundle.main.preferredLocalizations.first) }

    static func changelog(language: String?) -> URL {
        switch ReleaseNotes.Language(appLanguage: language) {
        case .turkish: site.appending(path: "tr/changelog/")
        case .english: site.appending(path: "changelog/")
        }
    }

    /// One version's entry on the changelog page; the site anchors each release as `v1-5-4`.
    static func changelog(version: String, language: String?) -> URL {
        var components = URLComponents(url: changelog(language: language), resolvingAgainstBaseURL: false)!
        components.fragment = "v" + version.replacingOccurrences(of: ".", with: "-")
        return components.url!
    }

    static func changelog(version: String) -> URL { changelog(version: version, language: Bundle.main.preferredLocalizations.first) }
}

/// What the main window's toolbar carries, so it only offers what the page in view uses.
enum PocketToolbarPolicy {
    /// Refresh, pause and interval drive live monitoring; pages that show none of it have no use for them.
    static func showsMonitoringControls(page: PocketPage, tool: PocketTool?) -> Bool {
        switch page {
        // Network's tabs and the tools refresh on their own (Ports and Traffic have their own timers).
        case .overview, .performance, .power, .menuBar: true
        case .network, .tools, .diskManager, .applications, .ssh, .benchmark, .developer: false
        }
    }

    /// The sidebar ends with Settings; the toolbar shows it only while the sidebar is hidden, so there is always
    /// exactly one visible way in (besides ⌘,).
    static func showsSettingsButton(sidebar: NavigationSplitViewVisibility) -> Bool { sidebar == .detailOnly }

    /// The update cue lives in the sidebar; while the sidebar is hidden the toolbar carries it instead.
    static func showsUpdateButton(sidebar: NavigationSplitViewVisibility, phase: UpdatePhase) -> Bool {
        showsSettingsButton(sidebar: sidebar) && phase != .idle
    }
}
