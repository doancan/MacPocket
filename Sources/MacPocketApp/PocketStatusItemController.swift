import AppKit
import Combine
import MacPocketClipboard
import MacPocketCore
import MacPocketAIUsage
import MacPocketUI
import SwiftUI

/// Owns the menu bar status items and their popover, independently of the main window.
///
/// - Grouped layout: one item ("grouped") whose popover has one tab per module.
/// - Separate layout: one item per enabled module, each opening that module's detail.
/// Images are re-rendered only when their inputs change (see `MenuBarRenderer.Key`), and the
/// popover's hosting controller exists only while the popover is shown.
@MainActor
final class PocketStatusItemController: NSObject {
    private static let groupedKey = "grouped"

    private let model: PocketModel
    private let store = MenuBarSettingsStore.shared
    private let history = MenuBarHistory.shared
    private var items: [String: NSStatusItem] = [:]
    private var itemOrder: [String] = []
    private var renderKeys: [String: MenuBarRenderer.Key] = [:]
    private var accessibilityTexts: [String: String] = [:]
    /// The spoken label as set on each item: its reading, plus the paused note while the item is dimmed.
    private var accessibilityLabels: [String: String] = [:]
    /// Colored items are drawn for the bar's light or dark appearance, which can flip (system setting, wallpaper)
    /// while no sample arrives to redraw them, e.g. with monitoring paused.
    private var appearanceObservations: [NSKeyValueObservation] = []
    private let popover = NSPopover()
    private lazy var presentation = StatusItemPopoverPresenter(popover: popover, buttons: { [weak self] in self?.items.compactMapValues(\.button) ?? [:] },
        content: { [weak self] key in
            guard let self else { return nil }
            let content: MenuBarPopoverContent = MenuBarModule(rawValue: key).map { .module($0) } ?? .grouped
            // Captured before the popover can activate MacPocket: the clipboard tab pastes into this app.
            let target = NSWorkspace.shared.frontmostApplication
            let hosting = NSHostingController(rootView: PocketMenuBarView(model: self.model, history: self.history, content: content,
                                                                          close: { [weak self] in self?.closePopover() },
                                                                          pasteTarget: target))
            hosting.sizingOptions = [.preferredContentSize]
            return hosting
        }, didClose: { [weak self] in self?.model.menuBarProcessesWanted = false })
    private var subscriptions = Set<AnyCancellable>()
    /// What the items of module-owned readings follow, held only while their module runs (`follow(_:running:)`), so a
    /// module that is off is never created for the menu bar.
    private var moduleSubscriptions: [PocketModule: Set<AnyCancellable>] = [:]
    /// Advances the keep-awake countdown while monitoring is paused (samples drive `refresh` otherwise).
    private var clock: Timer?
    private var refreshScheduled = false
    /// Brightness and night mode are observed only once their module is in the menu bar.
    private var observesDisplays = false
    /// Redraws the clock item on the second (with seconds) or on the minute boundary.
    private var timeTimer: Timer?
    private var timeTimerShowsSeconds = false
    /// Items that show only while active or on an alert (`MenuBarItemVisibility`).
    private var autoHide = MenuBarAutoHide()

