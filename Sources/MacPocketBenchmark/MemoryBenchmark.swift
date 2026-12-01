import MacPocketCore
import CBenchKernels
import Foundation

/// Memory bandwidth by John McCalpin's STREAM method (Copy, Scale, Add, Triad over arrays far larger than
/// every cache; best of several trials; results checked at the end), in an independent implementation, plus
/// single-core Triad and random-access latency.
public struct MemoryBenchmark: Sendable {
    public var elementsPerArray: Int
    public var trials: Int
    public var latencyBytes: Int
    public var latencySteps: Int
    public var threads: Int

    /// STREAM's rule of thumb: each array at least four times the combined caches. 256 MiB per array covers
    /// every Apple silicon chip's last-level cache with room to spare; smaller Macs use half.
    public init(physicalMemory: UInt64 = ProcessInfo.processInfo.physicalMemory, trials: Int = 10,
                latencySteps: Int = 10_000_000, threads: Int = MemoryBenchmark.performanceCores) {
        let large = physicalMemory >= 16 << 30
        self.init(elementsPerArray: large ? 1 << 25 : 1 << 24, trials: trials,
                  latencyBytes: large ? 512 << 20 : 256 << 20, latencySteps: latencySteps, threads: threads)
    }

    public init(elementsPerArray: Int, trials: Int, latencyBytes: Int, latencySteps: Int, threads: Int) {
        self.elementsPerArray = max(1_024, elementsPerArray)
        self.trials = max(2, trials)
        self.latencyBytes = max(1 << 20, latencyBytes)
        self.latencySteps = max(1_000, latencySteps)
        self.threads = max(1, threads)
    }

    /// STREAM splits the arrays evenly, so the slowest thread sets the time: on Apple silicon the
    /// performance cores alone saturate memory, and adding efficiency cores only adds stragglers.
    public static var performanceCores: Int {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("hw.perflevel0.physicalcpu", &value, &size, nil, 0) == 0, value > 0 else {
            return ProcessInfo.processInfo.activeProcessorCount
        }
        return Int(value)
    }

    static let scalar = 3.0
    /// Apple silicon's cache line; one pointer per line keeps every chase step a separate line fill.
    static let latencyStride = 128

    public func run(stop: BenchmarkStop, progress: BenchmarkProgressHandler) async throws -> [BenchmarkMeasurement] {
        progress(.started(.memoryCopy))
        let configuration = self
        let bandwidth = try await BenchmarkThreads.run { try configuration.streamBandwidth(stop: stop) }
        for measurement in bandwidth { progress(.finished(measurement)) }
        try stop.check()
        progress(.started(.memoryLatency))
        let latency = try await BenchmarkThreads.run { try configuration.latency(stop: stop) }
        progress(.finished(latency))
        return bandwidth + [latency]
    }

    // MARK: Bandwidth

    func streamBandwidth(stop: BenchmarkStop) throws -> [BenchmarkMeasurement] {
        let count = elementsPerArray
        guard let arrays = StreamArrays(count: count) else { throw BenchmarkError.notEnoughMemory }
        // The kernels below reach the arrays only through raw pointers; keep their owner alive until the end.
        defer { withExtendedLifetime(arrays) {} }
        let chunks = Self.chunks(count: count, parts: threads)
        let a = arrays.a, b = arrays.b, c = arrays.c, scalar = Self.scalar
        let team = ThreadTeam(count: chunks.count)
        defer { team.close() }
        // Touch every page in parallel before timing, as STREAM does.
        team.run { part in
            for index in chunks[part] { a.value[index] = 1; b.value[index] = 2; c.value[index] = 0 }
        }
        var best: [BenchmarkTestID: Double] = [:]
        func time(_ test: BenchmarkTestID, bytesPerElement: Int, _ kernel: @escaping @Sendable (Range<Int>) -> Void) {
            let start = BenchmarkClock.now()
            team.run { kernel(chunks[$0]) }
            let rate = Double(bytesPerElement * count) / (BenchmarkClock.now() - start) / 1e9
            best[test] = max(best[test] ?? 0, rate)
        }
        for trial in 0..<trials {
            try stop.check()
            let warmUp = trial == 0
            time(.memoryCopy, bytesPerElement: 16) { mp_stream_copy(c.value, a.value, $0.lowerBound, $0.upperBound) }
            time(.memoryScale, bytesPerElement: 16) { mp_stream_scale(b.value, c.value, scalar, $0.lowerBound, $0.upperBound) }
            time(.memoryAdd, bytesPerElement: 24) { mp_stream_add(c.value, a.value, b.value, $0.lowerBound, $0.upperBound) }
            time(.memoryTriad, bytesPerElement: 24) { mp_stream_triad(a.value, b.value, c.value, scalar, $0.lowerBound, $0.upperBound) }
            // STREAM ignores the first pass: it includes page-table and TLB warm-up.
            if warmUp { best = [:] }
        }
        try Self.validate(a: a.value, b: b.value, c: c.value, count: count, trials: trials)

        var singleBest = 0.0
        for _ in 0..<trials {
            try stop.check()
            let start = BenchmarkClock.now()
            mp_stream_triad(a.value, b.value, c.value, scalar, 0, count)
            singleBest = max(singleBest, Double(24 * count) / (BenchmarkClock.now() - start) / 1e9)
        }
        let order: [BenchmarkTestID] = [.memoryCopy, .memoryScale, .memoryAdd, .memoryTriad]
        return order.compactMap { test in best[test].map { BenchmarkMeasurement(test: test, value: $0) } }
            + [BenchmarkMeasurement(test: .memoryTriadSingle, value: singleBest)]
    }

