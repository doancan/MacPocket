import Darwin
import Foundation

/// What a volume's role means for the overview: the Data volume holds the user's files (measured by walking
/// them); every other role is system-owned and reported exactly by APFS.
public enum APFSVolumeRole: String, Codable, Sendable, CaseIterable {
    case system, data, preboot, recovery, vm, other

    init(roles: [String]) {
        for (name, role) in [("System", APFSVolumeRole.system), ("Data", .data), ("Preboot", .preboot),
                             ("Recovery", .recovery), ("VM", .vm)] where roles.contains(name) {
            self = role
            return
        }
        self = .other
    }
}

public struct APFSVolumeUsage: Codable, Sendable, Equatable {
    public let name: String
    public let role: APFSVolumeRole
    /// Space the volume consumes (`CapacityInUse`).
    public let bytes: Int64
}

/// Per-volume consumption of one APFS container, as `diskutil apfs list` reports it.
public struct APFSContainerUsage: Codable, Sendable, Equatable {
    public let container: String
    public let volumes: [APFSVolumeUsage]

    public func bytes(_ role: APFSVolumeRole) -> Int64 { volumes.filter { $0.role == role }.reduce(0) { $0 + $1.bytes } }

    /// Everything except the Data volume: space the user's own files never account for.
    public var systemSideBytes: Int64 { volumes.filter { $0.role != .data }.reduce(0) { $0 + $1.bytes } }

    /// The system-owned roles that use space, in display order.
    public var systemSideRows: [(role: APFSVolumeRole, bytes: Int64)] {
        APFSVolumeRole.allCases.filter { $0 != .data }.map { ($0, bytes($0)) }.filter { $0.1 > 0 }
    }
}

/// Reads the APFS container that holds a volume. Read-only: `diskutil apfs list` never changes anything.
public enum APFSContainerReader {
    static let timeout: TimeInterval = 15

    /// The container of the volume mounted at `path`, or nil when it is not APFS or `diskutil` fails; the
    /// overview then simply lacks the exact rows.
    public static func read(volumeAt path: String, execute: USBEject.Execute? = nil) async -> APFSContainerUsage? {
        guard let device = deviceIdentifier(mountedAt: path) else { return nil }
        return await read(device: device, execute: execute)
    }

    static func read(device: String, execute: USBEject.Execute? = nil) async -> APFSContainerUsage? {
        let run = execute ?? USBEject.execute
        guard let result = try? await run("/usr/sbin/diskutil", ["apfs", "list", "-plist"], timeout),
              result.status == 0 else { return nil }
        return parse(Data(result.output.utf8), device: device)
    }

    /// BSD name (`disk3s3`) of the volume mounted at `path`.
    static func deviceIdentifier(mountedAt path: String) -> String? {
        var info = statfs()
        guard statfs(path, &info) == 0 else { return nil }
        let name = withUnsafePointer(to: &info.f_mntfromname) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
        }
        return name.hasPrefix("/dev/") ? String(name.dropFirst(5)) : nil
    }

    static func parse(_ data: Data, device: String) -> APFSContainerUsage? {
        guard let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let containers = root["Containers"] as? [[String: Any]] else { return nil }
        for container in containers {
            let volumes = container["Volumes"] as? [[String: Any]] ?? []
            guard volumes.contains(where: { $0["DeviceIdentifier"] as? String == device }) else { continue }
            return APFSContainerUsage(
                container: container["ContainerReference"] as? String ?? "",
                volumes: volumes.map {
                    APFSVolumeUsage(name: $0["Name"] as? String ?? "",
                                    role: APFSVolumeRole(roles: $0["Roles"] as? [String] ?? []),
                                    bytes: ($0["CapacityInUse"] as? NSNumber)?.int64Value ?? 0)
                })
        }
        return nil
    }
}
