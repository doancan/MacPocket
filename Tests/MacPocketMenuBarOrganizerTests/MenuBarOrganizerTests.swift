import AppKit
import os
import XCTest
import MacPocketCore
@testable import MacPocketMenuBarOrganizer
import MacPocketTestSupport

/// The private visibility interface, answering at once and counting live assertions.
@MainActor final class FakeMenuBarVisibility: MenuBarVisibilityClient {
    var isAvailable = true
    var failure: String?
    private(set) var allowed: Set<String>?
    private(set) var applyCount = 0
    /// When true, MenuBarAgent "takes its time": `finish()` answers.
    var deferred = false
    private var pending: (Set<String>, (String?) -> Void)?
    var isActive: Bool { allowed != nil || pending != nil }
    func apply(allowing bundleIDs: Set<String>, completion: @escaping (String?) -> Void) {
        applyCount += 1
        if deferred { pending = (bundleIDs, completion); return }
        if let failure { completion(failure); return }
        allowed = bundleIDs
        completion(nil)
    }
    func finish() {
        guard let (ids, completion) = pending else { return }
        pending = nil
        allowed = ids
        completion(nil)
    }
    func release() { allowed = nil; pending = nil }
}

/// Scan results a test can change between scans.
final class FakeMenuBarScan: @unchecked Sendable {
    // Written only by the test on the main actor before the scan that reads it.
    var items: [ManagedMenuBarItem] = []
    var unanswered: Set<pid_t> = []
}

/// Runs scheduled work only when the test says so.
@MainActor final class FakeMenuBarScheduler {
    final class Work: MenuBarScheduledWork {
        let delay: TimeInterval
        let action: @MainActor () -> Void
        private(set) var cancelled = false
        init(delay: TimeInterval, action: @escaping @MainActor () -> Void) { self.delay = delay; self.action = action }
        func cancel() { cancelled = true }
    }
    private(set) var scheduled: [Work] = []
    var pending: [Work] { scheduled.filter { !$0.cancelled } }
    func schedule(_ delay: TimeInterval, _ action: @escaping @MainActor () -> Void) -> any MenuBarScheduledWork {
        let work = Work(delay: delay, action: action)
        scheduled.append(work)
        return work
    }
    func fireAll() {
        let due = pending
        due.forEach { $0.cancel() }
        due.forEach { $0.action() }
    }
}

@MainActor final class FakeHotKey: MenuBarHotKeyRegistering {
    var action: (@MainActor () -> Void)?
    var refuses = false
    private(set) var registered: KeyCombo?
    func register(_ combo: KeyCombo) -> Bool {
        guard !refuses else { registered = nil; return false }
        registered = combo
        return true
    }
    func unregister() { registered = nil }
    func press() { action?() }
}

/// Records events instead of posting them; never touches the real pointer.
@MainActor final class FakeEventPoster: MenuBarEventPosting {
    var pointerLocation: CGPoint? = CGPoint(x: 640, y: 400)
    var refuseAfter: Int?
    private(set) var posted: [MenuBarDragEvent] = []
    private(set) var pointerMoves: [CGPoint] = []
    /// Lets a test change the fake bar the moment the drag drops.
    var onPost: ((MenuBarDragEvent) -> Void)?
    func post(_ event: MenuBarDragEvent) -> Bool {
        if let refuseAfter, posted.count >= refuseAfter, event.kind != .flagsCleared, event.kind != .mouseUp { return false }
        posted.append(event)
        onPost?(event)
        return true
    }
    func movePointer(to point: CGPoint) { pointerMoves.append(point) }
    func displayBounds(containing point: CGPoint) -> CGRect? { CGRect(x: 0, y: 0, width: 1_512, height: 982) }
}

@MainActor final class MenuBarOrganizerTests: XCTestCase {
    private let own = "app.macpocket.Tests"
    private let hiddenApp = "org.example.Hidden"
    private let neverApp = "org.example.Never"
    private var visibility = FakeMenuBarVisibility()
    private var scheduler = FakeMenuBarScheduler()
    private var hotKey = FakeHotKey()
    private var poster = FakeEventPoster()
    private var running: Set<String> = []
    private var trusted = false
    private var scanned: [ManagedMenuBarItem] = []
    private var pressed: [String] = []
    private var scan = FakeMenuBarScan()

    override func setUp() async throws {
        scan = FakeMenuBarScan()
        visibility = FakeMenuBarVisibility()
        scheduler = FakeMenuBarScheduler()
        hotKey = FakeHotKey()
        poster = FakeEventPoster()
        running = ["org.example.Visible", hiddenApp, neverApp]
        trusted = false
        scanned = []
        pressed = []
    }

