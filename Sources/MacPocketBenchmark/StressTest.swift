import MacPocketCore
import CBenchKernels
import Foundation
import Synchronization

public struct StressTestPlan: Equatable, Sendable {
    public static let durationChoices: [Double] = [60, 5 * 60, 10 * 60, 30 * 60, 60 * 60]
    public static let maximumDuration: Double = 60 * 60

    public var cpu: Bool
    public var gpu: Bool
    public var memory: Bool
    public var durationSeconds: Double
    /// Memory the pattern check allocates and cycles through.
    public var memoryBytes: Int
    public var cpuThreads: Int

    public init(cpu: Bool = true, gpu: Bool = false, memory: Bool = false, durationSeconds: Double = 5 * 60,
                memoryBytes: Int = StressTestPlan.defaultMemoryBytes(), cpuThreads: Int = ProcessInfo.processInfo.activeProcessorCount) {
        self.cpu = cpu
        self.gpu = gpu
        self.memory = memory
        self.durationSeconds = min(max(durationSeconds, 5), Self.maximumDuration)
        self.memoryBytes = max(StressAnalysis.minimumMemoryBytes, memoryBytes)
        self.cpuThreads = max(1, cpuThreads)
    }

    public var hasWorkload: Bool { cpu || gpu || memory }

    /// A quarter of physical memory, at most 8 GiB: enough to reach well past the caches without pushing the
    /// rest of the system into swap.
    public static func defaultMemoryBytes(physicalMemory: UInt64 = ProcessInfo.processInfo.physicalMemory) -> Int {
        Int(min(physicalMemory / 4, 8 << 30))
    }

    public static func memoryChoices(physicalMemory: UInt64 = ProcessInfo.processInfo.physicalMemory) -> [Int] {
        [1 << 30, 2 << 30, 4 << 30, 8 << 30, 16 << 30].filter { UInt64($0) <= physicalMemory / 2 }
    }
}

/// One second of a stress run. Rates are per second over that second.
public struct StressSample: Codable, Equatable, Sendable {
    public let elapsed: Double
    /// Rounds of the CPU kernel per second, summed over all threads.
    public let cpuRate: Double?
    public let gpuTeraflops: Double?
    public let memoryGigabytesPerSecond: Double?
    /// Words that read back differently from what was written, since the start.
    public let memoryErrors: Int

    public init(elapsed: Double, cpuRate: Double?, gpuTeraflops: Double?, memoryGigabytesPerSecond: Double?, memoryErrors: Int) {
        self.elapsed = elapsed
        self.cpuRate = cpuRate
        self.gpuTeraflops = gpuTeraflops
        self.memoryGigabytesPerSecond = memoryGigabytesPerSecond
        self.memoryErrors = memoryErrors
    }
}

public enum StressStopReason: Equatable, Sendable {
    case completed
    case stoppedByUser
    case thermalCritical
    case memoryPressure
    case lowBattery
    /// macOS was already short of memory, so the memory workload wasn't started.
    case memoryPressureAtStart
    case failed(String)

    /// Stops the system asked for, as opposed to the run ending or the person stopping it.
    public var isSafetyStop: Bool {
        switch self {
        case .thermalCritical, .memoryPressure, .lowBattery, .memoryPressureAtStart: true
        case .completed, .stoppedByUser, .failed: false
        }
    }
}

public struct StressSummary: Equatable, Sendable {
    public let samples: [StressSample]
    public let reason: StressStopReason
    public let cpuStability: Double?
    public let gpuStability: Double?
    public let memoryStability: Double?
    public let memoryErrors: Int

    public init(samples: [StressSample], reason: StressStopReason) {
        self.samples = samples
        self.reason = reason
        cpuStability = StressAnalysis.stability(samples.compactMap(\.cpuRate))
        gpuStability = StressAnalysis.stability(samples.compactMap(\.gpuTeraflops))
        memoryStability = StressAnalysis.stability(samples.compactMap(\.memoryGigabytesPerSecond))
        memoryErrors = samples.last?.memoryErrors ?? 0
    }
}

