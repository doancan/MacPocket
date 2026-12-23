import AppKit
import Combine
import MacPocketUI
import MacPocketWindowSwitcher
import os
import SwiftUI
import MacPocketAIUsage
import MacPocketCore
import MacPocketProcesses

@MainActor
@Observable
final class PocketModel {
    var system: SystemSnapshot?
    var processes: [ProcessEntry] = []
    /// Root's and the service accounts' processes, read only for a surface that shows who uses the CPU.
    var otherUserProcesses: [ProcessEntry] = []
    /// The share of the Mac's CPU no listed process accounts for; measured together with the lists.
    var unattributedCPUPercent: Double?
    var appPIDs: Set<Int32> = []
    var paused = false {
        didSet { if paused { abandonCPUCause(); cpuCause = nil } }
    }
    /// What kept the CPU busy when it was last measured, for the health text; see `CPUCauseSampling`.
    private(set) var cpuCause: CPUCause?
    @ObservationIgnored private var cpuCauseSampling = CPUCauseSampling()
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
    var awakeSession: AwakeSession? {
        // Any other session (stopped, replaced, extended into a new one) ends the tie to the process.
        didSet { if let binding = awakeProcessBinding, awakeSession?.id != binding.sessionID { releaseAwakeProcessBinding() } }
    }
    /// The Keep Awake session that lasts until a process exits, and the process it follows.
    private(set) var awakeProcessBinding: AwakeProcessBinding?
    /// Other apps and tools keeping the Mac awake (Apple's own services left out); read on every refresh.
    private(set) var sleepHolders: [SleepHolder] = []
    var awakeError: String?
    var powerHistory: [PowerHistoryEntry] = []
    var powerHistoryError: String?
    @ObservationIgnored private(set) var mainWindowVisible = false
    /// Set by the menu bar while a popover showing top processes is open; process sampling is
    /// otherwise limited to the visible Task Manager.
    @ObservationIgnored var menuBarProcessesWanted = false {
        didSet {
            if !menuBarProcessesWanted { menuBarCPUUsersWanted = false }
            if oldValue != menuBarProcessesWanted { forgetProcessesIfUnwanted() }
        }
    }
    /// Set with `menuBarProcessesWanted` while the popover's list is the one of CPU users. Only that list and the Task
    /// Manager (and `CPUCauseSampling`, rarely) need other users' processes and short-lived ones accounted for, which costs
    /// a run of `ps` per sample.
    @ObservationIgnored var menuBarCPUUsersWanted = false {
        didSet { if oldValue != menuBarCPUUsersWanted { forgetProcessesIfUnwanted() } }
    }
    var cpuUsersWanted: Bool { taskManagerVisible || menuBarCPUUsersWanted }
    /// Set by the menu bar from its preferences: the network item's value is the Wi-Fi signal, and that item is in
    /// the menu bar.
    @ObservationIgnored var menuBarWiFiSignalSelected = false {
        didSet { refreshIfSignalNewlyWanted(was: wifiSignalWanted(selected: oldValue)) }
    }
    @ObservationIgnored var menuBarNetworkItemShown = false {
        didSet { refreshIfSignalNewlyWanted(was: wifiSignalWanted(shown: oldValue)) }
    }
    /// The read started because the signal became wanted; tests wait on it.
    @ObservationIgnored private(set) var signalRefresh: Task<Void, Never>?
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
    @ObservationIgnored private let exitObserver: any ProcessExitObserving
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
    private let alerts: PocketAlertNotifier
    @ObservationIgnored private let logger = Logger(subsystem: "com.doancan.MacPocket", category: "PocketModel")
    /// Supplies the Mac Status widget; nil in tests and audits, which must not write the file a real widget reads.
    @ObservationIgnored let systemStatus: SystemStatusPublisher?
    @ObservationIgnored private var widgetSupply: Task<Void, Never>?
    @ObservationIgnored private var subscriptions = Set<AnyCancellable>()
    @ObservationIgnored private var refreshing = false
    @ObservationIgnored private var pendingAutomaticProcessRefresh = false
    @ObservationIgnored private var pollingTask: Task<Void, Never>?
    private let readSystemSnapshot: (@Sendable () async throws -> SystemSnapshot)?
    private let readProcessSnapshot: (@Sendable () async throws -> ProcessSnapshot)?
    private let readCPUUsersSnapshot: (@Sendable () async throws -> ProcessSnapshot)?
    private let readSleepHolders: @Sendable () -> [SleepHolder]
    /// Whether a terminated process still runs; checked while waiting for it to exit.
    private let processIsRunning: @Sendable (ProcessIdentity) -> Bool
    /// The cheap power-source read the battery floor uses while the sampled snapshot is stale.
    private let readPower: @Sendable () -> PowerSnapshot

