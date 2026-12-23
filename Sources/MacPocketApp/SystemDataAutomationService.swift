import AppKit
import MacPocketCore
import OSLog
import UserNotifications

/// Runs the opt-in background work of Sistem Verisi: the daily scan, its alerts and the weekly clean of Safe
/// items. `tick()` is cheap and is called from the existing monitoring loop; a scan starts only when one is
/// due.
@MainActor
final class SystemDataAutomationService {
    static let shared = SystemDataAutomationService()

    /// How often `tick()` re-reads the settings; the scan itself is due at most once a day.
    private static let checkInterval: TimeInterval = 600

    private let defaults: UserDefaults
    private let store: SystemDataHistoryStore
    private static let logger = Logger(subsystem: "com.doancan.MacPocket", category: "SystemDataAutomation")
    private var running = false
    private var lastCheck = Date.distantPast
    private static let lowSpaceRetryInterval: TimeInterval = 3_600

    init(defaults: UserDefaults = .standard, store: SystemDataHistoryStore = SystemDataHistoryStore()) {
        self.defaults = defaults
        self.store = store
    }

    func tick(now: Date = Date()) {
        guard !running, now.timeIntervalSince(lastCheck) >= Self.checkInterval else { return }
        lastCheck = now
        let settings = SystemDataAutomationSettings.load(from: defaults)
        var state = SystemDataAutomationState.load(from: defaults)
        let free = settings.lowSpaceClean ? (try? VolumeCapacity.readAvailableBytes()) : nil
        // Back above the line: the next fall below it may clean again.
        let before = state
        SystemDataAutomationPolicy.resetLowSpaceCleanIfRecovered(settings, state: &state, freeBytes: free)
        if state != before { state.save(to: defaults) }
        let lowSpace = SystemDataAutomationPolicy.isLowSpaceCleanDue(settings, state: state, freeBytes: free)
            && now.timeIntervalSince(state.lastLowSpaceScan ?? .distantPast) >= Self.lowSpaceRetryInterval
        guard SystemDataAutomationPolicy.isScanDue(settings, state: state, now: now) || lowSpace else { return }
        if lowSpace {
            state.lastLowSpaceScan = now
            state.save(to: defaults)
        }
        running = true
        Task { [weak self] in
            await self?.runScan(settings: settings)
            self?.running = false
        }
    }

    private func runScan(settings: SystemDataAutomationSettings) async {
        let scanner = SystemDataScanner(environment: SystemDataViewModel.liveEnvironment)
        var finished: SystemDataReport?
        for await event in scanner.scan(hidden: SystemDataViewModel.storedHiddenIDs(in: defaults), keptPaths: SystemDataViewModel.keptPaths(in: defaults)) { if case .finished(let report) = event { finished = report } }
        guard let finished, finished.complete else {
            await tellIncompleteLowSpaceScan(settings: settings)
            return
        }
        let (report, settings) = Self.wanted(finished, in: defaults)
        SystemDataSummary(report: report).publish(to: defaults, file: SystemDataSummary.fileURL)

        var history = await store.load()
        if let updated = await updateHistory("the scan history", { $0.record(report) }) { history = updated }

        var state = SystemDataAutomationState.load(from: defaults)
        let actions = SystemDataAutomationPolicy.decide(settings: settings, state: &state, report: report, history: history,
                                                        watching: false, now: Date())
        for action in actions { await perform(action, report: report, state: &state) }
        state.save(to: defaults)
    }

    /// The report and settings as the person wants them now. The scan took minutes: a row hidden or cleaning switched
    /// off meanwhile must not be cleaned by what was read before it.
    static func wanted(_ report: SystemDataReport, in defaults: UserDefaults) -> (report: SystemDataReport, settings: SystemDataAutomationSettings) {
        (report.leavingOut(hidden: SystemDataViewModel.storedHiddenIDs(in: defaults), keptPaths: SystemDataViewModel.keptPaths(in: defaults)),
         SystemDataAutomationSettings.load(from: defaults))
    }

