import AppKit
import MacPocketCore
import MacPocketMenuBarOrganizer
import MacPocketProcesses
import MacPocketSSH
import MacPocketUI
import SwiftUI

/// What a popover shows: the grouped item's tabbed view, or one separate module.
enum MenuBarPopoverContent: Equatable {
    case grouped
    case module(MenuBarModule)
}

/// Popover root. Created when the popover opens and released when it closes, so nothing here
/// re-renders while the popover is hidden.
struct PocketMenuBarView: View {
    var model: PocketModel
    /// Not observed: the panel's tab bar, rows and footer must not redraw on every sample; the chart views observe it.
    let history: MenuBarHistory
    @ObservedObject private var store = MenuBarSettingsStore.shared
    let content: MenuBarPopoverContent
    /// Closes the popover (a clipboard paste must reach the app in front).
    var close: @MainActor () -> Void = {}
    /// Made once per popover, so the environment value stays equal across updates.
    private let closer: MenuBarPopoverCloser
    var pasteTarget: NSRunningApplication?

    @AppStorage(Self.selectedTabKey) private var storedTab = MenuBarModule.cpu.rawValue
    @State private var selection: MenuBarModule
    @State private var showsSSH = false
    /// Tabs, rows and footer entries of a module that is off are left out.
    @ObservedObject private var modules = PocketModuleRuntime.shared

    init(model: PocketModel, history: MenuBarHistory, content: MenuBarPopoverContent, close: @escaping @MainActor () -> Void = {},
         pasteTarget: NSRunningApplication? = nil) {
        self.pasteTarget = pasteTarget
        self.model = model
        self.history = history
        self.content = content
        self.close = close
        closer = MenuBarPopoverCloser(close)
        // Reopen on the last tab (or the first, when the user chose that) without a first frame on another tab.
        let preferences = MenuBarSettingsStore.shared.preferences
        let stored = UserDefaults.standard.string(forKey: Self.selectedTabKey) ?? ""
        let first = preferences.panelTabs(available: \.isRuntimeAvailable).first ?? .cpu
        _selection = State(initialValue: preferences.panelOpensOnLastTab ? (MenuBarModule(rawValue: stored) ?? first) : first)
    }

    /// Width of the popover and its content.
    static let width: CGFloat = 368
    static let selectedTabKey = "MacPocket.menubar.selectedTab"
    /// The grouped popover keeps one size for every tab (Stats Bar › Açılır panel), so switching tabs never
    /// resizes or jumps it; taller content scrolls.
    private var groupedContentHeight: CGFloat { CGFloat(store.preferences.panelHeight.points) }

    private var module: MenuBarModule {
        if case let .module(module) = content { return module }
        return selection
    }

    /// The enabled modules in menu bar order, without those hidden from the panel (`MenuBarPreferences.panelTabs`).
    private var tabModules: [MenuBarModule] { store.preferences.panelTabs(available: \.isRuntimeAvailable) }

    private var tabs: [GlassTab<MenuBarModule>] {
        tabModules.map { GlassTab(id: $0, title: $0.tabTitle, symbol: $0.symbol, tint: $0.tint) }
    }

    var body: some View {
        Group {
            if content == .grouped { grouped } else { single }
        }
        .background { MenuBarPlatter.background }
        .tint(PocketTheme.accent)
        .environment(\.pocketTint, PocketTheme.brand)
        .environment(\.closeMenuBarPopover, closer)
        .environment(\.menuBarPasteTarget, pasteTarget)
        .environment(\.menuBarPageLinks, MenuBarPageLinks(
            tabs: content == .grouped ? Set(tabModules) : [],
            selectTab: { selection = $0 },
            openPage: { page in
                close()
                model.navigation.select(page)
                model.openMainWindow?()
            }))
        .onAppear {
            keepSelectionOnAVisibleTab()
            updateProcessSampling()
            // Opening the panel does not make MacPocket active, so the trackpad row would show a stale permission.
            TrackpadGestureService.shared.refreshTrust()
        }
        .onChange(of: tabModules) { keepSelectionOnAVisibleTab() }
        .onChange(of: selection) { _, value in
            storedTab = value.rawValue
            updateProcessSampling()
        }
        .onDisappear { model.menuBarProcessesWanted = false }
    }

