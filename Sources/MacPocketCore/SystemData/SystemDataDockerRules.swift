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

// MARK: - Engine endpoint

extension SystemDataDockerRules {
    /// The socket path of the active endpoint when it is a local unix socket, read from
    /// `docker context inspect --format '{{json .Endpoints.docker.Host}}'`. Nil for no answer or any other
    /// endpoint (tcp, ssh), so no command is ever generated for an engine that is not on this Mac.
    static func localSocketPath(contextHost output: String?) -> String? {
        guard let output, let data = output.trimmingCharacters(in: .whitespacesAndNewlines).data(using: .utf8),
              let host = (try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)) as? String,
              host.hasPrefix("unix:///") else { return nil }
        let path = String(host.dropFirst("unix://".count))
        guard !path.contains("\0"), !path.contains("\n"), !path.split(separator: "/").contains("..") else { return nil }
        return path
    }

    /// Every generated command starts with this, so a later `docker context use` cannot redirect it.
    static func hostArguments(socket: String) -> [String] { ["-H", "unix://" + socket] }
}

// MARK: - Engine usage (`docker system df -v --format json`)

extension SystemDataDockerRules {
    struct Image: Equatable {
        let id: String
        let repository: String
        let tag: String
        let created: Date?
        let containers: Int
        let uniqueBytes: Int64
        var isTagged: Bool { repository != "<none>" && tag != "<none>" }
    }

    struct Container: Equatable {
        let id: String
        let name: String
        let writableBytes: Int64
        /// Comma-joined `key=value` pairs, as Docker prints them.
        let labels: String
    }

    struct Volume: Equatable {
        let name: String
        let links: Int
        let bytes: Int64
    }

    struct CacheRecord: Equatable {
        let id: String
        let parents: [String]
        let inUse: Bool
        let shared: Bool
        let lastUsed: Date?
        let bytes: Int64
    }

    struct Usage: Equatable {
        let images: [Image]
        let containers: [Container]
        let volumes: [Volume]
        let buildCache: [CacheRecord]
    }

    /// Reads the verbose disk usage. Nil when the output is not the expected JSON or any image or container
    /// entry cannot be read: a list with a hole in it could hide something that is in use.
    static func usage(_ output: String?) -> Usage? {
        guard let output, let root = (try? JSONSerialization.jsonObject(with: Data(output.utf8))) as? [String: Any] else { return nil }
        func entries(_ key: String) -> [[String: Any]] { (root[key] as? [[String: Any]]) ?? [] }
        func text(_ entry: [String: Any], _ key: String) -> String? { entry[key] as? String }
        func size(_ entry: [String: Any], _ key: String) -> Int64 {
            text(entry, key).flatMap { $0.split(separator: " ").first.map(String.init) }.flatMap(SystemDataParsers.bytes(fromHumanSize:)) ?? 0
        }
        var images: [Image] = []
        for entry in entries("Images") {
            guard let id = text(entry, "ID"), let repository = text(entry, "Repository"), let tag = text(entry, "Tag"),
                  let containers = text(entry, "Containers").flatMap({ Int($0) }) else { return nil }
            images.append(Image(id: id, repository: repository, tag: tag, created: text(entry, "CreatedAt").flatMap(date(fromEngineText:)),
                                containers: containers, uniqueBytes: size(entry, "UniqueSize")))
        }
        var containers: [Container] = []
        for entry in entries("Containers") {
            guard let id = text(entry, "ID"), let name = text(entry, "Names") else { return nil }
            containers.append(Container(id: id, name: name, writableBytes: size(entry, "Size"), labels: text(entry, "Labels") ?? ""))
        }
        let volumes = entries("Volumes").compactMap { entry -> Volume? in
            guard let name = text(entry, "Name"), let links = text(entry, "Links").flatMap({ Int($0) }) else { return nil }
            return Volume(name: name, links: links, bytes: size(entry, "Size"))
        }
        let cache = entries("BuildCache").compactMap { entry -> CacheRecord? in
            guard let id = text(entry, "ID") else { return nil }
            return CacheRecord(id: id, parents: (text(entry, "Parent") ?? "").split(separator: ",").map(String.init),
                               inUse: text(entry, "InUse") != "false", shared: text(entry, "Shared") != "false",
                               lastUsed: text(entry, "LastUsedAt").flatMap(date(fromEngineText:)), bytes: size(entry, "Size"))
        }
        return Usage(images: images, containers: containers, volumes: volumes, buildCache: cache)
    }

