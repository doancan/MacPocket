import Foundation

/// Runs synchronous work that waits (for a tool to exit, a pipe to close) on a dispatch thread.
/// Swift tasks share a small pool of threads, one per core; a task parked in such a wait holds one of them for the
/// whole wait, seconds to minutes, and with a few of those waits nothing else in the app can run.
enum BlockingWork {
    /// Runs `work` on `queue` and resumes the caller when it finishes. For a device that must be touched one
    /// transaction at a time: the serial queue is the lock, and no Swift task thread waits on it.
    /// The work is in the queue before the caller is suspended, so what the caller's actor queues next comes after it.
    @discardableResult
    nonisolated(nonsending) static func run<T: Sendable>(on queue: DispatchQueue, _ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: work()) }
        }
    }

    /// The queue is concurrent, so a long wait (a brew upgrade) never delays a short one (a pmset read).
    static func run<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async { continuation.resume(with: Result(catching: work)) }
        }
    }
}
