import Foundation

/// Waits for a blocking call that cannot be cancelled (a framework call with no timeout of its own) for at most a
/// given time. The call runs on a dispatch queue, so no Swift task thread is parked while it blocks.
public enum BoundedWait {
    /// The work's result, or nil when it has not returned within `limit`. Work that returns later still finishes
    /// on its queue; its result is dropped.
    public static func run<Value: Sendable>(limit: Duration, qos: DispatchQoS.QoSClass = .userInitiated,
                                            _ work: @escaping @Sendable () -> Value) async -> Value? {
        await withCheckedContinuation { (continuation: CheckedContinuation<Value?, Never>) in
            let once = ResumeOnce(continuation)
            DispatchQueue.global(qos: qos).async { once.resume(work()) }
            DispatchQueue.global(qos: qos).asyncAfter(deadline: .now() + limit.timeInterval) { once.resume(nil) }
        }
    }
}

private extension Duration {
    var timeInterval: TimeInterval {
        let (seconds, attoseconds) = components
        return TimeInterval(seconds) + TimeInterval(attoseconds) / 1e18
    }
}