    /// `2026-11-19 11:34:06.005107 +0000 UTC` and `2026-12-08 01:39:09 +0300 +03`: date, time, numeric zone.
    static func date(fromEngineText text: String) -> Date? {
        let parts = text.split(separator: " ")
        guard parts.count >= 3 else { return nil }
        let time = parts[1].split(separator: ".").first.map(String.init) ?? String(parts[1])
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        return formatter.date(from: "\(parts[0]) \(time) \(parts[2])")
    }
}

// MARK: - Build cache

extension SystemDataDockerRules {
    static let oldBuildCacheHours = 168

    /// What Docker itself counts as reclaimable: not in use and not shared with another record.
    static func reclaimableBuildCacheBytes(_ records: [CacheRecord]) -> Int64 {
        records.filter { !$0.inUse && !$0.shared }.reduce(0) { $0 + $1.bytes }
    }

    /// Reclaimable records last used more than a week ago, minus any a newer record is built on (a parent
    /// stays while something that is not going away needs it). A record with no known last use is not old.
    static func oldBuildCacheBytes(_ records: [CacheRecord], now: Date) -> Int64 {
        let cutoff = now.addingTimeInterval(-Double(oldBuildCacheHours) * 3_600)
        func isOld(_ record: CacheRecord) -> Bool { !record.inUse && (record.lastUsed.map { $0 < cutoff } ?? false) }
        let byID = Dictionary(records.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var needed = Set<String>()
        var pending = records.filter { !isOld($0) }.flatMap(\.parents)
        while let id = pending.popLast() {
            guard needed.insert(id).inserted, let record = byID[id] else { continue }
            pending += record.parents
        }
        return records.filter { isOld($0) && !$0.shared && !needed.contains($0.id) }.reduce(0) { $0 + $1.bytes }
    }
}

// MARK: - Containers

extension SystemDataDockerRules {
    static let stoppedContainerHours = 72

    struct InspectedContainer: Equatable {
        let id: String
        let status: String
        let finished: Date?
        let created: Date?
        let imageID: String
        /// Created by Compose: stopping a project's containers for a while is normal, so they never go unasked.
        let isComposeManaged: Bool

        var isStopped: Bool { status == "exited" || status == "created" }

        /// Stopped for longer than `hours`. A container that ran counts from when it stopped, a never-started one
        /// from when it was created; an unreadable date is not old.
        func isStopped(forMoreThan hours: Int, now: Date) -> Bool {
            guard isStopped else { return false }
            let since = status == "created" ? created : finished
            return since.map { now.timeIntervalSince($0) > Double(hours) * 3_600 } ?? false
        }
    }

    static let inspectFormat = "{{.Id}} {{.State.Status}} {{.State.FinishedAt}} {{.Created}} {{.Image}} {{if index .Config.Labels \"com.docker.compose.project\"}}compose{{else}}plain{{end}}"

    /// One line per container in the order asked. Nil when a line is missing or malformed: nothing is then
    /// known about how long any container has been stopped.
    static func inspectedContainers(_ output: String?, count: Int) -> [InspectedContainer]? {
        guard let output else { return nil }
        let lines = output.split(whereSeparator: \.isNewline)
        guard lines.count == count else { return nil }
        var result: [InspectedContainer] = []
        for line in lines {
            let words = line.split(separator: " ", omittingEmptySubsequences: true)
            guard words.count == 6, ["compose", "plain"].contains(words[5]) else { return nil }
            result.append(InspectedContainer(id: String(words[0]), status: String(words[1]), finished: isoDate(String(words[2])),
                                             created: isoDate(String(words[3])), imageID: String(words[4]), isComposeManaged: words[5] == "compose"))
        }
        return result
    }