    private var detail: some View {
        MenuBarModuleDetail(module: module, model: model, history: history, binaryUnits: store.preferences.binaryUnits,
                            showsTitle: content != .grouped)
            .padding(PocketSpacing.m)
            .frame(width: Self.width, alignment: .topLeading)
    }

    /// Tab bar, content and footer at a fixed size; the content swaps without a transition.
    private var grouped: some View {
        VStack(spacing: 0) {
            MenuBarTabBar(tabs: tabs, style: store.preferences.displayedPanelTabStyle, selection: $selection)
                .background { GlassTabKeyboardShortcuts(tabs: tabs, selection: $selection) }
                .padding(.horizontal, PocketSpacing.s)
                .padding(.top, PocketSpacing.s)
            ScrollView(.vertical) { detail.id(module) }
                .scrollIndicators(.automatic)
                .frame(height: groupedContentHeight)
            Divider()
            forgottenRow
            developerStorageRow
            trackpadRow
            UpdateIndicator(placement: .panel,
                            insets: EdgeInsets(top: PocketSpacing.s, leading: PocketSpacing.s, bottom: 0, trailing: PocketSpacing.s))
            footer.padding(.horizontal, PocketSpacing.m).padding(.vertical, PocketSpacing.s)
        }
        .frame(width: Self.width)
    }

    /// Forgotten work, above the update cue; nothing while there is none.
    @ViewBuilder private var forgottenRow: some View {
        if modules.available.contains(.forgottenProcesses), !ForgottenGuardService.shared.findings.isEmpty {
            ForgottenPanelRow(service: .shared) {
                close()
                model.navigation.open(PerformanceTab.processes)
                model.openMainWindow?()
            }
            .padding(EdgeInsets(top: PocketSpacing.s, leading: PocketSpacing.s, bottom: 0, trailing: PocketSpacing.s))
        }
    }

    /// The developer disk is away and builds go to the Mac, or the record of what was moved cannot be read; nothing
    /// while it is connected or unused, or while the Developer module (whose page it opens) is off.
    @ViewBuilder private var developerStorageRow: some View {
        if modules.available.contains(.developer), DeveloperStorageService.shared.status.needsAttention {
            DeveloperStoragePanelRow(service: .shared) {
                close()
                model.navigation.open(DeveloperTab.storageLocation)
                model.openMainWindow?()
            }
            .padding(EdgeInsets(top: PocketSpacing.s, leading: PocketSpacing.s, bottom: 0, trailing: PocketSpacing.s))
        }
    }

    /// Trackpad gestures paused or waiting for Accessibility; nothing otherwise.
    private var trackpadRow: some View {
        TrackpadPanelStatusRow(insets: EdgeInsets(top: PocketSpacing.s, leading: PocketSpacing.s, bottom: 0, trailing: PocketSpacing.s)) {
            close()
            model.navigation.open(.trackpad)
            model.openMainWindow?()
        }
    }

    /// A separate item's popover: one module at its natural height.
    private var single: some View {
        VStack(spacing: 0) {
            detail
            Divider()
            forgottenRow
            developerStorageRow
            trackpadRow
            UpdateIndicator(placement: .panel,
                            insets: EdgeInsets(top: PocketSpacing.s, leading: PocketSpacing.s, bottom: 0, trailing: PocketSpacing.s))
            footer.padding(.horizontal, PocketSpacing.m).padding(.vertical, PocketSpacing.s)
        }
        .frame(width: Self.width)
    }

    /// A module switched off since the popover last opened has no tab; fall back to the first one.
    private func keepSelectionOnAVisibleTab() {
        guard !tabModules.contains(selection), let first = tabModules.first else { return }
        selection = first
    }