    /// A low-space clean waits for a complete scan. When the scan could not finish, say so once per episode and
    /// put it in the history, so the clean not running is never silent.
    private func tellIncompleteLowSpaceScan(settings: SystemDataAutomationSettings) async {
        var state = SystemDataAutomationState.load(from: defaults)
        let free = try? VolumeCapacity.readAvailableBytes()
        guard SystemDataAutomationPolicy.shouldTellIncompleteLowSpaceScan(settings, state: &state, freeBytes: free) else { return }
        state.save(to: defaults)
        let message = SystemDataLowSpaceNotice.incompleteLowSpaceScan
        let record = SystemDataDeletionRecord(date: Date(), itemID: SystemDataLowSpaceNotice.incompleteScanRecordID,
                                              title: String(localized: "Otomatik temizlik"), bytes: 0, paths: [],
                                              status: .skipped, reason: message)
        await updateHistory("the removal history") { $0.recordDeletion(record) }
        await notify(id: "lowSpaceCleanIncomplete", title: String(localized: "Boş alan azaldı"), body: message)
    }

    private func perform(_ action: SystemDataAutomationAction, report: SystemDataReport,
                         state: inout SystemDataAutomationState) async {
        func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
        switch action {
        case .lowSpace(let free, let safe):
            await notify(id: "lowSpace", title: String(localized: "Disk alanı azaldı"),
                         body: String(localized: "Başlangıç diskinde yalnız \(size(free)) boş alan kaldı. Sistem Verisi’nde şu an \(size(safe)) güvenle boşaltılabilir."))
        case .growth(let alert):
            await notify(id: "growth." + alert.group.rawValue, title: String(localized: "Sistem Verisi olağandışı büyüdü"),
                         body: String(localized: "“\(alert.group.localizedTitle)” olağan \(size(alert.medianBytes)) boyutundan \(size(alert.currentBytes)) boyutuna çıktı."),
                         tab: .history)
            await updateHistory("the growth alert") { $0.markAlerted(alert) }
        case .weeklySummary(let change, let group):
            let detail = group.map { String(localized: "En çok büyüyen: \($0.localizedTitle).") } ?? ""
            await notify(id: "weekly", title: String(localized: "Haftalık Sistem Verisi özeti"),
                         body: String(localized: "Sistem Verisi bu hafta \(size(change)) büyüdü. \(detail)"), tab: .history)
        case .autoClean:
            let result = await autoClean(report: report, state: &state)
            var body = [SystemDataAutoCleanMessage.weekly(result.tally, size: size)].compactMap { $0 }
            if let restart = result.restart { body.append(restart) }
            state.lastAutoCleanResult = Self.weeklyResult(message: body, failures: result.problems, openAppRows: result.openAppRows,
                                                          removedAny: !result.tally.isEmpty)
            if let problems = result.problems { body.append(problems) }
            guard !body.isEmpty else { return }
            await notify(id: "autoClean", title: String(localized: "Otomatik temizlik tamamlandı"), body: body.joined(separator: " "))
        case .lowSpaceClean(let free, let review):
            let result = await autoClean(report: report, state: &state)
            let more = review > 0 ? " " + String(localized: "Onaylarsan \(size(review)) daha boşalabilir.") : ""
            // Space is short now, so Safe rows that were skipped (changed since the scan, an app open) are told
            // too, rather than reading as "nothing to remove".
            let body = SystemDataAutoCleanMessage.lowSpace(result.tally, freeBytes: free, anyNotRemoved: !result.notRemoved.isEmpty, size: size) + more
            let tail = [result.restart, SystemDataViewModel.problemSummary(result.notRemoved)].compactMap { $0.map { " " + $0 } }.joined()
            state.lastAutoCleanResult = SystemDataAutoCleanResult(text: body + tail, needsAttention: !result.notRemoved.isEmpty)
            await notify(id: "lowSpaceClean", title: String(localized: "Boş alan azaldı"), body: body + tail)
        }
    }

