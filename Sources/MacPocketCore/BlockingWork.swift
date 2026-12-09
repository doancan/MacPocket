import Foundation

/// Runs synchronous work that waits (for a tool to exit, a pipe to close) on a dispatch thread.
/// Swift tasks share a small pool of threads, one per core; a task parked in such a wait holds one of them for the
/// whole wait, seconds to minutes, and with a few of those waits nothing else in the app can run.
enum BlockingWork {
    /// The queue is concurrent, so a long wait (a brew upgrade) never delays a short one (a pmset read).
    static func run<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async { continuation.resume(with: Result(catching: work)) }
        }
    }
}
