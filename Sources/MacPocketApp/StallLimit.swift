import Foundation
import Synchronization

/// Work given up on because it made no progress for a whole limit.
struct StalledError: Error, LocalizedError {
    var errorDescription: String? { String(localized: "İşlem ilerlemediği için bırakıldı.") }
}

/// Runs `operation` for as long as `progress` keeps changing. When it is the same after a whole `limit`, throws
/// `StalledError` straight away and cancels the operation, without waiting for it: a framework call that never
/// answers can't hold up the caller. Slow work that moves on is never cut short.
///
/// What a given-up operation does afterwards goes unseen, so it must clean up after itself and leave anything the
/// caller keeps alone. `pause` waits one limit; tests pass their own. Time the Mac sleeps doesn't count.
func withStallLimit<Value: Sendable>(_ limit: Duration, pause: (@Sendable () async throws -> Void)? = nil,
                                     progress: @escaping @Sendable () -> Int,
                                     operation: @escaping @Sendable () async throws -> Value) async throws -> Value {
    let pause = pause ?? { try await Task.sleep(for: limit, clock: .suspending) }
    let first = FirstResult<Value>()
    let work = Task.detached(priority: .userInitiated) {
        do { first.settle(.success(try await operation())) } catch { first.settle(.failure(error)) }
    }
    let watch = Task.detached(priority: .userInitiated) {
        var seen = progress()
        while true {
            do { try await pause() } catch { return }
            guard !Task.isCancelled else { return }
            let now = progress()
            guard now != seen else {
                first.settle(.failure(StalledError()))
                work.cancel()
                return
            }
            seen = now
        }
    }
    defer { watch.cancel() }
    return try await withTaskCancellationHandler { try await first.value() } onCancel: { work.cancel() }
}

/// The result that came first; later ones are ignored.
private final class FirstResult<Value: Sendable>: Sendable {
    private struct State {
        var result: Result<Value, any Error>?
        var waiting: CheckedContinuation<Value, any Error>?
    }

    private let state = Mutex(State())

    func settle(_ result: Result<Value, any Error>) {
        let waiting = state.withLock { state -> CheckedContinuation<Value, any Error>? in
            guard state.result == nil else { return nil }
            state.result = result
            defer { state.waiting = nil }
            return state.waiting
        }
        waiting?.resume(with: result)
    }

    func value() async throws -> Value {
        try await withCheckedThrowingContinuation { continuation in
            let result = state.withLock { state -> Result<Value, any Error>? in
                if state.result == nil { state.waiting = continuation }
                return state.result
            }
            if let result { continuation.resume(with: result) }
        }
    }
}

/// Counts the steps of an operation, as its sign of progress.
final class ProgressCount: Sendable {
    private let steps = Mutex(0)
    var count: Int { steps.withLock { $0 } }
    func add() { steps.withLock { $0 += 1 } }
}

extension FileManager {
    /// The file's size so far, as a sign that it is still being written; 0 when there is none.
    func writtenSize(of url: URL) -> Int {
        (try? attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
    }
}
