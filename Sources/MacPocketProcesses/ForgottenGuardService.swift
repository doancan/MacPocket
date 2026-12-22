import AppKit
import Combine
import Darwin
import MacPocketCore
import OSLog

/// One pass of the guard's sampler: the process table, the simulators behind it and what the Mac shows, read
/// together. `costSeconds` is the wall time of that work, which is CPU-bound: an upper bound of its CPU time.
package struct ForgottenSample: Sendable {
    let snapshot: ProcessSnapshot
    let simulators: [BootedSimulator]
    let context: ForgottenContext
    let costSeconds: Double
}

/// Reads what the detector needs. The app's sampler reads the system; tests feed fixed tables.
@MainActor
package protocol ForgottenSampling: AnyObject {
    /// Nil when the process table could not be read; the tick is skipped and the window starts over.
    func sample() async -> ForgottenSample?
}

/// Delivers the guard's notifications. The app's notifier uses UserNotifications; tests record the calls.
@MainActor
package protocol ForgottenNotifying: AnyObject {
    func post(_ notice: ForgottenNotificationContent)
    func withdraw(identifier: String)
}

/// What one notification says and offers.
package struct ForgottenNotificationContent: Equatable {
    package enum Kind: Equatable {
        /// A finding: Stop, Keep running, Pause 1 h, Always ignore.
        case finding
        /// An automatic stop is coming: Keep running.
        case grace
        /// The automatic stop happened.
        case stopped
    }

    package let identifier: String
    package let kind: Kind
    package let title: String
    package let body: String
    /// Whether the Stop action is offered (an unidentified simulator has none).
    package let canStop: Bool
}

/// A stop or an exemption the guard made, kept for the history list.
struct ForgottenHistoryEntry: Codable, Equatable, Identifiable {
    enum Kind: String, Codable { case stoppedAutomatically, stopped, exempted }
    enum Outcome: String, Codable { case stopped, alreadyGone, partial, failed, none }

    let id: UUID
    let date: Date
    let title: String
    let category: ForgottenCategory
    let kind: Kind
    let outcome: Outcome

    static let storageKey = "MacPocket.forgottenProcesses.history"
    static let limit = 50

    static func load(from defaults: UserDefaults) -> [ForgottenHistoryEntry] {
        guard let data = defaults.data(forKey: storageKey),
              let entries = try? JSONDecoder().decode([LossyEntry].self, from: data) else { return [] }
        return Array(entries.compactMap(\.entry).prefix(limit))
    }

    static func save(_ entries: [ForgottenHistoryEntry], to defaults: UserDefaults) {
        guard !entries.isEmpty else { defaults.removeObject(forKey: storageKey); return }
        if let data = try? JSONEncoder().encode(entries) { defaults.set(data, forKey: storageKey) }
    }

    /// One unreadable entry (a kind a later version added) drops alone, not the whole history.
    private struct LossyEntry: Decodable {
        let entry: ForgottenHistoryEntry?
        init(from decoder: any Decoder) throws { entry = try? ForgottenHistoryEntry(from: decoder) }
    }
}

/// The guard's history records what happened on this Mac, so settings export leaves it out and Reset keeps it.
package enum ProcessesSettingsTransfer {
    package static let localStateKeys: Set<String> = [ForgottenHistoryEntry.storageKey]
}

extension ForgottenHistoryEntry.Outcome {
    init(_ summary: ForgottenStopReport.Summary) {
        switch summary {
        case .stopped: self = .stopped
        case .alreadyGone: self = .alreadyGone
        case .partial: self = .partial
        case .failed: self = .failed
        }
    }
}

/// How long "Pause" lasts.
enum ForgottenPause: CaseIterable, Identifiable {
    case oneHour, fourHours, untilTomorrow
    var id: Self { self }

    func end(from now: Date, calendar: Calendar = .current) -> Date {
        switch self {
        case .oneHour: now + 3_600
        case .fourHours: now + 4 * 3_600
        case .untilTomorrow:
            // 08:00 the next morning, the start of a working day rather than midnight.
            calendar.date(bySettingHour: 8, minute: 0, second: 0, of: calendar.date(byAdding: .day, value: 1, to: now) ?? now + 86_400)
                ?? now + 86_400
        }
    }

    var title: String {
        switch self {
        case .oneHour: String(localized: "1 saat")
        case .fourHours: String(localized: "4 saat")
        case .untilTomorrow: String(localized: "Yarına kadar")
        }
    }
}