    init(model: PocketModel) {
        self.model = model
        super.init()
        popover.behavior = .transient
        popover.animates = true
        updateAppearance()
        refresh()
        // Observation (not Combine) drives the menu bar: only `system` and `paused` writes reach here.
        observe({ [model] in model.system }) { controller, snapshot in
            if let snapshot {
                controller.history.record(snapshot)
                MenuBarInsights.shared.record(snapshot)
            }
            controller.refresh()
        }
        store.$preferences.dropFirst().removeDuplicates().receive(on: RunLoop.main).sink { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refresh()
                self?.updatePing()
                self?.updateWiFiSignal()
                self?.updateWeather()
                self?.configureAIUsage()
            }
        }.store(in: &subscriptions)
        updatePing()
        updateWiFiSignal()
        // Items and tabs of a module that is switched off disappear; switched on, they come back.
        PocketModuleRuntime.shared.$available.dropFirst().removeDuplicates().receive(on: RunLoop.main).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }.store(in: &subscriptions)
        // No sample arrives to redraw the items while paused, so the pause itself dims or restores them.
        observe({ [model] in model.paused }) { controller, _ in
            controller.refresh()
            controller.updateTooltips()
        }
        observe({ [model] in model.awakeSession }) { controller, _ in controller.refresh() }
        // Favorites and events change without a new sample (and samples stop while monitoring is paused).
        observe({ LauncherStore.shared.items.count }) { controller, _ in controller.refresh() }
        // The newest event, not the count: a full log keeps its count when a new event pushes out the oldest.
        observe({ MenuBarInsights.shared.events.events.last?.id }) { controller, _ in controller.refresh() }
        DefaultsKeyObserver.shared.observe([PocketPreferenceKey.reduceMotion]) { [weak self] in self?.updateAppearance() }
            .store(in: &subscriptions)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification)
            .receive(on: RunLoop.main).sink { [weak self] _ in
                MainActor.assumeIsolated { self?.updateAppearance() }
            }.store(in: &subscriptions)
        NotificationCenter.default.publisher(for: NSLocale.currentLocaleDidChangeNotification)
            .receive(on: RunLoop.main).sink { [weak self] _ in
                MainActor.assumeIsolated {
                    MenuBarExternalReadings.resetClockFormatters()
                    self?.refresh()
                }
            }.store(in: &subscriptions)
        NotificationCenter.default.publisher(for: .pocketQuickLook)
            .receive(on: RunLoop.main).sink { [weak self] _ in
                MainActor.assumeIsolated { self?.showPopover(for: nil) }
            }.store(in: &subscriptions)
    }

    /// Follows the readings of a module's items while the module runs; called by the module's lifecycle. Stopping
    /// also stops the work the menu bar asked of it (the forecast refresh, the AI quota polling).
    func follow(_ module: PocketModule, running: Bool) {
        moduleSubscriptions[module] = nil
        defer { refresh() }
        switch module {
        case .clipboard:
            guard running else { return }
            // The clipboard item and tab come and go with clipboard history; its count follows the history.
            let service = ClipboardService.shared
            moduleSubscriptions[module] = [service.$history.map(\.items.count).removeDuplicates()
                .combineLatest(service.$settings.map(\.enabled).removeDuplicates())
                .dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in
                    MainActor.assumeIsolated { self?.refresh() }
                }]
        case .bluetoothBattery:
            guard running else { return }
            let service = BluetoothBatteryService.shared
            moduleSubscriptions[module] = [
                service.$devices.dropFirst().removeDuplicates().receive(on: RunLoop.main).sink { [weak self] _ in
                    MainActor.assumeIsolated { self?.refresh() }
                },
                // The item's colors follow the Bluetooth alert threshold (`MenuBarSharedThresholds`); hiding an
                // accessory changes which one it shows.
                service.$settings.dropFirst().removeDuplicates().receive(on: RunLoop.main).sink { [weak self] _ in
                    MainActor.assumeIsolated { self?.refresh() }
                }]
        case .weather:
            weatherFollowed = running
            guard running else { WeatherService.shared.releaseForModuleStop(); return }
            // The menu bar shows only the forecast and its place; loading/refresh bookkeeping does not redraw it.
            let task = Task { @MainActor [weak self] in
                for await _ in Observations({ (WeatherService.shared.snapshot, WeatherService.shared.location, WeatherService.shared.unitChoice) }) {
                    guard let self else { return }
                    self.refresh()
                }
            }
            moduleSubscriptions[module] = [AnyCancellable { task.cancel() }]
            updateWeather()
        case .audioOutput:
            guard running else { return }
            // The Sound item names the output and shows the microphone mute.
            let output = AudioOutputService.shared, microphone = MicrophoneMuteService.shared
            moduleSubscriptions[module] = [
                // Only the name in use is drawn; device list reads that leave it unchanged redraw nothing.
                output.$current.combineLatest(output.$devices).map { current, devices in devices.first { $0.objectID == current }?.name }
                    .removeDuplicates().dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in
                        MainActor.assumeIsolated { self?.refresh() }
                    },
                microphone.$muted.dropFirst().removeDuplicates().receive(on: RunLoop.main).sink { [weak self] _ in
                    MainActor.assumeIsolated { self?.refresh() }
                }]
        case .aiUsage:
            aiUsageFollowed = running
            guard running else { AIUsageIntegration.shared.stopForModule(); return }
            moduleSubscriptions[module] = [AIUsageService.shared.objectWillChange.receive(on: RunLoop.main).sink { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.configureAIUsage()
                    self?.refresh()
                }
            }]
            configureAIUsage()
        default:
            break
        }
    }

    /// Runs `apply` on the main actor for the current value and every later transaction that
    /// changes what `value` reads. The loop ends with the controller or its subscriptions.
    private func observe<Value: Sendable>(_ value: @escaping @MainActor @Sendable () -> Value,
                                          apply: @escaping @MainActor (PocketStatusItemController, Value) -> Void) {
        let task = Task { @MainActor [weak self] in
            for await current in Observations(value) {
                guard let self else { return }
                apply(self, current)
            }
        }
        subscriptions.insert(AnyCancellable { task.cancel() })
    }

    /// The ping leaves the Mac, so it runs only while the network module shows latency in the menu bar.
    private func updatePing() {
        let preferences = store.preferences
        let wanted = preferences.visible && preferences.enabled.contains(.network)
            && preferences.settings(for: .network).value == .networkPing
        let monitor = model.systemMonitor
        Task { await monitor.setPingEnabled(wanted) }
    }

    /// The signal is an airportd round trip per refresh, so the model reads it only while something shows it.
    private func updateWiFiSignal() {
        let preferences = store.preferences
        model.menuBarWiFiSignalSelected = preferences.settings(for: .network).value == .networkWifiSignal
        model.menuBarNetworkItemShown = preferences.visible && preferences.enabled.contains(.network)
    }

    private var weatherFollowed = false
    private var aiUsageFollowed = false

    private func updateWeather() {
        guard weatherFollowed else { return }
        WeatherService.shared.setEnabled(store.preferences.visible && store.preferences.enabled.contains(.weather))
    }

    private func configureAIUsage() {
        guard aiUsageFollowed else { return }
        AIUsageIntegration.shared.configure(preferences: store.preferences)
    }

    /// The dropdown always follows the macOS light or dark appearance, like the menu bar it hangs from,
    /// whatever the main window's own appearance is set to.
    private func updateAppearance() {
        popover.animates = !PocketReduceMotion.isEnabled
        if popover.appearance != nil { popover.appearance = nil }
    }

    // MARK: Items

    private func desiredKeys(_ preferences: MenuBarPreferences) -> [String] {
        let items = preferences.items(available: \.isRuntimeAvailable)
        return (items.showsGroupedItem ? [Self.groupedKey] : []) + items.modules.map(\.rawValue)
    }

    /// A light/dark flip reports from every item at once; one refresh redraws them all.
    private func scheduleRefresh() {
        guard !refreshScheduled else { return }
        refreshScheduled = true
        Task { @MainActor [weak self] in
            self?.refreshScheduled = false
            self?.refresh()
        }
    }

    private func refresh() {
        let preferences = store.preferences
        let keys = desiredKeys(preferences)
        if keys != itemOrder { rebuildItems(keys) }
        var wants: [MenuBarModule: Bool] = [:]
        for key in keys {
            guard let want = redraw(key, preferences: preferences) else { continue }
            wants[want.module] = want.shows
        }
        updateVisibility(keys, wants: wants)
        updateClock(keys)
        updateTimeTimer(keys)
        if keys.contains(MenuBarModule.display.rawValue) { observeDisplays() }
    }

    /// The clock timer's tick: only the clock item can have changed, so only it is redrawn.
    private func refreshClock() {
        let key = MenuBarModule.clock.rawValue
        guard itemOrder.contains(key) else { return refresh() }
        _ = redraw(key, preferences: store.preferences)
    }

    /// Redraws one item when its reading changed; returns whether a module item has a reason to show.
    private func redraw(_ key: String, preferences: MenuBarPreferences) -> (module: MenuBarModule, shows: Bool)? {
        guard let button = items[key]?.button else { return nil }
        let snapshot = model.system
        let appearance = button.effectiveAppearance
        let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let image: () -> NSImage
        let renderKey: MenuBarRenderer.Key
        let spoken: String
        var want: (module: MenuBarModule, shows: Bool)?
        if let module = MenuBarModule(rawValue: key) {
            let settings = MenuBarSharedThresholds.applied(module, preferences.displayedSettings(for: module))
            let reading = MenuBarFormatter.reading(module, settings: settings, snapshot: snapshot,
                                                   binaryUnits: preferences.binaryUnits,
                                                   weather: module == .weather ? WeatherService.shared.snapshot : nil,
                                                   weatherUnits: module == .weather ? WeatherService.shared.units : .metric,
                                                   // Only the AI Usage item reads it; building it formats every account.
                                                   aiUsage: module == .aiUsage ? AIUsageService.shared.menuBarReading : nil,
                                                   external: MenuBarExternalReadings.reading(for: module, model: model, settings: settings))
            var moduleKey = MenuBarRenderer.moduleKey(module, settings: settings, reading: reading, snapshot: snapshot, history: history)
            // Colored items resolve their label color for the bar's appearance, so they re-render when it
            // flips.
            moduleKey.parts.append(dark ? "dark" : "light")
            if module == .aiUsage { moduleKey.parts.append(AIUsageMenuBarImage.renderKey(service: .shared, settings: settings)) }
            renderKey = moduleKey
            image = {
                if module == .aiUsage, let image = AIUsageMenuBarImage.make(service: .shared, settings: settings, dark: dark) { return image }
                return MenuBarRenderer.module(module, settings: settings, reading: reading, snapshot: snapshot, history: self.history,
                                              appearance: appearance)
            }
            spoken = reading.accessibility
            want = (module, settings.wantsToShow(reading))
        } else {
            let readings = preferences.enabledModules.filter(\.isSystemMetric).map {
                ($0, MenuBarFormatter.reading($0, settings: preferences.settings(for: $0), snapshot: snapshot,
                                              binaryUnits: preferences.binaryUnits))
            }
            let reasons = MenuBarAttention.current(model: model).reasons
            let state = MenuBarRenderer.groupedState(preferences: preferences, snapshot: snapshot, history: history,
                                                     attention: !reasons.isEmpty)
            var groupedKey = MenuBarRenderer.groupedKey(state)
            groupedKey.parts.append(dark ? "dark" : "light")
            renderKey = groupedKey
            image = { MenuBarRenderer.grouped(state, appearance: appearance) }
            let parts = readings.map(\.1.accessibility) + (state.attention ? reasons : [])
            spoken = parts.isEmpty ? String(localized: "Sistem durumu") : parts.joined(separator: ", ")
        }
        if renderKeys[key] != renderKey {
            renderKeys[key] = renderKey
            button.image = image()
        }
        // A paused reading is frozen: dim the items that show one, the way macOS shows an inactive item.
        let dimmed = model.paused && (MenuBarModule(rawValue: key)?.showsMonitoringSamples ?? true)
        if button.appearsDisabled != dimmed { button.appearsDisabled = dimmed }
        if accessibilityTexts[key] != spoken {
            accessibilityTexts[key] = spoken
            updateTooltip(button, spoken: spoken)
        }
        let label = dimmed ? spoken + ", " + String(localized: "İzleme duraklatıldı") : spoken
        if accessibilityLabels[key] != label {
            accessibilityLabels[key] = label
            button.setAccessibilityLabel(String(localized: "MacPocket, \(label)"))
        }
        return want
    }

    /// Hides items whose visibility rule has no reason to show them; the item whose panel is open stays.
    private func updateVisibility(_ keys: [String], wants: [MenuBarModule: Bool]) {
        let modules = keys.compactMap(MenuBarModule.init(rawValue:))
        let pinned = Set([presentation.owner].compactMap { $0.flatMap(MenuBarModule.init(rawValue:)) })
        let shown = autoHide.visible(modules, wants: { wants[$0] ?? true }, pinned: pinned,
                                     hasGroupedItem: keys.contains(Self.groupedKey), now: Date())
        for module in modules {
            guard let item = items[module.rawValue] else { continue }
            let visible = shown.contains(module)
            if item.isVisible != visible { item.isVisible = visible }
        }
    }

    private func observeDisplays() {
        guard !observesDisplays, PocketModule.displays.isAvailable() else { return }
        observesDisplays = true
        DisplayBrightnessService.shared.$displays.dropFirst().removeDuplicates().receive(on: RunLoop.main).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }.store(in: &subscriptions)
        NightModeService.shared.$status.dropFirst().removeDuplicates().receive(on: RunLoop.main).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }.store(in: &subscriptions)
    }

    private func updateTimeTimer(_ keys: [String]) {
        guard keys.contains(MenuBarModule.clock.rawValue) else {
            timeTimer?.invalidate()
            timeTimer = nil
            return
        }
        let seconds = store.preferences.settings(for: .clock).value == .clockTimeSeconds
        guard timeTimer == nil || timeTimerShowsSeconds != seconds else { return }
        timeTimer?.invalidate()
        timeTimerShowsSeconds = seconds
        let now = Date()
        let interval: TimeInterval = seconds ? 1 : 60
        let first = Date(timeIntervalSinceReferenceDate: (now.timeIntervalSinceReferenceDate / interval).rounded(.down) * interval + interval)
        let timer = Timer(fire: first, interval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshClock() }
        }
        timer.tolerance = seconds ? 0.05 : 0.5
        RunLoop.main.add(timer, forMode: .common)
        timeTimer = timer
    }

    private func updateClock(_ keys: [String]) {
        let awake = keys.contains(MenuBarModule.awake.rawValue) && model.awakeSession?.active == true && model.awakeSession?.endsAt != nil
        if awake {
            guard clock == nil else { return }
            let timer = Timer(timeInterval: 20, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
            timer.tolerance = 5
            RunLoop.main.add(timer, forMode: .common)
            clock = timer
        } else {
            clock?.invalidate()
            clock = nil
        }
    }

    private func rebuildItems(_ keys: [String]) {
        presentation.close()
        for item in items.values {
            // macOS keeps an item's hidden state under its position name, which a later item may reuse.
            item.isVisible = true
            NSStatusBar.system.removeStatusItem(item)
        }
        items = [:]
        appearanceObservations = []
        renderKeys = [:]
        accessibilityTexts = [:]
        accessibilityLabels = [:]
        itemOrder = keys
        // macOS places each new item to the left of the previous one, so create right-to-left.
        for key in keys.reversed() {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            // A hidden state left under this position name (quit or crash while an item was hidden) must not carry
            // over; `updateVisibility` hides what should be hidden.
            item.isVisible = true
            item.button?.target = self
            item.button?.action = #selector(togglePopover(_:))
            item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
            item.button?.imagePosition = .imageOnly
            item.button?.title = ""
            item.button?.setAccessibilityRole(.menuButton)
            item.button?.setAccessibilityHelp(String(localized: "Ayrıntıları göstermek için tıkla"))
            if let button = item.button {
                appearanceObservations.append(button.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
                    Task { @MainActor in self?.scheduleRefresh() }
                })
            }
            items[key] = item
        }
    }

    private func updateTooltip(_ button: NSStatusBarButton, spoken: String) {
        button.toolTip = model.paused ? spoken + "\n" + String(localized: "İzleme duraklatıldı") : spoken
    }

    private func updateTooltips() {
        for (key, text) in accessibilityTexts {
            if let button = items[key]?.button { updateTooltip(button, spoken: text) }
        }
    }

    // MARK: Popover

    @objc private func togglePopover(_ sender: NSStatusBarButton) {
        guard let key = items.first(where: { $0.value.button === sender })?.key else { return }
        if NSApp.currentEvent?.type == .rightMouseUp {
            rightClick(key)
            return
        }
        presentation.toggle(key)
    }

    /// The Keep Awake item toggles on a right click when the user chose that; every other item opens the quick menu.
    private func rightClick(_ key: String) {
        presentation.close()
        if key == MenuBarModule.awake.rawValue, store.preferences.awakeRightClickToggles {
            Task { await model.toggleAwake() }
            return
        }
        showQuickMenu(for: key)
    }

    /// Called from inside the popover; a method so the lazy presenter does not reference itself.
    private func closePopover() { presentation.close() }

    /// Shows the popover under the item `key`, or under the first item when nil (⇧⌘M quick look).
    private func showPopover(for key: String?) {
        guard let key = key ?? itemOrder.first(where: { items[$0]?.isVisible == true }) else { return }
        presentation.show(key)
    }


    #if DEBUG
    /// The live item of `key` as the menu bar shows it: its image and spoken label.
    func diagnosticItem(_ key: String) -> (image: NSImage?, label: String?) {
        guard let button = items[key]?.button else { return (nil, nil) }
        return (button.image, button.accessibilityLabel())
    }
    var diagnosticKeys: [String] { itemOrder }
    /// Opens the real popover of `key` and returns its content view once shown.
    func diagnosticShowPopover(_ key: String) -> NSView? {
        showPopover(for: key)
        return popover.contentViewController?.view
    }
    /// Runs the real right-click path of the item `key` (without a menu, which would block the audit).
    func diagnosticRightClick(_ key: String) {
        guard key == MenuBarModule.awake.rawValue, store.preferences.awakeRightClickToggles else { return }
        rightClick(key)
    }
    func showAIUsageForDiagnostics() -> NSWindow? {
        showPopover(for: MenuBarModule.aiUsage.rawValue)
        return popover.contentViewController?.view.window
    }
    var aiUsageDiagnosticImage: NSImage? { items[MenuBarModule.aiUsage.rawValue]?.button?.image }
    func closeDiagnosticPopover() { presentation.close() }
    func showWeatherForDiagnostics() -> [String: Any] {
        showPopover(for: MenuBarModule.weather.rawValue)
        let image = items[MenuBarModule.weather.rawValue]?.button?.image
        return ["weatherItem": items[MenuBarModule.weather.rawValue] != nil,
                "hasImage": image != nil, "imageWidth": image?.size.width ?? 0,
                "popoverShown": popover.isShown, "popoverWidth": popover.contentSize.width,
                "popoverHeight": popover.contentSize.height,
                "hasSelectedLocation": WeatherService.shared.location != nil]
    }
    #endif

    // MARK: Right-click menu

    private func showQuickMenu(for key: String) {
        guard let item = items[key] else { return }
        let menu = NSMenu()
        let layout = WindowLayoutService.shared
        let presets = layout.moduleRunning && layout.settings.enabled ? layout.settings.sizePresets : []
        for entry in StatusItemQuickMenu.entries(for: key, available: PocketModuleRuntime.shared.available, paused: model.paused,
                                                 sizePresets: presets) {
            guard let title = entry.title else {
                menu.addItem(.separator())
                continue
            }
            if case let .windowSizes(presets) = entry {
                menu.addItem(windowSizeMenu(String(localized: title), presets: presets))
                continue
            }
            let menuItem = menu.addItem(withTitle: String(localized: title), action: action(for: entry), keyEquivalent: entry.keyEquivalent)
            menuItem.target = self
            if case let .customize(module) = entry { menuItem.representedObject = module?.rawValue }
        }
        // A menu assigned only for this click keeps the left click opening the popover.
        item.menu = menu
        item.button?.performClick(nil)
        item.menu = nil
    }

    private func action(for entry: StatusItemQuickMenu.Entry) -> Selector? {
        switch entry {
        case .openMainWindow: #selector(openMainWindow)
        case .settings: #selector(openSettings)
        case .commandBar: #selector(openCommandBar)
        case .shelf: #selector(openShelf)
        case .pauseMonitoring, .resumeMonitoring: #selector(togglePaused)
        case .customize: #selector(customizeItem(_:))
        case .windowSizes: nil
        case .quit: #selector(quit)
        case .separator: nil
        }
    }

    @objc private func togglePaused() { model.paused.toggle() }

    private func windowSizeMenu(_ title: String, presets: [WindowSizePreset]) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let submenu = NSMenu(title: title)
        for preset in presets {
            let presetItem = submenu.addItem(withTitle: preset.title, action: #selector(resizeFrontWindow(_:)), keyEquivalent: "")
            presetItem.target = self
            presetItem.representedObject = preset.id.uuidString
        }
        item.submenu = submenu
        return item
    }

    @objc private func resizeFrontWindow(_ sender: NSMenuItem) {
        guard let id = (sender.representedObject as? String).flatMap(UUID.init(uuidString:)) else { return }
        // The page that shows Window Layout's messages is closed here, so a missing permission is said on screen.
        guard AXIsProcessTrusted() else {
            PocketToast.show(String(localized: "Pencereleri taşımak için MacPocket’e Erişilebilirlik izni ver."), symbol: "exclamationmark.triangle")
            return
        }
        WindowLayoutService.shared.resize(to: id)
    }

    /// Opens the Stats Bar page on the clicked module's options, or the page itself for the grouped item.
    @objc private func customizeItem(_ sender: NSMenuItem) {
        NSApp.activate(ignoringOtherApps: true)
        model.navigation.openMenuBar(module: (sender.representedObject as? String).flatMap(MenuBarModule.init(rawValue:)))
        model.openMainWindow?()
    }

    @objc private func openMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        model.openMainWindow?()
    }

    @objc private func openCommandBar() {
        if PocketModule.commandBar.isAvailable() { CommandBarService.shared.show() }
    }

    @objc private func openShelf() {
        if PocketModule.shelf.isAvailable() { ShelfService.shared.show() }
    }

    @objc private func openSettings() {
        NSApp.activate(ignoringOtherApps: true)
        model.openSettingsWindow?()
    }

    @objc private func quit() { NSApp.terminate(nil) }

}

