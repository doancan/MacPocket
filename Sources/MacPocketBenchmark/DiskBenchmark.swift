import MacPocketCore
import Foundation
import Synchronization

/// A mounted volume the disk test can write to.
public struct DiskBenchmarkVolume: Codable, Equatable, Identifiable, Sendable {
    public var id: String { path }
    public let name: String
    /// Mount point; "/" for the startup disk.
    public let path: String
    public let availableBytes: Int64
    public let totalBytes: Int64
    public let isInternal: Bool
    /// How the drive is attached; nil when it couldn't be read.
    public let connection: DiskConnection?

    public init(name: String, path: String, availableBytes: Int64, totalBytes: Int64, isInternal: Bool,
                connection: DiskConnection? = nil) {
        self.name = name
        self.path = path
        self.availableBytes = availableBytes
        self.totalBytes = totalBytes
        self.isInternal = isInternal
        self.connection = connection
    }

    /// The disks a run measures: the chosen ones attached now, in list order. When none of them is attached (an
    /// external drive unplugged), the first listed disk, the startup disk, stands in without becoming a choice.
    /// With nothing chosen, nothing is measured.
    public static func measured(chosen: Set<String>, in available: [DiskBenchmarkVolume]) -> [DiskBenchmarkVolume] {
        let present = available.filter { chosen.contains($0.path) }
        guard present.isEmpty, !chosen.isEmpty, let first = available.first else { return present }
        return [first]
    }

    /// The saved choice after `volume` is ticked or unticked in the list. While the startup disk only stands in for an
    /// unplugged choice it is ticked on screen, so the toggle starts from what is shown and replaces the saved choice;
    /// otherwise unticking it would do nothing.
    public static func choice(afterSetting volume: DiskBenchmarkVolume, to on: Bool, chosen: Set<String>,
                              in available: [DiskBenchmarkVolume]) -> Set<String> {
        let hasPresent = available.contains { chosen.contains($0.path) }
        var result = hasPresent ? chosen : Set(measured(chosen: chosen, in: available).map(\.path))
        if on { result.insert(volume.path) } else { result.remove(volume.path) }
        return result
    }

    /// Lists local, writable volumes: the startup disk first, then others by name. Disk images, network
    /// shares and read-only media are left out.
    public static func available() -> [DiskBenchmarkVolume] {
        let keys: [URLResourceKey] = [.volumeLocalizedNameKey, .volumeAvailableCapacityForImportantUsageKey,
                                      .volumeAvailableCapacityKey, .volumeTotalCapacityKey, .volumeIsLocalKey,
                                      .volumeIsReadOnlyKey, .volumeIsInternalKey, .volumeIsRootFileSystemKey]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        let volumes = urls.compactMap { url -> DiskBenchmarkVolume? in
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.volumeIsLocal == true else { return nil }
            let isRoot = values.volumeIsRootFileSystem == true || url.path == "/"
            // The sealed system volume is read-only; the test file then goes to the writable data volume.
            guard isRoot || values.volumeIsReadOnly != true, isRoot || access(url.path, W_OK) == 0 else { return nil }
            let available = DiskBenchmark.freeBytes(important: values.volumeAvailableCapacityForImportantUsage,
                                                     plain: values.volumeAvailableCapacity)
            let path = isRoot ? "/" : url.path
            let connection = DiskConnection.read(volumePath: path)
            // Disk images are files on another drive; measuring them says little about either.
            if connection?.deviceModel == "Disk Image" { return nil }
            return DiskBenchmarkVolume(name: values.volumeLocalizedName ?? url.lastPathComponent, path: path,
                                       availableBytes: available, totalBytes: Int64(values.volumeTotalCapacity ?? 0),
                                       isInternal: values.volumeIsInternal ?? isRoot, connection: connection)
        }
        return volumes.sorted { lhs, rhs in
            if (lhs.path == "/") != (rhs.path == "/") { return lhs.path == "/" }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }
}

/// One CrystalDiskMark-style test: block size, queue depth and access pattern.
public struct DiskTestProfile: Equatable, Sendable {
    public let read: BenchmarkTestID
    public let write: BenchmarkTestID
    public let blockBytes: Int
    /// Requests kept in flight. macOS has no asynchronous submission queue for files, so the depth is the
    /// number of threads each issuing one request at a time.
    public let queueDepth: Int
    public let sequential: Bool