/// The forgotten-processes guard: samples every minute while it is on (whether or not a window is open), feeds the
/// detector, notifies, stops what the person opted into after a grace period, and keeps a history. Decisions are in
/// docs/decisions/0010-forgotten-processes.md.
@MainActor @Observable
package final class ForgottenGuardService {
    static let sampleInterval: TimeInterval = 60
    nonisolated static let snoozeStorageKey = "MacPocket.forgottenProcesses.snoozed"

    var settings: ForgottenGuardSettings {
        didSet {
            guard settings != oldValue else { return }
            settings.save(to: defaults)
            detector.settings = settings
            if settings.enabled != oldValue.enabled { settings.enabled ? start() : halt() }
            if !settings.enabled { clearFindings() }
        }
    }
    package private(set) var findings: [ForgottenFinding] = []
    private(set) var history: [ForgottenHistoryEntry]
    /// Findings an action is running for; their buttons are off until it ends.
    private(set) var busy: Set<ForgottenGroupKey> = []
    /// When each pending automatic stop happens, for "will be stopped in …".
    private(set) var graceDeadlines: [ForgottenGroupKey: Date] = [:]
    /// The result of the last action, shown once.
    private(set) var notice: String?
    /// The last pass's cost, as a share of one core over the interval.
    private(set) var lastCostPercent: Double?

    @ObservationIgnored private var detector: ForgottenDetector
    @ObservationIgnored private var schedule = ForgottenGraceSchedule()
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var graceTimer: Task<Void, Never>?
    @ObservationIgnored private var notified: [String: ForgottenFinding] = [:]
    @ObservationIgnored private var everNotified: Set<ForgottenGroupKey> = []
    @ObservationIgnored private var costLogged = false
    /// Made when the module starts and dropped when it stops, with the process baseline and caches it keeps.
    @ObservationIgnored private var sampler: (any ForgottenSampling)?
    @ObservationIgnored private let makeSampler: @MainActor () -> any ForgottenSampling
    /// Settings › Modules has the module on; the enabled setting alone does not start sampling while it is off.
    @ObservationIgnored private var moduleRunning = false
    /// Counts module stops, so a pass that was reading the system when the module stopped is thrown away.
    @ObservationIgnored private var stops = 0
    #if DEBUG
    package var moduleDiagnosticResources: [String: Int] {
        ["loop": loop == nil ? 0 : 1, "graceTimer": graceTimer == nil ? 0 : 1, "sampler": sampler == nil ? 0 : 1, "findings": findings.count]
    }
    #endif
    @ObservationIgnored private let notifier: any ForgottenNotifying
    @ObservationIgnored private let stopper: ForgottenStopper
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var settingsObserver: AnyCancellable?
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let interval: TimeInterval
    /// Opens a destination in the main window and brings MacPocket forward.
    @ObservationIgnored private let showInMainWindow: @MainActor () -> Void
    #if DEBUG
    @ObservationIgnored var debugHooks = ForgottenDebugHooks.fromArguments(CommandLine.arguments)
    #endif

    private static let logger = Logger(subsystem: "com.doancan.MacPocket", category: "ForgottenProcesses")

    package init(sampler: (any ForgottenSampling)? = nil, notifier: any ForgottenNotifying, stopper: ForgottenStopper? = nil,
                 defaults: UserDefaults = .standard, interval: TimeInterval? = nil, now: @escaping () -> Date = Date.init,
                 showInMainWindow: @escaping @MainActor () -> Void) {
        let settings = ForgottenGuardSettings.load(from: defaults)
        self.settings = settings
        self.defaults = defaults
        self.now = now
        self.showInMainWindow = showInMainWindow
        history = ForgottenHistoryEntry.load(from: defaults)
        makeSampler = { sampler ?? ForgottenSystemSampler() }
        self.notifier = notifier
        self.stopper = stopper ?? ForgottenStopper(protectedPaths: ForgottenSystemSampler.protectedPaths)
        #if DEBUG
        let hooks = ForgottenDebugHooks.fromArguments(CommandLine.arguments)
        let interval = hooks.interval ?? interval ?? Self.sampleInterval
        let windowOverride = hooks.window
        #else
        let interval = interval ?? Self.sampleInterval
        let windowOverride: TimeInterval? = nil
        #endif
        var detector = ForgottenDetector(settings: settings, sampleInterval: interval,
                                         bundleIdentifier: ForgottenSystemSampler.bundleIdentifier(atPath:))
        detector.sustainedDurationOverride = windowOverride
        self.interval = interval
        detector.restoreSnoozes(Self.loadSnoozes(from: defaults))
        self.detector = detector
        // Follows Settings › Import and Reset, so the next change does not save the older copy over them.
        settingsObserver = DefaultsKeyObserver.shared.follow([ForgottenGuardSettings.storageKey], in: defaults, into: self, \.settings,
                                                             load: ForgottenGuardSettings.load(from:))
    }

    var isRunning: Bool { loop != nil }

    // MARK: Lifecycle

    package func startForModule() {
        moduleRunning = true
        start()
    }

    /// Stops sampling and lets go of what the passes built up: findings, per-process CPU windows and the sampler.
    /// The history of stopped work and snoozes are kept; they are stored settings.
    package func stopForModule() {
        moduleRunning = false
        stops += 1
        halt()
        clearFindings()
        detector.forgetSamples()
        sampler = nil
        lastCostPercent = nil
    }

    func start() {
        guard moduleRunning, loop == nil, settings.enabled else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.tick()
                guard let interval = self?.interval else { return }
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }

    func halt() {
        loop?.cancel()
        loop = nil
        graceTimer?.cancel()
        graceTimer = nil
    }

    /// One pass: sample, detect, notify, and handle automatic stops whose grace is over.
    func tick() async {
        guard settings.enabled else { return }
        endExpiredPause()
        let sampler = sampler ?? makeSampler()
        self.sampler = sampler
        let pass = stops
        guard let sample = await sampler.sample(), pass == stops else { return }
        let clock = ContinuousClock()
        let started = clock.now
        let current = detector.ingest(sample.snapshot, simulators: sample.simulators, context: sample.context, at: now())
        let ingestSeconds = Self.seconds(clock.now - started)
        record(cost: sample.costSeconds + ingestSeconds, processes: sample.snapshot.processes.count)
        apply(current)
        #if DEBUG
        await runDebugHooks()
        #endif
    }

    private func apply(_ current: [ForgottenFinding]) {
        if findings != current { findings = current }
        persistSnoozes()
        withdrawEnded()
        for finding in current where !everNotified.contains(finding.key) {
            everNotified.insert(finding.key)
            notify(finding, kind: .finding)
        }
        let eligible = current.filter { $0.allowsAutomaticStop(under: settings) && !busy.contains($0.key) }
        let pending = Set(schedule.deadlines.keys)
        let (started, due) = schedule.update(eligible: eligible, grace: TimeInterval(settings.autoGraceSeconds), now: now())
        retractCancelledStops(pending.subtracting(schedule.deadlines.keys).subtracting(due.map(\.key)), current: current)
        for finding in started { notify(finding, kind: .grace) }
        graceDeadlines = schedule.deadlines
        armGraceTimer()
        for finding in due { Task { await self.stopWork(finding, origin: .automatic) } }
    }

    /// An automatic stop that was called off (a pause, a dip in load, a policy change) must not leave its "will be
    /// stopped" notification behind: work that is still a finding gets its plain notice back, the rest is withdrawn.
    /// A stop that is already running settles its own notification.
    private func retractCancelledStops(_ keys: Set<ForgottenGroupKey>, current: [ForgottenFinding]) {
        for key in keys where notified[Self.identifier(for: key)] != nil && !busy.contains(key) {
            if let finding = current.first(where: { $0.key == key }) { notify(finding, kind: .finding) } else { withdraw(key) }
        }
    }

    /// Wakes up at the next grace deadline instead of waiting for the next minute.
    private func armGraceTimer() {
        graceTimer?.cancel()
        guard let deadline = schedule.nextDeadline else { graceTimer = nil; return }
        let delay = max(0, deadline.timeIntervalSince(now()))
        graceTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            self.apply(self.findings)
        }
    }

    // MARK: Actions

    /// Runs an action from a button or a notification. The stop actions re-check every process first.
    func perform(_ action: ForgottenAction, on finding: ForgottenFinding) async {
        switch action {
        case .stop, .shutdownSimulator:
            await stopWork(finding, origin: .app)
        case .snooze:
            snooze(finding)
        case .exempt:
            exempt(finding)
        case .openProcesses:
            showInApp()
        }
    }

    func pause(_ pause: ForgottenPause) {
        settings.pausedUntil = pause.end(from: now())
        apply([])
    }

    func resume() {
        settings.pausedUntil = nil
    }

    /// When the paused warnings come back, or nil while they are not paused.
    var activePauseEnd: Date? { settings.isPaused(at: now()) ? settings.pausedUntil : nil }

    /// Clears a pause whose time has come, so no view keeps offering "Sürdür" for it.
    func endExpiredPause() {
        guard let until = settings.pausedUntil, until <= now() else { return }
        settings.pausedUntil = nil
    }

    func removeExemption(_ exemption: ForgottenExemption) {
        settings.exemptions.removeAll { $0.target == exemption.target }
    }

    func clearHistory() {
        history = []
        ForgottenHistoryEntry.save(history, to: defaults)
    }

    func dismissNotice() { notice = nil }

    /// A click on a notification's body: the findings in Görev Yöneticisi.
    package func showInApp() { showInMainWindow() }

    /// A notification action, by the notification's identifier. The finding may be hours old: the stopper checks
    /// every process again, and one that ended meanwhile is reported as already gone.
    package func handleNotificationAction(_ action: ForgottenNotificationAction, identifier: String) async {
        switch action {
        case .pauseOneHour:
            pause(.oneHour)
            return
        case .stop, .keepRunning, .exempt:
            break
        }
        guard let finding = findings.first(where: { Self.identifier(for: $0.key) == identifier }) ?? notified[identifier] else {
            notice = String(localized: "Bu iş artık çalışmıyor.")
            return
        }
        switch action {
        case .stop:
            // A container VM is stopped only from the app, after its own confirmation.
            guard finding.canStopFromNotification else { showInApp(); return }
            await stopWork(finding, origin: .notification)
        case .keepRunning: snooze(finding)
        case .exempt: exempt(finding)
        case .pauseOneHour: break
        }
    }

    /// Who asked for a stop. Only a stop confirmed in the app, after the warning that names the loss, may reach a
    /// container VM or work held in memory.
    private enum StopOrigin { case automatic, notification, app }

    private func stopWork(_ finding: ForgottenFinding, origin: StopOrigin) async {
        let automatic = origin == .automatic
        guard !busy.contains(finding.key), finding.stopAction != nil else { return }
        busy.insert(finding.key)
        schedule.cancel(finding.key)
        graceDeadlines = schedule.deadlines
        // Only the in-app alert that names the loss counts as a confirmation. A plain finding stopped from the app is
        // checked like an automatic stop, so a kernel or VM that started since the last pass is not ended unasked.
        let report = await stopper.stop(finding, confirmed: origin == .app && finding.needsExplicitConfirmation)
        busy.remove(finding.key)
        // A stop that signalled nothing (refused, or already gone) is no evidence that something restarts it.
        if automatic, report.members.contains(where: { $0.outcome == .stopped || $0.outcome == .stillRunning }) {
            detector.recordStop(of: finding, automatic: true, at: now())
        }
        appendHistory(finding, kind: automatic ? .stoppedAutomatically : .stopped, outcome: .init(report.summary))
        // Something still running stays listed, so it can be tried again or exempted.
        if report.summary == .stopped || report.summary == .alreadyGone { findings.removeAll { $0.key == finding.key } }
        notice = Self.message(for: report, title: finding.title)
        if automatic, report.summary == .stopped {
            // It replaces the grace notification and stays: the person it is for was away. Not tracked, so the group
            // ending (which the stop just did) does not take it back.
            notified[Self.identifier(for: finding.key)] = nil
            post(finding, kind: .stopped)
        } else {
            withdraw(finding.key)
        }
        Self.logger.info("Stop \(automatic ? "automatic" : "manual", privacy: .public): \(String(describing: report.summary), privacy: .public), \(report.members.count) members")
    }

    private func snooze(_ finding: ForgottenFinding) {
        detector.snooze(finding.key)
        schedule.cancel(finding.key)
        graceDeadlines = schedule.deadlines
        findings.removeAll { $0.key == finding.key }
        persistSnoozes()
        withdraw(finding.key)
    }

    private func exempt(_ finding: ForgottenFinding) {
        guard !settings.exemptions.contains(where: { $0.target == finding.exemptionTarget }) else { return }
        settings.exemptions.append(ForgottenExemption(target: finding.exemptionTarget, label: finding.title, addedAt: now()))
        schedule.cancel(finding.key)
        graceDeadlines = schedule.deadlines
        findings.removeAll { $0.key == finding.key }
        appendHistory(finding, kind: .exempted, outcome: .none)
        withdraw(finding.key)
    }

    private func appendHistory(_ finding: ForgottenFinding, kind: ForgottenHistoryEntry.Kind, outcome: ForgottenHistoryEntry.Outcome) {
        history.insert(ForgottenHistoryEntry(id: UUID(), date: now(), title: finding.title, category: finding.category,
                                             kind: kind, outcome: outcome), at: 0)
        if history.count > ForgottenHistoryEntry.limit { history.removeLast(history.count - ForgottenHistoryEntry.limit) }
        ForgottenHistoryEntry.save(history, to: defaults)
    }

    private func clearFindings() {
        findings = []
        for identifier in notified.keys { notifier.withdraw(identifier: identifier) }
        notified = [:]
        everNotified = []
        schedule = ForgottenGraceSchedule()
        graceDeadlines = [:]
    }

    // MARK: Notifications

    nonisolated static func identifier(for key: ForgottenGroupKey) -> String {
        "MacPocket.forgotten.\(key.root.pid).\(key.root.startSeconds).\(key.root.startMicroseconds)"
    }

    /// Posts and tracks it, so it is withdrawn when the work ends or is dealt with.
    private func notify(_ finding: ForgottenFinding, kind: ForgottenNotificationContent.Kind) {
        notified[Self.identifier(for: finding.key)] = finding
        post(finding, kind: kind)
    }

    private func post(_ finding: ForgottenFinding, kind: ForgottenNotificationContent.Kind) {
        let identifier = Self.identifier(for: finding.key)
        notifier.post(ForgottenNotificationContent(identifier: identifier, kind: kind,
                                                   title: ForgottenText.notificationTitle(finding, kind: kind,
                                                                                          graceSeconds: settings.autoGraceSeconds),
                                                   body: ForgottenText.notificationBody(finding, kind: kind),
                                                   canStop: finding.canStopFromNotification))
    }

    private func withdraw(_ key: ForgottenGroupKey) {
        let identifier = Self.identifier(for: key)
        guard notified.removeValue(forKey: identifier) != nil else { return }
        notifier.withdraw(identifier: identifier)
    }

    /// A notification goes when its group ends on its own; a finding that only dipped keeps it (and is not
    /// announced again when it comes back).
    private func withdrawEnded() {
        let tracked = detector.trackedKeys
        for (identifier, finding) in notified where !tracked.contains(finding.key) {
            notified[identifier] = nil
            notifier.withdraw(identifier: identifier)
        }
        everNotified.formIntersection(tracked)
    }

    // MARK: Persistence and cost

    private func persistSnoozes() {
        let keys = detector.snoozed
        guard !keys.isEmpty else { defaults.removeObject(forKey: Self.snoozeStorageKey); return }
        if let data = try? JSONEncoder().encode(Array(keys)) { defaults.set(data, forKey: Self.snoozeStorageKey) }
    }

    private static func loadSnoozes(from defaults: UserDefaults) -> Set<ForgottenGroupKey> {
        guard let data = defaults.data(forKey: snoozeStorageKey),
              let keys = try? JSONDecoder().decode([ForgottenGroupKey].self, from: data) else { return [] }
        return Set(keys)
    }

    private func record(cost seconds: Double, processes: Int) {
        let percent = seconds / interval * 100
        lastCostPercent = percent
        #if DEBUG
        if !costLogged {
            costLogged = true
            Self.logger.debug("Forgotten-process pass: \(seconds * 1_000, format: .fixed(precision: 1)) ms for \(processes) processes, \(percent, format: .fixed(precision: 3)) % of a core over \(self.interval, format: .fixed(precision: 0)) s")
        }
        #endif
    }

    private static func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }

    private static func message(for report: ForgottenStopReport, title: String) -> String {
        switch report.summary {
        case .stopped: String(localized: "\(title) durduruldu.")
        case .alreadyGone: String(localized: "\(title) zaten çalışmıyordu.")
        case .partial: String(localized: "\(title) kısmen durduruldu; bazı süreçler hâlâ çalışıyor ya da MacPocket’in durdurmasına izin verilmiyor.")
        case .failed where report.needsConfirmation:
            String(localized: "\(title) durdurulmadı: altında bir Jupyter çekirdeği, model ya da sanal makine çalışıyor. Liste güncellenince yeniden dene; MacPocket önce neyin kaybolacağını söyler.")
        case .failed:
            switch report.simulatorFailure {
            case .toolMissing?: String(localized: "\(title) kapatılamadı: Xcode komut satırı araçları bulunamadı.")
            case .timedOut?: String(localized: "\(title) kapatılamadı: simülatör zamanında yanıt vermedi.")
            case .failed?, nil: String(localized: "\(title) durdurulamadı.")
            }
        }
    }
}

/// A notification button.
package enum ForgottenNotificationAction: String, CaseIterable {
    case stop = "MacPocket.forgotten.stop"
    case keepRunning = "MacPocket.forgotten.keepRunning"
    case pauseOneHour = "MacPocket.forgotten.pause"
    case exempt = "MacPocket.forgotten.exempt"
}
