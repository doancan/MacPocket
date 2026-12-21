import MacPocketBenchmark
import AppKit
import Combine
import MacPocketHomebrew
import MacPocketProcesses
import MacPocketUI
import MacPocketWindowSwitcher
import SwiftUI
import MacPocketAIUsage
import MacPocketCore
import MacPocketSSH

/// The app's entry point, called by the MacPocket executable (Sources/MacPocketMain).
@MainActor
package func runMacPocket() {
    MacPocketApplication.main()
}

@MainActor
struct MacPocketApplication: App {
    @NSApplicationDelegateAdaptor(PocketAppDelegate.self) var delegate
    @StateObject private var state = PocketApplicationState.shared

    init() {
        // First: started by sudo as the password helper, the executable answers and exits.
        HomebrewAskpassEntry.runIfRequested()
        SwitcherNativeKeyEntry.runIfRequested()
        AppFreezerGuardianLink.runIfRequested()
        #if DEBUG
        // StateObject's wrapped-value thunk has not run: inspect existing TCC grants without
        // loading application state, changing preferences, opening windows, or starting modules.
        ProductExpansionRuntimeAudit.runNativeIfRequested()
        CableImpactRuntimeAudit.configureIfRequested()
        UninstallRuntimeAudit.configureIfRequested()
        WeatherBasketRuntimeAudit.configureIfRequested()
        StatusPopoverRuntimeAudit.configureIfRequested()
        SystemDataRuntimeAudit.configureIfRequested()
        WindowSwitcherPermissionProbe.runIfRequested()
        WindowExternalRuntimeAudit.runIfRequested()
        WindowLifecycleAuditProducer.runIfRequested()
        #endif
        SwitcherCLIEntry.runIfRequested()
        // Must run before the ordinary app resolves localized strings. CLI clients do not migrate defaults.
        PocketDefaults.applyLanguageDefault()
        PocketLaunch.ignoreSavedWindowsIfHidden()
    }

