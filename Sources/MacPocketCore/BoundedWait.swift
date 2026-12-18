import Foundation

/// Waits for a blocking call that cannot be cancelled (a framework call with no timeout of its own) for at most a
/// given time. The call runs on a dispatch queue, so no Swift task thread is parked while it blocks.
public enum BoundedWait {
    /// The work's result, or nil when it has not returned within `limit`. Work that returns later still finishes
    /// on its queue; its result is dropped.
    public static func run<Value: Sendable>(limit: Duration, qos: DispatchQoS.QoSClass = .userInitiated,
                                            _ work: @escaping @Sendable () -> Value) async -> Value? {
        let slot = ContinuationSlot<Value?>()
        return await withCheckedContinuation { continuation in
            slot.store(continuation)
            DispatchQueue.global(qos: qos).async { slot.resume(returning: work()) }
            DispatchQueue.global(qos: qos).asyncAfter(deadline: .now() + limit.timeInterval) { slot.resume(returning: nil) }
        }
    }
}

/// Resumes its continuation once; later answers are ignored.
private final class ContinuationSlot<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Never>?

    func store(_ continuation: CheckedContinuation<Value, Never>) {
        lock.withLock { self.continuation = continuation }
    }

    func resume(returning value: Value) {
        let pending = lock.withLock { () -> CheckedContinuation<Value, Never>? in
            defer { continuation = nil }
            return continuation
        }
        pending?.resume(returning: value)
    }
}

private extension Duration {
    var timeInterval: TimeInterval {
        let (seconds, attoseconds) = components
        return TimeInterval(seconds) + TimeInterval(attoseconds) / 1e18
    }
}
