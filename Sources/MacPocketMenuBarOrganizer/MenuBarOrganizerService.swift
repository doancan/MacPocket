import AppKit
import Combine
import MacPocketUI
import MacPocketCore

// AX handles are immutable CF references; reads are serialized by the inventory worker.
package struct ManagedMenuBarItem: Identifiable, @unchecked Sendable {
    package let id: String
    package let application: String
    package let bundleID: String
    package let processID: Int32
    let launchedAt: Date?
    package let title: String
    package let applicationURL: URL?
    /// nil for a stand-in row: the app is running but hidden, so its items are off the bar and out of AX.
    let element: AXUIElement?
    /// `.null` for a stand-in row.
    let frame: CGRect

    package var isPlaceholder: Bool { element == nil }
}

struct MenuBarRunningApplication: Sendable {
    let pid: Int32
    let name: String
    let url: URL?
    let launchedAt: Date?
    let bundleID: String
}

/// MenuBarAgent owns visibility (an allowlist assertion); AppKit owns ⌘-drag ordering, which MacPocket replays
/// with synthetic events to move other apps' items.
@MainActor package final class MenuBarOrganizerService: NSObject, ObservableObject {
    static let enabledKey = "MacPocket.menuBarOrganizer.enabled"
    static let controlTipShownKey = "MacPocket.menuBarOrganizer.controlTipShown"

    @Published package private(set) var enabled = false
    @Published package private(set) var settings: MenuBarOrganizerSettings
    /// What the restriction should let through right now.
    @Published private(set) var mode = MenuBarVisibilityMode.expanded
    @Published package private(set) var changingVisibility = false
    @Published package private(set) var items: [ManagedMenuBarItem] = []
    @Published package private(set) var error: String?
    /// An item could not be opened; separate from `error`, which is about visibility.
    @Published package private(set) var itemError: String? { didSet { itemErrorChanges += 1 } }
    /// Counts changes to `itemError`, so a scan clears only a message that was there before it started.
    private var itemErrorChanges = 0
    @Published package private(set) var scanning = false
    /// Apps with icons that the last scan could not read in time; their rows are the ones read before.
    @Published package private(set) var unansweredApps: [String] = []
    /// false until the first scan finishes, so the list can show placeholders instead of "no icons".
    @Published package private(set) var scanned = false
    @Published package private(set) var permissionGranted: Bool
    @Published package private(set) var movingItemID: String?
    @Published package private(set) var moveFailure: String?
    @Published package private(set) var shortcutFailed = false
    package var recordingShortcut = false { didSet { updateHotKey() } }

    private let defaults: UserDefaults
    private let autosavePrefix: String
    private let environment: MenuBarOrganizerEnvironment
    private var control: NSStatusItem?
    private var popover: NSPopover?
    private var tipPopover: NSPopover?
    private var defaultsObserver: AnyCancellable?
    private var runningObservation: NSKeyValueObservation?
    private var runningChangeTask: Task<Void, Never>?
    private var scanInFlight: Task<Void, Never>?
    /// Counts scans started, so a caller can tell whether a scan began after its own request.
    private var scansStarted = 0
    /// Internal so tests can wait for an open to finish instead of guessing how long it takes.
    private(set) var openTask: Task<Void, Never>?
    private var moveTask: Task<Void, Never>?
    /// Apps launched or quit during a move; the restriction is brought up to date once the move ends.
    private var runningChangeWaits = false
    private var refreshTask: Task<Void, Never>?
    private var rehideWork: (any MenuBarScheduledWork)?
    private var openRehideWork: (any MenuBarScheduledWork)?
    private var temporaryMode: MenuBarVisibilityMode?
    /// Apps let through on their own because one of their items was opened from the list.
    private var temporaryApplications: Set<String> = []
    /// Items the latest scan actually saw; remembered handles of hidden apps are not among them.
    private var freshItemIDs: Set<String> = []
    private var movingReveal = false
    private var lastAllowed: Set<String>?
    private var requestedAllowed: Set<String>?
    private var restricting = false
    private var shortcutRegistered = false
    private var lastMove: (item: ManagedMenuBarItem, placement: MenuBarDragPlacement, anchor: ManagedMenuBarItem)?
    private var generation = UUID()
    private lazy var hotKey = environment.host.makeHotKey { [weak self] in self?.toggle() }

    package init(defaults: UserDefaults = .standard, autosavePrefix: String = "MacPocket.Organizer", environment: MenuBarOrganizerEnvironment) {
        self.defaults = defaults
        self.autosavePrefix = autosavePrefix
        self.environment = environment
        settings = MenuBarOrganizerSettings.load(from: defaults, ownBundleID: environment.ownBundleID)
        permissionGranted = environment.accessibilityTrusted()
        super.init()
    }

    package var isAvailable: Bool { environment.visibility.isAvailable }
    package var collapsed: Bool { mode == .collapsed }
    /// A timed reveal ("Tümünü Geçici Göster", the control, opening a hidden item) is running.
    package var isTemporarilyRevealed: Bool { temporaryMode != nil }
    var ownBundleID: String? { environment.ownBundleID }

    // MARK: Lifecycle

    package func start() {
        guard defaultsObserver == nil else { return }
        defaultsObserver = DefaultsKeyObserver.shared.observe(MenuBarOrganizerSettings.storageKeys + [Self.enabledKey], in: defaults) { [weak self] in
            self?.reconcile()
        }
        // The restriction is an allowlist: an app launched later is hidden until it is re-applied.
        runningObservation = NSWorkspace.shared.observe(\.runningApplications, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.runningApplicationsChanged() }
        }
        reconcile()
    }

    package func stopForModule() {
        defaultsObserver = nil
        runningObservation = nil
        runningChangeTask?.cancel()
        runningChangeTask = nil
        tearDown()
    }

    package func setEnabled(_ value: Bool) {
        defaults.set(value, forKey: Self.enabledKey)
        reconcile()
    }

    private func reconcile() {
        let stored = MenuBarOrganizerSettings.load(from: defaults, ownBundleID: environment.ownBundleID)
        if stored != settings {
            settings = stored
            applySettings()
        }
        let wanted = defaults.bool(forKey: Self.enabledKey)
        guard wanted != enabled else { return }
        if wanted { setUp() } else { tearDown() }
    }

    private func setUp() {
        enabled = true
        // Restores the saved choice: a launch never reveals icons the person had hidden.
        applySettings()
        if permissionGranted { scheduleRefresh() }
    }

    private func tearDown() {
        generation = UUID()
        scanInFlight?.cancel()
        openTask?.cancel()
        moveTask?.cancel()
        refreshTask?.cancel()
        scanInFlight = nil
        scanning = false
        itemError = nil
        openTask = nil
        moveTask = nil
        refreshTask = nil
        movingItemID = nil
        cancelRehide()
        temporaryMode = nil
        temporaryApplications = []
        movingReveal = false
        runningChangeWaits = false
        freshItemIDs = []
        popover?.close()
        popover = nil
        tipPopover?.close()
        tipPopover = nil
        environment.visibility.release()
        lastAllowed = nil
        requestedAllowed = nil
        restricting = false
        changingVisibility = false
        error = nil
        if let control { NSStatusBar.system.removeStatusItem(control) }
        control = nil
        hotKey.unregister()
        shortcutRegistered = false
        shortcutFailed = false
        enabled = false
        mode = settings.collapsed ? .collapsed : .expanded
        items = []
        unansweredApps = []
        scanned = false
    }

    // MARK: Settings

    package func update(_ change: (inout MenuBarOrganizerSettings) -> Void) {
        var next = settings
        change(&next)
        next = next.sanitized(ownBundleID: environment.ownBundleID)
        guard next != settings else { return }
        settings = next
        next.save(to: defaults)
        applySettings()
    }

    package func setGroup(_ group: MenuBarItemGroup, for bundleID: String) {
        update { $0.setGroup(group, for: bundleID, ownBundleID: environment.ownBundleID) }
    }

    package func canHide(_ bundleID: String) -> Bool { MenuBarOrganizerSettings.canHide(bundleID, ownBundleID: environment.ownBundleID) }

    private func applySettings() {
        guard enabled else { mode = settings.collapsed ? .collapsed : .expanded; return }
        updateMode()
        updateControlPresence()
        updateHotKey()
        applyVisibility()
    }

    // MARK: Visibility

    /// Control click, shortcut and the page's button. Hiding is immediate; showing is timed unless the delay is
    /// "Asla", which keeps the icons out until the next toggle and is remembered across launches.
    func toggle() {
        guard enabled else { return }
        if temporaryMode != nil { endTemporaryReveal(); return }
        if settings.collapsed {
            if settings.rehideDelay.seconds != nil { reveal(.expanded) } else { setCollapsed(false) }
        } else {
            setCollapsed(true)
        }
    }

    package func setCollapsed(_ value: Bool) {
        guard enabled else { return }
        cancelRehide()
        temporaryMode = nil
        temporaryApplications = []
        guard settings.collapsed != value else {
            updateMode()
            applyVisibility()
            return
        }
        // Saving applies the new mode.
        update { $0.collapsed = value }
    }

    /// Lifts the restriction completely until the re-hide delay passes or the person hides the icons again.
    package func revealAllTemporarily() { reveal(.revealAll) }

    package func endTemporaryReveal() {
        cancelRehide()
        guard temporaryMode != nil || !temporaryApplications.isEmpty else { return }
        temporaryMode = nil
        temporaryApplications = []
        updateMode()
        applyVisibility()
    }

    /// Lets one app through for an open from MacPocket's list, then hides it again. "Asla" is about the button;
    /// a one-off open always hides again, after the default delay at the latest.
    private func revealApplication(_ bundleID: String) {
        guard enabled else { return }
        temporaryApplications.insert(bundleID)
        openRehideWork?.cancel()
        let seconds = settings.rehideDelay.seconds ?? MenuBarRehideDelay.thirty.seconds ?? 30
        openRehideWork = environment.schedule(seconds) { [weak self] in
            guard let self else { return }
            openRehideWork = nil
            temporaryApplications = []
            applyVisibility()
        }
        applyVisibility()
    }

    /// Takes back a one-app reveal that did not happen.
    private func endApplicationReveal(_ bundleID: String) {
        temporaryApplications.remove(bundleID)
        if temporaryApplications.isEmpty {
            openRehideWork?.cancel()
            openRehideWork = nil
        }
        applyVisibility()
    }

    /// Reveals at least `wanted` for the re-hide delay; a second call restarts the delay instead of stacking.
    private func reveal(_ wanted: MenuBarVisibilityMode) {
        guard enabled else { return }
        let base = settings.collapsed ? MenuBarVisibilityMode.collapsed : .expanded
        let current = temporaryMode ?? base
        let next = Self.rank(wanted) > Self.rank(current) ? wanted : current
        guard next != base else { return }
        temporaryMode = next
        cancelRehide()
        if let seconds = settings.rehideDelay.seconds {
            rehideWork = environment.schedule(seconds) { [weak self] in
                self?.rehideWork = nil
                self?.endTemporaryReveal()
            }
        }
        updateMode()
        applyVisibility()
    }

    private static func rank(_ mode: MenuBarVisibilityMode) -> Int {
        switch mode { case .collapsed: 0; case .expanded: 1; case .revealAll: 2 }
    }

    private func cancelRehide() {
        rehideWork?.cancel()
        rehideWork = nil
        openRehideWork?.cancel()
        openRehideWork = nil
    }

    private func updateMode() {
        mode = movingReveal ? .revealAll : (temporaryMode ?? (settings.collapsed ? .collapsed : .expanded))
    }

    /// After a refused or timed-out change: try the same restriction again.
    package func retryVisibility() {
        error = nil
        lastAllowed = nil
        requestedAllowed = nil
        applyVisibility()
    }

    func runningApplicationsChanged() {
        guard enabled else { return }
        runningChangeTask?.cancel()
        runningChangeTask = Task { [weak self] in
            try? await self?.environment.sleep(.milliseconds(150))
            guard !Task.isCancelled, let self else { return }
            runningChangeTask = nil
            // A new restriction lays the bar out again under the drag; the move applies it when it ends.
            guard moveTask == nil else { runningChangeWaits = true; return }
            applyVisibility()
        }
    }

    private func applyVisibility() {
        guard enabled else { return }
        let allowed = MenuBarAllowlist.allowed(running: environment.runningBundleIDs(), settings: settings, mode: mode,
                                               ownBundleID: environment.ownBundleID, alsoShowing: temporaryApplications)
        guard let allowed else {
            environment.visibility.release()
            lastAllowed = nil
            requestedAllowed = nil
            restricting = false
            changingVisibility = false
            // Nothing is restricted any more, so an earlier refusal no longer describes the bar.
            error = nil
            updateControl()
            return
        }
        if let lastAllowed, restricting, !changingVisibility,
           MenuBarAllowlist.covers(lastAllowed, allowed: allowed, settings: settings, mode: mode,
                                   ownBundleID: environment.ownBundleID, alsoShowing: temporaryApplications) {
            updateControl()
            return
        }
        if allowed == requestedAllowed, changingVisibility { return }
        requestedAllowed = allowed
        changingVisibility = true
        updateControl()
        let token = generation
        environment.visibility.apply(allowing: allowed) { [weak self] error in
            guard let self, generation == token, enabled, requestedAllowed == allowed else { return }
            requestedAllowed = nil
            changingVisibility = false
            if let error {
                self.error = error
            } else {
                lastAllowed = allowed
                restricting = true
                self.error = nil
            }
            updateControl()
        }
    }

    /// Icons the collapsed bar hides. Before the first scan it counts apps instead; after it, an app with no icon
    /// counts nothing.
    package var hiddenIconCount: Int {
        let blocked = MenuBarAllowlist.blocked(running: environment.runningBundleIDs(), settings: settings, mode: .collapsed,
                                               ownBundleID: environment.ownBundleID)
        guard scanned else { return blocked.count }
        return items.filter { blocked.contains($0.bundleID) }.count
    }

    /// Whether `item` is off the bar right now.
    func isHiddenNow(_ item: ManagedMenuBarItem) -> Bool {
        currentlyBlocked.contains(item.bundleID)
    }

    /// Apps off the bar right now.
    private var currentlyBlocked: Set<String> {
        guard enabled else { return [] }
        return MenuBarAllowlist.blocked(running: environment.runningBundleIDs(), settings: settings, mode: mode,
                                        ownBundleID: environment.ownBundleID, alsoShowing: temporaryApplications)
    }

    // MARK: Control status item

    private func updateControlPresence() {
        let wanted = enabled && settings.showsControl
        if wanted, control == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            item.autosaveName = autosavePrefix + ".Control"
            item.button?.target = self
            item.button?.action = #selector(controlClicked)
            item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
            item.button?.imagePosition = .imageLeading
            control = item
            showControlTipIfNeeded()
        } else if !wanted, let control {
            tipPopover?.close()
            tipPopover = nil
            popover?.close()
            NSStatusBar.system.removeStatusItem(control)
            self.control = nil
        }
        updateControl()
    }

    @objc private func controlClicked() {
        if NSApp.currentEvent?.type == .rightMouseUp { showItems() } else { toggle() }
    }

    private func updateControl() {
        guard let button = control?.button else { return }
        let hiding = mode == .collapsed
        let count = hiddenIconCount
        let tooltip: String
        if changingVisibility {
            tooltip = String(localized: "Menü çubuğu güncelleniyor…")
        } else if hiding {
            tooltip = String(localized: "\(count) gizli simge · Göstermek için tıkla · Sağ tık: tüm simgeler")
        } else {
            tooltip = String(localized: "Gizli simgeler gösteriliyor · Gizlemek için tıkla")
        }
        button.image = NSImage(systemSymbolName: settings.controlSymbol.symbolName(collapsed: hiding), accessibilityDescription: nil)
        button.image?.isTemplate = true
        if settings.controlSymbol == .dot { button.image?.size = NSSize(width: 9, height: 9) }
        button.title = hiding && settings.showsHiddenCount && count > 0 ? count.formatted() : ""
        button.toolTip = tooltip
        button.setAccessibilityLabel(tooltip)
        button.setAccessibilityValue(hiding ? String(localized: "\(count) gizli") : nil)
    }

    /// One-time hint the first time the control appears.
    private func showControlTipIfNeeded() {
        guard !defaults.bool(forKey: Self.controlTipShownKey) else { return }
        defaults.set(true, forKey: Self.controlTipShownKey)
        let token = generation
        Task { [weak self] in
            // The status item needs a moment to get its window before a popover can point at it.
            try? await self?.environment.sleep(.milliseconds(600))
            guard let self, generation == token, let button = control?.button, button.window != nil else { return }
            let tip = NSPopover()
            tip.behavior = .transient
            tip.animates = !PocketReduceMotion.isEnabled
            tip.contentViewController = environment.host.makeControlTip(
                { [weak self] in self?.tipPopover?.close() },
                { [weak self] in self?.tipPopover?.close(); self?.openOrganizerPage() })
            tipPopover = tip
            tip.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
    }

    func showItems() {
        guard let button = control?.button else { return }
        tipPopover?.close()
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = !PocketReduceMotion.isEnabled
        popover.contentViewController = environment.host.makeItemsList(self) { [weak self] in
            self?.popover?.close()
            self?.openOrganizerPage()
        }
        self.popover = popover
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        scheduleRefresh()
    }

    package func openOrganizerPage() { environment.host.openOrganizerPage() }

    // MARK: Shortcut

    private func updateHotKey() {
        guard enabled, !recordingShortcut, let shortcut = settings.shortcut else {
            hotKey.unregister()
            shortcutRegistered = false
            shortcutFailed = false
            return
        }
        shortcutRegistered = hotKey.register(shortcut)
        shortcutFailed = !shortcutRegistered
    }

    // MARK: Items

    /// Called when the page appears or the app becomes active; a newly granted permission starts a scan.
    package func refreshPermission() {
        let granted = environment.accessibilityTrusted()
        let gained = granted && !permissionGranted
        permissionGranted = granted
        if gained, enabled { scheduleRefresh() }
    }

    private func scheduleRefresh() {
        guard refreshTask == nil else { return }
        let token = generation
        refreshTask = Task { [weak self] in
            await self?.refresh()
            guard let self, generation == token else { return }
            refreshTask = nil
        }
    }

    /// Returns once a scan that started after this call has finished, so callers that changed the bar (a
    /// reveal, a drag) never read frames from before their change.
    package func refresh() async {
        permissionGranted = environment.accessibilityTrusted()
        // Where visibility can't be managed the module stays off, but its items can still be listed and ordered.
        guard permissionGranted, enabled || !isAvailable else { return }
        let requestedAfter = scansStarted
        let token = generation
        while !Task.isCancelled, generation == token {
            guard let inFlight = scanInFlight else {
                startScan()
                continue
            }
            let started = scansStarted
            await inFlight.value
            if started > requestedAfter { return }
        }
    }

    private func startScan() {
        scansStarted += 1
        scanning = true
        let token = generation
        // Apps that showed items last time go first, so a stalled app late in the list can't push them out.
        let hadItems = Set(items.filter { !$0.isPlaceholder }.map(\.processID))
        let running = environment.runningApplications()
        let apps = running.filter { hadItems.contains($0.pid) } + running.filter { !hadItems.contains($0.pid) }
        let groupsByID = Dictionary(uniqueKeysWithValues: Set(apps.map(\.bundleID)).map { ($0, settings.group(of: $0)) })
        let blocked = currentlyBlocked
        let errorChangesAtStart = itemErrorChanges
        let scan = environment.scanItems
        scanInFlight = Task { [weak self] in
            let work = Task.detached(priority: .userInitiated) { scan(apps) }
            // Turning the organizer off cancels `scanInFlight`; the scan stops reading apps once it sees that.
            let result = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            guard let self, generation == token else { return }
            scanInFlight = nil
            scanning = false
            freshItemIDs = Set(result.items.map(\.id))
            items = Self.merge(scanned: result.items, previous: items, apps: apps, groups: { groupsByID[$0] ?? .visible },
                               blocked: blocked, unanswered: result.unanswered, stillRunning: environment.stillRunning)
            // Only apps that showed icons are named: most running apps never have one, and some never answer.
            unansweredApps = apps.filter { result.unanswered.contains($0.pid) && hadItems.contains($0.pid) }.map(\.name)
                .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            scanned = true
            // A message set while this scan ran (a refused reveal) is about the bar now; the scan can't answer it.
            if itemErrorChanges == errorChangesAtStart { itemError = nil }
            updateControl()
        }
    }

    /// Restricted items disappear from AX: keep the last handle while its process lives, and add a stand-in
    /// row for a blocked app with no handle at all (for example after a collapsed launch), so it can still be
    /// opened or moved back to the visible group. An app the bar shows right now that the scan did not find has
    /// no icon, so it gets no row. An app that did not answer keeps the items it had, in any group.
    static func merge(scanned: [ManagedMenuBarItem], previous: [ManagedMenuBarItem], apps: [MenuBarRunningApplication],
                      groups: (String) -> MenuBarItemGroup, blocked: Set<String>, unanswered: Set<pid_t> = [],
                      stillRunning: (ManagedMenuBarItem) -> Bool) -> [ManagedMenuBarItem] {
        let current = Set(scanned.map(\.id))
        let scannedProcesses = Set(scanned.map(\.processID))
        let remembered = previous.filter {
            !$0.isPlaceholder && (groups($0.bundleID) != .visible || unanswered.contains($0.processID))
                && !current.contains($0.id) && !scannedProcesses.contains($0.processID) && stillRunning($0)
        }
        let covered = scannedProcesses.union(remembered.map(\.processID))
        let standIns = apps.filter { !covered.contains($0.pid) && blocked.contains($0.bundleID) }.map {
            ManagedMenuBarItem(id: "\($0.pid)-hidden", application: $0.name, bundleID: $0.bundleID, processID: $0.pid, launchedAt: $0.launchedAt,
                               title: $0.name, applicationURL: $0.url, element: nil, frame: .null)
        }
        return (scanned + remembered).sorted { $0.frame.minX < $1.frame.minX } + standIns.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// The same item in the latest scan. Accessibility hands out equal elements for the same status item, so that
    /// match wins: an app's items can share a title, and a live title changes between scans. Without one, the
    /// item with the same process and title nearest to `midX` (where it was, or where a drag dropped it).
    /// Remembered handles of hidden apps are left out: their frames are stale and must never be pressed or dragged.
    private func current(_ item: ManagedMenuBarItem, near midX: CGFloat? = nil) -> ManagedMenuBarItem? {
        let candidates = items.filter { $0.processID == item.processID && !$0.isPlaceholder && freshItemIDs.contains($0.id) }
        if let element = item.element {
            let same = candidates.filter { $0.element.map { CFEqual($0, element) } ?? false }
            if same.count == 1 { return same[0] }
        }
        let titled = candidates.filter { $0.title == item.title }
        let pool = titled.isEmpty ? (candidates.count == 1 ? candidates : []) : titled
        guard let x = midX ?? (item.frame.isNull ? nil : item.frame.midX) else { return pool.first }
        return pool.min { abs($0.frame.midX - x) < abs($1.frame.midX - x) }
    }

    /// Opens an item's menu. A hidden item's app is let through on its own and hides again after the delay.
    package func open(_ item: ManagedMenuBarItem) {
        popover?.close()
        itemError = nil
        let hiddenNow = isHiddenNow(item)
        // Opening an app that is only shown for an earlier open restarts its delay, so it can't hide under the menu.
        if hiddenNow || temporaryApplications.contains(item.bundleID) { revealApplication(item.bundleID) }
        openTask?.cancel()
        let token = generation
        openTask = Task { [weak self] in
            guard let self else { return }
            if hiddenNow || item.isPlaceholder {
                await waitForVisibility()
                guard generation == token, !Task.isCancelled else { return }
                // A refused or unfinished reveal leaves the icon off the bar; a scan or a press can't help.
                if error != nil || changingVisibility {
                    openTask = nil
                    endApplicationReveal(item.bundleID)
                    itemError = String(localized: "Simge gösterilemedi; macOS menü çubuğunu güncellemedi. Biraz sonra yeniden aç.")
                    return
                }
                try? await environment.sleep(.milliseconds(250))
                await refresh()
            } else {
                try? await environment.sleep(.milliseconds(200))
            }
            guard generation == token, !Task.isCancelled else { return }
            openTask = nil
            guard let target = item.isPlaceholder || hiddenNow ? current(item) : item,
                  environment.stillRunning(target), environment.press(target) else {
                itemError = String(localized: "Bu simge açılamadı. Listeyi yenileyip yeniden dene.")
                return
            }
        }
    }

    private func waitForVisibility() async {
        for _ in 0..<120 where changingVisibility {
            try? await environment.sleep(.milliseconds(50))
        }
    }

    // MARK: Ordering

    private enum MoveOutcome {
        case moved, cancelled
        case failed(String)
    }

    /// Moves `item` next to `anchor` on the real menu bar with a synthetic ⌘-drag, then checks the result.
    package func move(_ item: ManagedMenuBarItem, _ placement: MenuBarDragPlacement, relativeTo anchor: ManagedMenuBarItem) {
        guard enabled || !isAvailable, moveTask == nil, !changingVisibility, item.id != anchor.id else { return }
        lastMove = (item, placement, anchor)
        guard environment.accessibilityTrusted() else {
            moveFailure = String(localized: "Simgeleri sıralamak için Erişilebilirlik izni ver.")
            return
        }
        let token = generation
        movingItemID = item.id
        moveFailure = nil
        AccessibilityNotification.Announcement(String(localized: "Simge taşınıyor")).post()
        moveTask = Task { [weak self] in
            guard let self else { return }
            let outcome = await performMove(item, placement, anchor, token: token)
            guard generation == token else { return }
            if movingReveal || runningChangeWaits {
                movingReveal = false
                runningChangeWaits = false
                updateMode()
                applyVisibility()
            }
            movingItemID = nil
            moveTask = nil
            let announcement: String
            switch outcome {
            case .moved:
                announcement = String(localized: "Taşındı")
            case .cancelled:
                announcement = String(localized: "Taşıma iptal edildi")
            case .failed(let message):
                moveFailure = message
                announcement = message
            }
            AccessibilityNotification.Announcement(announcement).post()
        }
    }

    package func cancelMove() { moveTask?.cancel() }

    package func retryLastMove() {
        guard let lastMove else { return }
        move(lastMove.item, lastMove.placement, relativeTo: lastMove.anchor)
    }

    private func performMove(_ item: ManagedMenuBarItem, _ placement: MenuBarDragPlacement, _ anchor: ManagedMenuBarItem,
                             token: UUID) async -> MoveOutcome {
        let failed = MoveOutcome.failed(String(localized: "Simge taşınamadı. Menü çubuğu değişmiş olabilir; listeyi yenileyip yeniden dene."))
        // A hidden item is off the bar and can't be grabbed: lift the restriction, then re-read the frames.
        if [item, anchor].contains(where: { $0.isPlaceholder || isHiddenNow($0) }) {
            guard generation == token, !Task.isCancelled else { return .cancelled }
            movingReveal = true
            updateMode()
            applyVisibility()
            await waitForVisibility()
            try? await environment.sleep(.milliseconds(400))
        } else {
            await waitForVisibility()
        }
        guard generation == token, !Task.isCancelled else { return .cancelled }
        // The bar is not in the state the frames will be read for: a drag now could drop the item anywhere.
        guard !changingVisibility, error == nil else { return failed }
        await refresh()
        guard generation == token, !Task.isCancelled else { return .cancelled }
        guard let source = current(item), let target = current(anchor), let pointer = environment.mover.poster.pointerLocation else { return failed }
        let plan: MenuBarDragPlan
        do {
            plan = try MenuBarDragPlanner.plan(source: source.frame, anchor: target.frame, placement: placement,
                                               displayBounds: environment.mover.poster.displayBounds(containing: CGPoint(x: source.frame.midX, y: source.frame.midY)),
                                               pointer: pointer)
        } catch .alreadyInPlace {
            return .moved
        } catch {
            return failed
        }
        do {
            try await environment.mover.perform(plan)
        } catch is CancellationError {
            return .cancelled
        } catch {
            return failed
        }
        try? await environment.sleep(.milliseconds(400))
        await refresh()
        guard let moved = current(item, near: plan.target.x), let reference = current(anchor),
              MenuBarDragPlanner.isPlaced(source: moved.frame, anchor: reference.frame, placement: placement) else { return failed }
        return .moved
    }

#if DEBUG
    package var diagnosticFrames: [String: CGRect] {
        var frames: [String: CGRect] = [:]
        frames["control"] = control?.button?.window?.frame
        return frames
    }
#endif

    package var moduleDiagnosticResources: [String: Int] {
        ["assertion": environment.visibility.isActive ? 1 : 0, "rehideTimer": (rehideWork == nil ? 0 : 1) + (openRehideWork == nil ? 0 : 1),
         "shortcut": shortcutRegistered ? 1 : 0, "control": control == nil ? 0 : 1,
         "observers": (defaultsObserver == nil ? 0 : 1) + (runningObservation == nil ? 0 : 1),
         "popover": (popover?.isShown == true ? 1 : 0) + (tipPopover?.isShown == true ? 1 : 0),
         "tasks": [runningChangeTask == nil, scanInFlight == nil, openTask == nil, moveTask == nil, refreshTask == nil].filter { !$0 }.count]
    }
}

// MARK: - System edges

@MainActor protocol MenuBarVisibilityClient: AnyObject {
    var isAvailable: Bool { get }
    /// An assertion is held or being activated.
    var isActive: Bool { get }
    func apply(allowing bundleIDs: Set<String>, completion: @escaping (String?) -> Void)
    func release()
}

extension MenuBarVisibilityController: MenuBarVisibilityClient {}

@MainActor package protocol MenuBarHotKeyRegistering: AnyObject {
    @discardableResult func register(_ combo: KeyCombo) -> Bool
    func unregister()
}

@MainActor protocol MenuBarScheduledWork: AnyObject { func cancel() }

@MainActor final class MenuBarTimerWork: MenuBarScheduledWork {
    private var timer: Timer?

    init(after seconds: TimeInterval, action: @escaping @MainActor () -> Void) {
        let timer = Timer(timeInterval: seconds, repeats: false) { _ in MainActor.assumeIsolated { action() } }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func cancel() {
        timer?.invalidate()
        timer = nil
    }
}

/// Everything the organizer touches outside itself, so tests can replace the private visibility interface, the
/// clock, the app's services (the hotkey among them), Accessibility and the event poster.
@MainActor package struct MenuBarOrganizerEnvironment {
    var visibility: any MenuBarVisibilityClient
    var ownBundleID: String?
    var runningApplications: @MainActor () -> [MenuBarRunningApplication]
    var runningBundleIDs: @MainActor () -> Set<String>
    var stillRunning: @MainActor (ManagedMenuBarItem) -> Bool
    var schedule: @MainActor (TimeInterval, @escaping @MainActor () -> Void) -> any MenuBarScheduledWork
    var sleep: @MainActor (Duration) async throws -> Void
    var host: MenuBarOrganizerHost
    var accessibilityTrusted: @MainActor () -> Bool
    var scanItems: @Sendable ([MenuBarRunningApplication]) -> MenuBarItemScan
    var press: @MainActor (ManagedMenuBarItem) -> Bool
    var mover: MenuBarItemMover

    package static func live(host: MenuBarOrganizerHost) -> Self {
        let sleep: @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
        return Self(
            visibility: MenuBarVisibilityController(),
            ownBundleID: Bundle.main.bundleIdentifier,
            runningApplications: {
                NSWorkspace.shared.runningApplications.filter { !$0.isTerminated }.map {
                    MenuBarRunningApplication(pid: $0.processIdentifier, name: $0.localizedName ?? String(localized: "Uygulama"), url: $0.bundleURL,
                                              launchedAt: $0.launchDate, bundleID: $0.bundleIdentifier ?? "")
                }
            },
            runningBundleIDs: { Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)) },
            stillRunning: { item in
                guard let app = NSRunningApplication(processIdentifier: item.processID) else { return false }
                return !app.isTerminated && app.launchDate == item.launchedAt
            },
            schedule: { MenuBarTimerWork(after: $0, action: $1) },
            sleep: sleep,
            host: host,
            accessibilityTrusted: { AXIsProcessTrusted() },
            scanItems: { MenuBarItemScanner.read(apps: $0) },
            press: { item in item.element.map { AXUIElementPerformAction($0, kAXPressAction as CFString) == .success } ?? false },
            mover: MenuBarItemMover(poster: CGMenuBarEventPoster(), sleep: sleep))
    }
}