    init(sleepController: any SleepControlling = SleepController(), startMonitoring: Bool = true,
         readSystemSnapshot: (@Sendable () async throws -> SystemSnapshot)? = nil,
         readProcessSnapshot: (@Sendable () async throws -> ProcessSnapshot)? = nil,
         readCPUUsersSnapshot: (@Sendable () async throws -> ProcessSnapshot)? = nil,
         readSleepHolders: @escaping @Sendable () -> [SleepHolder] = { SleepHolders.current() },
         historyStore: PowerHistoryStore? = nil, awakePreferences: UserDefaults = .standard,
         readPower: @escaping @Sendable () -> PowerSnapshot = { SystemMonitor.power() },
         processIsRunning: @escaping @Sendable (ProcessIdentity) -> Bool = { ProcessMonitor.isRunning($0) },
         exitObserver: any ProcessExitObserving = ProcessExitObserver(), systemStatus: SystemStatusPublisher? = nil,
         alerts: PocketAlertNotifier = PocketAlertNotifier()) {
        self.alerts = alerts
        self.systemStatus = systemStatus
        self.exitObserver = exitObserver
        self.readPower = readPower
        self.processIsRunning = processIsRunning
        self.sleepController = sleepController
        self.awakePreferences = awakePreferences
        self.readSystemSnapshot = readSystemSnapshot
        self.readProcessSnapshot = readProcessSnapshot
        self.readCPUUsersSnapshot = readCPUUsersSnapshot ?? readProcessSnapshot
        self.readSleepHolders = readSleepHolders
        if let historyStore { self.historyStore = historyStore }
        refreshSeconds = RefreshInterval.seconds(from: .standard)
        // `@Published` reports the page before it is stored, so the new page is passed in.
        navigation.$page.removeDuplicates().sink { [weak self] page in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.refreshIfSignalNewlyWanted(was: self.wifiSignalWanted, isWanted: self.wifiSignalWanted(page: page))
            }
        }.store(in: &subscriptions)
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

    /// Reading the Wi-Fi signal is a round trip to airportd on every refresh, so it is read only while something
    /// shows it: the Overview, or the network item in the menu bar or in the previews of the İstatistik Çubuğu page.
    /// The menu bar popover and the network pages read their own.
    var wifiSignalWanted: Bool { wifiSignalWanted() }

    private func wifiSignalWanted(selected: Bool? = nil, shown: Bool? = nil, page: PocketPage? = nil) -> Bool {
        let visiblePage = mainWindowVisible ? (page ?? navigation.page) : nil
        return visiblePage == .overview
            || ((selected ?? menuBarWiFiSignalSelected) && ((shown ?? menuBarNetworkItemShown) || visiblePage == .menuBar))
    }

    /// A surface that starts showing the signal would otherwise show the last sample, taken without it, until the
    /// next tick: read it now.
    private func refreshIfSignalNewlyWanted(was: Bool, isWanted: Bool? = nil) {
        guard !was, isWanted ?? wifiSignalWanted, !paused, !refreshing else { return }
        signalRefresh = Task { [weak self] in
            guard let self, self.wifiSignalWanted, !self.paused else { return }
            await self.refresh()
        }
    }

    private var taskManagerVisible: Bool {
        mainWindowVisible && navigation.page == .performance && navigation.performanceTab == .processes
    }

    /// Processes are sampled only while something shows them, and `ProcessMonitor` drops its CPU baselines
    /// after a long gap. A list kept past that point is old, and would show next to a fresh system total
    /// when a surface opens again.
    private func forgetProcessesIfUnwanted() {
        if !processes.isEmpty && !processSamplingWanted { processes = [] }
        guard !cpuUsersWanted else { return }
        if !otherUserProcesses.isEmpty { otherUserProcesses = [] }
        if unattributedCPUPercent != nil { unattributedCPUPercent = nil }
    }