public enum StressAnalysis {
    /// Seconds per window when comparing the slowest and fastest stretch of a run.
    public static let windowSeconds = 10
    /// Seconds ignored at the start while clocks and fans settle.
    public static let warmUpSeconds = 3

    /// Sustained performance as 3DMark's stress tests report it: the slowest window's average over the
    /// fastest window's, 0…1. A Mac that throttles under load scores lower. Nil before three windows.
    public static func stability(_ rates: [Double]) -> Double? {
        let settled = Array(rates.dropFirst(warmUpSeconds))
        let windows = stride(from: 0, to: settled.count - windowSeconds + 1, by: windowSeconds).map { start in
            settled[start..<(start + windowSeconds)].reduce(0, +) / Double(windowSeconds)
        }
        guard windows.count >= 3, let best = windows.max(), best > 0, let worst = windows.min() else { return nil }
        return worst / best
    }

    /// The kernel's memory pressure levels (`kern.memorystatus_vm_pressure_level`).
    public static let pressureWarning = 2
    public static let pressureCritical = 4

    /// Whether the run must stop to protect the Mac; nil to carry on. With the memory workload running, the
    /// warning level already stops it: its pattern is incompressible, so the next step for macOS is swap.
    public static func safetyStop(thermalState: String, memoryPressureLevel: Int?, memoryWorkload: Bool, onBattery: Bool,
                                  batteryPercent: Double?) -> StressStopReason? {
        if thermalState == "critical" { return .thermalCritical }
        if let level = memoryPressureLevel, level >= pressureCritical || (memoryWorkload && level >= pressureWarning) {
            return .memoryPressure
        }
        if onBattery, let batteryPercent, batteryPercent < 10 { return .lowBattery }
        return nil
    }

    /// The memory the pattern check may take: what was asked for, but never more than half of what is free
    /// now. Nil when that leaves too little to be worth testing.
    public static func memoryBudget(requested: Int, physicalMemory: UInt64, usedPercent: Double?) -> Int? {
        let freeFraction = max(0, 100 - (usedPercent ?? 100)) / 100
        let allowed = min(requested, Int(Double(physicalMemory) * freeFraction / 2))
        return allowed >= minimumMemoryBytes ? allowed : nil
    }

    public static let minimumMemoryBytes = 64 << 20

    /// The memory workload only starts while memory pressure is normal: on a Mac already at the warning level,
    /// gigabytes of incompressible data would go straight to swap.
    public static func memoryWorkloadAllowed(pressureLevel: Int?) -> Bool {
        (pressureLevel ?? 0) < pressureWarning
    }
}

/// Runs the stress workloads until the duration ends, the person stops it, or a safety condition trips.
/// Keeps the Mac from idle sleep while it runs.
public final class StressTestRunner: Sendable {
    /// The run in progress; each run gets a fresh flag and counters, so one runner can run again.
    private let current = Mutex<BenchmarkStop?>(nil)
    /// A stop that arrived after `run` was called but before it set up `current`.
    private let stopBeforeStart = Mutex(false)

    public init() {}

    public func stop() {
        current.withLock { run in
            if let run { run.request() } else { stopBeforeStart.withLock { $0 = true } }
        }
    }

