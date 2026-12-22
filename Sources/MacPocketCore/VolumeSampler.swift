import Foundation
import Darwin
import Synchronization

/// A file system from the kernel's mount table.
struct MountEntry: Equatable, Sendable {
    let path: String
    /// False for network file systems (SMB, NFS, AFP, WebDAV), whose reads wait on a server that may not answer.
    let isLocal: Bool
}

/// What one capacity read of a mounted volume reports.
struct VolumeSpace: Equatable, Sendable {
    let name: String
    let totalBytes: Int64
    let availableBytes: Int64
}

/// The system calls behind the volume list, replaceable in tests.
struct VolumeAccess: Sendable {
    /// Browsable mounts, read without asking any file system.
    var mounts: @Sendable () -> [MountEntry]
    /// Name, total and available bytes; nil when the volume cannot be read.
    var capacity: @Sendable (_ path: String) -> VolumeSpace?
    /// Finder's "important usage" free space, which includes purgeable data. Costly: the system sizes purgeable data.
    var importantAvailable: @Sendable (_ path: String) -> Int64?

    static let live = VolumeAccess(
        mounts: MountTable.browsable,
        capacity: { path in
            let keys: Set<URLResourceKey> = [.volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey]
            let url = URL(fileURLWithPath: path, isDirectory: true)
            guard let values = try? url.resourceValues(forKeys: keys),
                  let total = values.volumeTotalCapacity, let available = values.volumeAvailableCapacity,
                  total > 0 else { return nil }
            return VolumeSpace(name: values.volumeName ?? url.lastPathComponent,
                                  totalBytes: Int64(total), availableBytes: Int64(available))
        },
        importantAvailable: { path in
            (try? URL(fileURLWithPath: path, isDirectory: true)
                .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
                .volumeAvailableCapacityForImportantUsage
        })
}

enum MountTable {
    /// The mounts Finder shows (what `.skipHiddenVolumes` keeps). MNT_NOWAIT returns the kernel's cached mount
    /// list, so a network share that stopped answering is not asked; "/" stands in when the list cannot be read.
    static func browsable() -> [MountEntry] {
        let count = getfsstat(nil, 0, MNT_NOWAIT)
        guard count > 0 else { return [MountEntry(path: "/", isLocal: true)] }
        var entries = Array<statfs>(repeating: .init(), count: Int(count))
        let filled = entries.withUnsafeMutableBufferPointer { buffer in
            getfsstat(buffer.baseAddress, Int32(buffer.count * MemoryLayout<statfs>.stride), MNT_NOWAIT)
        }
        guard filled > 0 else { return [MountEntry(path: "/", isLocal: true)] }
        return entries.prefix(Int(filled)).compactMap { entry in
            var mountPoint = entry.f_mntonname
            let path = withUnsafeBytes(of: &mountPoint) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
            return volume(path: path, flags: entry.f_flags)
        }
    }

    /// Nil for mounts hidden from the user (the system's own APFS volumes, devfs, autofs).
    static func volume(path: String, flags: UInt32) -> MountEntry? {
        guard flags & UInt32(MNT_DONTBROWSE) == 0 else { return nil }
        return MountEntry(path: path, isLocal: flags & UInt32(MNT_LOCAL) != 0)
    }
}

/// Free space of a volume as Finder reports it: available plus purgeable, never above the total.
private func volumeSnapshot(_ capacity: VolumeSpace, path: String, purgeableBytes: Int64) -> VolumeSnapshot {
    VolumeSnapshot(name: capacity.name, path: path, totalBytes: capacity.totalBytes,
                   availableBytes: min(capacity.totalBytes, capacity.availableBytes + purgeableBytes))
}

private func purgeableBytes(importantAvailable: Int64?, available: Int64) -> Int64 {
    max(0, (importantAvailable ?? 0) - available)
}

/// The volume list for each system snapshot. Local volumes are read on every sample. Network shares never are:
/// a share whose server went away (a sleeping NAS, a dropped VPN) can hold a read for minutes, which would stop
/// every other reading of the monitor. `NetworkVolumeReads` reads them on threads of their own.
struct VolumeSampler {
    private let access: VolumeAccess
    private let shares: NetworkVolumeReads
    /// Purgeable space per local volume. The "important usage" query is far costlier than the other capacity
    /// keys, so it is refreshed at most once a minute.
    private var purgeableCache: [String: (bytes: Int64, measuredAt: Date)] = [:]
    private static let purgeableRefreshInterval: TimeInterval = 60