    func setMainWindowVisible(_ visible: Bool) {
        guard mainWindowVisible != visible else { return }
        let wasWanted = processSamplingWanted
        let signalWasWanted = wifiSignalWanted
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
        } else if visible {
            refreshIfSignalNewlyWanted(was: signalWasWanted)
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
        supplyWidget()
        return refreshSeconds
    }

    /// On its own, one at a time: macOS may take long to say which widgets are in use, and neither the readings nor
    /// battery protection may wait for that.
    private func supplyWidget() {
        guard let systemStatus, widgetSupply == nil else { return }
        let system = paused ? nil : liveSystem()
        guard paused || system != nil else { return }
        widgetSupply = Task {
            if let system { await systemStatus.publish(system, awake: awakeSession) } else { await systemStatus.pause() }
            widgetSupply = nil
        }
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
            let system = if let readSystemSnapshot { try await readSystemSnapshot() } else { try await systemMonitor.snapshot(readingWiFiSignal: wifiSignalWanted) }
            self.system = system
            if !suppressResourceAlerts { alerts.evaluate(system) }
            // A synchronous round trip to powerd (busiest around sleep/wake): keep it off the main thread.
            let read = readSleepHolders
            let holders = await Task.detached { read() }.value
            if holders != sleepHolders { sleepHolders = holders }
            // Resolve automatic demand after the await: the window may have become hidden meanwhile.
            var accounted: ProcessSnapshot?
            let showsCPUUsers = cpuUsersWanted
            if includeProcesses ?? processSamplingWanted {
                // All requests received so far are fulfilled by this read. A request arriving
                // after it starts remains pending, including a restore during history I/O.
                pendingAutomaticProcessRefresh = false
                // Another list's plain sample between the two that look for the CPU's cause would leave them nothing to
                // measure from, so while they are due the list shows theirs.
                let accountsForCPU = showsCPUUsers || wantsCPUCauseSample(system)
                let snapshot = if accountsForCPU { try await cpuUsersSnapshot(system) }
                    else if let readProcessSnapshot { try await readProcessSnapshot() }
                    else { try await processMonitor.snapshot() }
                if accountsForCPU { accounted = snapshot }
                processes = snapshot.processes
                if showsCPUUsers || !accountsForCPU {
                    if otherUserProcesses != snapshot.otherUserProcesses { otherUserProcesses = snapshot.otherUserProcesses }
                    if unattributedCPUPercent != snapshot.unattributedCPUPercent { unattributedCPUPercent = snapshot.unattributedCPUPercent }
                }
                if unreadableCount != snapshot.unreadableProcessCount { unreadableCount = snapshot.unreadableProcessCount }
            }
            // Leaving the Task Manager page (the window stays open) is not a visibility change.
            if !(includeProcesses ?? processSamplingWanted) { forgetProcessesIfUnwanted() }
            lastUpdate = system.capturedAt
            await updateCPUCause(system, accounted: accounted, showsCPUUsers: showsCPUUsers)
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
        } catch {
            abandonCPUCause()
            self.error = error.localizedDescription
        }
    }

    private func cpuUsersSnapshot(_ system: SystemSnapshot) async throws -> ProcessSnapshot {
        if let readCPUUsersSnapshot { return try await readCPUUsersSnapshot() }
        return try await processMonitor.snapshotAccountingForCPU(systemCPUPercent: system.cpuTotalPercent)
    }

    /// Not during a benchmark: it must not be slowed down, and its load is no news.
    private func wantsCPUCauseSample(_ system: SystemSnapshot) -> Bool {
        !suppressResourceAlerts && cpuCauseSampling.wantsSample(busy: SystemHealth.cpuSeverity(system) != nil,
                                                                alertWaiting: alerts.waitsForCPUCause, at: system.capturedAt)
    }

    /// Finds out who keeps the CPU busy, for the health text and the CPU alert.
    /// - Parameters:
    ///   - accounted: the accounted sample a visible list already took on this refresh.
    ///   - showsCPUUsers: that list is one of CPU users, sampled this way on every refresh.
    private func updateCPUCause(_ system: SystemSnapshot, accounted: ProcessSnapshot?, showsCPUUsers: Bool) async {
        let now = system.capturedAt
        if cpuCause != nil, cpuCauseSampling.isOutdated(at: now) { cpuCause = nil }
        guard accounted != nil || !suppressResourceAlerts else { return abandonCPUCause() }
        guard accounted != nil || wantsCPUCauseSample(system) else { return }
        do {
            let snapshot = if let accounted { accounted } else { try await cpuUsersSnapshot(system) }
            let measured = snapshot.unattributedCPUPercent != nil
            if showsCPUUsers && measured { cpuCauseSampling.measured(at: now) }
            else if !cpuCauseSampling.sampled(at: now, measured: measured) { return }
            let cause = CPUCause(snapshot, systemCPUPercent: system.cpuTotalPercent, logicalCPUCount: system.logicalCPUCount)
            if cause != cpuCause { cpuCause = cause }
            alerts.sendWaitingCPUAlert(cause: cause)
        } catch {
            logger.error("Measuring what keeps the CPU busy failed: \(error.localizedDescription, privacy: .public)")
            abandonCPUCause()
        }
    }

    /// An alert that waits for the cause goes out without it rather than late.
    private func abandonCPUCause() {
        cpuCauseSampling.abandon()
        alerts.sendWaitingCPUAlert(cause: nil)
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
            let snapshot = try await systemMonitor.snapshot(readingWiFiSignal: false)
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
    /// A session that is not `resumable` is not remembered for a relaunch and does not change the quick duration.
    @discardableResult func startAwake(duration: Double? = 1800, display: Bool? = nil, resumable: Bool = true) async -> AwakeSession? {
        if let duration, (!duration.isFinite || duration <= 0 || duration > SleepController.maximumDurationSeconds) {
            awakeError = SleepControllerError.invalidDuration.localizedDescription
            return nil
        }
        if resumable {
            lastAwakeDuration = duration ?? 0
            awakePreferences.set(duration ?? 0, forKey: Self.awakeLastDurationKey)
        }
        awakeOperationGeneration += 1
        let generation = awakeOperationGeneration
        awakeAutomation.pauseForManualControl()
        let keepDisplayAwake = display
            ?? (awakePreferences.object(forKey: Self.awakeDisplayKey) as? Bool ?? Self.awakeDisplayDefault)
        do {
            let created = try await sleepController.start(durationSeconds: duration, keepDisplayAwake: keepDisplayAwake)
            if generation == awakeOperationGeneration {
                awakeSession = created; awakeError = nil
                // After a relaunch a stored process-bound session would follow a PID that means nothing.
                AwakeResume.store(resumable ? created : nil, in: awakePreferences)
            }
            return created
        } catch {
            let current = await sleepController.status()
            if generation == awakeOperationGeneration { awakeError = error.localizedDescription; awakeSession = current }
            return nil
        }
    }

    func isKeepingAwake(until identity: ProcessIdentity) -> Bool { awakeProcessBinding?.identity == identity }

    /// Keeps the Mac awake until `entry` exits, then stops that session only. One process at a time: the last one
    /// chosen takes over from the earlier.
    func keepAwakeUntilExit(of entry: ProcessEntry) async -> KeepAwakeUntilExitOutcome {
        let identity = entry.identity
        guard exitObserver.isRunning(identity) else { return .processGone }
        let replacedName = awakeProcessBinding?.name
        guard let created = await startAwake(duration: nil, resumable: false), awakeSession?.id == created.id else { return .failed }
        awakeProcessBinding = AwakeProcessBinding(sessionID: created.id, identity: identity, name: entry.name)
        let armed = exitObserver.observe(identity) { [weak self] in
            guard let self else { return }
            Task { await self.awakeProcessExited(identity) }
        }
        // It ended between the check and arming: nothing to wait for, so the session started for it must not stay.
        guard armed else {
            await stopAwake(sessionID: created.id)
            return .processGone
        }
        return .started(replacedName: replacedName)
    }

    func stopKeepAwake() async { await stopAwake() }

    private func awakeProcessExited(_ identity: ProcessIdentity) async {
        guard let binding = awakeProcessBinding, binding.identity == identity else { return }
        awakeProcessBinding = nil
        await stopAwake(sessionID: binding.sessionID)
    }

    private func releaseAwakeProcessBinding() {
        guard let binding = awakeProcessBinding else { return }
        awakeProcessBinding = nil
        exitObserver.cancel(binding.identity)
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

/// A Keep Awake session that lasts until one process exits.
struct AwakeProcessBinding: Equatable {
    let sessionID: UUID
    let identity: ProcessIdentity
    let name: String
}