    /// An ISO date as `docker inspect` prints it; the zero date of a container that never stopped is no date.
    static func isoDate(_ text: String) -> Date? {
        let withoutFraction = text.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        guard let date = ISO8601DateFormatter().date(from: withoutFraction), date.timeIntervalSince1970 > 0 else { return nil }
        return date
    }

    static func shortID(_ id: String) -> String { String(id.prefix(12)) }
}

// MARK: - Engine kind

extension SystemDataDockerRules {
    /// Which engine owns a socket, by the place its socket lives. Nil for any other (Colima, a custom path).
    static func engineKind(socket: String) -> DiskImageKind? {
        if socket.hasSuffix("/.docker/run/docker.sock") || socket.hasSuffix("/.docker/desktop/docker.sock") { return .dockerDesktop }
        if socket.contains("/.orbstack/") || socket.contains("dev.orbstack") { return .orbStack }
        return nil
    }

    /// The engine a Docker command is pinned to (`-H unix://…` first), nil for any other command.
    static func engineKind(of command: SystemDataCommand) -> DiskImageKind? {
        guard command.arguments.count > 1, command.arguments[0] == "-H", command.arguments[1].hasPrefix("unix://") else { return nil }
        return engineKind(socket: String(command.arguments[1].dropFirst("unix://".count)))
    }
}

// MARK: - Re-proving a stored container list

extension SystemDataDockerRules {
    /// What to ask the engine again right before a stored `docker rm` of old containers runs: the report may be
    /// days old, and a project may have stopped (or restarted) containers since.
    static func containerRecheck(itemID: String, command: SystemDataCommand) -> SystemDataCommand? {
        guard itemID == SystemDataScanner.dockerOldContainersID, command.arguments.count > 3,
              Array(command.arguments[2..<3]) == ["rm"] else { return nil }
        let host = Array(command.arguments[0..<2])
        let ids = Array(command.arguments[3...])
        return SystemDataCommand(command.executable, host + ["inspect", "--type", "container", "--format", inspectFormat] + ids)
    }

    /// Nil when every container is still stopped for over 72 hours and is not Compose's; otherwise why not. A
    /// missing container (the tool failed) or an unreadable answer refuses too.
    static func containerRecheckRefusal(status: Int32, output: String, idCount: Int, now: Date) -> SystemDataRemovalError? {
        guard status == 0 else { return .usedSinceScan }
        guard let containers = inspectedContainers(output, count: idCount) else { return .couldNotCheck }
        let allStillOld = containers.allSatisfy { !$0.isComposeManaged && $0.isStopped(forMoreThan: stoppedContainerHours, now: now) }
        return allStillOld ? nil : .usedSinceScan
    }
}

extension SystemDataDockerRules {
    /// Asks the engine again whether a stored Safe Docker row still holds, by querying only (nothing is measured or
    /// removed). True: the same command is still right to run. False: something changed (a container started, was
    /// stopped for less than 72 hours, or now belongs to Compose). Nil: not a Safe Docker row, or the engine did
    /// not answer, which is never a yes.
    static func reprove(_ item: SystemDataItem, env: SystemDataEnvironment) async -> Bool? {
        guard item.group == .docker, case .run(let command) = item.action, command.arguments.count > 2,
              command.arguments[0] == "-H", command.arguments[1].hasPrefix("unix://") else { return nil }
        let host = Array(command.arguments[0..<2])
        switch item.id {
        case SystemDataScanner.dockerOldContainersID:
            guard let recheck = containerRecheck(itemID: item.id, command: command),
                  let output = await env.run(command.executable, recheck.arguments) else { return nil }
            switch containerRecheckRefusal(status: 0, output: output, idCount: recheck.arguments.count - 7, now: env.now()) {
            case nil: return true
            case .couldNotCheck?: return nil
            default: return false
            }
        case SystemDataScanner.dockerOldBuildCacheID, SystemDataScanner.dockerDanglingImagesID:
            // Their commands only touch what is unused whenever they run; what must hold is that the same engine answers.
            guard usage(await env.run(command.executable, host + ["system", "df", "-v", "--format", "json"])) != nil else { return nil }
            return true
        default:
            return nil
        }
    }
}

// MARK: - Dangling images

extension SystemDataDockerRules {
    struct DanglingImage: Equatable {
        let id: String
        let bytes: Int64
    }