    /// `onSample` is called once a second from a background thread.
    public func run(_ plan: StressTestPlan, onSample: @escaping @Sendable (StressSample) -> Void) async -> StressSummary {
        let sleepAssertion = BenchmarkSleepAssertion(reason: "MacPocket stress test")
        defer { withExtendedLifetime(sleepAssertion) {} }
        let failure = Mutex<String?>(nil)
        let stop = BenchmarkStop(), counters = StressCounters()
        current.withLock { run in
            run = stop
            if stopBeforeStart.withLock({ value in defer { value = false }; return value }) { stop.request() }
        }
        defer { current.withLock { if $0 === stop { $0 = nil } } }

        var gpu: GPUCompute?
        if plan.gpu {
            do { gpu = try GPUCompute() } catch {
                return StressSummary(samples: [], reason: .failed(error.localizedDescription))
            }
        }
        var memory: StressMemory?
        if plan.memory {
            guard StressAnalysis.memoryWorkloadAllowed(pressureLevel: SystemMonitor.memoryPressure().level) else {
                return StressSummary(samples: [], reason: .memoryPressureAtStart)
            }
            let budget = StressAnalysis.memoryBudget(requested: plan.memoryBytes, physicalMemory: ProcessInfo.processInfo.physicalMemory,
                                                     usedPercent: SystemMonitor.memoryPressure().percent)
            // Allocating and first-touching gigabytes takes seconds; done off the concurrency pool and before
            // the clock starts, so page faults don't read as a slow start.
            memory = await BenchmarkThreads.runUnthrowing { budget.flatMap(StressMemory.init(bytes:)) }
            if memory == nil { return StressSummary(samples: [], reason: .failed(BenchmarkError.notEnoughMemory.localizedDescription)) }
        }

        let workers = Task.detached(priority: .userInitiated) { [gpu, memory] in
            await withTaskGroup(of: Void.self) { group in
                if plan.cpu {
                    // The pattern check has its own threads; oversubscribing the cores would make the CPU rate
                    // swing with the scheduler instead of with the hardware.
                    let threads = max(1, plan.cpuThreads - (plan.memory ? Self.memoryThreads : 0))
                    group.addTask { await BenchmarkThreads.runUnthrowing { Self.cpuWorkers(threads, stop: stop, counters: counters) } }
                }
                if let gpu {
                    group.addTask {
                        await BenchmarkThreads.runUnthrowing {
                            if let error = Self.gpuWorker(gpu, stop: stop, counters: counters) {
                                failure.withLock { $0 = $0 ?? error }
                                stop.request()
                            }
                        }
                    }
                }
                if let memory {
                    group.addTask { await BenchmarkThreads.runUnthrowing { Self.memoryWorkers(memory, stop: stop, counters: counters) } }
                }
            }
        }

        var samples: [StressSample] = []
        var reason = StressStopReason.completed
        let start = BenchmarkClock.now()
        var previous = counters.snapshot(), previousTime = start
        var tick = 0.0
        while true {
            // Each sample lands on the next whole second since the start, so reading sensors can't make the
            // samples drift (a 40-second run gives 40 samples).
            tick += 1
            let wait = max(0, start + tick - BenchmarkClock.now())
            do { try await Task.sleep(for: .seconds(wait)) } catch { stop.request() }
            // A stop mid-second leaves a partial second whose low rate would read as throttling; drop it.
            if stop.isRequested && failure.withLock({ $0 }) == nil { reason = .stoppedByUser; break }
            let now = BenchmarkClock.now(), current = counters.snapshot()
            let interval = max(now - previousTime, 0.001)
            let sample = StressSample(
                elapsed: now - start,
                cpuRate: plan.cpu ? Double(current.cpuRounds - previous.cpuRounds) / interval : nil,
                gpuTeraflops: plan.gpu ? Double(current.gpuFlops - previous.gpuFlops) / interval / 1e12 : nil,
                memoryGigabytesPerSecond: plan.memory ? Double(current.memoryBytes - previous.memoryBytes) / interval / 1e9 : nil,
                memoryErrors: Int(current.memoryErrors))
            samples.append(sample)
            onSample(sample)
            previous = current
            previousTime = now
            if let error = failure.withLock({ $0 }) { reason = .failed(error); break }
            if stop.isRequested { reason = .stoppedByUser; break }
            let power = SystemMonitor.power()
            if let safety = StressAnalysis.safetyStop(thermalState: SystemMonitor.thermalDescription(),
                                                      memoryPressureLevel: SystemMonitor.memoryPressure().level,
                                                      memoryWorkload: plan.memory,
                                                      onBattery: BenchmarkConditions.PowerSource.current() == .battery,
                                                      batteryPercent: power.chargePercent) {
                reason = safety
                break
            }
            if now - start >= plan.durationSeconds { break }
        }
        stop.request()
        await workers.value
        return StressSummary(samples: samples, reason: reason)
    }

    // MARK: Workers

    /// Rounds per call: a few milliseconds of work, so a stop request is seen almost at once.
    static let cpuSliceRounds: UInt64 = 256