    /// Process sampling is costly; it runs only while a process list is on screen.
    private func updateProcessSampling() {
        let wanted = module.showsProcesses
        let wasWanted = model.menuBarProcessesWanted && (model.menuBarCPUUsersWanted || module != .cpu)
        model.menuBarProcessesWanted = wanted
        model.menuBarCPUUsersWanted = module == .cpu
        if wanted && !wasWanted && !model.paused {
            Task { await model.refresh() }
        }
    }

    private var footer: some View {
        HStack(spacing: PocketSpacing.xs) {
            Button { model.openMainWindow?() } label: {
                Label("MacPocket’ı aç", systemImage: "macwindow")
                    .font(.callout)
                    .padding(.horizontal, PocketSpacing.s)
                    .frame(height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(MenuBarFooterButtonStyle())
            .keyboardShortcut("0", modifiers: .command)
            .help("MacPocket’ı aç (⌘0)")
            if model.paused {
                Label("Duraklatıldı", systemImage: "pause.circle.fill")
                    .font(.subheadline)
                    .foregroundStyle(PocketTone.warning.readableTextColor)
                    .labelStyle(.titleAndIcon)
                    .accessibilityLabel("İzleme duraklatıldı")
            }
            Spacer(minLength: PocketSpacing.s)
            if modules.available.contains(.menuBarOrganizer) { MenuBarOrganizerFooterEntry() }
            if modules.available.contains(.ssh) {
                footerButton("SSH Hızlı Bağlan", symbol: "terminal") { showsSSH.toggle() }
                    .popover(isPresented: $showsSSH) {
                        SSHQuickConnectView { showsSSH = false }.onGlassSurface()
                    }
            }
            footerButton(model.paused ? "İzlemeyi sürdür" : "İzlemeyi duraklat",
                         symbol: model.paused ? "play.fill" : "pause.fill") { model.paused.toggle() }
            footerButton("Ayarlar", symbol: "gearshape") { model.openSettingsWindow?() }
                .keyboardShortcut(",", modifiers: .command)
            footerButton("MacPocket’tan çık", symbol: "power") { NSApp.terminate(nil) }
                .keyboardShortcut("q", modifiers: .command)
        }
    }

    private func footerButton(_ title: LocalizedStringKey, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body).imageScale(.large)
                .frame(width: 30, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(MenuBarFooterButtonStyle())
        .help(title)
        .accessibilityLabel(title)
    }
}

/// "Menü Çubuğu Simgeleri": the hidden items' list, reachable here even when the organizer's own control is off.
/// Observes the organizer on its own so the rest of the panel doesn't redraw with it.
private struct MenuBarOrganizerFooterEntry: View {
    @ObservedObject private var service = MenuBarOrganizerService.shared
    @State private var showsList = false

    var body: some View {
        if service.enabled, service.hiddenIconCount > 0 {
            Button { showsList.toggle() } label: {
                Image(systemName: "menubar.rectangle")
                    .font(.body).imageScale(.large)
                    .frame(width: 30, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(MenuBarFooterButtonStyle())
            .help("Menü Çubuğu Simgeleri")
            .accessibilityLabel("Menü Çubuğu Simgeleri")
            .popover(isPresented: $showsList) {
                MenuBarOrganizerPopover(service: service) {
                    showsList = false
                    service.openOrganizerPage()
                }
                .task { await service.refresh() }
            }
        }
    }
}

/// Borderless button with a hover/press highlight, like Control Center's small buttons. Labels stay
/// `.primary`: on the glass popover, secondary text falls below a readable contrast.
private struct MenuBarFooterButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HoverHighlight(pressed: configuration.isPressed) { configuration.label }
    }

    private struct HoverHighlight<Label: View>: View {
        let pressed: Bool
        @ViewBuilder var label: () -> Label
        @State private var hovering = false

        var body: some View {
            label()
                .foregroundStyle(.primary)
                .background(Color.primary.opacity(pressed ? 0.14 : hovering ? 0.08 : 0),
                            in: RoundedRectangle(cornerRadius: PocketRadius.small + 1, style: .continuous))
                .onHover { hovering = $0 }
        }
    }
}
