import Darwin
import Foundation

/// How much a tool's folder holds, as far as it could be measured. Only a known size may be planned with: a
/// partial or unknown one would understate what the copy needs.
public enum DeveloperStorageSize: Equatable, Sendable {
    /// Not measured yet, or the measurement could not read anything.
    case unknown
    case known(Int64)
    /// A lower bound: the time or entry budget ran out, or parts of the folder could not be read.
    case partial(Int64)

    public var knownBytes: Int64? {
        if case .known(let bytes) = self { return bytes }
        return nil
    }

    public var lowerBound: Int64? {
        switch self {
        case .known(let bytes), .partial(let bytes): bytes
        case .unknown: nil
        }
    }
}

/// Reads sizes and drive speed for the developer storage page. Both run synchronously; call them off the main
/// actor.
public enum DeveloperStorageMeasurements {
    /// The allocated size of a folder, or nil when it does not exist. Bounded in time; a walk that does not
    /// finish gives a partial size, never a known one.
    public static func size(of path: String, maximumDuration: TimeInterval = 60) -> DeveloperStorageSize? {
        size(of: path, control: StorageScanControl(maximumDuration: maximumDuration))
    }

    /// The same, with a control the caller can cancel; a cancelled walk gives a partial or unknown size.
    public static func size(of path: String, control: StorageScanControl) -> DeveloperStorageSize? {
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        return size(from: DirectorySizer.measure(path, control: control, links: HardLinkRegistry()))
    }

    /// Default time limit of one folder measurement.
    public static let sizeTimeLimit: TimeInterval = 60

    static func size(from measurement: StorageMeasurement) -> DeveloperStorageSize {
        if measurement.complete { return .known(measurement.allocatedBytes) }
        return measurement.allocatedBytes > 0 ? .partial(measurement.allocatedBytes) : .unknown
    }

    public static let speedTestBytes = 256 << 20
    static let speedTestBlock = 8 << 20
    static let speedTestFilePrefix = ".macpocket-speed-test-"

    /// Sequential write speed of the volume at `mountPath`, in bytes per second: a 256 MB file written past
    /// the cache, flushed and removed. Nil when the volume cannot be written. The file has a name of its own and
    /// is created exclusively without following links, and must be a regular file on the volume itself, so
    /// nothing planted on the drive can make this write somewhere else.
    public static func writeSpeed(of mountPath: String, bytes: Int = speedTestBytes) -> Double? {
        var volume = stat()
        guard stat(mountPath, &volume) == 0 else { return nil }
        let path = mountPath + "/" + speedTestFilePrefix + UUID().uuidString
        let descriptor = open(path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { return nil }
        defer {
            close(descriptor)
            unlink(path)
        }
        var file = stat()
        guard fstat(descriptor, &file) == 0, file.st_mode & S_IFMT == S_IFREG, file.st_dev == volume.st_dev else { return nil }
        _ = fcntl(descriptor, F_NOCACHE, 1)
        let block = randomBlock()
        let started = DispatchTime.now().uptimeNanoseconds
        var written = 0
        while written < bytes {
            let count = block.withUnsafeBytes { write(descriptor, $0.baseAddress, min(speedTestBlock, bytes - written)) }
            guard count > 0 else { return nil }
            written += count
        }
        guard fcntl(descriptor, F_FULLFSYNC) == 0 || fsync(descriptor) == 0 else { return nil }
        let seconds = Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000_000
        return seconds > 0 ? Double(written) / seconds : nil
    }

    /// Random content, so compressing controllers do not flatter the result.
    static func randomBlock() -> [UInt8] {
        var block = [UInt8](repeating: 0, count: speedTestBlock)
        block.withUnsafeMutableBytes { arc4random_buf($0.baseAddress, $0.count) }
        return block
    }
}