    static func cpuWorkers(_ threads: Int, stop: BenchmarkStop, counters: StressCounters) {
        BlockingThreads.run(threads) { _ in
            var sink: UInt64 = 0
            while !stop.isRequested {
                sink ^= mp_stress_cpu(cpuSliceRounds)
                counters.cpuRounds.add(cpuSliceRounds, ordering: .relaxed)
            }
            // Keeps the result observable so the loop isn't optimized away.
            if sink == 0x5EED { counters.cpuRounds.add(0, ordering: .relaxed) }
        }
    }

    /// Returns an error description when the GPU fails.
    static func gpuWorker(_ gpu: GPUCompute, stop: BenchmarkStop, counters: StressCounters) -> String? {
        let threads = 1 << 20
        guard let output = gpu.device.makeBuffer(length: threads * 16, options: .storageModeShared) else { return "buffer" }
        do {
            // About 50 ms per dispatch: short enough to stop promptly, long enough to keep the GPU busy.
            var iterations: UInt32 = 64
            let probe = try gpu.runFMA(gpu.fmaFloat, output: output, threads: threads, iterations: iterations)
            iterations = UInt32(min(max(Double(iterations) * 0.05 / probe, 16), Double(1 << 20)))
            let flops = Double(threads) * Double(iterations) * GPUCompute.flopsPerIteration
            while !stop.isRequested {
                _ = try gpu.runFMA(gpu.fmaFloat, output: output, threads: threads, iterations: iterations)
                counters.gpuFlops.add(UInt64(flops), ordering: .relaxed)
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    static let memoryThreads = 2

    static func memoryWorkers(_ memory: StressMemory, stop: BenchmarkStop, counters: StressCounters) {
        let threads = memoryThreads
        let wordsPerThread = memory.words / threads
        let chunk = 1 << 20 // words per step: 8 MiB, so a stop request is seen quickly
        BlockingThreads.run(threads) { thread in
            let base = memory.pointer.value + thread * wordsPerThread
            var pass: UInt64 = 0
            while !stop.isRequested {
                pass += 1
                for verify in [false, true] {
                    var offset = 0
                    while offset < wordsPerThread, !stop.isRequested {
                        let count = min(chunk, wordsPerThread - offset)
                        let index = UInt64(thread * wordsPerThread + offset)
                        if verify {
                            let errors = mp_pattern_verify(base + offset, count, index, pass)
                            if errors > 0 { counters.memoryErrors.add(UInt64(errors), ordering: .relaxed) }
                        } else {
                            mp_pattern_fill(base + offset, count, index, pass)
                        }
                        counters.memoryBytes.add(UInt64(count * 8), ordering: .relaxed)
                        offset += count
                    }
                }
            }
        }
    }
}

/// Totals since the start of a run, updated by the workers and read by the sampler.
final class StressCounters: Sendable {
    let cpuRounds = Atomic<UInt64>(0)
    let gpuFlops = Atomic<UInt64>(0)
    let memoryBytes = Atomic<UInt64>(0)
    let memoryErrors = Atomic<UInt64>(0)

    struct Snapshot { let cpuRounds, gpuFlops, memoryBytes, memoryErrors: UInt64 }

    func snapshot() -> Snapshot {
        Snapshot(cpuRounds: cpuRounds.load(ordering: .relaxed), gpuFlops: gpuFlops.load(ordering: .relaxed),
                 memoryBytes: memoryBytes.load(ordering: .relaxed), memoryErrors: memoryErrors.load(ordering: .relaxed))
    }
}

/// The memory the pattern check cycles through, page-aligned and touched up front.
final class StressMemory: Sendable {
    let pointer: UnsafeSendable<UnsafeMutablePointer<UInt64>>
    let words: Int

    init?(bytes: Int) {
        guard let raw = MemoryBenchmark.allocate(bytes: bytes) else { return nil }
        // Fault every page in now; the first pass of the pattern check would otherwise measure the kernel
        // handing out pages, not memory throughput.
        memset(raw, 0, bytes)
        words = bytes / 8
        pointer = UnsafeSendable(raw.bindMemory(to: UInt64.self, capacity: words))
    }

    deinit { free(pointer.value) }
}