    init(access: VolumeAccess, shares: NetworkVolumeReads) {
        self.access = access
        self.shares = shares
    }

    mutating func sample(now: Date) -> [VolumeSnapshot] {
        let mounts = access.mounts()
        let local = mounts.filter(\.isLocal).compactMap { readLocal($0.path, now: now) }
        let remote = shares.volumes(at: mounts.filter { !$0.isLocal }.map(\.path), now: now)
        return (local + remote).sorted { $0.path < $1.path }
    }

    private mutating func readLocal(_ path: String, now: Date) -> VolumeSnapshot? {
        guard let capacity = access.capacity(path) else { return nil }
        var purgeable = purgeableCache[path]
        if purgeable == nil || now.timeIntervalSince(purgeable!.measuredAt) >= Self.purgeableRefreshInterval {
            purgeable = (purgeableBytes(importantAvailable: access.importantAvailable(path),
                                        available: capacity.availableBytes), now)
            purgeableCache[path] = purgeable
        }
        return volumeSnapshot(capacity, path: path, purgeableBytes: purgeable?.bytes ?? 0)
    }
}

/// Network share capacities, read away from the sampler. A sample returns what the last read found and starts a
/// new read when one is due. A share has at most one read in flight: one that never returns (a hard NFS mount)
/// holds a single thread and is not retried until it does.
final class NetworkVolumeReads: Sendable {
    private struct Share {
        var volume: VolumeSnapshot?
        var readAt: Date?
        /// Set while a read is in flight.
        var startedAt: Date?
    }

    /// How often a share is read.
    static let refreshInterval: TimeInterval = 30
    /// A read in flight longer than this means the share is not answering; its last numbers are no longer shown.
    static let answerLimit: TimeInterval = 10

    private let read: @Sendable (_ path: String) -> VolumeSnapshot?
    private let readStored: @Sendable (_ path: String) -> Void
    private let shares = Mutex<[String: Share]>([:])

    /// - Parameter readStored: Called after a read's result is stored, so tests can wait for it.
    init(access: VolumeAccess, readStored: @escaping @Sendable (_ path: String) -> Void = { _ in }) {
        // A share's capacity is read with the same keys as a local volume's, so its free space is unchanged.
        read = { path in
            guard let capacity = access.capacity(path) else { return nil }
            let purgeable = purgeableBytes(importantAvailable: access.importantAvailable(path),
                                           available: capacity.availableBytes)
            return volumeSnapshot(capacity, path: path, purgeableBytes: purgeable)
        }
        self.readStored = readStored
    }

    /// The shares at `paths` that answered their last read, starting the reads that are due. Never waits for one.
    func volumes(at paths: [String], now: Date) -> [VolumeSnapshot] {
        let (volumes, due) = shares.withLock { shares in
            // A share that was unmounted is forgotten, unless its read is still out: keeping that one stops a
            // remount of the same path from starting a second read next to it.
            shares = shares.filter { paths.contains($0.key) || $0.value.startedAt != nil }
            var volumes: [VolumeSnapshot] = []
            var due: [String] = []
            for path in paths {
                var share = shares[path] ?? Share()
                if let startedAt = share.startedAt {
                    if now.timeIntervalSince(startedAt) < Self.answerLimit, let volume = share.volume {
                        volumes.append(volume)
                    }
                    continue
                }
                // A clock set back makes the age negative: read again instead of waiting for the clock to catch up.
                if share.readAt.map({ let age = now.timeIntervalSince($0); return age >= Self.refreshInterval || age < 0 }) ?? true {
                    share.startedAt = now
                    shares[path] = share
                    due.append(path)
                }
                if let volume = share.volume { volumes.append(volume) }
            }
            return (volumes, due)
        }
        for path in due {
            // A thread of its own rather than a dispatch or Swift task thread: a read that never returns parks only it.
            let thread = Thread { [self] in store(read(path), for: path) }
            thread.name = "MacPocket network volume read"
            thread.qualityOfService = .utility
            thread.start()
        }
        return volumes
    }

    private func store(_ volume: VolumeSnapshot?, for path: String) {
        shares.withLock { shares in
            let startedAt = shares[path]?.startedAt
            shares[path] = Share(volume: volume, readAt: startedAt, startedAt: nil)
        }
        readStored(path)
    }
}