    /// "SEQ1M Q8T1": the label CrystalDiskMark and AmorphousDiskMark use, so results line up with theirs.
    public var label: String { "\(sequential ? "SEQ1M" : "RND4K") Q\(queueDepth)T1" }

    public static let all: [DiskTestProfile] = [
        DiskTestProfile(read: .diskSequentialQ8Read, write: .diskSequentialQ8Write, blockBytes: 1 << 20, queueDepth: 8, sequential: true),
        DiskTestProfile(read: .diskSequentialQ1Read, write: .diskSequentialQ1Write, blockBytes: 1 << 20, queueDepth: 1, sequential: true),
        DiskTestProfile(read: .diskRandomQ32Read, write: .diskRandomQ32Write, blockBytes: 4_096, queueDepth: 32, sequential: false),
        DiskTestProfile(read: .diskRandomQ1Read, write: .diskRandomQ1Write, blockBytes: 4_096, queueDepth: 1, sequential: false),
    ]

    public static func profile(for test: BenchmarkTestID) -> DiskTestProfile? { all.first { $0.read == test || $0.write == test } }
}

/// Disk throughput by CrystalDiskMark's method: a test file of incompressible data, uncached reads and
/// writes (`F_NOCACHE`), writes flushed to the device (`F_FULLFSYNC`) inside the timed window.
public struct DiskBenchmark: Sendable {
    public static let fileSizeChoices: [Int64] = [256 << 20, 1 << 30, 4 << 30]
    public static let defaultFileSize: Int64 = 1 << 30
    /// Free space left untouched beyond the test file, so the test can't fill a nearly full disk.
    public static let defaultReserveBytes: Int64 = 2 << 30
    static let fileName = "MacPocket-benchmark.tmp"

    public var volume: DiskBenchmarkVolume
    public var fileSizeBytes: Int64
    /// Upper bound per test; sequential tests usually end earlier, at their write budget.
    public var secondsPerTest: Double
    /// Idle time before each test, as CrystalDiskMark's interval: an SSD still cleaning up after the previous
    /// test's writes would otherwise score several times lower on the next one.
    public var pauseBetweenTests: Double
    public var reserveBytes: Int64
    /// Where the test file goes; defaults to a folder on `volume`. Tests point it at a temporary folder.
    public var directoryOverride: URL?

    public init(volume: DiskBenchmarkVolume, fileSizeBytes: Int64 = DiskBenchmark.defaultFileSize, secondsPerTest: Double = 4,
                pauseBetweenTests: Double = 3, reserveBytes: Int64 = DiskBenchmark.defaultReserveBytes, directoryOverride: URL? = nil) {
        self.volume = volume
        self.fileSizeBytes = fileSizeBytes
        self.secondsPerTest = secondsPerTest
        self.pauseBetweenTests = pauseBetweenTests
        self.reserveBytes = reserveBytes
        self.directoryOverride = directoryOverride
    }

    /// Free space a run needs on the volume.
    public var requiredFreeBytes: Int64 { fileSizeBytes + reserveBytes }

    /// Writes allowed per write test, as multiples of the file: the price of a stable sequential reading,
    /// kept bounded to spare the SSD.
    static func writeBudget(for profile: DiskTestProfile, fileSize: Int64) -> Int64 {
        profile.sequential ? fileSize * 2 : fileSize
    }

    /// The most a run writes: the file itself plus every write test's budget.
    public var maximumBytesWritten: Int64 {
        fileSizeBytes + DiskTestProfile.all.reduce(0) { $0 + Self.writeBudget(for: $1, fileSize: fileSizeBytes) }
    }

