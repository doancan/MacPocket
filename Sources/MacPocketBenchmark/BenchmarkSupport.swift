import MacPocketCore
import Dispatch
import Foundation
import IOKit.pwr_mgt
import Synchronization

/// A stop request shared between the controlling task and the threads running a workload. Workloads check
/// it between short slices of work, so stopping takes effect within a fraction of a second (CoreMark is the
/// exception: one CoreMark run cannot be interrupted).
public final class BenchmarkStop: Sendable {
    private let flag = Atomic<Bool>(false)

    public init() {}

    public func request() { flag.store(true, ordering: .releasing) }
    public var isRequested: Bool { flag.load(ordering: .acquiring) }

    func check() throws { if isRequested { throw BenchmarkError.cancelled } }
}

/// Progress a run reports while it measures.
public enum BenchmarkProgressEvent: Equatable, Sendable {
    case started(BenchmarkTestID)
    /// 0…1 within the test, for tests long enough to need it.
    case progress(BenchmarkTestID, Double)
    case finished(BenchmarkMeasurement)
    case failed(BenchmarkCategory, String)
    /// Work outside a single test, such as writing the disk test file.
    case preparing(BenchmarkCategory, Double)
    /// The disk tests that follow measure this volume (sent before each disk when several are chosen).
    case diskStarted(volumeName: String, index: Int, count: Int)
}

public typealias BenchmarkProgressHandler = @Sendable (BenchmarkProgressEvent) -> Void

enum BenchmarkClock {
    /// Seconds on the monotonic clock, unaffected by wall-clock changes.
    static func now() -> Double { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9 }
}

enum BenchmarkThreads {
    /// Runs blocking measurement work on a GCD thread instead of the Swift concurrency pool, which must not
    /// be held for seconds at a time.
    static func run<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result { try work() })
            }
        }
    }

    static var logicalCPUCount: Int { max(1, ProcessInfo.processInfo.activeProcessorCount) }
}

/// Summary statistics over repeated trials.
public enum BenchmarkStatistics {
    public static func median(_ values: [Double]) -> Double? {
        let sorted = values.filter(\.isFinite).sorted()
        guard !sorted.isEmpty else { return nil }
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }

    /// Geometric mean of positive values; nil when there are none. Used for scores so one test cannot
    /// dominate by its unit's magnitude.
    public static func geometricMean(_ values: [Double]) -> Double? {
        let positive = values.filter { $0.isFinite && $0 > 0 }
        guard !positive.isEmpty else { return nil }
        return exp(positive.map { log($0) }.reduce(0, +) / Double(positive.count))
    }
}

/// Keeps the Mac from idle sleep while a measurement runs; sleeping mid-test would corrupt its timing.
final class BenchmarkSleepAssertion {
    private var assertion: IOPMAssertionID = 0
    private let held: Bool

    init(reason: String) {
        held = IOPMAssertionCreateWithName(kIOPMAssertPreventUserIdleSystemSleep as CFString,
                                           IOPMAssertionLevel(kIOPMAssertionLevelOn), reason as CFString, &assertion) == kIOReturnSuccess
    }

    deinit { if held { IOPMAssertionRelease(assertion) } }
}

/// A fixed set of threads that run one closure together, one index per thread. Kernels that take
/// milliseconds use it because creating threads per call would show up in their timing, and GCD's
/// `concurrentPerform` does not promise one thread per index.
final class ThreadTeam: @unchecked Sendable {
    // Safe: `work` and `closing` are written only by the caller while every worker is parked on its start
    // semaphore, and read by workers after that semaphore is signalled; the semaphores order the accesses.
    let count: Int
    private let starts: [DispatchSemaphore]
    private let finished = DispatchSemaphore(value: 0)
    private var work: (@Sendable (Int) -> Void)?
    private var closing = false

    init(count: Int) {
        self.count = max(1, count)
        starts = (0..<self.count).map { _ in DispatchSemaphore(value: 0) }
        for index in 0..<self.count {
            let thread = Thread { [self] in
                while true {
                    starts[index].wait()
                    if closing { finished.signal(); return }
                    work?(index)
                    finished.signal()
                }
            }
            thread.qualityOfService = .userInitiated
            thread.start()
        }
    }

    /// Runs `body(index)` on every thread at once and returns when all have finished.
    func run(_ body: @escaping @Sendable (Int) -> Void) {
        work = body
        for start in starts { start.signal() }
        for _ in 0..<count { finished.wait() }
        work = nil
    }

    /// Ends the threads; the team can't be used afterwards.
    func close() {
        closing = true
        for start in starts { start.signal() }
        for _ in 0..<count { finished.wait() }
    }
}

/// Lines threads up so a timed section starts when every thread is ready, not when the first one was
/// created: on a busy Mac creating 32 threads can take longer than a short test.
final class StartBarrier: @unchecked Sendable {
    // Safe: all state is guarded by `condition`.
    private let condition = NSCondition()
    private let parties: Int
    private var arrived = 0
    private var start: Double?

    init(parties: Int) { self.parties = max(1, parties) }

    /// Blocks until all parties have arrived; returns the shared start time.
    func arriveAndWait() -> Double {
        condition.lock()
        defer { condition.unlock() }
        arrived += 1
        if arrived == parties {
            start = BenchmarkClock.now()
            condition.broadcast()
        }
        while start == nil { condition.wait() }
        return start ?? BenchmarkClock.now()
    }

    /// The shared start time once everyone arrived.
    var startTime: Double? {
        condition.lock()
        defer { condition.unlock() }
        return start
    }
}
