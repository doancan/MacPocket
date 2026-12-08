import Darwin
import Foundation

/// Reads sizes and drive speed for the developer storage page. Both run synchronously; call them off the main
/// actor.
public enum DeveloperStorageMeasurements {
    /// The allocated size of a folder, or nil when it does not exist. Bounded in time; a partial result is
    /// still a useful lower bound.
    public static func size(of path: String, maximumDuration: TimeInterval = 60) -> Int64? {
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        let control = StorageScanControl(maximumDuration: maximumDuration)
        return DirectorySizer.measure(path, control: control, links: HardLinkRegistry()).allocatedBytes
    }

    public static let speedTestBytes = 256 << 20
    static let speedTestBlock = 8 << 20
    static let speedTestFileName = ".macpocket-speed-test"

    /// Sequential write speed of the volume at `mountPath`, in bytes per second: a 256 MB file written past
    /// the cache, flushed and removed. Nil when the volume cannot be written.
    public static func writeSpeed(of mountPath: String, bytes: Int = speedTestBytes) -> Double? {
        let path = mountPath + "/" + speedTestFileName
        let descriptor = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
        guard descriptor >= 0 else { return nil }
        defer {
            close(descriptor)
            unlink(path)
        }
        _ = fcntl(descriptor, F_NOCACHE, 1)
        var block = [UInt8](repeating: 0, count: speedTestBlock)
        // Random-looking content, so compressing controllers do not flatter the result.
        for index in block.indices { block[index] = UInt8(truncatingIfNeeded: index &* 2_654_435_761 >> 13) }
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
}