    private func environment() -> MenuBarOrganizerEnvironment {
        var environment = MenuBarOrganizerEnvironment.live(host: .idle)
        environment.visibility = visibility
        environment.ownBundleID = own
        environment.runningBundleIDs = { [unowned self] in running }
        environment.runningApplications = { [unowned self] in
            running.sorted().enumerated().map { MenuBarRunningApplication(pid: Int32(1_000 + $0.offset), name: $0.element, url: nil, launchedAt: nil, bundleID: $0.element) }
        }
        environment.stillRunning = { _ in true }
        environment.schedule = { [unowned self] in scheduler.schedule($0, $1) }
        environment.sleep = { _ in await Task.yield() }
        environment.host.makeHotKey = { [unowned self] action in hotKey.action = action; return hotKey }
        environment.accessibilityTrusted = { [unowned self] in trusted }
        scan.items = scanned
        let scan = scan
        environment.scanItems = { _ in MenuBarItemScan(items: scan.items, unanswered: scan.unanswered) }
        environment.press = { [unowned self] in pressed.append($0.id); return true }
        environment.mover = MenuBarItemMover(poster: poster, sleep: { _ in await Task.yield() })
        return environment
    }

    private func service(_ defaults: UserDefaults) -> MenuBarOrganizerService {
        MenuBarOrganizerService(defaults: defaults, autosavePrefix: "MacPocket.MenuBarOrganizerTests." + UUID().uuidString, environment: environment())
    }

    /// Enabled, control off (no status item in the real menu bar), one hidden and one always-hidden app.
    private func enabledDefaults(delay: MenuBarRehideDelay = .thirty, _ change: (inout MenuBarOrganizerSettings) -> Void = { _ in }) -> UserDefaults {
        let defaults = temporaryDefaults()
        defaults.set(true, forKey: MenuBarOrganizerService.enabledKey)
        var settings = MenuBarOrganizerSettings()
        settings.showsControl = false
        settings.rehideDelay = delay
        settings.setGroup(.hidden, for: hiddenApp, ownBundleID: own)
        settings.setGroup(.alwaysHidden, for: neverApp, ownBundleID: own)
        change(&settings)
        settings.save(to: defaults)
        return defaults
    }

    private func item(_ bundleID: String, x: CGFloat = 900, pid: Int32? = nil) -> ManagedMenuBarItem {
        ManagedMenuBarItem(id: "\(bundleID)-\(x)", application: bundleID, bundleID: bundleID, processID: pid ?? getpid(), launchedAt: nil, title: bundleID,
                           applicationURL: nil, element: AXUIElementCreateApplication(getpid()), frame: CGRect(x: x, y: 0, width: 30, height: 24))
    }

    private func settle(_ condition: () -> Bool) async {
        for _ in 0..<5_000 where !condition() { await Task.yield() }
    }

    // MARK: Launch and lifecycle

    func testDisabledModuleDoesNotCreateItemsOrChangePreferences() {
        let defaults = temporaryDefaults()
        let organizer = service(defaults)
        organizer.start()
        organizer.start()
        organizer.setCollapsed(true)
        organizer.toggle()
        XCTAssertFalse(organizer.enabled)
        XCTAssertFalse(organizer.collapsed)
        XCTAssertTrue(organizer.diagnosticFrames.isEmpty)
        XCTAssertEqual(visibility.applyCount, 0)
        organizer.stopForModule()
        XCTAssertNil(defaults.object(forKey: MenuBarOrganizerService.enabledKey))
        XCTAssertNil(defaults.object(forKey: MenuBarOrganizerSettings.storageKey), "a disabled start never writes")
    }

    func testCollapsedChoiceSurvivesRelaunch() {
        let defaults = enabledDefaults()
        let first = service(defaults)
        first.start()
        first.setCollapsed(true)
        XCTAssertTrue(first.collapsed)
        first.stopForModule()
        XCTAssertFalse(visibility.isActive, "stopping releases the restriction")

        let relaunched = service(defaults)
        relaunched.start()
        XCTAssertTrue(relaunched.collapsed, "launch must not reveal hidden icons")
        XCTAssertEqual(visibility.allowed?.contains(hiddenApp), false)
        relaunched.stopForModule()
    }

    func testExpandedChoiceAlsoSurvivesRelaunchButKeepsAlwaysHiddenOut() {
        let defaults = enabledDefaults()
        let first = service(defaults)
        first.start()
        XCTAssertFalse(first.collapsed, "the first enable reveals the hidden group")
        XCTAssertEqual(visibility.allowed?.contains(neverApp), false, "always hidden stays hidden even when expanded")
        XCTAssertEqual(visibility.allowed?.contains(hiddenApp), true)
        first.stopForModule()
        let relaunched = service(defaults)
        relaunched.start()
        XCTAssertEqual(relaunched.mode, .expanded)
        relaunched.stopForModule()
    }

    func testStopReleasesEveryResource() {
        let organizer = service(enabledDefaults { $0.shortcut = KeyCombo(keyCode: 11, modifiers: [.control, .option]) })
        organizer.start()
        organizer.setCollapsed(true)
        organizer.revealAllTemporarily()
        XCTAssertEqual(organizer.moduleDiagnosticResources["rehideTimer"], 1)
        XCTAssertEqual(organizer.moduleDiagnosticResources["shortcut"], 1)
        XCTAssertEqual(organizer.moduleDiagnosticResources["observers"], 2)
        organizer.stopForModule()
        XCTAssertEqual(organizer.moduleDiagnosticResources.filter { $0.value != 0 }, [:])
        XCTAssertNil(hotKey.registered)
        XCTAssertTrue(scheduler.pending.isEmpty, "no re-hide fires after stop")
        XCTAssertFalse(visibility.isActive)
    }