    /// Reads `docker image ls --filter dangling=true --no-trunc --format json`, one object per line. Nil when a
    /// line cannot be read; empty output is a real "none".
    static func danglingImages(_ output: String?) -> [DanglingImage]? {
        guard let output else { return nil }
        var images: [DanglingImage] = []
        for line in output.split(whereSeparator: \.isNewline) {
            guard let object = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
                  let id = object["ID"] as? String else { return nil }
            images.append(DanglingImage(id: id, bytes: (object["Size"] as? String).flatMap(SystemDataParsers.bytes(fromHumanSize:)) ?? 0))
        }
        return images
    }

    /// What pruning them frees: the layers only they hold (`UniqueSize`), so layers shared with a kept image
    /// are not promised. An image a container uses stays, so it does not count.
    static func danglingImageBytes(_ dangling: [DanglingImage], usage: Usage) -> Int64 {
        let known = Dictionary(usage.images.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return dangling.reduce(0) { total, image in
            guard let match = known[image.id] else { return total + image.bytes }
            return match.containers > 0 ? total : total + match.uniqueBytes
        }
    }
}

// MARK: - Unused images

extension SystemDataDockerRules {
    static let unusedImageDays = 30

    struct UnusedImage: Equatable {
        let id: String
        /// Every `repository:tag` the image carries; removing the last one removes the image.
        let references: [String]
        let bytes: Int64
    }

    /// Tagged images no container uses (running or stopped, by the daemon's count and by the containers' own
    /// image), made over 30 days ago, and named by no Compose file. An image with any referenced tag stays whole.
    static func unusedOldImages(usage: Usage, inspected: [InspectedContainer], references: SystemDataDockerCompose.References, now: Date) -> [UnusedImage] {
        let cutoff = now.addingTimeInterval(-Double(unusedImageDays) * 86_400)
        let usedByContainers = Set(inspected.map(\.imageID))
        return Dictionary(grouping: usage.images.filter(\.isTagged), by: \.id).compactMap { id, entries -> UnusedImage? in
            guard !usedByContainers.contains(id), entries.allSatisfy({ $0.containers == 0 }),
                  let created = entries.first?.created, created < cutoff,
                  !entries.contains(where: { references.contains(repository: $0.repository, tag: $0.tag) }) else { return nil }
            return UnusedImage(id: id, references: entries.map { "\($0.repository):\($0.tag)" }.sorted(), bytes: entries[0].uniqueBytes)
        }.sorted { $0.id < $1.id }
    }
}

// MARK: - Volumes

extension SystemDataDockerRules {
    static let largestVolumesShown = 3

    struct UnusedVolumes: Equatable {
        let count: Int
        let bytes: Int64
        let largest: [Volume]
    }

    /// Volumes no container is linked to, in total. Never one row per volume: a developer's engine can hold
    /// hundreds.
    static func unusedVolumes(_ volumes: [Volume]) -> UnusedVolumes? {
        let unused = volumes.filter { $0.links == 0 }
        guard !unused.isEmpty else { return nil }
        let largest = unused.sorted { ($0.bytes, $1.name) > ($1.bytes, $0.name) }.prefix(largestVolumesShown)
        return UnusedVolumes(count: unused.count, bytes: unused.reduce(0) { $0 + $1.bytes }, largest: Array(largest))
    }

