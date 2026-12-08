import DiskArbitration
import Foundation

/// Which mounted volumes the Projects search may look into when the user has switched external drives on.
/// Only plugged-in, writable, local drives qualify. Time Machine disks, network shares, read-only volumes and
/// the Mac's own disks are never walked, and nothing but the usual project folders at the top of a drive is.
public enum SystemDataExternalVolumes {
    public static let defaultsKey = "MacPocket.systemData.externalProjects"
    public static let projectFolderNames = ["Developer", "Projects", "Projeler", "Code", "dev"]

    public struct Volume: Equatable, Sendable {
        public let url: URL
        public let isLocal: Bool
        public let isInternal: Bool
        public let isReadOnly: Bool
        public let isRootFileSystem: Bool
        public let isTimeMachineDestination: Bool
        /// The volume's UUID; it stays the same when the volume is renamed or mounted at another path.
        public let uuid: String?
        public let name: String
        /// The file system type as macOS names it: `apfs`, `hfs`, `exfat`, `msdos`, `smbfs`, …
        public let fileSystem: String
        /// A mounted disk image (simulator runtimes, installers), not a drive.
        public let isDiskImage: Bool
        public let availableBytes: Int64?

        public init(url: URL, isLocal: Bool, isInternal: Bool, isReadOnly: Bool, isRootFileSystem: Bool, isTimeMachineDestination: Bool,
                    uuid: String? = nil, name: String? = nil, fileSystem: String = "apfs", isDiskImage: Bool = false,
                    availableBytes: Int64? = nil) {
            self.url = url
            self.isLocal = isLocal
            self.isInternal = isInternal
            self.isReadOnly = isReadOnly
            self.isRootFileSystem = isRootFileSystem
            self.isTimeMachineDestination = isTimeMachineDestination
            self.uuid = uuid
            self.name = name ?? url.lastPathComponent
            self.fileSystem = fileSystem
            self.isDiskImage = isDiskImage
            self.availableBytes = availableBytes
        }
    }

    public static func isEnabled(_ defaults: UserDefaults = .standard) -> Bool { defaults.bool(forKey: defaultsKey) }

    public static func isEligible(_ volume: Volume) -> Bool {
        volume.isLocal && !volume.isInternal && !volume.isReadOnly && !volume.isRootFileSystem && !volume.isTimeMachineDestination
            && volume.url.path.hasPrefix("/Volumes/") && volume.url.path != "/Volumes/"
    }

    /// Mounted volumes read from the system. Reading only asks for resource values; nothing is opened or
    /// walked. `detailed` adds what the developer storage location needs (UUID, name, format, free space and
    /// the disk image check); it costs a DiskArbitration lookup per local volume, so the projects search
    /// leaves it out.
    public static func mounted(detailed: Bool = false) -> [Volume] {
        var keys: [URLResourceKey] = [.volumeIsLocalKey, .volumeIsInternalKey, .volumeIsReadOnlyKey, .volumeIsRootFileSystemKey]
        if detailed {
            keys += [.volumeUUIDStringKey, .volumeLocalizedNameKey, .volumeTypeNameKey, .volumeAvailableCapacityForImportantUsageKey]
        }
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        let session = detailed ? DASessionCreate(kCFAllocatorDefault) : nil
        return urls.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
            let timeMachine = FileManager.default.fileExists(atPath: url.appending(path: "Backups.backupdb").path)
                || FileManager.default.fileExists(atPath: url.appending(path: ".com.apple.timemachine.supported").path)
            let isLocal = values.volumeIsLocal ?? false
            // Network volumes are refused anyway; asking one for its free space can stall.
            let available = detailed && isLocal ? values.volumeAvailableCapacityForImportantUsage : nil
            let diskImage = isLocal ? session.map { isDiskImage(url, session: $0) } ?? false : false
            return Volume(url: url, isLocal: isLocal, isInternal: values.volumeIsInternal ?? true,
                          isReadOnly: values.volumeIsReadOnly ?? true, isRootFileSystem: values.volumeIsRootFileSystem ?? false,
                          isTimeMachineDestination: timeMachine, uuid: values.volumeUUIDString, name: values.volumeLocalizedName,
                          fileSystem: values.volumeTypeName?.lowercased() ?? "", isDiskImage: diskImage, availableBytes: available)
        }
    }

    public static func eligibleVolumeURLs() -> [URL] { mounted().filter(isEligible).map(\.url) }

    /// Disk images report "Disk Image" as their device protocol.
    private static func isDiskImage(_ url: URL, session: DASession) -> Bool {
        guard let disk = DADiskCreateFromVolumePath(kCFAllocatorDefault, session, url as CFURL),
              let description = DADiskCopyDescription(disk) as? [String: Any] else { return false }
        let deviceProtocol = (description[kDADiskDescriptionDeviceProtocolKey as String] as? String)?.trimmingCharacters(in: .whitespaces)
        return deviceProtocol == "Disk Image"
    }
}