/// One scan of the menu bar extras: the items found and the apps that did not answer in time.
struct MenuBarItemScan: Sendable {
    var items: [ManagedMenuBarItem]
    /// Processes whose items could not be read: Accessibility timed out, or the scan ran out of time first.
    var unanswered: Set<pid_t> = []
}

/// Reads every app's menu bar extras through Accessibility, bounded in time and count.
enum MenuBarItemScanner {
    /// Per-message limit: a stalled app costs at most this per attribute, not the system's ~6 s.
    private static let messagingTimeout: Float = 0.12
    static let budget = Duration.seconds(5)

    nonisolated static func read(apps: [MenuBarRunningApplication]) -> MenuBarItemScan {
        read(apps: apps, until: ContinuousClock.now + budget, readApp: readItems)
    }

    /// Reads `apps` in order until `deadline`. `readApp` answers nil for an app that did not answer; an app the
    /// deadline cut off is counted the same, so the caller can keep what it knew about it.
    nonisolated static func read(apps: [MenuBarRunningApplication], until deadline: ContinuousClock.Instant,
                                 readApp: (MenuBarRunningApplication, ContinuousClock.Instant) -> [ManagedMenuBarItem]?) -> MenuBarItemScan {
        var scan = MenuBarItemScan(items: [])
        for app in apps {
            guard !Task.isCancelled, ContinuousClock.now < deadline else {
                scan.unanswered.insert(app.pid)
                continue
            }
            if let items = readApp(app, deadline) { scan.items += items } else { scan.unanswered.insert(app.pid) }
        }
        scan.items.sort { $0.frame.minX < $1.frame.minX }
        return scan
    }

