import Foundation
import Testing
@testable import MacPocketApp

struct StallLimitTests {
    @Test func theOperationsResultComesBack() async throws {
        let value = try await withStallLimit(.seconds(60), progress: { 0 }) { 42 }
        #expect(value == 42)
    }

    @Test func theOperationsErrorComesBack() async {
        await #expect(throws: CocoaError.self) {
            try await withStallLimit(.seconds(60), progress: { 0 }) { throw CocoaError(.fileWriteUnknown) }
        }
    }

    /// The operation ignores its cancellation, as a framework call that never answers does.
    @Test func anOperationThatNeverAnswersIsGivenUp() async {
        let answer = Answer()
        await #expect(throws: StalledError.self) {
            try await withStallLimit(.seconds(60), pause: { await Task.yield() }, progress: { 0 }) { await answer.wait() }
        }
        await answer.give()
    }

    @Test func slowWorkThatMovesOnIsNotCutShort() async throws {
        let answer = Answer(), checks = ProgressCount()
        // Every check sees more progress than the one before; the work ends only after a hundred of them.
        try await withStallLimit(.seconds(60), pause: {
            // Gives the thread back, as the real wait does: on a one-core machine the work runs on the same one.
            await Task.yield()
            if checks.count == 100 { await answer.give() }
        }, progress: {
            checks.add()
            return checks.count
        }, operation: { await answer.wait() })
        #expect(checks.count >= 100)
    }

    @Test func cancellingTheCallerCancelsTheOperation() async {
        let (started, start) = AsyncStream<Void>.makeStream()
        let caller = Task {
            try await withStallLimit(.seconds(60), progress: { 0 }) {
                start.finish()
                let (never, hold) = AsyncStream<Void>.makeStream()
                for await _ in never {}
                hold.finish()
                try Task.checkCancellation()
            }
        }
        for await _ in started {}
        caller.cancel()
        await #expect(throws: CancellationError.self) { try await caller.value }
    }

    /// An answer that comes only when the test gives it.
    private actor Answer {
        private var given = false
        private var waiting: [CheckedContinuation<Void, Never>] = []

        func wait() async {
            guard !given else { return }
            await withCheckedContinuation { waiting.append($0) }
        }

        func give() {
            given = true
            waiting.forEach { $0.resume() }
            waiting = []
        }
    }
}
