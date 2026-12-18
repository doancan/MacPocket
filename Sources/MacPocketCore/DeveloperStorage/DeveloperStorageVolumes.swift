import Foundation

/// Why a volume cannot hold developer data. Each case explains itself to the person picking a drive.
public enum DeveloperStorageVolumeProblem: Equatable, Sendable {
    case network
    case diskImage
    case internalDisk
    case readOnly
    case timeMachine
    case fileSystem(String)
    case noIdentifier

    public var explanation: String {
        switch self {
        case .network: String(localized: "Ağ diskleri haber vermeden kopabilir; build ve önbellekler için uygun değil.")
        case .diskImage: String(localized: "Bu bir disk görüntüsü, gerçek bir sürücü değil.")
        case .internalDisk: String(localized: "Bu Mac'in kendi diski; harici bir sürücü seç.")
        case .readOnly: String(localized: "Bu disk salt okunur.")
        case .timeMachine: String(localized: "Time Machine yedek diski; yedeklere dokunulmaz.")
        case .fileSystem(let name):
            String(localized: "Bu disk \(Self.displayName(of: name)) biçiminde. Geliştirici araçları sabit bağlantı, klon ve Unix izinleri ister; yalnızca APFS diskler uygun.")
        case .noIdentifier: String(localized: "Diskin kimliği okunamadı; takıp çıkarınca tanınamaz.")
        }
    }

    static func displayName(of fileSystem: String) -> String {
        switch fileSystem {
        case "exfat": "exFAT"
        case "msdos": "FAT"
        case "hfs": "Mac OS Genişletilmiş (HFS+)"
        case "ntfs": "NTFS"
        case "": String(localized: "bilinmeyen")
        default: fileSystem
        }
    }
}

/// The rules for choosing the volume developer data moves to (ADR 0014).
public enum DeveloperStorageVolumes {
    public typealias Volume = SystemDataExternalVolumes.Volume

    /// The folder created at the top of the chosen volume.
    public static let rootFolderName = "MacPocket Developer"
    /// Below this sequential write speed, builds on the drive feel slower than on the internal disk.
    public static let slowWriteBytesPerSecond: Double = 300_000_000
    /// Free space must be at least this multiple of what is copied: the copy itself plus room to keep working.
    public static let freeSpaceFactor: Int64 = 2

    public enum Speed: Equatable, Sendable {
        case fast
        case slow
        case unmeasured
    }

    /// Nil when the volume qualifies. Problems are checked from the most to the least fundamental.
    public static func problem(with volume: Volume) -> DeveloperStorageVolumeProblem? {
        if !volume.isLocal { return .network }
        if volume.isDiskImage { return .diskImage }
        if volume.isInternal || volume.isRootFileSystem || !volume.url.path.hasPrefix("/Volumes/") { return .internalDisk }
        if volume.isReadOnly { return .readOnly }
        if volume.isTimeMachineDestination { return .timeMachine }
        if volume.fileSystem != "apfs" { return .fileSystem(volume.fileSystem) }
        if (volume.uuid ?? "").isEmpty { return .noIdentifier }
        return nil
    }

    /// External drives worth listing in the picker: plugged-in data drives, eligible or not (so the reason can
    /// be shown). The Mac's own volumes and disk images are left out.
    public static func candidates(_ volumes: [Volume]) -> [Volume] {
        volumes.filter { !$0.isInternal && !$0.isRootFileSystem && !$0.isDiskImage && $0.url.path.hasPrefix("/Volumes/") }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    public static func speed(bytesPerSecond: Double?) -> Speed {
        guard let bytesPerSecond, bytesPerSecond > 0 else { return .unmeasured }
        return bytesPerSecond < slowWriteBytesPerSecond ? .slow : .fast
    }

    /// What one file or folder may take on disk beyond its logical size: the fingerprint counts logical bytes,
    /// but every entry is stored in whole blocks.
    static let allocationBlockBytes: Int64 = 4_096

    /// Free space a copy of `fingerprint` needs: its logical bytes plus one block per entry, times
    /// ``freeSpaceFactor``. Saturates instead of overflowing.
    public static func requiredFreeBytes(toCopy fingerprint: DeveloperStorageFingerprint) -> Int64 {
        func saturating(_ result: (partialValue: Int64, overflow: Bool)) -> Int64 { result.overflow ? .max : result.partialValue }
        let entries = Int64(fingerprint.files + fingerprint.directories)
        let estimate = saturating(fingerprint.bytes.addingReportingOverflow(saturating(entries.multipliedReportingOverflow(by: allocationBlockBytes))))
        return saturating(estimate.multipliedReportingOverflow(by: freeSpaceFactor))
    }

    public static func hasRoom(availableBytes: Int64?, toCopy bytes: Int64) -> Bool {
        guard bytes > 0 else { return true }
        guard let availableBytes else { return false }
        return availableBytes >= bytes.multipliedReportingOverflow(by: freeSpaceFactor).partialValue
    }

    /// Where a tool's data goes on a volume mounted at `mountPath`.
    public static func destination(for tool: DeveloperStorageTool, mountPath: String) -> String {
        mountPath + "/" + relativePath(for: tool)
    }

    /// The tools whose folder on the volume mounted at `mountPath` exists and holds anything but Finder's view
    /// settings. Reads the file system; call it off the main thread.
    public static func occupiedDestinations(mountPath: String, tools: [DeveloperStorageTool]) -> Set<DeveloperStorageTool> {
        Set(tools.filter { tool in
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: destination(for: tool, mountPath: mountPath)) else { return false }
            return names.contains { $0 != ".DS_Store" }
        })
    }

    /// The tool's folder relative to the volume root; stored so a remount at another path finds it again.
    public static func relativePath(for tool: DeveloperStorageTool) -> String {
        rootFolderName + "/" + tool.folderName
    }

    /// The mount path of the volume with this UUID, if it is mounted now.
    public static func mountPath(ofUUID uuid: String, in volumes: [Volume]) -> String? {
        volumes.first { $0.uuid == uuid }?.url.path
    }
}
