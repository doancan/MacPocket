import MacPocketCore
import Compression
import CryptoKit
import Foundation

/// CPU tests: CoreMark (the standard, comparable score) plus two everyday workloads people feel — LZFSE
/// compression and SHA-256 hashing — each on one core and on all cores.
public struct CPUBenchmark: Sendable {
    /// Seconds each fixed-duration workload runs; CoreMark sets its own (≥ 10 s).
    public var workloadSeconds: Double
    /// Bytes processed per call in the compression and hashing workloads.
    public var chunkBytes: Int
    /// Threads for the multi-core tests.
    public var threads: Int
    /// Off in tests: CoreMark's ≥ 10 s rule makes it too slow for a unit test.
    public var includesCoreMark: Bool

    public init(workloadSeconds: Double = 3, chunkBytes: Int = 8 << 20, threads: Int = ProcessInfo.processInfo.activeProcessorCount,
                includesCoreMark: Bool = true) {
        self.workloadSeconds = workloadSeconds
        self.chunkBytes = chunkBytes
        self.threads = max(1, threads)
        self.includesCoreMark = includesCoreMark
    }

    public func run(stop: BenchmarkStop, progress: BenchmarkProgressHandler) async throws -> [BenchmarkMeasurement] {
        var results: [BenchmarkMeasurement] = []
        func record(_ test: BenchmarkTestID, _ work: @escaping @Sendable () throws -> BenchmarkMeasurement) async throws {
            try stop.check()
            progress(.started(test))
            let measurement = try await BenchmarkThreads.run(work)
            results.append(measurement)
            progress(.finished(measurement))
        }
        if includesCoreMark {
            let threads = threads
            try await BenchmarkThreads.run {
                try CoreMarkRunner.validate(contexts: 1)
                try CoreMarkRunner.validate(contexts: threads)
            }
            try await record(.coreMarkSingle) { try Self.coreMark(.coreMarkSingle, contexts: 1) }
            try await record(.coreMarkMulti) { try Self.coreMark(.coreMarkMulti, contexts: threads) }
        }
        let chunkBytes = chunkBytes
        let input = try await BenchmarkThreads.run {
            let input = Self.compressibleInput(bytes: chunkBytes)
            try Self.verifyCompression(input)
            return input
        }
        let seconds = workloadSeconds, threads = threads
        try await record(.compressionSingle) {
            try Self.compression(.compressionSingle, input: input, threads: 1, seconds: seconds, stop: stop)
        }
        try await record(.compressionMulti) {
            try Self.compression(.compressionMulti, input: input, threads: threads, seconds: seconds, stop: stop)
        }
        try await record(.hashSingle) { try Self.hashing(.hashSingle, input: input, threads: 1, seconds: seconds, stop: stop) }
        try await record(.hashMulti) { try Self.hashing(.hashMulti, input: input, threads: threads, seconds: seconds, stop: stop) }
        return results
    }

    private static func coreMark(_ test: BenchmarkTestID, contexts: Int) throws -> BenchmarkMeasurement {
        let report = try CoreMarkRunner.measure(contexts: contexts)
        return BenchmarkMeasurement(test: test, value: report.iterationsPerSecond, standardReport: report.standardLine)
    }

    // MARK: Fixed-duration workloads

    /// Calls `work` repeatedly on `threads` threads for about `seconds` and returns 10⁶ bytes per second over
    /// all threads. Each thread runs `work` once before the clock starts, to fault in its buffers.
    static func throughput(threads: Int, seconds: Double, bytesPerCall: Int, stop: BenchmarkStop,
                           work: @escaping @Sendable (Int) -> Void) throws -> Double {
        BlockingThreads.run(threads) { work($0) }
        try stop.check()
        let calls = ThreadSlots(threads: threads, initial: 0)
        let barrier = StartBarrier(parties: threads)
        BlockingThreads.run(threads) { thread in
            let deadline = barrier.arriveAndWait() + seconds
            var count = 0
            repeat {
                work(thread)
                count += 1
            } while BenchmarkClock.now() < deadline && !stop.isRequested
            calls.set(count, for: thread)
        }
        let elapsed = BenchmarkClock.now() - (barrier.startTime ?? BenchmarkClock.now())
        try stop.check()
        return Double(calls.all.reduce(0, +)) * Double(bytesPerCall) / elapsed / 1e6
    }

    static func compression(_ test: BenchmarkTestID, input: [UInt8], threads: Int, seconds: Double,
                            stop: BenchmarkStop) throws -> BenchmarkMeasurement {
        let buffers = (0..<threads).map { _ in CompressionBuffers(capacity: input.count) }
        let rate = try input.withUnsafeBufferPointer { source in
            // The source is only read; each thread writes its own buffers.
            let shared = UnsafeSendable(source)
            return try throughput(threads: threads, seconds: seconds, bytesPerCall: input.count, stop: stop) { thread in
                buffers[thread].encode(shared.value)
            }
        }
        return BenchmarkMeasurement(test: test, value: rate)
    }