    func testDisablingReleasesButKeepsGroups() {
        let defaults = enabledDefaults()
        let organizer = service(defaults)
        organizer.start()
        organizer.setCollapsed(true)
        organizer.setEnabled(false)
        XCTAssertFalse(visibility.isActive)
        XCTAssertEqual(MenuBarOrganizerSettings.load(from: defaults, ownBundleID: own).hidden, [hiddenApp])
        organizer.stopForModule()
    }

    // MARK: Visibility

    func testNothingToHideReleasesTheAssertion() {
        let organizer = service(enabledDefaults())
        running = ["org.example.Visible"]
        organizer.start()
        organizer.setCollapsed(true)
        XCTAssertFalse(visibility.isActive)
        organizer.stopForModule()
    }

    func testLaunchingAHiddenAppReappliesTheRestriction() async {
        running = ["org.example.Visible"]
        let organizer = service(enabledDefaults())
        organizer.start()
        organizer.setCollapsed(true)
        XCTAssertFalse(visibility.isActive)
        running.insert(hiddenApp)
        organizer.runningApplicationsChanged()
        await settle { visibility.isActive }
        XCTAssertEqual(visibility.allowed?.contains(hiddenApp), false)
        organizer.stopForModule()
    }

    func testQuittingAnAppKeepsTheRestrictionAsItIs() async {
        let organizer = service(enabledDefaults())
        organizer.start()
        organizer.setCollapsed(true)
        let applied = visibility.applyCount
        running.remove("org.example.Visible")
        organizer.runningApplicationsChanged()
        await settle { organizer.changingVisibility }
        for _ in 0..<50 { await Task.yield() }
        XCTAssertEqual(visibility.applyCount, applied)
        XCTAssertFalse(organizer.changingVisibility)
        organizer.stopForModule()
    }

    func testAnAppThatQuitAndCameBackNeedsNoNewRestriction() async {
        let organizer = service(enabledDefaults())
        organizer.start()
        organizer.setCollapsed(true)
        let applied = visibility.applyCount
        running.remove("org.example.Visible")
        organizer.runningApplicationsChanged()
        for _ in 0..<50 { await Task.yield() }
        running.insert("org.example.Visible")
        organizer.runningApplicationsChanged()
        for _ in 0..<50 { await Task.yield() }
        XCTAssertEqual(visibility.applyCount, applied)
        organizer.stopForModule()
    }

    func testLaunchingANewVisibleAppLetsItThrough() async {
        let organizer = service(enabledDefaults())
        organizer.start()
        organizer.setCollapsed(true)
        running.insert("org.example.New")
        organizer.runningApplicationsChanged()
        await settle { visibility.allowed?.contains("org.example.New") == true }
        XCTAssertEqual(visibility.allowed?.contains("org.example.New"), true)
        organizer.stopForModule()
    }

    func testHidingAnAppThatIsNotRunningKeepsItHiddenWhenItLaunches() async {
        let organizer = service(enabledDefaults())
        organizer.start()
        organizer.setCollapsed(true)
        // Allowed while it ran, then quit, then hidden by the user while it was not running.
        running.insert("org.example.Later")
        organizer.runningApplicationsChanged()
        await settle { visibility.allowed?.contains("org.example.Later") == true }
        running.remove("org.example.Later")
        organizer.runningApplicationsChanged()
        for _ in 0..<50 { await Task.yield() }
        organizer.setGroup(.hidden, for: "org.example.Later")
        await settle { visibility.allowed?.contains("org.example.Later") == false }
        XCTAssertEqual(visibility.allowed?.contains("org.example.Later"), false)
        organizer.stopForModule()
    }

    func testRefusedChangeSurfacesTheError() {
        visibility.failure = "MenuBarAgent refused"
        let organizer = service(enabledDefaults())
        organizer.start()
        organizer.setCollapsed(true)
        XCTAssertEqual(organizer.error, "MenuBarAgent refused")
        XCTAssertFalse(organizer.changingVisibility)
        visibility.failure = nil
        organizer.retryVisibility()
        XCTAssertNil(organizer.error)
        XCTAssertTrue(visibility.isActive)
        organizer.stopForModule()
    }

    func testProtectedApplicationsCannotJoinAHiddenGroup() {
        let defaults = enabledDefaults()
        let organizer = service(defaults)
        organizer.start()
        organizer.setGroup(.hidden, for: "com.apple.controlcenter")
        organizer.setGroup(.alwaysHidden, for: own)
        organizer.setGroup(.hidden, for: "")
        XCTAssertEqual(organizer.settings.hidden, [hiddenApp])
        XCTAssertEqual(organizer.settings.alwaysHidden, [neverApp])
        organizer.setGroup(.hidden, for: "org.example.Utility")
        organizer.stopForModule()
        XCTAssertEqual(MenuBarOrganizerSettings.load(from: defaults, ownBundleID: own).hidden, ["org.example.Hidden", "org.example.Utility"])
    }

    // MARK: Re-hide