/// Readings for the modules whose state lives outside the system snapshot.
@MainActor enum MenuBarExternalReadings {
    /// The clock item redraws every second with seconds on; a new formatter each time costs more than the drawing.
    private static let clockFormatters = ClockFormatterCache()

    /// After a change in System Settings › Language & Region the clock must use the new format.
    static func resetClockFormatters() { clockFormatters.removeAll() }

    static func reading(for module: MenuBarModule, model: PocketModel, settings: MenuBarModuleSettings, now: Date = Date()) -> MenuBarReading? {
        switch module {
        case .awake:
            return MenuBarFormatter.awakeReading(model.awakeSession, now: now, symbol: MenuBarSettingsStore.shared.preferences.awakeSymbol)
        case .bluetooth:
            guard PocketModule.bluetoothBattery.isAvailable() else {
                return MenuBarReading(lines: ["—"], reserve: ["—"], fraction: nil, magnitude: nil,
                                      accessibility: String(localized: "Bluetooth Pilleri modülü kapalı"), symbol: "dot.radiowaves.left.and.right")
            }
            let service = BluetoothBatteryService.shared
            return MenuBarFormatter.bluetoothReading(service.devices, settings: service.settings, pinnedID: settings.deviceID,
                                                     showCharging: settings.showCharging)
        case .clock:
            return MenuBarFormatter.clockReading(value: settings.value, zoneID: settings.timeZoneID, now: now, formatters: clockFormatters)
        case .overview, .health:
            guard let snapshot = model.system else { return nil }
            let report = MenuBarInsights.shared.health(snapshot, processes: model.processes)
            let count = report.issues.count
            return MenuBarReading(lines: ["\(count)"], reserve: ["9"], fraction: nil, magnitude: Double(count),
                                  accessibility: count == 0 ? String(localized: "Sağlık: her şey yolunda")
                                                            : String(localized: "Sağlık: \(count) konu dikkat istiyor"),
                                  symbol: module.symbol)
        case .timeline:
            let count = MenuBarInsights.shared.events.events.count
            return MenuBarReading(lines: ["\(count)"], reserve: ["999"], fraction: nil, magnitude: Double(count),
                                  accessibility: String(localized: "\(count) olay"), symbol: module.symbol)
        case .sound:
            return soundReading()
        case .launcher:
            let count = LauncherStore.shared.items.count
            return MenuBarReading(lines: ["\(count)"], reserve: ["99"], fraction: nil, magnitude: Double(count),
                                  accessibility: String(localized: "\(count) favori"), symbol: module.symbol)
        case .clipboard:
            let count = ClipboardService.shared.history.items.count
            return MenuBarReading(lines: ["\(count)"], reserve: ["999"], fraction: nil, magnitude: Double(count),
                                  accessibility: String(localized: "Pano geçmişinde \(count) öğe"), symbol: "doc.on.clipboard")
        case .display:
            guard PocketModule.displays.isAvailable() else {
                return MenuBarReading(lines: ["—"], reserve: ["—"], fraction: nil, magnitude: nil,
                                      accessibility: String(localized: "Ekran Ayarları modülü kapalı"), symbol: "sun.max")
            }
            let displays = DisplayBrightnessService.shared.displays
            let main = displays.first { $0.id == CGMainDisplayID() } ?? displays.first
            let night: MenuBarNightState = switch NightModeService.shared.status {
            case let .active(target): .active(night: target.night)
            case .paused: .paused
            case .off, .needsLocation: .off
            }
            return MenuBarFormatter.displayReading(level: main?.level, displays: displays.count, night: night)
        default:
            return nil
        }
    }