    var body: some Scene {
        Window("MacPocket", id: "main") {
            PocketRootView(model: state.model)
                .pocketAppearanceRoot()
        }
        // Wide enough for Overview's four-column layout (content width >= 1180 pt plus the sidebar).
        .defaultSize(width: 1480, height: 820)
        .windowToolbarStyle(.unified)
        .commands {
            PocketCommands(model: state.model)
            PocketSSHCommands()
        }

        Window("MacPocket’a Hoş Geldin", id: "onboarding") {
            OnboardingView(loginItem: state.loginItem)
                .pocketAppearanceRoot(rebuildsOnTokenChange: false)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        .restorationBehavior(.disabled)

        Window("Yenilikler", id: "whats-new") {
            WhatsNewWindow(model: state.model)
                .pocketAppearanceRoot()
        }
        .defaultSize(width: 560, height: 640)
        .defaultPosition(.center)
        .restorationBehavior(.disabled)

        Window("AI Kullanımı", id: "ai-usage") {
            AIUsageWindowContent()
                .pocketAppearanceRoot()
                .frame(minWidth: 620, idealWidth: 680, minHeight: 560, idealHeight: 720)
        }
        .defaultSize(width: 680, height: 720)
        // Restoring it at launch would create the AI usage services even with their module off.
        .restorationBehavior(.disabled)

        Settings {
            PocketSettingsView(model: state.model, loginItem: state.loginItem)
                .pocketAppearanceRoot(rebuildsOnTokenChange: false)
        }

    }
}

@MainActor
final class PocketAppDelegate: NSObject, NSApplicationDelegate {
    private var defaultsObserver: AnyCancellable?
    private var switcherCommandListener: SwitcherCLIListener?

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if ProductExpansionRuntimeAudit.nativeRequested { ProductExpansionRuntimeAudit.launchNative(); return }
        if CableImpactRuntimeAudit.requested { CableImpactRuntimeAudit.launch(); return }
        if UninstallRuntimeAudit.requested { UninstallRuntimeAudit.launch(); return }
        if WeatherBasketRuntimeAudit.requested { WeatherBasketRuntimeAudit.launch(); return }
        if StatusPopoverRuntimeAudit.requested { StatusPopoverRuntimeAudit.launch(); return }
        if SystemDataRuntimeAudit.requested { SystemDataRuntimeAudit.launch(); return }
        #endif
        _ = PocketRelaunch.languageAtLaunch
        // Decided now, against this launch's state (setup wizard pending, relaunch marker), not whenever a view
        // first reads it.
        _ = WhatsNewModel.shared
        RetiredPreferences.remove()
        FocusRelease.install()
        LaunchDestination.migrateMergedPages()
        PocketNotificationCenter.shared.install()
        DeveloperStorageService.shared.start()
        FanControlService.resumeSavedProfile()
        LongCommandNotifier.shared.start()
        PocketDock.apply()
        let commandService = SwitcherCommandService(controller: .shared)
        switcherCommandListener = try? SwitcherCLIListener(portName: SwitcherCLITransport.portName(bundleIdentifier: Bundle.main.bundleIdentifier ?? "com.doancan.MacPocket")) { request in
            await commandService.execute(request)
        }
        // The Dock icon must come back if the menu bar item is hidden from anywhere (Settings, menu, import).
        defaultsObserver = DefaultsKeyObserver.shared.observe([PocketPreferenceKey.showInDock, MenuBarPreferences.visibleKey]) {
            PocketDock.apply()
        }
        if PocketLaunch.showsWindow { NSApp.activate(ignoringOtherApps: true) }
        #if DEBUG
        // Exercise the ordinary scan from the signed app, whose identifier the root helper requires.
        let arguments = CommandLine.arguments
        if let index = arguments.firstIndex(of: "--audit-switcher"), arguments.indices.contains(index + 1) {
            Task { @MainActor in await WindowSwitcherRuntimeAudit.run(destination: URL(fileURLWithPath: arguments[index + 1])) }
        }
        if let index = arguments.firstIndex(of: "--audit-awake-live"), arguments.indices.contains(index + 1) {
            let destination = URL(fileURLWithPath: arguments[index + 1])
            Task { @MainActor in await AwakeLiveRuntimeAudit.run(destination: destination); NSApp.terminate(nil) }
        }
        if let index = arguments.firstIndex(of: "--audit-ai-usage"), arguments.indices.contains(index + 1) {
            Task { @MainActor in await AIUsageRuntimeAudit.run(destination: URL(fileURLWithPath: arguments[index + 1])) }
        }
        if let index = arguments.firstIndex(of: "--audit-modules"), arguments.indices.contains(index + 1) {
            Task { @MainActor in await ModuleRuntimeAudit.run(destination: URL(fileURLWithPath: arguments[index + 1])) }
        }
        if let index = arguments.firstIndex(of: "--audit-ssh"), arguments.indices.contains(index + 1) {
            let destination = URL(fileURLWithPath: arguments[index + 1])
            Task { @MainActor in await SSHRuntimeAudit.run(destination: destination) }
        }
        if let index = arguments.firstIndex(of: "--audit-network"), arguments.indices.contains(index + 1) {
            let destination = URL(fileURLWithPath: arguments[index + 1])
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                await NetworkRuntimeAudit.run(destination: destination)
            }
        }
        // Opens one catalog tool at launch, so every page can be captured without driving the UI.
        if let index = arguments.firstIndex(of: "--open-tool"), arguments.indices.contains(index + 1) {
            PocketApplicationState.shared.model.openCatalogTool(arguments[index + 1])
        }
        if arguments.contains("--open-practical") { PocketApplicationState.shared.model.navigation.open(.practical) }
        if arguments.contains("--open-case-converter") {
            PracticalWorkspace.shared.selected = .caseConverter
            PocketApplicationState.shared.model.navigation.open(.practical)
        }
        // Launch options that open every page or snapshot the window must not ping on their own.
        if ["--audit-tools", "--audit-practical", "--snapshot-main-window", "--open-tool"].contains(where: arguments.contains) {
            ConnectionDiagnosisModel.shared.automaticRunsEnabled = false
        }
        if let index = arguments.firstIndex(of: "--audit-practical"), arguments.indices.contains(index + 1) {
            let destination = URL(fileURLWithPath: arguments[index + 1])
            Task { @MainActor in await ToolUIAudit.runPractical(destination: destination) }
        }
        if let index = arguments.firstIndex(of: "--audit-tools"), arguments.indices.contains(index + 1) {
            let destination = URL(fileURLWithPath: arguments[index + 1])
            Task { @MainActor in await ToolUIAudit.run(destination: destination) }
        }
        if arguments.contains("--open-usb-eject") {
            PocketApplicationState.shared.model.navigation.open(DiskManagerTab.overview)
        }
        if let index = arguments.firstIndex(of: "--snapshot-main-window"), arguments.indices.contains(index + 1) {
            let destination = URL(fileURLWithPath: arguments[index + 1])
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                // Render only our own view hierarchy; this does not capture the screen or other applications.
                guard let window = NSApp.mainWindow ?? NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }), let view = window.contentView,
                      let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
                view.cacheDisplay(in: view.bounds, to: bitmap)
                try? bitmap.representation(using: .png, properties: [:])?.write(to: destination, options: .atomic)
            }
        }
        if let index = arguments.firstIndex(of: "--diagnose-weather"), arguments.indices.contains(index + 2) {
            let query = arguments[index + 1]
            let destination = URL(fileURLWithPath: arguments[index + 2])
            Task { @MainActor in
                var report: [String: Any] = [:]
                do {
                    let places = try await WeatherLocationSearch.find(query)
                    report["places"] = places.map { ["name": $0.name, "latitude": $0.latitude,
                                                    "longitude": $0.longitude, "timeZone": $0.timeZone] as [String: Any] }
                    if let place = places.first {
                        let result = try await WeatherProviderClient.fetch(source: .openMeteo, location: place, language: "tr")
                        report["temperature"] = result.current.temperature
                        report["hourlyCount"] = result.hourly.count
                        report["forecastCount"] = result.forecast.count
                        report["symbol"] = result.symbol
                        report["timeZone"] = result.timeZone.identifier
                        let settings = MenuBarModuleSettings.defaults(for: .weather)
                        report["menuBarText"] = MenuBarFormatter.reading(.weather, settings: settings, snapshot: nil, weather: result).lines
                    }
                } catch { report["error"] = error.localizedDescription }
                report["ui"] = PocketApplicationState.shared.statusItem.showWeatherForDiagnostics()
                if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
                    try? data.write(to: destination, options: .atomic)
                }
            }
        }
        if let index = arguments.firstIndex(of: "--diagnose-lan"), arguments.indices.contains(index + 1) {
            let destination = URL(fileURLWithPath: arguments[index + 1])
            Task { @MainActor in
                if arguments.contains("--restore-wizard-helper") {
                    try? await FanControlService.shared.restoreWizardRegistration()
                }
                PocketApplicationState.shared.model.navigation.open(NetworkTab.localNetwork)
                let model = LANScannerModel.shared
                await model.scan()
                while model.scanning { try? await Task.sleep(for: .milliseconds(100)) }
                let report: [String: Any] = [
                    "error": model.error ?? "",
                    "helper": String(describing: FanControlService.shared.availability),
                    "networks": model.results.map { result in [
                        "cidr": result.network.subnet.description,
                        "devices": result.devices.map { ["ip": $0.ip, "mac": $0.mac ?? "", "source": $0.macSource.rawValue] }
                    ] as [String: Any] },
                ]
                if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
                    try? data.write(to: destination, options: .atomic)
                }
            }
        }
        #endif
    }

    /// Dock icon click with no window open (for example after "show window at launch" was turned off).
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard !flag, let open = PocketApplicationState.shared.model.openMainWindow else { return true }
        open()
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Read now: the Apple event is only current while this call runs.
        let request = QuitRequest(quitReason: Self.currentQuitReason())
        switch TerminationBlockers.plan(running: PocketActivity.running, request: request) {
        case .proceed:
            return remainingQuitChecks(sender, request: request)
        case .ask(let blocker):
            return askToQuit(during: blocker, sender)
        case .finishThenQuit(let stopping, let limit):
            // A logout, restart or shutdown is never refused: nobody may be at the screen to answer an alert.
            stopForSystemQuit(stopping)
            replyLater(waitingAtMost: limit, until: { PocketActivity.running.isEmpty }) { [self] in
                remainingQuitChecks(sender, request: .system)
            }
            return .terminateLater
        }
    }

    /// The reason a logout, restart or shutdown puts in the quit Apple event; nil for ⌘Q and the menu.
    private static func currentQuitReason() -> FourCharCode? {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventClass == kCoreEventClass, event.eventID == kAEQuitApplication else { return nil }
        guard let reason = event.attributeDescriptor(forKeyword: kAEQuitReason)
                ?? event.paramDescriptor(forKeyword: kAEQuitReason) else { return nil }
        return reason.descriptorType == typeType ? reason.typeCodeValue : reason.enumCodeValue
    }

    private func askToQuit(during blocker: BusyActivity, _ sender: NSApplication) -> NSApplication.TerminateReply {
        switch blocker {
        case .benchmark:
            let alert = NSAlert()
            alert.messageText = BusyActivity.benchmark.quitAlert.title
            alert.informativeText = BusyActivity.benchmark.quitAlert.message
            alert.addButton(withTitle: String(localized: "Durdur ve Çık"))
            alert.addButton(withTitle: String(localized: "Vazgeç"))
            guard alert.runModal() == .alertFirstButtonReturn else { return cancelTermination() }
            BenchmarkModel.shared.stopAll()
            // The disk test removes its file on the way out; CoreMark can't be interrupted and may still run when
            // the wait ends, which only costs its result.
            replyLater(waitingAtMost: TerminationBlockers.systemQuitWait,
                       until: { !PocketActivity.running.contains(.benchmark) }) { [self] in
                // Another operation may have been running beside the test: it is asked about as on any quit.
                if let next = TerminationBlockers.first(of: PocketActivity.running.subtracting([.benchmark])) {
                    return askToQuit(during: next, sender)
                }
                return remainingQuitChecks(sender, request: .person)
            }
            return .terminateLater
        case .screenRecording:
            // Quitting must stay possible while recording; it just shouldn't happen by surprise.
            let alert = NSAlert()
            alert.messageText = BusyActivity.screenRecording.quitAlert.title
            alert.informativeText = BusyActivity.screenRecording.quitAlert.message
            alert.addButton(withTitle: String(localized: "Vazgeç"))
            alert.addButton(withTitle: String(localized: "Yine de Çık"))
            NSApp.activate(ignoringOtherApps: true)
            guard alert.runModal() == .alertSecondButtonReturn else { return cancelTermination() }
            return remainingQuitChecks(sender, request: .person)
        case .uninstall, .homebrew, .diskCleanup, .developerStorageMove:
            let alert = NSAlert()
            alert.messageText = blocker.quitAlert.title
            alert.informativeText = blocker.quitAlert.message
            alert.addButton(withTitle: String(localized: "Bekle"))
            alert.runModal()
            return cancelTermination()
        }
    }

    /// Stops what a logout can interrupt without asking. Recordings are finished so their files are kept.
    private func stopForSystemQuit(_ activities: Set<BusyActivity>) {
        if activities.contains(.benchmark) { BenchmarkModel.shared.stopAll() }
        guard activities.contains(.screenRecording) else { return }
        if PocketModuleRuntime.shared.isRunning(.recorder) {
            Task { await ScreenRecorderService.shared.stop() }
        }
        for udid in SimulatorRecordings.shared.active.keys {
            Task { _ = await SimulatorRecordings.shared.stop(udid) }
        }
    }

    /// Waits until `isDone` or the limit, then answers the pending quit with what `decide` returns.
    private func replyLater(waitingAtMost limit: Duration, until isDone: @escaping @MainActor () -> Bool,
                            then decide: @escaping @MainActor () -> NSApplication.TerminateReply) {
        Task { @MainActor in
            _ = await TerminationBlockers.wait(atMost: limit, until: isDone)
            switch decide() {
            case .terminateNow: NSApp.reply(toApplicationShouldTerminate: true)
            case .terminateCancel: NSApp.reply(toApplicationShouldTerminate: false)
            // SSH answers itself once it has saved.
            case .terminateLater: break
            @unknown default: NSApp.reply(toApplicationShouldTerminate: false)
            }
        }
    }

    /// The checks after operations: keep-awake and unsaved SSH changes. A logout doesn't ask about keep-awake,
    /// which ends with the session anyway.
    private func remainingQuitChecks(_ sender: NSApplication, request: QuitRequest) -> NSApplication.TerminateReply {
        let defaults = UserDefaults.standard
        if request == .person, PocketApplicationState.shared.model.awakeSession?.active == true, !UpdateService.restartingFromCue,
           defaults.object(forKey: PocketPreferenceKey.confirmQuitWhileAwake) as? Bool ?? true {
            let alert = NSAlert()
            alert.messageText = String(localized: "Mac’i uyanık tutma etkin")
            if let session = PocketApplicationState.shared.model.awakeSession {
                alert.informativeText = AwakeQuitNotice.message(
                    session: session, isAutomatic: PocketApplicationState.shared.model.awakeIsAutomatic,
                    resumeEnabled: AwakeResume.isEnabled(in: defaults))
            }
            alert.addButton(withTitle: String(localized: "Çık"))
            alert.addButton(withTitle: String(localized: "Vazgeç"))
            alert.showsSuppressionButton = true
            alert.suppressionButton?.title = String(localized: "Bir daha sorma")
            NSApp.activate(ignoringOtherApps: true)
            let response = alert.runModal()
            if alert.suppressionButton?.state == .on { defaults.set(false, forKey: PocketPreferenceKey.confirmQuitWhileAwake) }
            if response != .alertFirstButtonReturn { return cancelTermination() }
        }
        // SSH is asked only while its module runs: asking would otherwise load it just to quit.
        let sshReply = PocketModuleRuntime.shared.isRunning(.ssh)
            ? SSHRuntime.shared.prepareToTerminate(sender) { PocketLaunch.terminating = true } : .terminateNow
        if sshReply == .terminateCancel { return cancelTermination() }
        guard sshReply == .terminateNow else { return sshReply }
        PocketLaunch.terminating = true
        return .terminateNow
    }

    /// Every refusal goes through here, so an update restart waiting on this quit is offered again.
    private func cancelTermination() -> NSApplication.TerminateReply {
        NotificationCenter.default.post(name: .pocketTerminationCancelled, object: nil)
        return .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        // A recording simctl is told to finish its file; left running, it would keep writing after MacPocket is gone.
        SimulatorRecordings.shared.stopAllNow()
        // A running brew gets SIGINT now; left running, it would go on changing Homebrew after MacPocket is gone.
        HomebrewModel.shared.stopForQuit()
        HomebrewAutoUpdater.shared.stop()
        switcherCommandListener?.stop()
        switcherCommandListener = nil
        PocketModuleRuntime.shared.shutdown()
        PocketRelaunch.spawnIfPending()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

extension PocketApplicationState {
    /// One per process; the app delegate reaches the model through it.
    static let shared = PocketApplicationState()
}

@MainActor
@Observable
final class PocketModel {
    var system: SystemSnapshot?
    var processes: [ProcessEntry] = []
    /// Root's and the service accounts' processes, read only for the Task Manager list (its Sistem scope).
    var otherUserProcesses: [ProcessEntry] = []
    var appPIDs: Set<Int32> = []
    var paused = false
    var refreshSeconds = RefreshInterval.defaultSeconds {
        didSet {
            if refreshSeconds != oldValue { UserDefaults.standard.set(refreshSeconds, forKey: RefreshInterval.key) }
        }
    }
    let navigation = PocketNavigation()
    /// Disk Yöneticisi's volume categories and area map; idle until their tab is opened. The cleaner is
    /// `SystemDataViewModel.shared`.
    let overview = StorageOverviewModel()
    let areaMap = AreaMapModel()
    let drives = DiskDrivesModel()
    let applications = ApplicationWorkspaceModel()
    var error: String?
    var lastUpdate: Date?

    /// `system` while monitoring keeps it current; nil while paused or once the last reading is older than three
    /// refreshes (a slow read can delay one). For readings recorded over time, where a kept value would look live.
    func liveSystem(now: Date = Date()) -> SystemSnapshot? {
        guard !paused, let lastUpdate, now.timeIntervalSince(lastUpdate) <= 3 * refreshSeconds else { return nil }
        return system
    }

    var unreadableCount = 0
    private(set) var samples: [PocketSample] = []
    var terminatingPID: Int32?
    var awakeSession: AwakeSession?
    /// Other apps and tools keeping the Mac awake (Apple's own services left out); read on every refresh.
    private(set) var sleepHolders: [SleepHolder] = []
    var awakeError: String?
    var powerHistory: [PowerHistoryEntry] = []
    var powerHistoryError: String?
    @ObservationIgnored private(set) var mainWindowVisible = false
    /// Set by the menu bar while a popover showing top processes is open; process sampling is
    /// otherwise limited to the visible Task Manager.
    @ObservationIgnored var menuBarProcessesWanted = false {
        didSet { if oldValue != menuBarProcessesWanted { forgetProcessesIfUnwanted() } }
    }
    /// Set while MacPocket itself loads the Mac (benchmarks, stress test): that load must not raise the
    /// CPU, memory or temperature alerts meant for unexpected load.
    @ObservationIgnored var suppressResourceAlerts = false
    @ObservationIgnored var openMainWindow: (() -> Void)?
    @ObservationIgnored var openSettingsWindow: (() -> Void)?
    let processMonitor = ProcessMonitor()
    let systemMonitor = SystemMonitor()
    let sleepController: any SleepControlling
    /// Where the Keep Awake choices (display, last duration) are kept; tests pass a private store so parallel
    /// test processes don't overwrite each other's values in the shared one.
    let awakePreferences: UserDefaults
    @ObservationIgnored private var awakeOperationGeneration = 0
    @ObservationIgnored private var idleDisplayPolicy = IdleDisplayOffPolicy()
    @ObservationIgnored private var awakeAutomationInstance: AwakeAutomationService?
    var awakeAutomation: AwakeAutomationService {
        if let awakeAutomationInstance { return awakeAutomationInstance }
        let service = AwakeAutomationService(controller: sleepController, sessionChanged: { [weak self] session in
            if self?.awakeSession != session { self?.awakeSession = session }
        })
        awakeAutomationInstance = service
        return service
    }
    var awakeIsAutomatic: Bool { awakeSession != nil && awakeAutomationInstance?.ownedSessionID == awakeSession?.id }
    @ObservationIgnored private var historyDays = PowerHistoryRetention.days(from: .standard)
    #if DEBUG
    @ObservationIgnored private lazy var historyStore = PowerHistoryStore(url: ModuleRuntimeAudit.dataURL("power-history.json"), maximumEntries: PowerHistoryRetention.maximumEntries(days: historyDays))
    #else
    @ObservationIgnored private lazy var historyStore = PowerHistoryStore(maximumEntries: PowerHistoryRetention.maximumEntries(days: historyDays))
    #endif
    @ObservationIgnored private var historyLoaded = false
    private let alerts = PocketAlertNotifier()
    @ObservationIgnored private var subscriptions = Set<AnyCancellable>()
    @ObservationIgnored private var refreshing = false
    @ObservationIgnored private var pendingAutomaticProcessRefresh = false
    @ObservationIgnored private var pollingTask: Task<Void, Never>?
    private let readSystemSnapshot: (@Sendable () async throws -> SystemSnapshot)?
    private let readProcessSnapshot: (@Sendable () async throws -> ProcessSnapshot)?
    private let readSleepHolders: @Sendable () -> [SleepHolder]
    /// Whether a terminated process still runs; checked while waiting for it to exit.
    private let processIsRunning: @Sendable (ProcessIdentity) -> Bool
    /// The cheap power-source read the battery floor uses while the sampled snapshot is stale.
    private let readPower: @Sendable () -> PowerSnapshot

    init(sleepController: any SleepControlling = SleepController(), startMonitoring: Bool = true,
         readSystemSnapshot: (@Sendable () async throws -> SystemSnapshot)? = nil,
         readProcessSnapshot: (@Sendable () async throws -> ProcessSnapshot)? = nil,
         readSleepHolders: @escaping @Sendable () -> [SleepHolder] = { SleepHolders.current() },
         historyStore: PowerHistoryStore? = nil, awakePreferences: UserDefaults = .standard,
         readPower: @escaping @Sendable () -> PowerSnapshot = { SystemMonitor.power() },
         processIsRunning: @escaping @Sendable (ProcessIdentity) -> Bool = { ProcessMonitor.isRunning($0) }) {
        self.readPower = readPower
        self.processIsRunning = processIsRunning
        self.sleepController = sleepController
        self.awakePreferences = awakePreferences
        self.readSystemSnapshot = readSystemSnapshot
        self.readProcessSnapshot = readProcessSnapshot
        self.readSleepHolders = readSleepHolders
        if let historyStore { self.historyStore = historyStore }
        refreshSeconds = RefreshInterval.seconds(from: .standard)
        guard startMonitoring else { return }
        for (notification, event) in [(NSWorkspace.willSleepNotification, "Uyku"), (NSWorkspace.didWakeNotification, "Uyanma")] {
            NSWorkspace.shared.notificationCenter.publisher(for: notification).sink { [weak self] _ in
                Task { @MainActor [weak self] in await self?.recordPowerEvent(event) }
            }.store(in: &subscriptions)
        }
        // Regular apps (the Task Manager marks them) change only when an app launches or quits; asking the
        // workspace for every running application on each sample was a large share of a process refresh.
        for notification in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            NSWorkspace.shared.notificationCenter.publisher(for: notification).receive(on: RunLoop.main).sink { [weak self] _ in
                MainActor.assumeIsolated { self?.updateAppPIDs() }
            }.store(in: &subscriptions)
        }
        updateAppPIDs()
        // A booted simulator ignores the quit request and makes macOS wait for its service timeout; shut them
        // down first.
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willPowerOffNotification).sink { _ in
            if SimulatorShutdown.isEnabled() { SimulatorShutdown.shutdownAll() }
        }.store(in: &subscriptions)
        Task { [weak self] in await self?.resumeAwakeIfNeeded() }
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let seconds = await self?.monitoringTick() else { return }
                do { try await Task.sleep(for: .seconds(seconds)) }
                catch { return }
            }
        }
    }

    deinit { pollingTask?.cancel() }

    private func updateAppPIDs() {
        let pids = Set(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.map(\.processIdentifier))
        if pids != appPIDs { appPIDs = pids }
    }

    static let sampleCapacity = 150

    var cpuLabel: String { system?.cpuTotalPercent.map { pocketPercent($0) } ?? "—" }

    var processSamplingWanted: Bool { taskManagerVisible || menuBarProcessesWanted }

    private var taskManagerVisible: Bool {
        mainWindowVisible && navigation.page == .performance && navigation.performanceTab == .processes
    }

    /// Processes are sampled only while something shows them, and `ProcessMonitor` drops its CPU baselines
    /// after a long gap. A list kept past that point is old, and would show next to a fresh system total
    /// when a surface opens again.
    private func forgetProcessesIfUnwanted() {
        if !processes.isEmpty && !processSamplingWanted { processes = [] }
        if !otherUserProcesses.isEmpty && !taskManagerVisible { otherUserProcesses = [] }
    }

    func setMainWindowVisible(_ visible: Bool) {
        guard mainWindowVisible != visible else { return }
        let wasWanted = processSamplingWanted
        mainWindowVisible = visible
        forgetProcessesIfUnwanted()
        if visible && !wasWanted && processSamplingWanted && !paused {
            if refreshing { pendingAutomaticProcessRefresh = true }
            else {
                Task { [weak self] in
                    guard let self, self.processSamplingWanted, !self.paused else { return }
                    await self.refresh()
                }
            }
        }
    }

    private func monitoringTick() async -> Double {
        let days = PowerHistoryRetention.days(from: .standard)
        if days != historyDays {
            // History length changed in Settings: reopen the log with the new bound.
            historyDays = days
            historyStore = PowerHistoryStore(maximumEntries: PowerHistoryRetention.maximumEntries(days: days))
            historyLoaded = false
        }
        if !historyLoaded {
            do { powerHistory = try await historyStore.entries(); historyLoaded = true }
            catch { powerHistoryError = error.localizedDescription; historyLoaded = true }
        }
        // Observation notifies readers on every write, even with an equal value; write only changes.
        let awakeGeneration = awakeOperationGeneration
        let session = await sleepController.status()
        if awakeGeneration == awakeOperationGeneration, session != awakeSession { awakeSession = session }
        if awakeAutomationInstance != nil || UserDefaults.standard.data(forKey: AwakeAutomationSettings.key) != nil {
            await awakeAutomation.refreshPreferencesAndReconcile()
        }
        await sleepDisplayIfIdle()
        SystemDataAutomationService.shared.tick()
        SystemDataMenuBarController.shared.refresh()
        if !paused {
            await refresh()
        }
        await stopAwakeIfBatteryLow()
        return refreshSeconds
    }

    /// Battery protection (Power › Keep Awake): ends the session when the charge falls to the chosen floor
    /// on battery, and says why.
    func stopAwakeIfBatteryLow(power: PowerSnapshot? = nil, defaults: UserDefaults = .standard) async {
        guard awakeSession?.active == true else { return }
        // While monitoring is paused `system` is stale, but the floor must still hold.
        guard let power = power ?? (paused ? readPower() : system?.power), power.batteryPresent else { return }
        let floor = AwakeBatteryGuard.floor(from: defaults)
        let discharging = power.source == "Battery Power" && power.isCharging != true
        guard AwakeBatteryGuard.shouldStop(chargePercent: power.chargePercent, discharging: discharging, floor: floor) else { return }
        await stopAwake()
        if awakeSession == nil { awakeError = String(localized: "Pil %\(floor) seviyesine indiği için uyanık tutma durduruldu.") }
    }

    /// Turns only the display off (the keep-awake assertion keeps the Mac running); keyboard or mouse input
    /// wakes it.
    private func sleepDisplayIfIdle() async {
        let settings = IdleDisplayOffSettings.load(from: .standard)
        guard settings.enabled else { idleDisplayPolicy = .init(); return }
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        guard idleDisplayPolicy.shouldSleepDisplay(settings, idleSeconds: idle, session: awakeSession) else { return }
        do {
            let result = try await BoundedProcess.run("/usr/bin/pmset", ["displaysleepnow"], timeout: 5)
            if result.status != 0 { awakeError = String(localized: "Ekran kapatılamadı.") }
        } catch { awakeError = error.localizedDescription }
    }

    func refresh(includeProcesses: Bool? = nil) async {
        guard !refreshing else {
            if includeProcesses == nil && processSamplingWanted { pendingAutomaticProcessRefresh = true }
            return
        }
        refreshing = true
        defer {
            refreshing = false
            let retry = pendingAutomaticProcessRefresh
            pendingAutomaticProcessRefresh = false
            if retry {
                Task { [weak self] in
                    guard let self, self.processSamplingWanted, !self.paused else { return }
                    await self.refresh()
                }
            }
        }
        do {
            let system = if let readSystemSnapshot { try await readSystemSnapshot() } else { try await systemMonitor.snapshot() }
            self.system = system
            let holders = readSleepHolders()
            if holders != sleepHolders { sleepHolders = holders }
            // Resolve automatic demand after the await: the window may have become hidden meanwhile.
            if includeProcesses ?? processSamplingWanted {
                // All requests received so far are fulfilled by this read. A request arriving
                // after it starts remains pending, including a restore during history I/O.
                pendingAutomaticProcessRefresh = false
                let snapshot = if let readProcessSnapshot { try await readProcessSnapshot() } else {
                    try await processMonitor.snapshot(includingOtherUsers: taskManagerVisible)
                }
                processes = snapshot.processes
                if otherUserProcesses != snapshot.otherUserProcesses { otherUserProcesses = snapshot.otherUserProcesses }
                if unreadableCount != snapshot.unreadableProcessCount { unreadableCount = snapshot.unreadableProcessCount }
            }
            // Leaving the Task Manager page (the window stays open) is not a visibility change.
            if !(includeProcesses ?? processSamplingWanted) { forgetProcessesIfUnwanted() }
            lastUpdate = system.capturedAt
            if !suppressResourceAlerts { alerts.evaluate(system) }
            do {
                if let entry = try await historyStore.record(system) { appendPowerHistory(entry) }
                if powerHistoryError != nil { powerHistoryError = nil }
            } catch { powerHistoryError = error.localizedDescription }
            if let user = system.cpuUserPercent, let kernel = system.cpuSystemPercent {
                let memory = system.usedMemoryBytes.map { Double($0) / Double(max(1, system.physicalMemoryBytes)) }
                var updated = samples
                updated.append(PocketSample(date: system.capturedAt, cpuUser: user, cpuSystem: kernel, memoryUsedFraction: memory,
                                                gpu: system.gpu?.utilizationPercent, gpuSplitScenes: system.gpu?.splitSceneCount))
                if updated.count > Self.sampleCapacity { updated.removeFirst(updated.count - Self.sampleCapacity) }
                samples = updated
            }
            if error != nil { error = nil }
        } catch { self.error = error.localizedDescription }
    }

    /// Deletes the stored power history (Settings → Advanced).
    func clearPowerHistory() async {
        do {
            try await historyStore.clear()
            powerHistory = []
            powerHistoryError = nil
        } catch { powerHistoryError = error.localizedDescription }
    }

    /// `event` is stored as-is ("Uyku"/"Uyanma" are persisted identifiers, localized when shown).
    private func recordPowerEvent(_ event: String) async {
        do {
            let snapshot = try await systemMonitor.snapshot()
            if let entry = try await historyStore.record(snapshot, event: event) { appendPowerHistory(entry) }
        } catch { powerHistoryError = error.localizedDescription }
    }

    /// Appends in place: the model is the history's only owner, so a new entry does not copy the array.
    private func appendPowerHistory(_ entry: PowerHistoryEntry) {
        powerHistory.append(entry)
        let excess = powerHistory.count - historyStore.maximumEntries
        if excess > 0 { powerHistory.removeFirst(excess) }
    }

    static let awakeDisplayKey = "MacPocket.power.awakeDisplay"
    /// Users expect "keep awake" to keep the screen on, so the display is held unless they opt out.
    static let awakeDisplayDefault = true

    /// Saves the display choice and applies it to the running session in place: the window, the menu bar
    /// panel and the item all show the same state without a restart of the session.
    func setAwakeDisplay(_ keepDisplayAwake: Bool) async {
        awakePreferences.set(keepDisplayAwake, forKey: Self.awakeDisplayKey)
        guard let session = awakeSession, session.active, session.keepDisplayAwake != keepDisplayAwake else { return }
        let generation = awakeOperationGeneration
        do {
            let updated = try await sleepController.setKeepDisplayAwake(keepDisplayAwake)
            if generation == awakeOperationGeneration {
                awakeSession = updated; awakeError = nil
                // Only a still-current manual session is recorded; a stop that ran meanwhile has cleared it.
                if !awakeIsAutomatic { AwakeResume.store(updated, in: awakePreferences) }
            }
        } catch {
            let current = await sleepController.status()
            if generation == awakeOperationGeneration { awakeError = error.localizedDescription; awakeSession = current }
        }
    }

    /// Moves the running timed session's end later in place: the Mac stays awake throughout (no stop and start),
    /// and the resume record follows the new end.
    func extendAwake(by seconds: Double) async {
        guard let session = awakeSession, session.active, session.endsAt != nil else { return }
        let generation = awakeOperationGeneration
        do {
            let updated = try await sleepController.extend(by: seconds)
            guard generation == awakeOperationGeneration, let updated else { return }
            awakeSession = updated; awakeError = nil
            if !awakeIsAutomatic { AwakeResume.store(updated, in: awakePreferences) }
        } catch {
            let current = await sleepController.status()
            if generation == awakeOperationGeneration { awakeError = error.localizedDescription; awakeSession = current }
        }
    }

    /// Starts the manual session that was running when MacPocket quit, the Mac restarted or the user logged
    /// out, once per launch and only when "Resume after restart" is on. Only manual sessions are recorded;
    /// automation (app running, power, display, lock) re-evaluates its own conditions through the normal tick.
    func resumeAwakeIfNeeded() async {
        guard case let .resume(duration, keepDisplayAwake) = AwakeResume.decision(from: awakePreferences) else {
            AwakeResume.store(nil, in: awakePreferences)
            return
        }
        guard awakeSession == nil, await sleepController.status() == nil else { return }
        awakeOperationGeneration += 1
        let generation = awakeOperationGeneration
        awakeAutomation.pauseForManualControl()
        do {
            let created = try await sleepController.start(durationSeconds: duration, keepDisplayAwake: keepDisplayAwake)
            if generation == awakeOperationGeneration {
                awakeSession = created; awakeError = nil
                AwakeResume.store(created, in: awakePreferences)
            }
        } catch {
            let current = await sleepController.status()
            if generation == awakeOperationGeneration { awakeError = error.localizedDescription; awakeSession = current }
        }
    }

    /// The last duration started by hand, in seconds; 0 means until stopped. A quick toggle reuses it.
    static let awakeLastDurationKey = "MacPocket.power.awakeLastSeconds"
    static let awakeQuickDurationDefault: Double = 1800
    /// Last duration started in this process, in the stored form (0 = until stopped).
    @ObservationIgnored private var lastAwakeDuration: Double?

    /// What a quick toggle (right click on the item, a shortcut) starts: the last duration chosen by hand.
    /// The choice made in this process wins over the stored one: another process writing the same defaults
    /// domain (a second copy, a parallel test run) must not change what this toggle starts.
    var awakeQuickDuration: Double? {
        let stored = lastAwakeDuration ?? awakePreferences.object(forKey: Self.awakeLastDurationKey) as? Double
        guard let stored else { return Self.awakeQuickDurationDefault }
        return stored > 0 ? stored : nil
    }

    /// Stops a running session, or starts one for `awakeQuickDuration`.
    func toggleAwake() async {
        if awakeSession?.active == true { await stopAwake() } else { await startAwake(duration: awakeQuickDuration) }
    }

    /// `duration` nil keeps the Mac awake until stopped; `display` nil follows the saved preference.
    @discardableResult func startAwake(duration: Double? = 1800, display: Bool? = nil) async -> AwakeSession? {
        if let duration, (!duration.isFinite || duration <= 0 || duration > SleepController.maximumDurationSeconds) {
            awakeError = SleepControllerError.invalidDuration.localizedDescription
            return nil
        }
        lastAwakeDuration = duration ?? 0
        awakePreferences.set(duration ?? 0, forKey: Self.awakeLastDurationKey)
        awakeOperationGeneration += 1
        let generation = awakeOperationGeneration
        awakeAutomation.pauseForManualControl()
        let keepDisplayAwake = display
            ?? (awakePreferences.object(forKey: Self.awakeDisplayKey) as? Bool ?? Self.awakeDisplayDefault)
        do {
            let created = try await sleepController.start(durationSeconds: duration, keepDisplayAwake: keepDisplayAwake)
            if generation == awakeOperationGeneration {
                awakeSession = created; awakeError = nil
                AwakeResume.store(created, in: awakePreferences)
            }
            return created
        } catch {
            let current = await sleepController.status()
            if generation == awakeOperationGeneration { awakeError = error.localizedDescription; awakeSession = current }
            return nil
        }
    }

    func stopAwake() async {
        // Stopping by hand (or the battery guard) is the user's last word: nothing to resume.
        AwakeResume.store(nil, in: awakePreferences)
        awakeOperationGeneration += 1
        let generation = awakeOperationGeneration
        awakeAutomation.pauseForManualControl()
        do {
            try await sleepController.stop()
            let current = await sleepController.status()
            if generation == awakeOperationGeneration { awakeSession = current; awakeError = nil }
        } catch { if generation == awakeOperationGeneration { awakeError = error.localizedDescription } }
    }

    /// Focus owns its original session only; a later manual or automatic replacement is independent.
    func stopAwake(sessionID: UUID) async {
        let generation = awakeOperationGeneration
        do {
            _ = try await sleepController.stop(sessionID: sessionID)
            let current = await sleepController.status()
            if generation == awakeOperationGeneration { awakeSession = current }
        } catch { if generation == awakeOperationGeneration { awakeError = error.localizedDescription } }
    }

    /// How often, and how many times, a terminated process is checked for exit: two seconds in all.
    static let exitPollInterval = Duration.milliseconds(250)
    static let exitPollCount = 8

    /// Terminates `entry` and waits for it to exit, then refreshes once. Only the process itself is checked while
    /// waiting: a full refresh per check added samples at four a second to the charts and could trip the CPU alert.
    /// Returns the outcome for the tool that asked to show; nil when another termination is still under way.
    func terminate(_ entry: ProcessEntry, force: Bool) async -> String? {
        guard terminatingPID == nil else { return nil }
        terminatingPID = entry.pid
        defer { terminatingPID = nil }
        let route = ProcessTerminationRoute.choose(force: force, isApplication: appPIDs.contains(entry.pid))
        do {
            switch route {
            case .quitRequest:
                try await processMonitor.requestQuit(entry: entry) { pid in
                    await MainActor.run { NSRunningApplication(processIdentifier: pid)?.terminate() ?? false }
                }
            case .signal:
                try await processMonitor.terminate(entry: entry, force: force)
            }
        } catch { return error.localizedDescription }
        var exited = false
        for _ in 0..<Self.exitPollCount {
            do { try await Task.sleep(for: Self.exitPollInterval) } catch { break }
            if !processIsRunning(entry.identity) {
                exited = true
                break
            }
        }
        await refresh()
        if exited { return String(localized: "\(entry.name) · PID \(String(entry.pid)) sonlandı.") }
        return route == .quitRequest
            ? String(localized: "\(entry.name) hâlâ açık; kaydedilmemiş belgeler için onay bekliyor olabilir.")
            : String(localized: "PID \(String(entry.pid)) hâlâ çalışıyor. Listeyi yeniden kontrol et.")
    }
}

