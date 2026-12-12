import Foundation
import UsageCore

/// Where a limit ends up at its reset if use keeps the average rate it has had since its window opened.
public enum AIUsagePace: Equatable, Sendable {
    /// The limit lasts until it resets; `projectedPercent` is the expected reading at that moment.
    case lasts(projectedPercent: Double)
    /// The limit is used up at `date`, before it resets.
    case runsOut(at: Date)

    /// Windows shorter than this fraction of their length have too little history to project.
    static let minimumElapsedFraction = 0.05
    /// A provider reports the reset time with a little jitter; a window this much longer than its nominal length
    /// is still the same window.
    static let windowTolerance: TimeInterval = 5 * 60

    /// Length of the window a limit counts in, known only for the provider-wide session and weekly limits.
    public static func windowLength(of limitID: String) -> TimeInterval? {
        if limitID == "session" { return 5 * 3_600 }
        if limitID == "weekly_all" || limitID.hasPrefix("weekly_scoped") { return 7 * 86_400 }
        return nil
    }

    /// Nil when the window is unknown, the reset time is missing or past, the limit is already used up, or the
    /// window opened too recently for its average to mean anything.
    public static func forecast(_ limit: UsageLimit, now: Date) -> Self? {
        guard let window = windowLength(of: limit.id), let reset = limit.resetsAt else { return nil }
        return forecast(percentUsed: limit.percentUsed, resetsAt: reset, window: window, now: now)
    }

    static func forecast(percentUsed: Double, resetsAt: Date, window: TimeInterval, now: Date) -> Self? {
        let remaining = resetsAt.timeIntervalSince(now)
        guard percentUsed.isFinite, percentUsed >= 0, percentUsed < 100, remaining > 0,
              remaining <= window + windowTolerance else { return nil }
        let elapsed = max(0, window - remaining)
        guard elapsed >= window * minimumElapsedFraction else { return nil }
        let rate = percentUsed / elapsed
        let projected = percentUsed + rate * remaining
        guard projected >= 100 else { return .lasts(projectedPercent: projected) }
        return .runsOut(at: now.addingTimeInterval((100 - percentUsed) / rate))
    }
}
