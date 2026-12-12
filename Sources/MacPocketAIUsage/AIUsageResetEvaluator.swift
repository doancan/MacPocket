import Foundation
import UsageCore

/// Finds the limits that reached the critical level and have since reset, so the user learns the quota is usable
/// again. It builds on the critical alert's own record: the flag names the window it fired in, and once that window
/// is over and the reading is below critical, the limit has reset. The flag is cleared, so each reset is told once.
public enum AIUsageResetEvaluator {
    public static func evaluate(_ snapshot: UsageSnapshot, state: inout NotificationState, critical: Double,
                                now: Date) -> [UsageLimit] {
        snapshot.limits.filter { limit in
            let key = ThresholdEvaluator.key(snapshot.provider, limitID: limit.id, level: .critical)
            // A window of 0 is a limit without a reset time; nothing tells when it reset.
            guard let window = state.fired[key], window > 0, now.timeIntervalSince1970 >= window,
                  limit.percentUsed < critical else { return false }
            state.fired[key] = nil
            state.firedThresholds[key] = nil
            return true
        }
    }
}