    /// The output in use, and a crossed-out microphone while it is muted. With the module off, a dash.
    private static func soundReading() -> MenuBarReading {
        guard PocketModule.audioOutput.isAvailable() else {
            return MenuBarReading(lines: ["—"], reserve: ["—"], fraction: nil, magnitude: nil,
                                  accessibility: String(localized: "Ses Çıkışı modülü kapalı"), symbol: MenuBarModule.sound.symbol)
        }
        let output = AudioOutputService.shared
        let name = output.devices.first { $0.objectID == output.current }?.name ?? "—"
        let muted = MicrophoneMuteService.shared.muted
        let spoken = muted ? String(localized: "Ses çıkışı: \(name), mikrofon sessizde") : String(localized: "Ses çıkışı: \(name)")
        return MenuBarReading(lines: [name], reserve: [name], fraction: nil, magnitude: nil, accessibility: spoken,
                              symbol: muted ? "mic.slash.fill" : MenuBarModule.sound.symbol)
    }
}

@MainActor
final class PocketApplicationState: ObservableObject {
    let model: PocketModel
    let loginItem: LoginItemController
    let statusItem: PocketStatusItemController

    init() {
        #if DEBUG
        ModuleRuntimeAudit.prepareIfRequested()
        WindowSwitcherRuntimeAudit.prepareIfRequested()
        AIUsageRuntimeAudit.prepareIfRequested()
        #endif
        let model = PocketModel(systemStatus: SystemStatusPublisher())
        self.model = model
        loginItem = LoginItemController()
        statusItem = PocketStatusItemController(model: model)
        PocketModuleRuntime.shared.start(model: model, statusItem: statusItem)
        #if DEBUG
        if !ModuleRuntimeAudit.requested && !AIUsageFixtures.requested { _ = UpdateService.shared }
        #else
        _ = UpdateService.shared
        #endif
    }
}