/// Chart-only ring buffer: ResourceStrip and the menu bar read the same live samples as the main window.
struct PocketSample: Identifiable, Sendable {
    let date: Date
    let cpuUser: Double
    let cpuSystem: Double
    let memoryUsedFraction: Double?
    /// GPU utilization in percent; nil when the Mac publishes none.
    var gpu: Double? = nil
    /// The GPU's split-scene counter (since boot), for the change over the window.
    var gpuSplitScenes: UInt64? = nil
    var id: Date { date }
    var cpuTotal: Double { min(100, cpuUser + cpuSystem) }
}

struct ResourceStrip: View {
    var model: PocketModel
    var body: some View {
        let system = model.system
        let volume = system?.volumes.first
        let usedMemory = system?.usedMemoryBytes
        ViewThatFits(in: .horizontal) {
            HStack(spacing: PocketSpacing.m) { tiles(system, volume, usedMemory) }
            Grid(horizontalSpacing: PocketSpacing.m, verticalSpacing: PocketSpacing.m) {
                let views = Array(0..<4)
                GridRow { tile(views[0], system, volume, usedMemory); tile(views[1], system, volume, usedMemory) }
                GridRow { tile(views[2], system, volume, usedMemory); tile(views[3], system, volume, usedMemory) }
            }
        }
    }

