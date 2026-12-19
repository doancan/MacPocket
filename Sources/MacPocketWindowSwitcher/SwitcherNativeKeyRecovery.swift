import Foundation
import MacPocketCore

/// When the native ⌘Tab takeover may be taken back by itself after it was lost (the guardian restored macOS's
/// switcher because MacPocket's main thread stopped answering, during a debugger pause or a long stall). A loss is
/// retried at once, since the stall is over by the time it is noticed, but only a few times an hour: a takeover
/// that keeps getting lost stays with macOS until the person presses Yeniden Dene.
struct SwitcherNativeKeyRecovery: Equatable, Sendable {
    static let maximumRetries = 3
    static let window: TimeInterval = 60 * 60

    private var retries: [TimeInterval] = []

    init() {}

    /// Records a loss at `time` (a monotonic clock in seconds) and says whether to take ⌘Tab back now.
    mutating func retryAfterLoss(at time: TimeInterval) -> Bool {
        retries.removeAll { time - $0 >= Self.window || $0 > time }
        guard retries.count < Self.maximumRetries else { return false }
        retries.append(time)
        return true
    }

    /// The person retried or changed the shortcuts: losses before count no more.
    mutating func reset() { retries = [] }
}