    /// STREAM's check: replay the kernels on scalars and compare a sample of elements.
    static func validate(a: UnsafeMutablePointer<Double>, b: UnsafeMutablePointer<Double>, c: UnsafeMutablePointer<Double>,
                         count: Int, trials: Int) throws {
        var expectedA = 1.0, expectedB = 2.0, expectedC = 0.0
        for _ in 0..<trials {
            expectedC = expectedA
            expectedB = scalar * expectedC
            expectedC = expectedA + expectedB
            expectedA = expectedB + scalar * expectedC
        }
        let samples = stride(from: 0, to: count, by: max(1, count / 997))
        for index in samples {
            for (actual, expected) in [(a[index], expectedA), (b[index], expectedB), (c[index], expectedC)]
                where abs(actual - expected) > abs(expected) * 1e-13 {
                throw BenchmarkError.validationFailed("STREAM")
            }
        }
    }

    static func chunks(count: Int, parts: Int) -> [Range<Int>] {
        let parts = max(1, min(parts, count))
        let size = (count + parts - 1) / parts
        return stride(from: 0, to: count, by: size).map { $0..<min($0 + size, count) }
    }

    // MARK: Latency

    static let latencyTrials = 3

    func latency(stop: BenchmarkStop) throws -> BenchmarkMeasurement {
        let stride = Self.latencyStride, slots = latencyBytes / stride
        guard let buffer = Self.allocate(bytes: slots * stride) else {
            throw BenchmarkError.notEnoughMemory
        }
        defer { free(buffer) }
        mp_chase_prepare(buffer, slots, stride, 0x5EED)
        try stop.check()
        _ = mp_chase_run(buffer, min(latencySteps, slots))
        // Best of several chases, as the bandwidth tests keep their best trial: one chase that the scheduler
        // interrupts would otherwise move the memory score by itself.
        var best = Double.infinity
        for _ in 0..<Self.latencyTrials {
            try stop.check()
            let start = BenchmarkClock.now()
            let end = mp_chase_run(buffer, latencySteps)
            let elapsed = BenchmarkClock.now() - start
            guard end != nil else { throw BenchmarkError.validationFailed("latency") }
            best = min(best, elapsed)
        }
        return BenchmarkMeasurement(test: .memoryLatency, value: best / Double(latencySteps) * 1e9)
    }

    static func allocate(bytes: Int) -> UnsafeMutableRawPointer? {
        var pointer: UnsafeMutableRawPointer?
        guard posix_memalign(&pointer, 16_384, bytes) == 0 else { return nil }
        return pointer
    }
}

/// The three STREAM arrays, page-aligned and freed together.
private final class StreamArrays {
    let a: UnsafeSendable<UnsafeMutablePointer<Double>>
    let b: UnsafeSendable<UnsafeMutablePointer<Double>>
    let c: UnsafeSendable<UnsafeMutablePointer<Double>>

    init?(count: Int) {
        let bytes = count * MemoryLayout<Double>.stride
        guard let a = MemoryBenchmark.allocate(bytes: bytes) else { return nil }
        guard let b = MemoryBenchmark.allocate(bytes: bytes) else { free(a); return nil }
        guard let c = MemoryBenchmark.allocate(bytes: bytes) else { free(a); free(b); return nil }
        self.a = UnsafeSendable(a.bindMemory(to: Double.self, capacity: count))
        self.b = UnsafeSendable(b.bindMemory(to: Double.self, capacity: count))
        self.c = UnsafeSendable(c.bindMemory(to: Double.self, capacity: count))
    }

    deinit {
        free(a.value)
        free(b.value)
        free(c.value)
    }
}