    func testTogglingRevealsForTheDelayWithoutChangingTheSavedChoice() {
        let defaults = enabledDefaults()
        let organizer = service(defaults)
        organizer.start()
        organizer.setCollapsed(true)
        organizer.toggle()
        XCTAssertEqual(organizer.mode, .expanded)
        XCTAssertEqual(scheduler.pending.map(\.delay), [30])
        XCTAssertTrue(MenuBarOrganizerSettings.load(from: defaults, ownBundleID: own).collapsed, "a timed reveal isn't a new choice")
        scheduler.fireAll()
        XCTAssertEqual(organizer.mode, .collapsed)
        organizer.toggle()
        organizer.toggle()
        XCTAssertEqual(organizer.mode, .collapsed, "a second toggle hides again at once")
        XCTAssertTrue(scheduler.pending.isEmpty, "and cancels the timer")
        organizer.stopForModule()
    }

    func testNeverDelayKeepsIconsRevealedAndRemembersIt() {
        let defaults = enabledDefaults(delay: .never)
        let organizer = service(defaults)
        organizer.start()
        organizer.setCollapsed(true)
        organizer.toggle()
        XCTAssertEqual(organizer.mode, .expanded)
        XCTAssertTrue(scheduler.pending.isEmpty)
        XCTAssertFalse(MenuBarOrganizerSettings.load(from: defaults, ownBundleID: own).collapsed)
        organizer.revealAllTemporarily()
        XCTAssertEqual(organizer.mode, .revealAll)
        XCTAssertTrue(scheduler.pending.isEmpty, "Asla: until the person hides them again")
        organizer.endTemporaryReveal()
        XCTAssertEqual(organizer.mode, .expanded)
        organizer.stopForModule()
    }

    func testOpeningAHiddenItemCollapsesAgainAfterTheDelay() async {
        trusted = true
        scanned = [item(hiddenApp)]
        let organizer = service(enabledDefaults())
        organizer.start()
        organizer.setCollapsed(true)
        organizer.open(item(hiddenApp))
        XCTAssertEqual(visibility.allowed?.contains(hiddenApp), true, "the item is revealed so it can open")
        XCTAssertEqual(scheduler.pending.count, 1, "a re-hide is scheduled")
        await settle { !pressed.isEmpty }
        XCTAssertEqual(pressed, [item(hiddenApp).id])
        scheduler.fireAll()
        XCTAssertTrue(organizer.collapsed)
        XCTAssertEqual(visibility.allowed?.contains(hiddenApp), false)
        organizer.stopForModule()
    }

    func testOpeningAHiddenItemWhoseRevealIsRefusedSaysSoAndKeepsItHidden() async {
        trusted = true
        scanned = [item(hiddenApp)]
        let organizer = service(enabledDefaults())
        organizer.start()
        organizer.setCollapsed(true)
        // The first scan clears item errors when it lands; let it land before opening.
        await organizer.refresh()
        visibility.failure = "MenuBarAgent refused"
        organizer.open(item(hiddenApp))
        await organizer.openTask?.value
        await settle { !organizer.scanning }
        XCTAssertEqual(organizer.itemError, String(localized: "Simge gösterilemedi; macOS menü çubuğunu güncellemedi. Biraz sonra yeniden aç."))
        XCTAssertTrue(pressed.isEmpty, "nothing was revealed, so nothing is pressed")
        XCTAssertTrue(organizer.isHiddenNow(item(hiddenApp)), "the app is not left in the temporary reveal")
        organizer.stopForModule()
    }

    func testOpeningAnAlwaysHiddenItemShowsOnlyThatApp() {
        running.insert("org.example.AlsoNever")
        let organizer = service(enabledDefaults { $0.setGroup(.alwaysHidden, for: "org.example.AlsoNever", ownBundleID: "app.macpocket.Tests") })
        organizer.start()
        organizer.setCollapsed(false)
        organizer.open(item(hiddenApp))
        XCTAssertTrue(scheduler.pending.isEmpty, "already on the bar: nothing to reveal or re-hide")
        organizer.open(item(neverApp))
        XCTAssertEqual(organizer.mode, .expanded, "the person's choice stays")
        XCTAssertEqual(visibility.allowed?.contains(neverApp), true)
        XCTAssertEqual(visibility.allowed?.contains("org.example.AlsoNever"), false, "not the rest of the private group")
        scheduler.fireAll()
        XCTAssertEqual(visibility.allowed?.contains(neverApp), false)
        organizer.stopForModule()
    }

    func testAnOpenedItemHidesAgainEvenWithNeverDelay() {
        let organizer = service(enabledDefaults(delay: .never))
        organizer.start()
        organizer.setCollapsed(true)
        organizer.open(item(neverApp))
        XCTAssertEqual(scheduler.pending.map(\.delay), [30], "\"Asla\" covers the button, not a one-off open")
        organizer.stopForModule()
    }