    /// An anonymous volume is named by 64 hex digits; the first twelve are what `docker volume ls` abbreviates to.
    static func displayName(_ volume: String) -> String {
        volume.count == 64 && volume.allSatisfy(\.isHexDigit) ? String(volume.prefix(12)) + "…" : volume
    }
}

/// After something is removed through Docker the disk image file keeps its size until Docker Desktop restarts.
public enum SystemDataDockerRestartHint {
    /// The sentence to add to a removal's result: only when a row run against Docker Desktop's engine was removed and its disk
    /// image row is in the list, since without that file there is nothing to shrink. Another engine (OrbStack,
    /// Colima) does not shrink on a Docker Desktop restart.
    public static func suggestion(removed: [SystemDataItem], available: [SystemDataItem]) -> String? {
        guard removed.contains(where: { item in
                  if item.group == .docker, case .run(let command) = item.action { SystemDataDockerRules.engineKind(of: command) == .dockerDesktop } else { false }
              }),
              available.contains(where: { $0.id == SystemDataScanner.dockerDesktopDiskImageID }) else { return nil }
        return String(localized: "Diskte yer açılması için Docker Desktop’ı yeniden başlat; disk dosyası o zaman küçülür.")
    }
}

extension SystemDataScanner {
    static let dockerDesktopDiskImageID = "docker.diskImage"
    static let orbStackDiskImageID = "docker.orbstack.diskImage"

    /// One row per engine disk image that exists, sized by what it occupies. Never removable: pruning frees space
    /// inside the file, and deleting the file would delete every image, container and volume.
    /// The row's size is what is left once the rows measured inside the file (`explainedBytes`, for the engine in
    /// use) are taken out, so a total over all rows counts every byte once.
    static func dockerDiskImageItems(env: SystemDataEnvironment, engine: SystemDataDockerRules.DiskImageKind? = nil,
                                     explainedBytes: Int64 = 0) -> [SystemDataItem] {
        var seenKinds = Set<String>()
        var items: [SystemDataItem] = []
        for location in SystemDataDockerRules.diskImageLocations(home: env.home.path) {
            guard let size = SystemDataDockerRules.diskImageSize(atPath: location.path), size.allocatedBytes > 0,
                  let path = existingCanonicalPath(URL(fileURLWithPath: location.path)),
                  seenKinds.insert(String(describing: location.kind)).inserted else { continue }
            let apparent = size.apparentBytes.formatted(.byteCount(style: .file))
            let real = size.allocatedBytes.formatted(.byteCount(style: .file))
            let isDesktop = location.kind == .dockerDesktop
            let remaining = location.kind == engine ? max(0, size.allocatedBytes - explainedBytes) : size.allocatedBytes
            items.append(SystemDataItem(
                id: isDesktop ? dockerDesktopDiskImageID : orbStackDiskImageID, group: .docker,
                title: isDesktop ? String(localized: "Docker Desktop disk dosyası") : String(localized: "OrbStack disk dosyası"),
                detail: isDesktop
                    ? String(localized: "Docker’ın tüm imajlarını, konteynerlerini ve birimlerini tutan tek dosya. Görünen \(apparent), diskte \(real). Docker’dan bir şey silmek yeri dosyanın içinde boşaltır; Docker Desktop’ı yeniden başlatınca dosya küçülür. Satırın boyutu, aşağıdaki Docker satırlarının açıkladığı kısım çıkarılınca dosyada kalandır.")
                    : String(localized: "OrbStack’in tüm imajlarını, konteynerlerini ve birimlerini tutan tek dosya. Görünen \(apparent), diskte \(real). Docker’dan bir şey silmek yeri dosyanın içinde boşaltır; OrbStack’i yeniden başlatınca dosya küçülebilir. Satırın boyutu, aşağıdaki Docker satırlarının açıkladığı kısım çıkarılınca dosyada kalandır."),
                safety: .manual, regeneration: .doesNotReturn, paths: [path], sizeBytes: remaining,
                action: .manual(hint: String(localized: "Dosyayı silme: tüm Docker verin gider. Yer açmak için aşağıdaki Docker satırlarını kullan, sonra uygulamayı yeniden başlat.")),
                warning: String(localized: "Dosya silinirse tüm Docker imajları, konteynerleri ve birimleri kalıcı olarak gider."),
                busyBundleIDs: []))
        }
        return items
    }
}

extension SystemDataScanner {
    static let dockerBuildCacheID = "docker.buildCache"
    static let dockerOldBuildCacheID = "docker.buildCache.old"
    static let dockerDanglingImagesID = "docker.danglingImages"
    static let dockerImagesID = "docker.images"
    static let dockerVolumesID = "docker.volumes"
    static let dockerContainersID = "docker.containers"
    static let dockerOldContainersID = "docker.containers.old"

