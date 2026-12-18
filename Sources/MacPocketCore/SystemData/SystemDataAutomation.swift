import Foundation

/// Everything here is opt-in and off by default. Nothing in this file touches the disk or the network: it
/// only decides.
public struct SystemDataAutomationSettings: DefaultedSettings, Equatable, Sendable {
    public static let key = "MacPocket.systemData.automation"
    public static let allowedLowSpaceGigabytes = [5, 10, 20, 50]
    public static let allowedLowSpaceCleanGigabytes = [10, 20, 30, 50, 100]
    public static let defaultLowSpaceCleanGigabytes = 20

    /// A scan in the background once a day, feeding the history the other alerts rely on.
    public var dailyScan = false
    public var lowSpaceAlert = false
    public var lowSpaceGigabytes = 10
    public var growthAlert = false
    public var weeklySummary = false
    /// Once a week, removes Safe items that need no password.
    public var autoClean = false
    /// When free space falls below `lowSpaceCleanGigabytes`, removes the same Safe items at once and says how
    /// much more the rows to confirm by hand would free.
    public var lowSpaceClean = false
    public var lowSpaceCleanGigabytes = SystemDataAutomationSettings.defaultLowSpaceCleanGigabytes

    public init() {}

    public static func load(from defaults: UserDefaults) -> Self {
        stored(in: defaults, key: key)
    }
    public func save(to defaults: UserDefaults) { if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) } }

    /// Any alert or the clean needs fresh numbers, so they imply the daily scan.
    public var needsBackgroundScan: Bool { dailyScan || lowSpaceAlert || growthAlert || weeklySummary || autoClean || lowSpaceClean }
    public var lowSpaceBytes: Int64 {
        Int64(Self.allowedLowSpaceGigabytes.contains(lowSpaceGigabytes) ? lowSpaceGigabytes : 10) * 1_000_000_000
    }
    public var lowSpaceCleanBytes: Int64 {
        let gigabytes = Self.allowedLowSpaceCleanGigabytes.contains(lowSpaceCleanGigabytes) ? lowSpaceCleanGigabytes : Self.defaultLowSpaceCleanGigabytes
        return Int64(gigabytes) * 1_000_000_000
    }
}

/// The sentence an unattended clean ended with, and whether something in it needs a look (a failure, or nothing
/// cleaned because apps were open).
public struct SystemDataAutoCleanResult: Codable, Equatable, Sendable {
    public var text: String
    public var needsAttention: Bool

    public init(text: String, needsAttention: Bool) {
        self.text = text
        self.needsAttention = needsAttention
    }
}

public struct SystemDataAutomationState: DefaultedSettings, Equatable, Sendable {
    public static let key = "MacPocket.systemData.automationState"

    public var lastScan: Date?
    public var lastAutoClean: Date?
    public var lastWeeklySummary: Date?
    /// The low-space alert fires on the way down and stays quiet until free space has been back above the
    /// line.
    public var lowSpaceFired = false
    /// The low-space clean runs once on the way down, like the alert, and again only after free space was back
    /// above its line.
    public var lowSpaceCleanFired = false
    /// When a scan last started for low space. A scan that ends partial leaves the clean pending, and this keeps
    /// the retries an hour apart across launches.
    public var lastLowSpaceScan: Date?
    /// Set once the person was told that a scan which could not finish left the low-space clean undone; kept until
    /// free space is back above the line, so the hourly retries do not repeat it.
    public var lowSpaceIncompleteTold = false
    /// What the last weekly or low-space clean did. Its notification is not seen when notifications are off,
    /// so the Automation tab shows it too.
    public var lastAutoCleanResult: SystemDataAutoCleanResult?

    public init() {}

    public static func load(from defaults: UserDefaults) -> Self {
        stored(in: defaults, key: key)
    }
    public func save(to defaults: UserDefaults) { if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) } }
}

public enum SystemDataAutomationAction: Equatable, Sendable {
    case lowSpace(freeBytes: Int64, safeBytes: Int64)
    case growth(SystemDataGrowthAlert)
    case weeklySummary(changeBytes: Int64, topGroup: SystemDataGroup?)
    case autoClean
    /// Free space fell below the line: run the Safe clean now. `reviewBytes` is what the rows to confirm by hand
    /// would free on top.
    case lowSpaceClean(freeBytes: Int64, reviewBytes: Int64)
}

public enum SystemDataAutomationPolicy {
    public static let scanInterval: TimeInterval = 86_400
    public static let weeklyThresholdBytes: Int64 = 2_000_000_000

