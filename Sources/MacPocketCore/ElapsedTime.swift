import Foundation

extension Date {
    /// Whether `interval` has passed since this moment. One that lies ahead of `now` was recorded before the Mac's clock
    /// was set back: how long ago it was is unknown, so it holds nothing back.
    public func hasPassed(_ interval: TimeInterval, now: Date) -> Bool {
        let elapsed = now.timeIntervalSince(self)
        return elapsed < 0 || elapsed >= interval
    }
}