    /// Docker rows. Everything is asked of one engine, the one on the active local unix socket, and every command
    /// is pinned to that socket. Without the CLI, an answer, or a local endpoint there are no rows; and when a
    /// probe fails its rows are left out rather than guessed.
    static func dockerItems(env: SystemDataEnvironment, control: StorageScanControl) async -> [SystemDataItem] {
        let engine = await dockerEngineItems(env: env, control: control)
        let explained = engine.items.reduce(0) { $0 + $1.sizeBytes }
        return dockerDiskImageItems(env: env, engine: engine.kind, explainedBytes: explained) + engine.items
    }

    private static func dockerEngineItems(env: SystemDataEnvironment, control: StorageScanControl) async
        -> (kind: SystemDataDockerRules.DiskImageKind?, items: [SystemDataItem]) {
        guard let docker = SystemDataCatalog.executable(named: "docker", in: env.toolSearchPaths),
              let socket = SystemDataDockerRules.localSocketPath(
                contextHost: await env.run(docker, ["context", "inspect", "--format", "{{json .Endpoints.docker.Host}}"])) else { return (nil, []) }
        let host = SystemDataDockerRules.hostArguments(socket: socket)
        guard let usage = SystemDataDockerRules.usage(await env.run(docker, host + ["system", "df", "-v", "--format", "json"])) else { return (nil, []) }
        let now = env.now()
        let inspected = usage.containers.isEmpty ? [] : SystemDataDockerRules.inspectedContainers(
            await env.run(docker, host + ["inspect", "--type", "container", "--format", SystemDataDockerRules.inspectFormat] + usage.containers.map(\.id)),
            count: usage.containers.count)
        let dangling = SystemDataDockerRules.danglingImages(
            await env.run(docker, host + ["image", "ls", "--filter", "dangling=true", "--no-trunc", "--format", "json"]))

        var items: [SystemDataItem] = []
        items += dockerBuildCacheItems(docker: docker, host: host, records: usage.buildCache, now: now)
        items += dockerContainerItems(docker: docker, host: host, containers: usage.containers, inspected: inspected, now: now)
        if let dangling, let item = dockerDanglingImagesItem(docker: docker, host: host, dangling: dangling, usage: usage) { items.append(item) }
        if let inspected, let item = await dockerImagesItem(docker: docker, host: host, usage: usage, inspected: inspected, env: env, control: control) { items.append(item) }
        if let item = dockerVolumesItem(volumes: usage.volumes) { items.append(item) }
        return (SystemDataDockerRules.engineKind(socket: socket), items)
    }