    func testTurningTheOrganizerOffStopsAScanInProgress() async {
        let gate = BlockingGate()
        defer { gate.open() }
        let appsRead = OSAllocatedUnfairLock(initialState: 0)
        var environment = environment()
        environment.scanItems = { apps in
            MenuBarItemScanner.read(apps: apps, until: ContinuousClock.now.advanced(by: .seconds(60))) { _, _ in
                if appsRead.withLock({ $0 += 1; return $0 }) == 1 { gate.pass() }
                return []
            }
        }
        // Untrusted at launch, so only the refresh below starts a scan.
        let organizer = MenuBarOrganizerService(defaults: enabledDefaults(), autosavePrefix: "MacPocket.MenuBarOrganizerTests." + UUID().uuidString,
                                                environment: environment)
        organizer.start()
        trusted = true
        let refreshing = Task { await organizer.refresh() }
        await gate.reached()
        organizer.stopForModule()
        gate.open()
        await refreshing.value

        XCTAssertEqual(appsRead.withLock { $0 }, 1, "no app is read after the organizer is turned off")
        XCTAssertFalse(organizer.scanned, "a stopped scan publishes nothing")
        XCTAssertTrue(organizer.items.isEmpty)
    }

    func testRescanningKeepsAVisibilityError() async {
        trusted = true
        visibility.failure = "MenuBarAgent refused"
        let organizer = service(enabledDefaults())
        organizer.start()
        organizer.setCollapsed(true)
        await organizer.refresh()
        XCTAssertEqual(organizer.error, "MenuBarAgent refused")
        organizer.stopForModule()
    }

    func testMovingIsRefusedWhileVisibilityChanges() {
        trusted = true
        visibility.deferred = true
        let organizer = service(enabledDefaults())
        organizer.start()
        organizer.setCollapsed(true)
        XCTAssertTrue(organizer.changingVisibility)
        organizer.move(item("org.example.Visible", x: 600), .before, relativeTo: item("org.example.Other", x: 400))
        XCTAssertNil(organizer.movingItemID)
        organizer.stopForModule()
    }

    func testAMoveNeverStartsFromAFrameTheLatestScanDidNotSee() async {
        trusted = true
        let source = item(hiddenApp, x: 1_000, pid: 1_000), anchor = item("org.example.Visible", x: 600, pid: 1_002)
        scanned = [anchor, source]
        let organizer = service(enabledDefaults())
        organizer.start()
        await organizer.refresh()
        scan.items = [anchor]
        organizer.setCollapsed(true)
        await organizer.refresh()
        XCTAssertTrue(organizer.items.contains { $0.id == source.id }, "the last handle is kept for the list")
        organizer.move(source, .before, relativeTo: anchor)
        await settle { organizer.movingItemID == nil }
        XCTAssertTrue(poster.posted.isEmpty, "the remembered frame is stale; nothing may be dragged")
        XCTAssertNotNil(organizer.moveFailure)
        organizer.stopForModule()
    }

    /// One app's item as the scanner reads it: a stable `pid-index` ID and its own AX element.
    private nonisolated static func appItem(index: Int, title: String, x: CGFloat, element: AXUIElement) -> ManagedMenuBarItem {
        ManagedMenuBarItem(id: "1002-\(index)", application: "Visible", bundleID: "org.example.Visible", processID: 1_002, launchedAt: nil,
                           title: title, applicationURL: nil, element: element, frame: CGRect(x: x, y: 0, width: 30, height: 24))
    }

    func testAMoveIsCheckedAgainstTheDraggedItemWhenItsAppHasTwoWithTheSameTitle() async {
        trusted = true
        let first = AXUIElementCreateApplication(90_001), second = AXUIElementCreateApplication(90_002)
        let anchor = item("org.example.Other", x: 600, pid: 1_003)
        let source = Self.appItem(index: 0, title: "Visible", x: 1_000, element: first)
        scanned = [anchor, source, Self.appItem(index: 1, title: "Visible", x: 1_040, element: second)]
        let organizer = service(enabledDefaults())
        organizer.start()
        await organizer.refresh()
        // The dragged item lands before the anchor and its sibling slides into the slot it left.
        poster.onPost = { [scan] event in
            guard event.kind == .mouseUp else { return }
            scan.items = [Self.appItem(index: 0, title: "Visible", x: 560, element: first), anchor,
                          Self.appItem(index: 1, title: "Visible", x: 1_000, element: second)]
        }
        organizer.move(source, .before, relativeTo: anchor)
        await settle { organizer.movingItemID == nil }
        XCTAssertEqual(poster.posted.filter { $0.kind == .mouseDown }.count, 1)
        XCTAssertNil(organizer.moveFailure, "the dragged item is before the anchor; its sibling is not the one to check")
        organizer.stopForModule()
    }

