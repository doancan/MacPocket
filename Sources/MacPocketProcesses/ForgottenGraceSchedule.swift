import Foundation

/// An automatic stop waits for its grace period after the "will be stopped" notification; "Keep running" (a
/// snooze) or anything that makes the finding ineligible on the way cancels it.
struct ForgottenGraceSchedule: Sendable {
    private(set) var deadlines: [ForgottenGroupKey: Date] = [:]

    init() {}

    /// Feeds the findings that may be stopped automatically right now.
    /// - Returns: the ones whose grace period starts now (notify them), and the ones whose grace period is over
    ///   (stop them). A finding missing from `eligible` loses its deadline: it ended, was snoozed or exempted, became
    ///   supervised, or its category is no longer automatic.
    mutating func update(eligible: [ForgottenFinding], grace: TimeInterval,
                         now: Date) -> (started: [ForgottenFinding], due: [ForgottenFinding]) {
        let keys = Set(eligible.map(\.key))
        deadlines = deadlines.filter { keys.contains($0.key) }
        var started: [ForgottenFinding] = []
        var due: [ForgottenFinding] = []
        for finding in eligible {
            guard let deadline = deadlines[finding.key] else {
                deadlines[finding.key] = now + grace
                started.append(finding)
                continue
            }
            if deadline <= now {
                deadlines[finding.key] = nil
                due.append(finding)
            }
        }
        return (started, due)
    }

    mutating func cancel(_ key: ForgottenGroupKey) { deadlines[key] = nil }

    /// The earliest deadline, so the caller can wake up for it instead of waiting for the next snapshot.
    var nextDeadline: Date? { deadlines.values.min() }
}