    private static func dockerBuildCacheItems(docker: String, host: [String], records: [SystemDataDockerRules.CacheRecord], now: Date) -> [SystemDataItem] {
        let total = SystemDataDockerRules.reclaimableBuildCacheBytes(records)
        let old = min(total, SystemDataDockerRules.oldBuildCacheBytes(records, now: now))
        var items: [SystemDataItem] = []
        if old > 0 {
            items.append(SystemDataItem(
                id: dockerOldBuildCacheID, group: .docker, title: String(localized: "Eski Docker derleme önbelleği"),
                detail: String(localized: "7 günden uzun süredir kullanılmayan BuildKit önbelleği. Aynı adımlar yeniden derlenince oluşur; o derleme bir kez yavaşlar."),
                safety: .safe, regeneration: .rebuildsLocally, paths: [], sizeBytes: old,
                action: .run(SystemDataCommand(docker, host + ["builder", "prune", "--all", "--force", "--filter", "until=\(SystemDataDockerRules.oldBuildCacheHours)h"]))))
        }
        if total - old > 0 {
            items.append(SystemDataItem(
                id: dockerBuildCacheID, group: .docker, title: String(localized: "Docker derleme önbelleği"),
                detail: String(localized: "Son 7 günde kullanılmış BuildKit önbelleği; devam eden derlemelerin önbelleği kalır. Sonraki derlemeler yavaşlar."),
                safety: .review, regeneration: .rebuildsLocally, paths: [], sizeBytes: total - old,
                action: .run(SystemDataCommand(docker, host + ["builder", "prune", "--all", "--force"])),
                warning: String(localized: "Son 7 günde kullanılan derleme önbelleği de silinir; sonraki derlemeler baştan çalışır.")))
        }
        return items
    }

    private static func dockerContainerItems(docker: String, host: [String], containers: [SystemDataDockerRules.Container],
                                             inspected: [SystemDataDockerRules.InspectedContainer]?, now: Date) -> [SystemDataItem] {
        guard let inspected else { return [] }
        let sizes = Dictionary(containers.map { ($0.id, $0.writableBytes) }, uniquingKeysWith: { first, _ in first })
        let stopped = inspected.filter(\.isStopped)
        let old = stopped.filter { !$0.isComposeManaged && $0.isStopped(forMoreThan: SystemDataDockerRules.stoppedContainerHours, now: now) }
        let oldIDs = Set(old.map(\.id))
        let rest = stopped.filter { !oldIDs.contains($0.id) }
        func row(_ id: String, _ list: [SystemDataDockerRules.InspectedContainer], title: String, detail: String, safety: SystemDataSafety) -> SystemDataItem? {
            guard !list.isEmpty else { return nil }
            return SystemDataItem(id: id, group: .docker, title: title, detail: detail, safety: safety, regeneration: .doesNotReturn, paths: [],
                                  sizeBytes: list.reduce(0) { $0 + (sizes[$1.id] ?? 0) },
                                  action: .run(SystemDataCommand(docker, host + ["rm"] + list.map { SystemDataDockerRules.shortID($0.id) })),
                                  warning: safety == .safe ? nil : String(localized: "Konteynerlerin içindeki dosyalar kalıcı olarak silinir."))
        }
        let undated = rest.contains { $0.status == "exited" && $0.finished == nil }
        let unverified = undated ? " " + String(localized: "Doğrulanamadı: bazı konteynerlerin ne zaman durduğu okunamadı.") : ""
        return [row(dockerOldContainersID, old, title: String(localized: "Eski durmuş Docker konteynerleri"),
                    detail: String(localized: "3 günden uzun süredir duran konteynerler. Konteynerin kendi içindeki dosyalar da gider; imajlar ve birimler kalır, Compose konteyneri yeniden oluşturur."),
                    safety: .safe),
                row(dockerContainersID, rest, title: String(localized: "Durmuş Docker konteynerleri"),
                    detail: String(localized: "Son 3 günde durmuş ya da Compose’un yönettiği konteynerler. Konteynerin kendi içindeki dosyalar da gider; imajlar ve birimler kalır.") + unverified,
                    safety: .review)].compactMap { $0 }
    }