    func testAnItemWhoseTitleChangedIsStillFoundAmongItsAppsItems() async {
        trusted = true
        let first = AXUIElementCreateApplication(90_001), second = AXUIElementCreateApplication(90_002)
        let anchor = item("org.example.Other", x: 600, pid: 1_003)
        let source = Self.appItem(index: 0, title: "23%", x: 1_000, element: first)
        scanned = [anchor, source, Self.appItem(index: 1, title: "Wi-Fi", x: 1_040, element: second)]
        let organizer = service(enabledDefaults())
        organizer.start()
        await organizer.refresh()
        // A live reading changed the title after the list was shown.
        scan.items = [anchor, Self.appItem(index: 0, title: "24%", x: 1_000, element: first), Self.appItem(index: 1, title: "Wi-Fi", x: 1_040, element: second)]
        poster.onPost = { [scan] event in
            guard event.kind == .mouseUp else { return }
            scan.items = [Self.appItem(index: 0, title: "24%", x: 560, element: first), anchor,
                          Self.appItem(index: 1, title: "Wi-Fi", x: 1_000, element: second)]
        }
        organizer.move(source, .before, relativeTo: anchor)
        await settle { organizer.movingItemID == nil }
        XCTAssertEqual(poster.posted.first?.location, CGPoint(x: 1_015, y: 12), "the item itself is grabbed")
        XCTAssertNil(organizer.moveFailure)
        organizer.stopForModule()
    }

    func testAnAppThatDoesNotAnswerKeepsItsItemsAndIsNamed() async {
        trusted = true
        let visible = item("org.example.Visible", x: 1_000, pid: 1_002)
        scanned = [visible]
        let organizer = service(enabledDefaults())
        organizer.start()
        await organizer.refresh()
        XCTAssertEqual(icons(organizer), [visible.id])
        scan.items = []
        scan.unanswered = [1_002]
        await organizer.refresh()
        XCTAssertEqual(icons(organizer), [visible.id], "a stalled app's icon stays listed")
        XCTAssertEqual(organizer.unansweredApps, ["org.example.Visible"])
        scan.unanswered = [1_000, 1_001, 1_002]
        await organizer.refresh()
        XCTAssertEqual(organizer.unansweredApps, ["org.example.Visible"], "apps that never showed an icon are not named")
        scan.unanswered = []
        await organizer.refresh()
        XCTAssertTrue(icons(organizer).isEmpty, "an app that answers with no icon has no row")
        XCTAssertTrue(organizer.unansweredApps.isEmpty)
        organizer.stopForModule()
    }

    /// Rows with a real icon; stand-ins for hidden apps are left out.
    private func icons(_ organizer: MenuBarOrganizerService) -> [String] {
        organizer.items.filter { !$0.isPlaceholder }.map(\.id)
    }

    func testTheScannerCountsAStalledAppAndEveryAppPastTheDeadline() {
        let apps = (1...4).map { MenuBarRunningApplication(pid: Int32($0), name: "App \($0)", url: nil, launchedAt: nil, bundleID: "org.example.\($0)") }
        let deadline = ContinuousClock.now + .seconds(60)
        var asked: [Int32] = []
        let scan = MenuBarItemScanner.read(apps: apps, until: deadline) { app, _ in
            asked.append(app.pid)
            switch app.pid {
            case 1: return [self.item("org.example.1", x: 500, pid: 1)]
            case 2: return nil
            default: return []
            }
        }
        XCTAssertEqual(asked, [1, 2, 3, 4])
        XCTAssertEqual(scan.items.map(\.processID), [1])
        XCTAssertEqual(scan.unanswered, [2])
        let late = MenuBarItemScanner.read(apps: apps, until: ContinuousClock.now - .seconds(1)) { _, _ in
            XCTFail("nothing is read past the deadline")
            return []
        }
        XCTAssertEqual(late.unanswered, [1, 2, 3, 4])
    }

    func testACancelledMoveIsNotReportedAsAFailure() async {
        trusted = true
        let source = item("org.example.Visible", x: 1_000, pid: 1_002), anchor = item(neverApp, x: 600, pid: 1_001)
        scanned = [anchor, source]
        let organizer = service(enabledDefaults())
        organizer.start()
        await organizer.refresh()
        organizer.move(source, .before, relativeTo: anchor)
        organizer.cancelMove()
        await settle { organizer.movingItemID == nil }
        XCTAssertNil(organizer.movingItemID)
        XCTAssertNil(organizer.moveFailure)
        XCTAssertEqual(poster.posted.filter { $0.kind == .mouseDown }.count, poster.posted.filter { $0.kind == .mouseUp }.count,
                       "a started drag is always released")
        organizer.stopForModule()
    }

    func testReleasingTheRestrictionClearsAnEarlierRefusal() {
        visibility.failure = "MenuBarAgent refused"
        let organizer = service(enabledDefaults())
        organizer.start()
        organizer.setCollapsed(true)
        XCTAssertEqual(organizer.error, "MenuBarAgent refused")
        visibility.failure = nil
        organizer.revealAllTemporarily()
        XCTAssertNil(visibility.allowed, "nothing is hidden, so the restriction is released")
        XCTAssertNil(organizer.error, "a stale refusal would block every move")
        organizer.stopForModule()
    }

    func testItemsAreListedWhereVisibilityCannotBeManaged() async {
        trusted = true
        visibility.isAvailable = false
        scanned = [item("org.example.Visible")]
        let organizer = service(temporaryDefaults())
        organizer.start()
        await organizer.refresh()
        XCTAssertFalse(organizer.enabled)
        XCTAssertTrue(organizer.items.contains { $0.id == item("org.example.Visible").id }, "ordering still needs the list")
        organizer.stopForModule()
    }

