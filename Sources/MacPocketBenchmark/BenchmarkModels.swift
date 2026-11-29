import MacPocketCore
import Foundation

/// The four parts of the benchmark suite. Raw values are stable identifiers stored with results.
public enum BenchmarkCategory: String, Codable, CaseIterable, Identifiable, Sendable {
    case cpu, gpu, memory, disk
    public var id: String { rawValue }
}

/// What a score is built from: CPU splits into single- and multi-core, as people compare them separately.
public enum BenchmarkScoreGroup: String, Codable, CaseIterable, Identifiable, Sendable {
    case cpuSingle, cpuMulti, gpu, memory, disk
    public var id: String { rawValue }

    public var category: BenchmarkCategory {
        switch self {
        case .cpuSingle, .cpuMulti: .cpu
        case .gpu: .gpu
        case .memory: .memory
        case .disk: .disk
        }
    }
}

public enum BenchmarkUnit: String, Codable, Sendable {
    /// CoreMark iterations per second.
    case iterationsPerSecond
    /// 10⁶ bytes per second, as disk tools report.
    case megabytesPerSecond
    /// 10⁹ bytes per second, as STREAM and GPU tools report.
    case gigabytesPerSecond
    /// 10¹² floating-point operations per second.
    case teraflops
    case nanoseconds
}

/// Every measurement the suite takes. Raw values are stable identifiers stored with results; renaming one
/// orphans old history.
public enum BenchmarkTestID: String, Codable, CaseIterable, Identifiable, Sendable {
    case coreMarkSingle, coreMarkMulti
    case compressionSingle, compressionMulti
    case hashSingle, hashMulti
    case gpuFP32, gpuFP16, gpuBandwidth, gpuMatrix
    case memoryCopy, memoryScale, memoryAdd, memoryTriad, memoryTriadSingle, memoryLatency
    case diskSequentialQ8Read, diskSequentialQ8Write, diskSequentialQ1Read, diskSequentialQ1Write
    case diskRandomQ32Read, diskRandomQ32Write, diskRandomQ1Read, diskRandomQ1Write

    public var id: String { rawValue }

    public var category: BenchmarkCategory { scoreGroup.category }

    public var scoreGroup: BenchmarkScoreGroup {
        switch self {
        case .coreMarkSingle, .compressionSingle, .hashSingle: .cpuSingle
        case .coreMarkMulti, .compressionMulti, .hashMulti: .cpuMulti
        case .gpuFP32, .gpuFP16, .gpuBandwidth, .gpuMatrix: .gpu
        case .memoryCopy, .memoryScale, .memoryAdd, .memoryTriad, .memoryTriadSingle, .memoryLatency: .memory
        case .diskSequentialQ8Read, .diskSequentialQ8Write, .diskSequentialQ1Read, .diskSequentialQ1Write,
             .diskRandomQ32Read, .diskRandomQ32Write, .diskRandomQ1Read, .diskRandomQ1Write: .disk
        }
    }

    public var unit: BenchmarkUnit {
        switch self {
        case .coreMarkSingle, .coreMarkMulti: .iterationsPerSecond
        case .compressionSingle, .compressionMulti, .hashSingle, .hashMulti: .megabytesPerSecond
        case .gpuFP32, .gpuFP16, .gpuMatrix: .teraflops
        case .gpuBandwidth, .memoryCopy, .memoryScale, .memoryAdd, .memoryTriad, .memoryTriadSingle: .gigabytesPerSecond
        case .memoryLatency: .nanoseconds
        case .diskSequentialQ8Read, .diskSequentialQ8Write, .diskSequentialQ1Read, .diskSequentialQ1Write,
             .diskRandomQ32Read, .diskRandomQ32Write, .diskRandomQ1Read, .diskRandomQ1Write: .megabytesPerSecond
        }
    }

    /// Latency is the only measurement where less is better.
    public var higherIsBetter: Bool { self != .memoryLatency }

    public static func tests(in category: BenchmarkCategory) -> [BenchmarkTestID] { allCases.filter { $0.category == category } }
}