    /// Safe items that need no password, and only while their owning apps are closed. Every attempt goes into
    /// the history; returns what went (split by whether the space came back), a Docker restart hint when one applies, a line about
    /// any that failed, and every row that was skipped or failed.
    private func autoClean(report: SystemDataReport, state: inout SystemDataAutomationState) async
        -> (tally: SystemDataAutoCleanTally, restart: String?, problems: String?, notRemoved: [SystemDataRemovalOutcome], openAppRows: [String]) {
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let items = SystemDataAutoClean.eligible(report.items, runningBundleIDs: running)
        let openAppRows = report.items.filter { item in
            guard SystemDataAutoClean.isSafeCandidate(item),
                  case .appOpen? = SystemDataAutoClean.block(for: item, runningBundleIDs: running) else { return false }
            return true
        }.map(\.title)
        state.lastAutoClean = Date()
        guard !items.isEmpty else { return (SystemDataAutoCleanTally(), nil, nil, [], openAppRows) }
        let mode = RemovalModePreference.load()
        let outcomes = await SystemDataAutoClean.removeUnattended(items, remover: SystemDataViewModel.liveRemover, mode: mode)
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let now = Date()
        let records = outcomes.compactMap { outcome in byID[outcome.itemID].map { SystemDataDeletionRecord(outcome: outcome, item: $0, date: now, mode: mode) } }
        await updateHistory("the removal history") { history in records.forEach { history.recordDeletion($0) } }
        let done = outcomes.filter(\.succeeded)
        let restart = done.isEmpty ? nil
            : SystemDataDockerRestartHint.suggestion(removed: done.compactMap { byID[$0.itemID] }, available: report.items)
        // Failures are told; a skipped row (an app open, nothing left to remove) waits for the next run and is in
        // the history.
        return (SystemDataAutoCleanTally(removed: done, items: byID, mode: mode), restart,
                SystemDataViewModel.problemSummary(outcomes.filter { $0.status == .failed }), outcomes.filter { !$0.succeeded }, openAppRows)
    }

    /// Writes to the history only while "remember what changed" is on, read at the moment of the write: a scan or a
    /// clean runs for a long time, and switching the setting off meanwhile must not bring erased history back.
    /// Returns the history after the change, or nil when nothing was written.
    @discardableResult
    func updateHistory(_ what: String, _ change: @Sendable (inout SystemDataHistory) -> Void) async -> SystemDataHistory? {
        guard defaults.object(forKey: SystemDataViewModel.rememberChangesKey) as? Bool ?? true else { return nil }
        do { return try await store.update(change) } catch {
            Self.logger.error("Could not save \(what, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// What the Automation tab says about a weekly clean: what went, what failed, and which rows waited for an
    /// app to close. Nothing removed because apps were open needs a look as much as a failure does.
    static func weeklyResult(message: [String], failures: String?, openAppRows: [String], removedAny: Bool) -> SystemDataAutoCleanResult {
        var parts = message
        if !removedAny, failures == nil, !openAppRows.isEmpty { parts.append(String(localized: "Hiçbir öğe temizlenmedi.")) }
        if let failures { parts.append(failures) }
        if !openAppRows.isEmpty {
            let names = openAppRows.prefix(3).joined(separator: ", ")
            let more = openAppRows.count > 3 ? " " + String(localized: "ve \(openAppRows.count - 3) öğe daha") : ""
            parts.append(String(localized: "Uygulaması açık olduğu için atlandı: \(names)\(more)."))
        }
        guard !parts.isEmpty else { return SystemDataAutoCleanResult(text: String(localized: "Kaldırılacak güvenli öğe yoktu."), needsAttention: false) }
        return SystemDataAutoCleanResult(text: parts.joined(separator: " "),
                                         needsAttention: failures != nil || (!removedAny && !openAppRows.isEmpty))
    }

    private func notify(id: String, title: String, body: String, tab: SystemDataViewModel.Tab = .items) async {
        guard PocketAlertNotifier.isAvailable else { return }
        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        guard status == .authorized || status == .provisional else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = ["tab": tab.rawValue]
        do {
            try await center.add(UNNotificationRequest(identifier: SystemDataRouting.notificationPrefix + id, content: content, trigger: nil))
        } catch {
            Self.logger.error("Could not show the notification: \(error.localizedDescription, privacy: .public)")
        }
    }
}