    static func hashing(_ test: BenchmarkTestID, input: [UInt8], threads: Int, seconds: Double,
                        stop: BenchmarkStop) throws -> BenchmarkMeasurement {
        let expected = SHA256.hash(data: input)
        let digests = ThreadSlots<SHA256.Digest?>(threads: threads, initial: nil)
        let rate = try input.withUnsafeBufferPointer { source in
            let shared = UnsafeSendable(UnsafeRawBufferPointer(source))
            return try throughput(threads: threads, seconds: seconds, bytesPerCall: input.count, stop: stop) { thread in
                digests.set(SHA256.hash(data: shared.value), for: thread)
            }
        }
        guard digests.all.allSatisfy({ $0 == expected }) else { throw BenchmarkError.validationFailed("SHA-256") }
        return BenchmarkMeasurement(test: test, value: rate)
    }

    // MARK: Input

    /// Deterministic text-like data (words, numbers, punctuation) that LZFSE compresses about as well as
    /// source code or logs, so the workload resembles real files rather than zeros or noise.
    static func compressibleInput(bytes: Int) -> [UInt8] {
        let words = ["system", "memory", "return", "value", "struct", "let", "var", "func", "error", "result",
                     "network", "window", "process", "update", "config", "the", "and", "for", "with", "data"]
            .map { Array($0.utf8) }
        var output = [UInt8]()
        output.reserveCapacity(bytes)
        var state: UInt64 = 0x9E3779B97F4A7C15
        while output.count < bytes {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            let pick = Int(state >> 33)
            output += words[pick % words.count]
            switch pick % 7 {
            case 0: output += Array(String(pick % 10_000).utf8)
            case 1: output.append(UInt8(ascii: "\n"))
            case 2: output += [UInt8(ascii: "("), UInt8(ascii: ")")]
            default: output.append(UInt8(ascii: " "))
            }
        }
        return Array(output.prefix(bytes))
    }

    /// Round-trips the input once so a broken encoder cannot report a fast but wrong result.
    static func verifyCompression(_ input: [UInt8]) throws {
        let buffers = CompressionBuffers(capacity: input.count)
        let size = input.withUnsafeBufferPointer { buffers.encode($0) }
        guard size > 0, size < input.count else { throw BenchmarkError.validationFailed("LZFSE") }
        var decoded = [UInt8](repeating: 0, count: input.count)
        let decodedSize = buffers.withEncoded(size) { encoded in
            decoded.withUnsafeMutableBufferPointer { destination in
                guard let output = destination.baseAddress, let source = encoded.baseAddress else { return 0 }
                return compression_decode_buffer(output, destination.count, source, encoded.count, nil, COMPRESSION_LZFSE)
            }
        }
        guard decodedSize == input.count, decoded == input else { throw BenchmarkError.validationFailed("LZFSE") }
    }
}

/// One thread's destination and scratch space for LZFSE.
private final class CompressionBuffers: @unchecked Sendable {
    // Safe: each instance is used by exactly one thread at a time (indexed by thread number).
    private let destination: UnsafeMutableRawBufferPointer
    private let scratch: UnsafeMutableRawBufferPointer

    init(capacity: Int) {
        destination = .allocate(byteCount: capacity + 4_096, alignment: 16)
        scratch = .allocate(byteCount: max(1, compression_encode_scratch_buffer_size(COMPRESSION_LZFSE)), alignment: 16)
    }

    deinit {
        destination.deallocate()
        scratch.deallocate()
    }

    /// Returns the compressed size, or 0 when it didn't fit.
    @discardableResult
    func encode(_ source: UnsafeBufferPointer<UInt8>) -> Int {
        guard let base = source.baseAddress, let output = destination.baseAddress, let work = scratch.baseAddress else { return 0 }
        return compression_encode_buffer(output.assumingMemoryBound(to: UInt8.self), destination.count, base, source.count,
                                         work, COMPRESSION_LZFSE)
    }

    func withEncoded<T>(_ size: Int, _ body: (UnsafeBufferPointer<UInt8>) -> T) -> T {
        body(UnsafeBufferPointer(start: destination.baseAddress?.assumingMemoryBound(to: UInt8.self), count: size))
    }
}

/// One value per thread: slot i is written only by thread i, and read after all threads finish.
final class ThreadSlots<Value>: @unchecked Sendable {
    // Safe: each slot has a single writer, and readers run after the writing threads are joined (a dispatch
    // group or semaphore wait), which orders those writes before the reads.
    private let slots: UnsafeMutableBufferPointer<Value>

    init(threads: Int, initial: Value) {
        slots = .allocate(capacity: threads)
        slots.initialize(repeating: initial)
    }

    deinit {
        slots.deinitialize()
        slots.deallocate()
    }

    func set(_ value: Value, for thread: Int) { slots[thread] = value }
    var all: [Value] { Array(slots) }
}

/// A pointer shared read-only across the threads of one `concurrentPerform`.
struct UnsafeSendable<Value>: @unchecked Sendable {
    // Safe only for memory nobody writes while the threads run; callers guarantee that.
    let value: Value
    init(_ value: Value) { self.value = value }
}