public struct BenchmarkMeasurement: Codable, Equatable, Identifiable, Sendable {
    public var id: BenchmarkTestID { test }
    public let test: BenchmarkTestID
    public let value: Double
    /// Operations per second where the unit alone hides it (random disk tests).
    public var iops: Double?
    /// The line a standard asks for when the result is reported (CoreMark's "CoreMark 1.0 : …").
    public var standardReport: String?

    public init(test: BenchmarkTestID, value: Double, iops: Double? = nil, standardReport: String? = nil) {
        self.test = test
        self.value = value
        self.iops = iops
        self.standardReport = standardReport
    }
}

/// The hardware a result was measured on.
public struct BenchmarkDevice: Codable, Equatable, Sendable {
    /// `hw.model`, e.g. "Mac14,6".
    public var modelIdentifier: String
    /// `machdep.cpu.brand_string`, e.g. "Apple M1 Max".
    public var chip: String
    public var performanceCores: Int
    public var efficiencyCores: Int
    public var gpuName: String?
    public var gpuCores: Int?
    public var memoryBytes: UInt64
    public var systemVersion: String

    public init(modelIdentifier: String, chip: String, performanceCores: Int, efficiencyCores: Int, gpuName: String?,
                gpuCores: Int?, memoryBytes: UInt64, systemVersion: String) {
        self.modelIdentifier = modelIdentifier
        self.chip = chip
        self.performanceCores = performanceCores
        self.efficiencyCores = efficiencyCores
        self.gpuName = gpuName
        self.gpuCores = gpuCores
        self.memoryBytes = memoryBytes
        self.systemVersion = systemVersion
    }

    public var logicalCores: Int { performanceCores + efficiencyCores }
}

/// State that changes results and is worth seeing next to them.
public struct BenchmarkConditions: Codable, Equatable, Sendable {
    public enum PowerSource: String, Codable, Sendable { case adapter, battery, unknown }

    public var thermalStateAtStart: String
    public var thermalStateAtEnd: String
    public var lowPowerMode: Bool
    public var powerSource: PowerSource
    /// The highest macOS memory pressure level seen at the start or end (1 normal, 2 warning, 4 critical);
    /// nil in results saved before it was recorded.
    public var memoryPressureLevel: Int?

    public init(thermalStateAtStart: String, thermalStateAtEnd: String, lowPowerMode: Bool, powerSource: PowerSource,
                memoryPressureLevel: Int? = nil) {
        self.thermalStateAtStart = thermalStateAtStart
        self.thermalStateAtEnd = thermalStateAtEnd
        self.lowPowerMode = lowPowerMode
        self.powerSource = powerSource
        self.memoryPressureLevel = memoryPressureLevel
    }

    /// A Mac short of memory swaps and deschedules threads; memory bandwidth and latency then swing by
    /// multiples, so such runs are flagged like hot ones.
    public var underMemoryPressure: Bool { (memoryPressureLevel ?? 0) >= StressAnalysis.pressureWarning }

    /// Low Power Mode, battery power, a hot machine or memory pressure lower results; the UI flags such runs.
    public var mayLowerResults: Bool {
        lowPowerMode || powerSource == .battery || ["serious", "critical"].contains(thermalStateAtStart)
            || ["serious", "critical"].contains(thermalStateAtEnd) || underMemoryPressure
    }
}

/// Where and how much the disk test wrote.
public struct BenchmarkDiskTarget: Codable, Equatable, Sendable {
    public var volumeName: String
    public var volumePath: String
    public var fileSizeBytes: Int64
    /// How the drive was attached when measured (missing in results from before this was recorded).
    public var connection: DiskConnection?

    public init(volumeName: String, volumePath: String, fileSizeBytes: Int64, connection: DiskConnection? = nil) {
        self.volumeName = volumeName
        self.volumePath = volumePath
        self.fileSizeBytes = fileSizeBytes
        self.connection = connection
    }

    /// Sequential read as a share of what the connection allows, when both are known.
    public func linkUtilization(sequentialReadMegabytesPerSecond: Double) -> Double? {
        guard let link = connection?.linkBytesPerSecond, link > 0 else { return nil }
        return sequentialReadMegabytesPerSecond * 1e6 / link
    }
}

