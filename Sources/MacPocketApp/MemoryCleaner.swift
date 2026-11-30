import Foundation
import MacPocketCore
import Observation

/// What one cleaning changed, measured from the two readings around it: the cached files macOS gave back, and the
/// free memory that appeared. Nothing is claimed that the readings do not show.
struct MemoryCleaningReport: Equatable {
    var cachedFreedBytes: UInt64
    var freeGainedBytes: UInt64

    /// nil when either reading is missing, so a result is never invented.
    static func make(cachedBefore: UInt64?, cachedAfter: UInt64?, freeBefore: UInt64, freeAfter: UInt64) -> MemoryCleaningReport? {
        guard let cachedBefore, let cachedAfter else { return nil }
        return MemoryCleaningReport(cachedFreedBytes: cachedBefore > cachedAfter ? cachedBefore - cachedAfter : 0,
                                    freeGainedBytes: freeAfter > freeBefore ? freeAfter - freeBefore : 0)
    }
}

/// What the person is told about memory before cleaning: the kernel's pressure decides the advice, because macOS
/// manages memory itself and clearing the cache only helps in a few cases.
enum MemoryCleaningAdvice: Equatable {
    /// Pressure is normal: nothing needs cleaning.
    case notNeeded
    /// Pressure is raised: cached files are not what is short, applications are.
    case closeApplications
    /// No pressure reading.
    case unknown

    init(pressureLevel: Int?) {
        guard let pressureLevel else { self = .unknown; return }
        self = pressureLevel <= 1 ? .notNeeded : .closeApplications
    }
}

/// Clears the disk cache with the existing Bakım task (`purge`, one administrator prompt) and reports what changed.
/// The work is injected, so the states can be tested without a password prompt or a real Mac.
@MainActor @Observable
final class MemoryCleaner {
    enum State: Equatable {
        case idle
        case running
        case finished(MemoryCleaningReport?)
        /// Not run, with the reason (the person declined the password, or the task was stopped).
        case notRun(String)
        case failed(String)
    }

    private(set) var state = State.idle
    var isRunning: Bool { state == .running }

    /// A reading of the cached and free memory, with the time the monitor took it.
    struct Sample: Equatable {
        var cached: UInt64?
        var free: UInt64
        var takenAt: Date
    }

    typealias Reading = @MainActor () async -> Sample?
    typealias RunTask = @Sendable ([MaintenanceTask]) async -> [MaintenanceResult]

    private let runTask: RunTask
    private let tasks: () -> [MaintenanceTask]
    private let settle: Duration
    private static let readingAttempts = 3

    /// - Parameter settle: how long to wait after the purge before the second reading; the kernel needs a moment to
    ///   account the pages it gave back.
    init(runTask: @escaping RunTask = { await MaintenanceRunner.run($0) },
         tasks: @escaping () -> [MaintenanceTask] = { MaintenanceCatalog.tasks() },
         settle: Duration = .seconds(1.5)) {
        self.runTask = runTask
        self.tasks = tasks
        self.settle = settle
    }

    /// - Parameter read: takes a fresh reading of the cached and free memory (it refreshes the monitor first).
    func clean(read: Reading) async {
        guard !isRunning else { return }
        guard let task = tasks().first(where: { $0.id == .purgeMemory }) else { state = .failed(String(localized: "Bu Mac’te purge aracı yok.")); return }
        guard task.support == .ready else {
            if case let .unavailable(reason) = task.support { state = .failed(reason) }
            return
        }
        state = .running
        let before = await read()
        let results = await runTask([task])
        switch results.first?.outcome {
        case .ran?:
            let purgedAt = Date()
            try? await Task.sleep(for: settle)
            // A refresh that was already under way returns the monitor's older snapshot: take readings until one was
            // taken after the purge, and claim nothing if none is.
            var after: Sample?
            for attempt in 0..<Self.readingAttempts {
                if let reading = await read(), reading.takenAt >= purgedAt { after = reading; break }
                if attempt < Self.readingAttempts - 1 { try? await Task.sleep(for: settle) }
            }
            if let before, let after {
                state = .finished(MemoryCleaningReport.make(cachedBefore: before.cached, cachedAfter: after.cached,
                                                            freeBefore: before.free, freeAfter: after.free))
            } else {
                state = .finished(nil)
            }
        case let .skipped(reason)?: state = .notRun(reason)
        case let .failed(message)?: state = .failed(message)
        case nil: state = .failed(String(localized: "Sonuç alınamadı."))
        }
    }

    func dismiss() { if !isRunning { state = .idle } }
}