    /// The test folder: the user's temporary folder on the startup disk (always on the data volume), a
    /// hidden folder at the root of any other volume.
    public var directory: URL {
        if let directoryOverride { return directoryOverride }
        if volume.path == "/" { return FileManager.default.temporaryDirectory.appending(path: "MacPocketBenchmark", directoryHint: .isDirectory) }
        return URL(fileURLWithPath: volume.path).appending(path: ".MacPocketBenchmark", directoryHint: .isDirectory)
    }

    public func run(stop: BenchmarkStop, progress: @escaping BenchmarkProgressHandler) async throws -> [BenchmarkMeasurement] {
        let configuration = self
        return try await BenchmarkThreads.run { try configuration.runBlocking(stop: stop, progress: progress) }
    }

    func runBlocking(stop: BenchmarkStop, progress: BenchmarkProgressHandler) throws -> [BenchmarkMeasurement] {
        let directory = self.directory
        // A drive unplugged since it was listed: creating the folder would fail with EACCES on /Volumes and
        // be mistaken for a declined permission.
        guard directoryOverride != nil || volume.path == "/" || FileManager.default.fileExists(atPath: volume.path) else {
            throw BenchmarkError.diskTargetUnavailable(volume.name)
        }
        // On an external volume the first write asks for permission; macOS holds this call until answered.
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch let error as CocoaError where error.code == .fileWriteNoPermission {
            throw BenchmarkError.diskAccessDenied(volume.name)
        } catch let error as NSError where error.domain == NSPOSIXErrorDomain && [EPERM, EACCES].contains(Int32(error.code)) {
            throw BenchmarkError.diskAccessDenied(volume.name)
        }
        let fileURL = directory.appending(path: Self.fileName)
        // A run that crashed or was force-quit leaves its file behind; this is the only file the folder holds.
        try? FileManager.default.removeItem(at: fileURL)
        defer {
            try? FileManager.default.removeItem(at: fileURL)
            // rmdir, not a recursive delete: it leaves the folder alone if anything else ever ends up in it.
            rmdir(directory.path)
        }
        let available = Self.availableBytes(at: directory) ?? volume.availableBytes
        guard available >= requiredFreeBytes else {
            throw BenchmarkError.notEnoughDiskSpace(needed: requiredFreeBytes, available: available)
        }
        // FAT32 tops out one byte short of 4 GiB; finding out after writing 4 GB would waste the whole fill.
        if let maximum = try? directory.resourceValues(forKeys: [.volumeMaximumFileSizeKey]).volumeMaximumFileSize,
           Int64(maximum) < fileSizeBytes {
            throw BenchmarkError.fileTooLargeForVolume(volume.name)
        }
        let file = try TestFile(url: fileURL, volumeName: volume.name)
        // The open descriptor keeps the file usable; without a name, a crash or force quit can't leave
        // gigabytes behind — the system frees the space when the descriptor closes. The deferred removal above
        // covers file systems that refuse to unlink an open file.
        unlink(fileURL.path)
        try file.fill(size: fileSizeBytes, stop: stop) { progress(.preparing(.disk, $0)) }

        var results: [BenchmarkMeasurement] = []
        // All reads first, then all writes, as CrystalDiskMark does: writes leave the SSD busy with garbage
        // collection, which would lower the reads that follow.
        for write in [false, true] {
            for profile in DiskTestProfile.all {
                // The settling pause belongs to the test, so progress shows it as running rather than idle.
                let test = write ? profile.write : profile.read
                progress(.started(test))
                try Self.pause(pauseBetweenTests, stop: stop)
                let measurement = try bestOfPasses(profile, write: write, file: file, stop: stop)
                results.append(measurement)
                progress(.finished(measurement))
            }
        }
        return results
    }

    /// Passes per test. CrystalDiskMark also reports the best of several passes: one pass can land on the SSD
    /// while it is still cleaning up. The passes share the test's time and write budget, so this writes no more.
    static let passes = 3

