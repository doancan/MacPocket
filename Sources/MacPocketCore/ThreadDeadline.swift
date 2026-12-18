import Foundation
import Synchronization

/// Runs blocking work (a synchronous driver call without a timeout of its own) on a thread of its own and stops
/// waiting for it at a deadline. A thread that never returns is left behind, but its caller carries on.
public enum ThreadDeadline {
    /// The work's result, or nil when it did not finish within `seconds`.
    public static func run<T: Sendable>(seconds: TimeInterval, name: String,
                                        _ work: @escaping @Sendable () -> T) async -> T? {
        let delivery = Delivery<T>()
        return await withCheckedContinuation { continuation in
            delivery.set(continuation)
            let thread = Thread { delivery.finish(work()) }
            thread.name = name
            thread.qualityOfService = .utility
            thread.start()
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + seconds) { delivery.finish(nil) }
        }
    }

    /// Resumes the continuation once, with whichever comes first.
    private final class Delivery<T: Sendable>: Sendable {
        private let continuation = Mutex<CheckedContinuation<T?, Never>?>(nil)
        func set(_ value: CheckedContinuation<T?, Never>) { continuation.withLock { $0 = value } }
        func finish(_ value: T?) {
            continuation.withLock { $0.take() }?.resume(returning: value)
        }
    }
}
