import Foundation

extension Date {
    /// Whether this moment, recorded in the past, is well ahead of `now`: the Mac's clock was set back since, so it says
    /// nothing about how long ago it was. The app's own checks use `hasPassed` in MacPocketCore, which this package does
    /// not depend on. A few minutes are allowed, as an answer arrives a little after the `now`
    /// its refresh started with.
    public func predatesClockChange(now: Date) -> Bool { timeIntervalSince(now) > 5 * 60 }
}
