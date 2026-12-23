import Foundation

/// When to measure who keeps the CPU busy while no list of CPU users does it anyway. A measurement is two samples, one
/// refresh apart; accounting for the CPU runs `ps`, so there is none while the CPU is calm and at most one a minute
/// while it stays busy.
struct CPUCauseSampling {
    static let interval: TimeInterval = 60
    /// A name is kept until the next measurement, but not across a pause or the Mac's sleep.
    private static let maximumAge: TimeInterval = 90

    /// A refresh this soon after the first sample (a popover opened, a process was ended) can be too close to measure
    /// anything; the pair then stays open for the next one. After it, a pair ends even without a result.
    private static let shortestPair: TimeInterval = 1

    private var startedAt: Date?
    private var hasBaseline = false

    /// - Parameter alertWaiting: an alert is about to be sent; it is sent once an hour at most and does not wait its turn.
    func wantsSample(busy: Bool, alertWaiting: Bool, at now: Date) -> Bool {
        hasBaseline || alertWaiting || (busy && age(at: now) >= Self.interval)
    }

    /// Returns whether this sample ends the pair.
    /// - Parameter measured: whether it had a sample before it to measure from.
    mutating func sampled(at now: Date, measured: Bool) -> Bool {
        guard hasBaseline else {
            hasBaseline = true
            startedAt = now
            return false
        }
        guard measured || age(at: now) >= Self.shortestPair else { return false }
        hasBaseline = false
        return true
    }

    /// A visible list measured it.
    mutating func measured(at now: Date) {
        hasBaseline = false
        startedAt = now
    }

    mutating func abandon() { hasBaseline = false }

    func isOutdated(at now: Date) -> Bool { age(at: now) > Self.maximumAge }

    /// abs: after the clock is set back, measuring must not stop until it catches up.
    private func age(at now: Date) -> TimeInterval { startedAt.map { abs(now.timeIntervalSince($0)) } ?? .infinity }
}