    /// One app's extras; nil when it timed out or the deadline passed while reading it.
    private nonisolated static func readItems(_ app: MenuBarRunningApplication, deadline: ContinuousClock.Instant) -> [ManagedMenuBarItem]? {
        let root = AXUIElementCreateApplication(app.pid)
        AXUIElementSetMessagingTimeout(root, messagingTimeout)
        var bar: CFTypeRef?
        let barResult = AXUIElementCopyAttributeValue(root, kAXExtrasMenuBarAttribute as CFString, &bar)
        if barResult == .cannotComplete { return nil }
        guard barResult == .success, let bar, CFGetTypeID(bar) == AXUIElementGetTypeID() else { return [] }
        let menuBar = unsafeDowncast(bar, to: AXUIElement.self)
        // Elements read from the app carry the system's timeout, not the app element's.
        AXUIElementSetMessagingTimeout(menuBar, messagingTimeout)
        var children: CFTypeRef?
        let childrenResult = AXUIElementCopyAttributeValue(menuBar, kAXChildrenAttribute as CFString, &children)
        if childrenResult == .cannotComplete { return nil }
        guard childrenResult == .success, let elements = children as? [AXUIElement] else { return [] }
        var found: [ManagedMenuBarItem] = []
        for (index, element) in elements.prefix(100).enumerated() {
            guard !Task.isCancelled, ContinuousClock.now < deadline else { return nil }
            AXUIElementSetMessagingTimeout(element, messagingTimeout)
            func attribute(_ key: String) -> CFTypeRef? {
                var value: CFTypeRef?
                AXUIElementCopyAttributeValue(element, key as CFString, &value)
                return value
            }
            var position = CGPoint.zero, size = CGSize.zero
            if let p = attribute(kAXPositionAttribute), CFGetTypeID(p) == AXValueGetTypeID() {
                AXValueGetValue(unsafeDowncast(p, to: AXValue.self), .cgPoint, &position)
            }
            if let s = attribute(kAXSizeAttribute), CFGetTypeID(s) == AXValueGetTypeID() {
                AXValueGetValue(unsafeDowncast(s, to: AXValue.self), .cgSize, &size)
            }
            guard size.width > 0, size.height > 0 else { continue }
            let title = (attribute(kAXTitleAttribute) as? String).flatMap { $0.isEmpty ? nil : $0 }
                ?? (attribute(kAXDescriptionAttribute) as? String).flatMap { $0.isEmpty ? nil : $0 }
                ?? app.name
            found.append(.init(id: "\(app.pid)-\(index)", application: app.name, bundleID: app.bundleID, processID: app.pid, launchedAt: app.launchedAt,
                               title: title, applicationURL: app.url, element: element, frame: CGRect(origin: position, size: size)))
        }
        return found
    }
}
