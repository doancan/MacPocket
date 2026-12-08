import Foundation

/// The rules for Docker rows: which disk image files hold a container engine's data, and (below) which
/// leftovers can go. Docker is only ever asked to remove things through its own commands, and a probe that
/// fails or cannot be read never makes a row Safe.
enum SystemDataDockerRules {
    // MARK: Disk images

    enum DiskImageKind: Equatable {
        case dockerDesktop, orbStack
    }

    struct DiskImageLocation: Equatable {
        let kind: DiskImageKind
        let path: String
    }

    /// Where the engines keep their one big virtual disk. OrbStack documents `~/.orbstack/data`; some versions
    /// keep it in their group container.
    static func diskImageLocations(home: String) -> [DiskImageLocation] {
        [DiskImageLocation(kind: .dockerDesktop, path: home + "/Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw"),
         DiskImageLocation(kind: .orbStack, path: home + "/.orbstack/data/data.img"),
         DiskImageLocation(kind: .orbStack, path: home + "/Library/Group Containers/HUAQ24HBR6.dev.orbstack/data/data.img")]
    }

    struct DiskImageSize: Equatable {
        /// What Finder calls the size: the sparse file's full length.
        let apparentBytes: Int64
        /// What the file really occupies on the disk.
        let allocatedBytes: Int64
    }

    /// Sizes of a regular file; nil for anything else (a link is reported by nobody, a folder is not an image).
    static func diskImageSize(atPath path: String) -> DiskImageSize? {
        var info = stat()
        guard lstat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { return nil }
        return DiskImageSize(apparentBytes: Int64(info.st_size), allocatedBytes: Int64(info.st_blocks) * 512)
    }
}

extension SystemDataScanner {
    static let dockerDesktopDiskImageID = "docker.diskImage"
    static let orbStackDiskImageID = "docker.orbstack.diskImage"

    /// One row per engine disk image that exists, sized by what it occupies. Never removable: pruning frees space
    /// inside the file, and deleting the file would delete every image, container and volume.
    static func dockerDiskImageItems(env: SystemDataEnvironment) -> [SystemDataItem] {
        var seenKinds = Set<String>()
        var items: [SystemDataItem] = []
        for location in SystemDataDockerRules.diskImageLocations(home: env.home.path) {
            guard let size = SystemDataDockerRules.diskImageSize(atPath: location.path), size.allocatedBytes > 0,
                  let path = existingCanonicalPath(URL(fileURLWithPath: location.path)),
                  seenKinds.insert(String(describing: location.kind)).inserted else { continue }
            let apparent = size.apparentBytes.formatted(.byteCount(style: .file))
            let real = size.allocatedBytes.formatted(.byteCount(style: .file))
            let isDesktop = location.kind == .dockerDesktop
            items.append(SystemDataItem(
                id: isDesktop ? dockerDesktopDiskImageID : orbStackDiskImageID, group: .docker,
                title: isDesktop ? String(localized: "Docker Desktop disk dosyası") : String(localized: "OrbStack disk dosyası"),
                detail: isDesktop
                    ? String(localized: "Docker’ın tüm imajlarını, konteynerlerini ve birimlerini tutan tek dosya. Görünen \(apparent), diskte \(real). Docker’dan bir şey silmek yeri dosyanın içinde boşaltır; Docker Desktop’ı yeniden başlatınca dosya küçülür.")
                    : String(localized: "OrbStack’in tüm imajlarını, konteynerlerini ve birimlerini tutan tek dosya. Görünen \(apparent), diskte \(real). Docker’dan bir şey silmek yeri dosyanın içinde boşaltır; OrbStack’i yeniden başlatınca dosya küçülebilir."),
                safety: .manual, regeneration: .doesNotReturn, paths: [path], sizeBytes: size.allocatedBytes,
                action: .manual(hint: String(localized: "Dosyayı silme: tüm Docker verin gider. Yer açmak için aşağıdaki Docker satırlarını kullan, sonra uygulamayı yeniden başlat.")),
                busyBundleIDs: []))
        }
        return items
    }
}