    func bestOfPasses(_ profile: DiskTestProfile, write: Bool, file: TestFile, stop: BenchmarkStop) throws -> BenchmarkMeasurement {
        let budget = write ? Self.writeBudget(for: profile, fileSize: fileSizeBytes) / Int64(Self.passes) : Int64.max
        var best: BenchmarkMeasurement?
        for pass in 0..<Self.passes {
            if pass > 0 { try Self.pause(min(pauseBetweenTests, 0.5), stop: stop) }
            let measurement = try measure(profile, write: write, file: file, seconds: secondsPerTest / Double(Self.passes),
                                          budget: budget, stop: stop)
            if measurement.value > best?.value ?? 0 { best = measurement }
        }
        guard let best else { throw BenchmarkError.io(String(localized: "hiç işlem tamamlanmadı")) }
        return best
    }

    func measure(_ profile: DiskTestProfile, write: Bool, file: TestFile, seconds: Double, budget: Int64,
                 stop: BenchmarkStop) throws -> BenchmarkMeasurement {
        let blocks = max(1, fileSizeBytes / Int64(profile.blockBytes))
        let issued = Atomic<Int64>(0)
        let failure = Mutex<String?>(nil)
        let operations = ThreadSlots(threads: profile.queueDepth, initial: 0)
        let depth = profile.queueDepth
        let barrier = StartBarrier(parties: depth)
        BlockingThreads.run(depth) { worker in
            let buffer = IOBuffer(bytes: profile.blockBytes)
            let deadline = barrier.arriveAndWait() + seconds
            guard let buffer else {
                failure.withLock { $0 = $0 ?? String(localized: "bellek ayrılamadı") }
                return
            }
            // Sequential workers each stream through their own slice of the file; the last takes the remainder.
            // A file with fewer blocks than workers leaves the extra workers idle.
            let sliceBlocks = max(1, blocks / Int64(depth))
            let sliceStart = Int64(worker) * sliceBlocks
            let sliceEnd = worker == depth - 1 ? blocks : min(blocks, sliceStart + sliceBlocks)
            if profile.sequential, sliceStart >= sliceEnd { return }
            var cursor = sliceStart
            var random = UInt64(worker + 1) &* 0x9E3779B97F4A7C15
            var completed = 0
            while BenchmarkClock.now() < deadline, !stop.isRequested {
                let block: Int64
                if profile.sequential {
                    block = cursor
                    cursor = cursor + 1 < sliceEnd ? cursor + 1 : sliceStart
                } else {
                    random ^= random << 13; random ^= random >> 7; random ^= random << 17
                    block = Int64(random % UInt64(blocks))
                }
                if write {
                    guard issued.wrappingAdd(Int64(profile.blockBytes), ordering: .relaxed).newValue <= budget else { break }
                }
                let offset = block * Int64(profile.blockBytes)
                if let error = write ? file.write(buffer, at: offset) : file.read(into: buffer, at: offset) {
                    failure.withLock { $0 = $0 ?? error }
                    break
                }
                completed += 1
            }
            operations.set(completed, for: worker)
        }
        if write, let error = file.flush() { failure.withLock { $0 = $0 ?? error } }
        let elapsed = BenchmarkClock.now() - (barrier.startTime ?? BenchmarkClock.now())
        try stop.check()
        if let error = failure.withLock({ $0 }) { throw BenchmarkError.io(error) }
        let count = operations.all.reduce(0, +)
        guard count > 0, elapsed > 0 else { throw BenchmarkError.io(String(localized: "hiç işlem tamamlanmadı")) }
        let bytes = Double(count) * Double(profile.blockBytes)
        return BenchmarkMeasurement(test: write ? profile.write : profile.read, value: bytes / elapsed / 1e6,
                                    iops: profile.sequential ? nil : Double(count) / elapsed)
    }

    /// Sleeps in short steps so a stop request is honoured promptly.
    static func pause(_ seconds: Double, stop: BenchmarkStop) throws {
        let deadline = BenchmarkClock.now() + seconds
        while BenchmarkClock.now() < deadline {
            try stop.check()
            usleep(50_000)
        }
        try stop.check()
    }

    static func availableBytes(at url: URL) -> Int64? {
        guard let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        else { return nil }
        return freeBytes(important: values.volumeAvailableCapacityForImportantUsage, plain: values.volumeAvailableCapacity)
    }