    /// True when free space is below the low-space clean line and the clean has not run on this way down. Read
    /// with a cheap capacity check between daily scans.
    public static func isLowSpaceCleanDue(_ settings: SystemDataAutomationSettings, state: SystemDataAutomationState, freeBytes: Int64?) -> Bool {
        guard settings.lowSpaceClean, !state.lowSpaceCleanFired, let freeBytes, freeBytes > 0 else { return false }
        return freeBytes < settings.lowSpaceCleanBytes
    }

    /// True once per low-space episode when a scan ended incomplete while the clean was waiting on it, and marks
    /// that in `state`. The clean itself stays pending and is retried.
    public static func shouldTellIncompleteLowSpaceScan(_ settings: SystemDataAutomationSettings, state: inout SystemDataAutomationState,
                                                        freeBytes: Int64?) -> Bool {
        guard isLowSpaceCleanDue(settings, state: state, freeBytes: freeBytes), !state.lowSpaceIncompleteTold else { return false }
        state.lowSpaceIncompleteTold = true
        return true
    }

    /// Free space is back above the clean line: the next fall below it may clean and speak again.
    public static func resetLowSpaceCleanIfRecovered(_ settings: SystemDataAutomationSettings, state: inout SystemDataAutomationState,
                                                     freeBytes: Int64?) {
        guard let freeBytes, freeBytes >= settings.lowSpaceCleanBytes else { return }
        state.lowSpaceCleanFired = false
        state.lowSpaceIncompleteTold = false
    }

    public static func isScanDue(_ settings: SystemDataAutomationSettings, state: SystemDataAutomationState, now: Date) -> Bool {
        guard settings.needsBackgroundScan else { return false }
        guard let last = state.lastScan else { return true }
        return now.timeIntervalSince(last) >= scanInterval
    }

    /// Decides what a finished scan should lead to and updates `state`. `watching` is true when the user
    /// started the scan from the open window: the clean never runs under someone's eyes, and alerts only for
    /// background scans.
    public static func decide(settings: SystemDataAutomationSettings, state: inout SystemDataAutomationState,
                              report: SystemDataReport, history: SystemDataHistory, watching: Bool, now: Date) -> [SystemDataAutomationAction] {
        state.lastScan = now
        var actions: [SystemDataAutomationAction] = []

        let free = report.freeBytes
        if report.totalBytes > 0 {
            if free >= settings.lowSpaceBytes {
                state.lowSpaceFired = false
            } else if settings.lowSpaceAlert, !state.lowSpaceFired, !watching {
                state.lowSpaceFired = true
                actions.append(.lowSpace(freeBytes: free, safeBytes: report.safeBytes))
            }
        }

        if settings.growthAlert, !watching {
            actions += history.growthAlerts().map(SystemDataAutomationAction.growth)
        }

        if settings.weeklySummary, !watching, isWeeklyDue(state.lastWeeklySummary, now: now) {
            state.lastWeeklySummary = now
            if let change = history.totalChange(currentBytes: report.systemDataBytes, overDays: 7, now: now), change > weeklyThresholdBytes {
                actions.append(.weeklySummary(changeBytes: change, topGroup: history.growthAlerts().first?.group ?? topGrowingGroup(report: report, history: history)))
            }
        }

        var lowSpaceClean = false
        if report.totalBytes > 0 {
            if free >= settings.lowSpaceCleanBytes {
                resetLowSpaceCleanIfRecovered(settings, state: &state, freeBytes: free)
            } else if settings.lowSpaceClean, !state.lowSpaceCleanFired, !watching {
                state.lowSpaceCleanFired = true
                lowSpaceClean = true
                actions.append(.lowSpaceClean(freeBytes: free, reviewBytes: report.reviewBytes))
            }
        }

        // The low-space clean is the same clean; it does not run twice in one go.
        if settings.autoClean, !watching, !lowSpaceClean, SystemDataAutoClean.isDue(lastRun: state.lastAutoClean, now: now) {
            actions.append(.autoClean)
        }
        return actions
    }

    private static func isWeeklyDue(_ last: Date?, now: Date) -> Bool {
        guard let last else { return true }
        return now.timeIntervalSince(last) >= 7 * 86_400
    }

    private static func topGrowingGroup(report: SystemDataReport, history: SystemDataHistory) -> SystemDataGroup? {
        guard let earlier = history.scans.last(where: { $0.date <= report.scannedAt.addingTimeInterval(-7 * 86_400) }) else { return nil }
        var now: [String: Int64] = [:]
        for item in report.items { now[item.group.rawValue, default: 0] += item.sizeBytes }
        return now.max { ($0.value - (earlier.groupBytes[$0.key] ?? 0)) < ($1.value - (earlier.groupBytes[$1.key] ?? 0)) }
            .flatMap { SystemDataGroup(rawValue: $0.key) }
    }
}
