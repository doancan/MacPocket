import DiskArbitration
import Foundation

/// Which mounted volumes the Projects search may look into when the user has switched external drives on.
/// Only plugged-in, writable, local drives qualify. Time Machine disks, network shares, read-only volumes and
/// the Mac's own disks are never walked, and nothing but the usual project folders at the top of a drive is.
public enum SystemDataExternalVolumes {
    public static let defaultsKey = "MacPocket.systemData.externalProjects"
    /// Also look on those drives for their Trash and other leftovers, not only for project build folders.
    public static let cleanupDefaultsKey = "MacPocket.systemData.externalCleanup"
    /// File systems without the links and permissions development tools rely on.
    public static let unsuitableFileSystems: Set<String> = ["exfat", "msdos", "vfat"]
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

        /// A drive formatted for other systems: no hard links, permissions or symbolic links tools rely on.
        public var isUnsuitableForDevelopment: Bool { SystemDataExternalVolumes.unsuitableFileSystems.contains(fileSystem) }
    }

    public static func isEnabled(_ defaults: UserDefaults = .standard) -> Bool { defaults.bool(forKey: defaultsKey) }
    public static func isCleanupEnabled(_ defaults: UserDefaults = .standard) -> Bool { defaults.bool(forKey: cleanupDefaultsKey) }

    /// Drives whose Trash and leftovers may be looked at: eligible drives formatted APFS only.
    public static func isCleanupEligible(_ volume: Volume) -> Bool { isEligible(volume) && volume.fileSystem == "apfs" }

    /// Mount points `tmutil destinationinfo -X` names, read from its plist. Time Machine disks are never looked
    /// into, whatever their layout.
    /// Nil when the answer is not a property list; an empty one means no destinations.
    static func timeMachineMountPoints(_ output: String) -> Set<String>? {
        guard let plist = try? PropertyListSerialization.propertyList(from: Data(output.utf8), format: nil) as? [String: Any] else { return nil }
        guard let destinations = plist["Destinations"] else { return [] }
        guard let list = destinations as? [[String: Any]] else { return nil }
        return Set(list.compactMap { $0["MountPoint"] as? String })
    }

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

    public static func cleanupVolumeURLs() -> [URL] { mounted().filter(isCleanupEligible).map(\.url) }
}

extension SystemDataScanner {
    /// APFS drives that may be cleaned, minus any Time Machine destination `tmutil` knows of.
    static func externalCleanupVolumes(env: SystemDataEnvironment) async -> [URL] {
        let volumes = env.cleanupVolumes()
        guard !volumes.isEmpty else { return [] }
        // Without a readable answer no drive can be told apart from a backup disk, so none is offered.
        guard let timeMachine = await env.run("/usr/bin/tmutil", ["destinationinfo", "-X"]).flatMap(SystemDataExternalVolumes.timeMachineMountPoints)
        else { return [] }
        return volumes.filter { !timeMachine.contains($0.path) }
    }

    /// The Trash of each cleanable drive (this user's folder in `.Trashes`), and its Spotlight index shown for
    /// what it is. Project build folders on the drives come from the project search.
    static func externalVolumeItems(env: SystemDataEnvironment, control: StorageScanControl, links: HardLinkRegistry,
                                    completeness: ScanCompleteness) async -> [SystemDataItem] {
        guard env.includeExternalCleanup else { return [] }
        var items: [SystemDataItem] = []
        for volume in await externalCleanupVolumes(env: env) {
            let name = volume.lastPathComponent
            let trash = volume.appending(path: ".Trashes/\(getuid())", directoryHint: .isDirectory)
            if SystemDataProjectFinder.isRealDirectory(trash.path), let path = existingCanonicalPath(trash) {
                let probe = SystemDataProbe(
                    id: "external.trash.\(volume.path)", group: .trash, title: String(localized: "Çöp Sepeti: \(name)"),
                    detail: String(localized: "Bu diskten Çöp Sepeti’ne attığın öğeler; Çöp Sepeti boşaltılana kadar diskte yer kaplar ve silinince geri gelmez."),
                    safety: .safe, regeneration: .doesNotReturn, locations: [], action: .removeContents)
                if let item = await measure(probe, paths: [path], control: control, links: links, completeness: completeness, flags: env.fileFlags) {
                    items.append(item)
                }
            }
            let spotlight = volume.appending(path: ".Spotlight-V100", directoryHint: .isDirectory)
            if SystemDataProjectFinder.isRealDirectory(spotlight.path), let path = existingCanonicalPath(spotlight) {
                let probe = SystemDataProbe(
                    id: "external.spotlight.\(volume.path)", group: .system, title: String(localized: "Spotlight dizini: \(name)"),
                    detail: String(localized: "Spotlight’ın bu disk için tuttuğu arama dizini; macOS yönetir."),
                    safety: .manual, regeneration: .rebuildsLocally, locations: [],
                    action: .manual(hint: String(localized: "Gerekirse Sistem Ayarları ▸ Spotlight ▸ Gizlilik’ten bu diski dizinlemeyi kapat.")))
                if let item = await measure(probe, paths: [path], control: control, links: links, completeness: completeness, flags: env.fileFlags) {
                    items.append(item)
                }
            }
        }
        return items
    }
}