    /// Some file systems (exFAT and FAT32 among them) report 0 rather than nothing for the "important usage"
    /// capacity, so the larger of the two readings is the free space.
    static func freeBytes(important: Int64?, plain: Int?) -> Int64 {
        max(important ?? 0, Int64(plain ?? 0))
    }
}

/// The open test file. All I/O bypasses the unified buffer cache.
final class TestFile: Sendable {
    let descriptor: Int32

    init(url: URL, volumeName: String) throws {
        descriptor = open(url.path, O_CREAT | O_RDWR | O_TRUNC | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else {
            throw [EPERM, EACCES].contains(errno) ? BenchmarkError.diskAccessDenied(volumeName) : BenchmarkError.diskTargetUnavailable(volumeName)
        }
        // Throwing after every property is set still runs deinit, which closes the descriptor.
        guard fcntl(descriptor, F_NOCACHE, 1) == 0 else { throw BenchmarkError.io(String(cString: strerror(errno))) }
    }

    deinit { close(descriptor) }

    /// Writes the whole file once with incompressible data, then flushes it to the device.
    func fill(size: Int64, stop: BenchmarkStop, progress: (Double) -> Void) throws {
        let chunk = 8 << 20
        guard let buffer = IOBuffer(bytes: chunk) else { throw BenchmarkError.notEnoughMemory }
        var written: Int64 = 0
        while written < size {
            try stop.check()
            let length = Int(min(Int64(chunk), size - written))
            if let error = write(buffer, at: written, length: length) { throw BenchmarkError.io(error) }
            written += Int64(length)
            progress(Double(written) / Double(size))
        }
        if let error = flush() { throw BenchmarkError.io(error) }
    }

    /// Returns an error description, or nil on success.
    func write(_ buffer: IOBuffer, at offset: Int64, length: Int? = nil) -> String? {
        let length = length ?? buffer.bytes
        let result = pwrite(descriptor, buffer.pointer, length, off_t(offset))
        if result < 0 { return String(cString: strerror(errno)) }
        return result == length ? nil : String(localized: "eksik yazma")
    }

    func read(into buffer: IOBuffer, at offset: Int64) -> String? {
        let result = pread(descriptor, buffer.pointer, buffer.bytes, off_t(offset))
        if result < 0 { return String(cString: strerror(errno)) }
        return result == buffer.bytes ? nil : String(localized: "eksik okuma")
    }

    /// Asks the drive to write its cache to permanent storage, as a real save would.
    /// Commits writes to the drive itself. Some local file systems (FUSE and NTFS drivers among them) don't
    /// support F_FULLFSYNC; plain fsync is the most they offer, and failing the whole disk over it helps no one.
    func flush() -> String? {
        if fcntl(descriptor, F_FULLFSYNC) == 0 { return nil }
        let fullSyncError = errno
        guard fullSyncError == ENOTSUP || fullSyncError == ENOTTY || fullSyncError == EINVAL else { return String(cString: strerror(fullSyncError)) }
        return fsync(descriptor) == 0 ? nil : String(cString: strerror(errno))
    }
}

/// Page-aligned, randomly filled I/O buffer: uncached transfers need alignment, and random bytes stop a
/// compressing controller from inflating write speeds.
final class IOBuffer {
    let pointer: UnsafeMutableRawPointer
    let bytes: Int

    init?(bytes: Int) {
        var pointer: UnsafeMutableRawPointer?
        guard posix_memalign(&pointer, 16_384, bytes) == 0, let pointer else { return nil }
        arc4random_buf(pointer, bytes)
        self.pointer = pointer
        self.bytes = bytes
    }

    deinit { free(pointer) }
}

/// Dedicated threads for blocking I/O. GCD caps `concurrentPerform` at the CPU count, which would cap the
/// queue depth of the Q32 test.
enum BlockingThreads {
    static func run(_ count: Int, _ body: @escaping @Sendable (Int) -> Void) {
        let group = DispatchGroup()
        for index in 0..<count {
            group.enter()
            let thread = Thread {
                body(index)
                group.leave()
            }
            thread.qualityOfService = .userInitiated
            thread.start()
        }
        group.wait()
    }
}
