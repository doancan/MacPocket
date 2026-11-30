import Foundation
import IOKit

/// Which logical CPUs are efficiency cores and which are performance cores, read from the system and not from a
/// table of chips, so a new Apple silicon generation (or an Intel Mac, which has only one kind) needs no change.
///
/// The index is the logical CPU index, the same order `SystemSnapshot.cpuCorePercents` uses.
public struct CPUTopology: Sendable, Equatable {
    public enum CoreKind: Sendable, Equatable {
        case efficiency
        case performance
    }

    public let kinds: [CoreKind]

    public init(kinds: [CoreKind]) { self.kinds = kinds }

    public var efficiencyCount: Int { kinds.filter { $0 == .efficiency }.count }
    public var performanceCount: Int { kinds.count - efficiencyCount }
    public var hasEfficiencyCores: Bool { efficiencyCount > 0 }

    /// A core the topology does not know (the snapshot has more entries than were read) counts as a performance core.
    public func kind(at index: Int) -> CoreKind { kinds.indices.contains(index) ? kinds[index] : .performance }

    /// The topology of this Mac, read once.
    public static let current = CPUTopology.read()

    // MARK: - Resolving

    /// Decides the kind of every logical CPU. In order of trust:
    /// 1. the cluster type each CPU reports in the device tree ("E" or "P"; any other letter is a performance kind);
    /// 2. the performance levels from `hw.perflevelN`: a level named "Efficiency" is the efficiency cores, and on
    ///    Apple silicon the system lists those CPUs first;
    /// 3. otherwise every CPU is a performance core.
    public static func resolve(logicalCPUCount: Int, clusterTypes: [String?], performanceLevels: [(name: String, cpuCount: Int)]) -> CPUTopology {
        let count = max(0, logicalCPUCount)
        if count > 0, clusterTypes.count == count, clusterTypes.allSatisfy({ $0 != nil }) {
            return CPUTopology(kinds: clusterTypes.map { $0?.uppercased() == "E" ? .efficiency : .performance })
        }
        let efficiency = performanceLevels.filter { $0.name.lowercased().contains("efficien") }.reduce(0) { $0 + $1.cpuCount }
        let efficient = min(max(0, efficiency), count)
        return CPUTopology(kinds: (0..<count).map { $0 < efficient ? .efficiency : .performance })
    }

    // MARK: - Reading

    static func read() -> CPUTopology {
        let count = ProcessInfo.processInfo.processorCount
        let clusterTypes = (0..<count).map { clusterType(ofCPU: $0) }
        return resolve(logicalCPUCount: count, clusterTypes: clusterTypes, performanceLevels: performanceLevels())
    }

    private static func clusterType(ofCPU index: Int) -> String? {
        let entry = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/cpus/cpu\(index)")
        guard entry != 0 else { return nil }
        defer { IOObjectRelease(entry) }
        guard let data = IORegistryEntryCreateCFProperty(entry, "cluster-type" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? Data else { return nil }
        let text = String(decoding: data.prefix { $0 != 0 }, as: UTF8.self)
        return text.isEmpty ? nil : text
    }

    private static func performanceLevels() -> [(name: String, cpuCount: Int)] {
        guard let levels = sysctlInt("hw.nperflevels"), levels > 0 else { return [] }
        return (0..<levels).compactMap { level in
            guard let name = sysctlString("hw.perflevel\(level).name"), let cpus = sysctlInt("hw.perflevel\(level).logicalcpu") else { return nil }
            return (name, cpus)
        }
    }

    private static func sysctlInt(_ name: String) -> Int? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname(name, &value, &size, nil, 0) == 0 ? Int(value) : nil
    }

    private static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self)
    }
}