    private static func dockerDanglingImagesItem(docker: String, host: [String], dangling: [SystemDataDockerRules.DanglingImage],
                                                 usage: SystemDataDockerRules.Usage) -> SystemDataItem? {
        let bytes = SystemDataDockerRules.danglingImageBytes(dangling, usage: usage)
        guard bytes > 0 else { return nil }
        return SystemDataItem(
            id: dockerDanglingImagesID, group: .docker, title: String(localized: "Etiketsiz Docker imajları"),
            detail: String(localized: "Etiketi ve konteyneri olmayan imajlar, genelde eski derlemelerin kalıntısı. Gerekirse yeniden derlenir."),
            safety: .safe, regeneration: .rebuildsLocally, paths: [], sizeBytes: bytes,
            action: .run(SystemDataCommand(docker, host + ["image", "prune", "--force"])))
    }

    /// Images nothing uses, old, and named by no project's Compose file. Without the container list or a complete
    /// project search there is no row: what a project still needs is then unknown.
    private static func dockerImagesItem(docker: String, host: [String], usage: SystemDataDockerRules.Usage,
                                         inspected: [SystemDataDockerRules.InspectedContainer], env: SystemDataEnvironment,
                                         control: StorageScanControl) async -> SystemDataItem? {
        var files = Set<String>()
        var projects = Set<String>()
        for container in usage.containers {
            let labels = SystemDataDockerCompose.composeLabels(container.labels)
            files.formUnion(labels.files)
            if let project = labels.project { projects.insert(project) }
        }
        let home = env.home
        let (knownFiles, knownProjects) = (files, projects)
        guard let references = await StorageWork.run(control, {
            SystemDataDockerCompose.referencesInProjects(home: home, roots: SystemDataCatalog.projectRoots, extraFiles: knownFiles,
                                                         projectNames: knownProjects, control: control)
        }) else { return nil }
        let unused = SystemDataDockerRules.unusedOldImages(usage: usage, inspected: inspected, references: references, now: env.now())
        let bytes = unused.reduce(0) { $0 + $1.bytes }
        guard bytes > 0 else { return nil }
        return SystemDataItem(
            id: dockerImagesID, group: .docker, title: String(localized: "Kullanılmayan Docker imajları"),
            detail: String(localized: "Hiçbir konteynerin kullanmadığı, 30 günden eski ve hiçbir proje Compose dosyasında geçmeyen imajlar. Gerekince yeniden çekilir ya da derlenir."),
            safety: .review, regeneration: .downloadsAgain, paths: [], sizeBytes: bytes,
            action: .run(SystemDataCommand(docker, host + ["image", "rm"] + unused.flatMap(\.references))),
            warning: String(localized: "İmajlar silinir; kullanmak istersen yeniden çekilmeleri ya da derlenmeleri gerekir."))
    }

    /// One manual row for every volume no container uses: MacPocket never removes a volume, because it can hold a
    /// database. The row says how much there is, which are largest, and how to remove one by hand.
    private static func dockerVolumesItem(volumes: [SystemDataDockerRules.Volume]) -> SystemDataItem? {
        guard let unused = SystemDataDockerRules.unusedVolumes(volumes) else { return nil }
        let size = unused.bytes.formatted(.byteCount(style: .file))
        let largest = unused.largest.map { "\(SystemDataDockerRules.displayName($0.name)) (\($0.bytes.formatted(.byteCount(style: .file))))" }.joined(separator: ", ")
        return SystemDataItem(
            id: dockerVolumesID, group: .docker, title: String(localized: "Kullanılmayan Docker birimleri"),
            detail: String(localized: "\(unused.count) birim hiçbir konteynere bağlı değil, toplam \(size). En büyükleri: \(largest)."),
            safety: .manual, regeneration: .doesNotReturn, paths: [], sizeBytes: unused.bytes,
            action: .manual(hint: String(localized: "Birimleri Docker’ın kendi arayüzünden ya da terminalde “docker volume rm <ad>” ile tek tek sil; MacPocket birim silmez.")),
            warning: String(localized: "Veritabanı verisi kalıcı olarak silinir."))
    }
}