    func testGrantingPermissionStartsAScan() async {
        scanned = [item("org.example.Visible")]
        let organizer = service(enabledDefaults())
        organizer.start()
        XCTAssertFalse(organizer.scanned)
        trusted = true
        organizer.refreshPermission()
        await settle { organizer.scanned }
        XCTAssertTrue(organizer.items.contains { $0.id == item("org.example.Visible").id })
        organizer.stopForModule()
    }

    func testASecondOpenRestartsTheTimerInsteadOfStacking() {
        let organizer = service(enabledDefaults())
        organizer.start()
        organizer.setCollapsed(true)
        organizer.open(item(hiddenApp))
        organizer.open(item(hiddenApp))
        XCTAssertEqual(scheduler.scheduled.count, 2, "the second open starts a fresh delay, so the app can't hide under its menu")
        XCTAssertEqual(scheduler.pending.count, 1, "and cancels the first")
        organizer.setCollapsed(true)
        XCTAssertTrue(scheduler.pending.isEmpty, "a manual choice cancels the timer")
        organizer.stopForModule()
    }

    // MARK: Shortcut

    func testShortcutLivesOnlyWhileEnabledAndNotRecording() {
        let defaults = enabledDefaults()
        let organizer = service(defaults)
        organizer.start()
        XCTAssertNil(hotKey.registered, "no shortcut by default")
        let combo = KeyCombo(keyCode: 11, modifiers: [.control, .option])
        organizer.update { $0.shortcut = combo }
        XCTAssertEqual(hotKey.registered, combo)
        organizer.setCollapsed(true)
        hotKey.press()
        XCTAssertEqual(organizer.mode, .expanded, "one press, one toggle")
        organizer.recordingShortcut = true
        XCTAssertNil(hotKey.registered)
        organizer.recordingShortcut = false
        XCTAssertEqual(hotKey.registered, combo)
        organizer.setEnabled(false)
        XCTAssertNil(hotKey.registered)
        XCTAssertEqual(organizer.moduleDiagnosticResources["shortcut"], 0)
        organizer.stopForModule()
    }

    func testRefusedShortcutIsReported() {
        hotKey.refuses = true
        let organizer = service(enabledDefaults { $0.shortcut = KeyCombo(keyCode: 11, modifiers: [.command]) })
        organizer.start()
        XCTAssertTrue(organizer.shortcutFailed)
        organizer.stopForModule()
        XCTAssertFalse(organizer.shortcutFailed)
    }

    // MARK: Items

    func testHiddenAppsWithoutHandlesGetAStandInRow() {
        let apps = [MenuBarRunningApplication(pid: 10, name: "Hidden", url: nil, launchedAt: nil, bundleID: hiddenApp),
                    MenuBarRunningApplication(pid: 11, name: "Visible", url: nil, launchedAt: nil, bundleID: "org.example.Visible"),
                    MenuBarRunningApplication(pid: 12, name: "Apple", url: nil, launchedAt: nil, bundleID: "com.apple.Safari")]
        let groups: (String) -> MenuBarItemGroup = { $0 == self.hiddenApp || $0 == "com.apple.Safari" ? .hidden : .visible }
        let merged = MenuBarOrganizerService.merge(scanned: [item("org.example.Visible", x: 500, pid: 11)], previous: [], apps: apps, groups: groups,
                                                   blocked: [hiddenApp], stillRunning: { _ in true })
        XCTAssertEqual(merged.map(\.bundleID), ["org.example.Visible", hiddenApp])
        XCTAssertTrue(merged[1].isPlaceholder)
        XCTAssertEqual(merged[1].title, "Hidden")
    }

    /// An app in a hidden group that the bar shows right now and the scan did not find has no icon: no row for it.
    func testAnAppTheBarShowsGetsNoStandInRow() {
        let apps = [MenuBarRunningApplication(pid: 10, name: "Hidden", url: nil, launchedAt: nil, bundleID: hiddenApp)]
        let merged = MenuBarOrganizerService.merge(scanned: [], previous: [], apps: apps, groups: { _ in .hidden }, blocked: [],
                                                   stillRunning: { _ in true })
        XCTAssertTrue(merged.isEmpty)
    }

    func testHiddenCountIgnoresHiddenGroupAppsWithoutIcons() async {
        trusted = true
        running = ["org.example.Visible", hiddenApp]
        scanned = [item("org.example.Visible", x: 200, pid: 1_001)]
        let organizer = service(enabledDefaults())
        organizer.start()
        await organizer.refresh()
        XCTAssertEqual(organizer.items.map(\.bundleID), ["org.example.Visible"], "the expanded bar shows the hidden app, and it has no icon")
        XCTAssertEqual(organizer.hiddenIconCount, 0, "collapsing would hide nothing")
        organizer.stopForModule()
    }