/// A disk measured in the same run besides the first one (the first is in `BenchmarkResult.measurements`).
public struct BenchmarkDiskRun: Codable, Equatable, Identifiable, Sendable {
    public var id: String { target.volumePath }
    public let target: BenchmarkDiskTarget
    public let measurements: [BenchmarkMeasurement]

    public init(target: BenchmarkDiskTarget, measurements: [BenchmarkMeasurement]) {
        self.target = target
        self.measurements = measurements
    }

    public func measurement(_ test: BenchmarkTestID) -> BenchmarkMeasurement? { measurements.first { $0.test == test } }
}

public struct BenchmarkResult: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let date: Date
    /// `BenchmarkSuite.version` when measured; scores are only compared within one version.
    public let suiteVersion: Int
    public let device: BenchmarkDevice
    public let conditions: BenchmarkConditions
    public let measurements: [BenchmarkMeasurement]
    public let diskTarget: BenchmarkDiskTarget?
    /// Other disks measured in the same run; nil in results from before several disks could be chosen.
    public let additionalDisks: [BenchmarkDiskRun]?
    public let durationSeconds: Double

    public init(id: UUID = UUID(), date: Date, suiteVersion: Int, device: BenchmarkDevice, conditions: BenchmarkConditions,
                measurements: [BenchmarkMeasurement], diskTarget: BenchmarkDiskTarget?, additionalDisks: [BenchmarkDiskRun]? = nil,
                durationSeconds: Double) {
        self.id = id
        self.date = date
        self.suiteVersion = suiteVersion
        self.device = device
        self.conditions = conditions
        self.measurements = measurements
        self.diskTarget = diskTarget
        self.additionalDisks = additionalDisks
        self.durationSeconds = durationSeconds
    }

    public func measurement(_ test: BenchmarkTestID) -> BenchmarkMeasurement? { measurements.first { $0.test == test } }

    public var categories: [BenchmarkCategory] {
        BenchmarkCategory.allCases.filter { category in measurements.contains { $0.test.category == category } }
    }
}

/// Errors a run reports to the person; details stay in the message, not in the log.
public enum BenchmarkError: Error, LocalizedError, Equatable {
    case cancelled
    case validationFailed(String)
    case gpuUnavailable
    case gpu(String)
    case notEnoughDiskSpace(needed: Int64, available: Int64)
    case diskTargetUnavailable(String)
    /// macOS refused access (the person declined the removable-volume prompt, or turned it off later).
    case diskAccessDenied(String)
    /// The volume's file system can't hold a file of the chosen size (FAT32: under 4 GiB).
    case fileTooLargeForVolume(String)
    case io(String)
    case notEnoughMemory

    public var errorDescription: String? {
        switch self {
        case .cancelled: String(localized: "Test durduruldu.")
        case let .validationFailed(detail): String(localized: "Sonuç doğrulanamadı: \(detail)")
        case .gpuUnavailable: String(localized: "Bu Mac’te Metal destekli bir GPU bulunamadı.")
        case let .gpu(detail): String(localized: "GPU testi tamamlanamadı: \(detail)")
        case let .notEnoughDiskSpace(needed, available):
            String(localized: "Disk testi için yeterli boş alan yok: \(ByteCountFormatter.string(fromByteCount: needed, countStyle: .file)) gerekiyor, \(ByteCountFormatter.string(fromByteCount: available, countStyle: .file)) boş.")
        case let .diskTargetUnavailable(name): String(localized: "\(name) birimine yazılamıyor.")
        case let .diskAccessDenied(name):
            String(localized: "macOS, \(name) diskine erişim izni vermedi. Sistem Ayarları › Gizlilik ve Güvenlik › Dosyalar ve Klasörler’de MacPocket için “Çıkarılabilir Birimler”i aç.")
        case let .fileTooLargeForVolume(name):
            String(localized: "\(name) diskinin dosya sistemi bu boyutta dosya tutamıyor; daha küçük bir test dosyası seç.")
        case let .io(detail): String(localized: "Disk testi tamamlanamadı: \(detail)")
        case .notEnoughMemory: String(localized: "Bellek testi için yeterli boş bellek yok.")
        }
    }
}
