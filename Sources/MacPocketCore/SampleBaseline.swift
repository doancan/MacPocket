import Foundation

/// How far apart two readings of a cumulative counter must be for the change between them to mean something.
enum SampleInterval {
    /// Reads closer than this (a wake or a manual refresh landing right after a tick) are one moment: a few
    /// milliseconds of counters turn into wild rates. Well below the shortest refresh interval of 1 second.
    static let minimum: TimeInterval = 0.5
    /// Over a longer gap (sleep, paused monitoring) a byte rate is an average over time the Mac was mostly
    /// not running, so none is reported. Well above the longest refresh interval of 10 seconds.
    static let maximumForRate: TimeInterval = 60
}

/// The reading the next rate is measured from. A read sooner than `SampleInterval.minimum` after it leaves
/// it in place, so the following tick still measures a whole interval.
struct SampleBaseline<Reading> {
    enum Step {
        /// No earlier reading: this one becomes the baseline.
        case first
        /// Too close to the baseline, which is kept; the caller repeats its last result.
        case tooSoon
        /// This reading replaced `previous`, read `interval` seconds earlier (negative after the clock was set back).
        case measured(previous: Reading, interval: TimeInterval)
    }

    private var reading: Reading?
    private var readAt: Date?

    mutating func advance(to current: Reading, at now: Date) -> Step {
        guard let reading, let readAt else {
            (self.reading, self.readAt) = (current, now)
            return .first
        }
        let interval = now.timeIntervalSince(readAt)
        // A clock set back gives a negative interval: start over from this reading rather than wait for it.
        if interval >= 0 && interval < SampleInterval.minimum { return .tooSoon }
        (self.reading, self.readAt) = (current, now)
        return .measured(previous: reading, interval: interval)
    }
}