    @ViewBuilder private func tiles(_ system: SystemSnapshot?, _ volume: VolumeSnapshot?, _ usedMemory: UInt64?) -> some View {
        ForEach(0..<4, id: \.self) { tile($0, system, volume, usedMemory) }
    }

    @ViewBuilder private func tile(_ index: Int, _ system: SystemSnapshot?, _ volume: VolumeSnapshot?, _ usedMemory: UInt64?) -> some View {
        switch index {
        case 0:
            PocketMetricTile(title: "CPU", value: "\(system?.cpuTotalPercent.map { pocketPercent($0, decimals: true) } ?? "—")",
                             detail: system.map { "\($0.logicalCPUCount) mantıksal çekirdek" } ?? "Örnek bekleniyor",
                             icon: "cpu", color: PocketTheme.accent, history: model.samples.map(\.cpuTotal))
        case 1:
            PocketMetricTile(title: "Bellek", value: "\(usedMemory.map(pocketBytes) ?? "—")",
                             detail: system.map { "\(pocketBytes($0.physicalMemoryBytes)) fiziksel · Sıkıştırılmış \(pocketBytes($0.compressedMemoryBytes))" } ?? "Örnek bekleniyor",
                             icon: "memorychip", color: PocketTheme.memory,
                             history: model.samples.compactMap(\.memoryUsedFraction).map { $0 * 100 })
        case 2:
            let diskLevel = volume.map { SystemHealth.diskLevel(availableBytes: $0.availableBytes, totalBytes: $0.totalBytes) }
            PocketMetricTile(title: "Disk · Boş", value: "\(volume.map { pocketDiskBytes($0.availableBytes) } ?? "—")",
                             detail: "\(volume.map { volume in [String(localized: "\(volume.name) · \(pocketDiskBytes(volume.totalBytes)) toplam"), pocketDiskLevelNote(diskLevel)].compactMap { $0 }.joined(separator: " · ") } ?? "—")",
                             icon: "internaldrive", color: pocketStatusColor(diskLevel, tint: PocketTheme.disk))
        default:
            PocketMetricTile(title: "Termal durum", value: "\(pocketThermalTitle(system?.thermalState))",
                             detail: "Güç: \(pocketPowerSourceTitle(system?.power.source))",
                             icon: "thermometer.medium", color: pocketThermalTone(system?.thermalState).color)
        }
    }
}
