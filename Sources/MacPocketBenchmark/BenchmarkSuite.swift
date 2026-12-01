import MacPocketCore
import Foundation
import IOKit.ps
import Metal

/// What to measure in one run.
public struct BenchmarkPlan: Sendable {
    public var categories: Set<BenchmarkCategory>
    public var cpu: CPUBenchmark
    public var gpu: GPUBenchmark
    public var memory: MemoryBenchmark
    /// Required when `categories` contains `.disk`. Its results are the scored disk.
    public var disk: DiskBenchmark?
    /// Further volumes measured after `disk`, each reported on its own.
    public var additionalDisks: [DiskBenchmark]

    public init(categories: Set<BenchmarkCategory>, cpu: CPUBenchmark = CPUBenchmark(), gpu: GPUBenchmark = GPUBenchmark(),
                memory: MemoryBenchmark = MemoryBenchmark(), disk: DiskBenchmark? = nil, additionalDisks: [DiskBenchmark] = []) {
        self.categories = categories
        self.cpu = cpu
        self.gpu = gpu
        self.memory = memory
        self.disk = disk
        self.additionalDisks = additionalDisks
    }

    /// Every disk in measuring order.
    public var disks: [DiskBenchmark] { (disk.map { [$0] } ?? []) + additionalDisks }

    /// Rough wall-clock seconds per category on a current Mac, for the progress estimate.
    public static func estimatedSeconds(_ category: BenchmarkCategory) -> Double {
        switch category {
        case .cpu: 50
        case .gpu: 12
        case .memory: 15
        case .disk: 60
        }
    }
}

/// Runs the selected categories in a fixed order and stamps the result with the device and conditions.
public enum BenchmarkSuite {
    /// Bump when a test changes in a way that moves its numbers; scores only compare within one version.
    public static let version = 1

    /// A category that fails is reported through `progress` and left out of the result; stopping ends the
    /// whole run with `BenchmarkError.cancelled`. Throws when no category produced a measurement.
    public static func run(_ plan: BenchmarkPlan, stop: BenchmarkStop,
                           progress: @escaping BenchmarkProgressHandler) async throws -> BenchmarkResult {
        let sleepAssertion = BenchmarkSleepAssertion(reason: "MacPocket benchmark")
        defer { withExtendedLifetime(sleepAssertion) {} }
        let started = Date(), clockStart = BenchmarkClock.now()
        let thermalAtStart = SystemMonitor.thermalDescription()
        let pressureAtStart = SystemMonitor.memoryPressure().level
        let device = await BenchmarkThreads.runUnthrowing { BenchmarkDevice.current() }
        var measurements: [BenchmarkMeasurement] = []
        var additionalDisks: [BenchmarkDiskRun] = []
        var firstFailure: Error?
        var scoredDisk: DiskBenchmark?
        for category in BenchmarkCategory.allCases where plan.categories.contains(category) {
            try stop.check()
            do {
                switch category {
                case .cpu: measurements += try await plan.cpu.run(stop: stop, progress: progress)
                case .gpu: measurements += try await plan.gpu.run(stop: stop, progress: progress)
                case .memory: measurements += try await plan.memory.run(stop: stop, progress: progress)
                case .disk:
                    let disks = plan.disks
                    for (index, disk) in disks.enumerated() {
                        try stop.check()
                        progress(.diskStarted(volumeName: disk.volume.name, index: index, count: disks.count))
                        do {
                            let results = try await disk.run(stop: stop, progress: progress)
                            // The first drive that gives results is the scored one, so a failed first choice
                            // (full, ejected) doesn't leave the run without a disk score.
                            if scoredDisk == nil {
                                scoredDisk = disk
                                measurements += results
                            } else {
                                additionalDisks.append(BenchmarkDiskRun(target: target(for: disk), measurements: results))
                            }
                        } catch BenchmarkError.cancelled {
                            throw BenchmarkError.cancelled
                        } catch {
                            // One drive failing (full, ejected) must not cost the others.
                            firstFailure = firstFailure ?? error
                            progress(.failed(.disk, String(localized: "\(disk.volume.name): \(error.localizedDescription)")))
                        }
                    }
                }
            } catch BenchmarkError.cancelled {
                throw BenchmarkError.cancelled
            } catch {
                firstFailure = firstFailure ?? error
                progress(.failed(category, error.localizedDescription))
            }
        }
        if measurements.isEmpty && additionalDisks.isEmpty { throw firstFailure ?? BenchmarkError.cancelled }
        let conditions = BenchmarkConditions(thermalStateAtStart: thermalAtStart, thermalStateAtEnd: SystemMonitor.thermalDescription(),
                                             lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
                                             powerSource: BenchmarkConditions.PowerSource.current(),
                                             memoryPressureLevel: [pressureAtStart, SystemMonitor.memoryPressure().level].compactMap { $0 }.max())
        let diskTarget = scoredDisk.map(target(for:))
        return BenchmarkResult(date: started, suiteVersion: version, device: device, conditions: conditions,
                               measurements: measurements, diskTarget: diskTarget,
                               additionalDisks: additionalDisks.isEmpty ? nil : additionalDisks,
                               durationSeconds: BenchmarkClock.now() - clockStart)
    }

    private static func target(for disk: DiskBenchmark) -> BenchmarkDiskTarget {
        BenchmarkDiskTarget(volumeName: disk.volume.name, volumePath: disk.volume.path, fileSizeBytes: disk.fileSizeBytes,
                            connection: disk.volume.connection ?? DiskConnection.read(volumePath: disk.volume.path))
    }
}

extension BenchmarkThreads {
    static func runUnthrowing<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { continuation.resume(returning: work()) }
        }
    }
}

extension BenchmarkConditions.PowerSource {
    static func current() -> Self { of(SystemMonitor.power()) }

    static func of(_ power: PowerSnapshot) -> Self {
        switch power.source {
        case kIOPSACPowerValue: .adapter
        case kIOPSBatteryPowerValue: .battery
        default: .unknown
        }
    }
}

extension BenchmarkDevice {
    /// Reads the hardware description from sysctl, Metal and the I/O Registry.
    public static func current() -> BenchmarkDevice {
        let gpu = MTLCreateSystemDefaultDevice()
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return BenchmarkDevice(modelIdentifier: (try? SystemMonitor.hardwareModel()) ?? "Mac",
                               chip: sysctlString("machdep.cpu.brand_string") ?? "Apple silicon",
                               performanceCores: sysctlInt("hw.perflevel0.physicalcpu") ?? ProcessInfo.processInfo.activeProcessorCount,
                               efficiencyCores: sysctlInt("hw.perflevel1.physicalcpu") ?? 0,
                               gpuName: gpu?.name, gpuCores: GPUSampler().sample()?.coreCount,
                               memoryBytes: ProcessInfo.processInfo.physicalMemory,
                               systemVersion: "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)")
    }

    private static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 1 else { return nil }
        var bytes = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &bytes, &size, nil, 0) == 0 else { return nil }
        return String(decoding: bytes.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    private static func sysctlInt(_ name: String) -> Int? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
        return Int(value)
    }
}