    func testRestrictedItemsKeepTheirLastHandleWhileTheProcessLives() {
        let remembered = item(hiddenApp, x: 700, pid: 10)
        let apps = [MenuBarRunningApplication(pid: 10, name: "Hidden", url: nil, launchedAt: nil, bundleID: hiddenApp)]
        let merged = MenuBarOrganizerService.merge(scanned: [], previous: [remembered], apps: apps, groups: { _ in .hidden },
                                                   blocked: [hiddenApp], stillRunning: { _ in true })
        XCTAssertEqual(merged.map(\.id), [remembered.id])
        let gone = MenuBarOrganizerService.merge(scanned: [], previous: [remembered], apps: [], groups: { _ in .hidden },
                                                 blocked: [hiddenApp], stillRunning: { _ in false })
        XCTAssertTrue(gone.isEmpty)
    }

    func testHiddenCountUsesScannedIcons() async {
        trusted = true
        scanned = [item(hiddenApp, x: 100, pid: 1_000), item(hiddenApp, x: 140, pid: 1_000), item("org.example.Visible", x: 200, pid: 1_002)]
        let organizer = service(enabledDefaults())
        organizer.start()
        await organizer.refresh()
        XCTAssertEqual(organizer.hiddenIconCount, 2 + 1, "two hidden icons plus the always-hidden app's stand-in")
        organizer.stopForModule()
    }

    // MARK: Ordering

    func testMoverLiftsTheButtonClearsCommandAndRestoresThePointerWhenCancelled() async throws {
        let plan = try MenuBarDragPlanner.plan(source: CGRect(x: 1_000, y: 0, width: 30, height: 24), anchor: CGRect(x: 600, y: 0, width: 30, height: 24),
                                               placement: .before, displayBounds: nil, pointer: CGPoint(x: 640, y: 400))
        var sleeps = 0
        let mover = MenuBarItemMover(poster: poster) { _ in
            sleeps += 1
            if sleeps == 3 { throw CancellationError() }
        }
        do {
            try await mover.perform(plan)
            XCTFail("cancelled")
        } catch is CancellationError {}
        XCTAssertEqual(poster.posted.count, 6, "three events, then the release")
        XCTAssertEqual(poster.posted.suffix(3).map(\.kind), [.mouseDragged, .mouseUp, .flagsCleared])
        XCTAssertEqual(poster.posted.suffix(2).first?.location, CGPoint(x: 1_015, y: 12), "dropped back where it was grabbed")
        XCTAssertFalse(poster.posted.last?.command ?? true)
        XCTAssertEqual(poster.pointerMoves, [CGPoint(x: 640, y: 400)])
    }

    func testMoverReleasesWhenAnEventIsRefused() async throws {
        poster.refuseAfter = 2
        let plan = try MenuBarDragPlanner.plan(source: CGRect(x: 1_000, y: 0, width: 30, height: 24), anchor: CGRect(x: 600, y: 0, width: 30, height: 24),
                                               placement: .before, displayBounds: nil, pointer: CGPoint(x: 640, y: 400))
        let mover = MenuBarItemMover(poster: poster) { _ in }
        do {
            try await mover.perform(plan)
            XCTFail("refused")
        } catch let error as MenuBarMoveError { XCTAssertEqual(error, .eventRejected) }
        XCTAssertEqual(poster.posted.map(\.kind).suffix(2), [.mouseUp, .flagsCleared])
        XCTAssertEqual(poster.posted.suffix(2).first?.location, CGPoint(x: 1_015, y: 12), "dropped back where it was grabbed")
        XCTAssertEqual(poster.pointerMoves.count, 1)
    }

    func testMoverPlaysTheWholeDragAndRestoresThePointer() async throws {
        let plan = try MenuBarDragPlanner.plan(source: CGRect(x: 1_000, y: 0, width: 30, height: 24), anchor: CGRect(x: 600, y: 0, width: 30, height: 24),
                                               placement: .before, displayBounds: nil, pointer: CGPoint(x: 640, y: 400))
        try await MenuBarItemMover(poster: poster) { _ in }.perform(plan)
        XCTAssertEqual(Array(poster.posted.prefix(plan.events.count)), plan.events)
        XCTAssertEqual(poster.posted.last?.kind, .flagsCleared)
        XCTAssertEqual(poster.pointerMoves, [CGPoint(x: 640, y: 400)])
    }

    func testMovingAHiddenItemRevealsThenReappliesAndReportsAnUnverifiedMove() async {
        trusted = true
        let source = item(hiddenApp, x: 1_000, pid: 1_000), anchor = item("org.example.Visible", x: 600, pid: 1_002)
        scanned = [anchor, source]
        let organizer = service(enabledDefaults())
        organizer.start()
        organizer.setCollapsed(true)
        await organizer.refresh()
        organizer.move(source, .before, relativeTo: anchor)
        XCTAssertEqual(organizer.movingItemID, source.id)
        organizer.move(anchor, .after, relativeTo: source)
        await settle { organizer.movingItemID == nil }
        XCTAssertEqual(poster.posted.filter { $0.kind == .mouseDown }.count, 1, "a second move while one runs is refused")
        XCTAssertEqual(poster.posted.first?.location, CGPoint(x: 1_015, y: 12))
        XCTAssertNotNil(organizer.moveFailure, "the fake bar never changed, so the check fails")
        XCTAssertEqual(organizer.mode, .collapsed, "hidden again afterwards")
        XCTAssertEqual(visibility.allowed?.contains(hiddenApp), false)
        organizer.stopForModule()
    }
}
