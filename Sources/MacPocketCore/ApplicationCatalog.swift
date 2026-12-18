import CoreServices
import Foundation
import Security

// MARK: - Footprint

/// What the code signature says about a bundle. Only the signature itself is checked (not every resource),
/// which keeps a large app to a few milliseconds.
public enum ApplicationSignature: String, Sendable, Equatable {
    case valid, unsigned, invalid
}

/// Size, last use and signature of one installed application.
public struct ApplicationFootprint: Sendable, Equatable {
    /// Allocated bytes of the bundle; nil while it has not been measured.
    public var bytes: Int64?
    /// Spotlight's last-used date; nil when the app was never opened or Spotlight has no record.
    public var lastUsed: Date?
    public var signature: ApplicationSignature?

    public init(bytes: Int64? = nil, lastUsed: Date? = nil, signature: ApplicationSignature? = nil) {
        self.bytes = bytes
        self.lastUsed = lastUsed
        self.signature = signature
    }
}

/// File system and system-framework access behind the footprint cache, so tests can count and control calls.
public protocol ApplicationFootprintProbing: Sendable {
    func bytes(of url: URL) async throws -> Int64
    func lastUsed(_ url: URL) -> Date?
    func signature(_ url: URL) -> ApplicationSignature
}

public struct SystemApplicationFootprintProbe: ApplicationFootprintProbing {
    public init() {}

    /// Allocated size with hard links counted once; runs on a GCD thread so it never blocks the Swift pool.
    public func bytes(of url: URL) async throws -> Int64 {
        let control = StorageScanControl(maximumDuration: 120)
        let measurement = await StorageWork.run(control) { DirectorySizer.measure(url.path, control: control, links: HardLinkRegistry()) }
        try Task.checkCancellation()
        return measurement.allocatedBytes
    }

    public func lastUsed(_ url: URL) -> Date? {
        guard let item = MDItemCreateWithURL(kCFAllocatorDefault, url as CFURL) else { return nil }
        return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
    }

    public func signature(_ url: URL) -> ApplicationSignature {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return .invalid }
        let status = SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSDoNotValidateResources), nil)
        switch status {
        case errSecSuccess: return .valid
        case errSecCSUnsigned: return .unsigned
        default: return .invalid
        }
    }
}

/// One application's footprint as it arrives; `cached` says the size came from the cache.
public struct ApplicationMeasurement: Sendable, Equatable {
    public let id: String
    public let footprint: ApplicationFootprint
    public let cached: Bool
}

/// Measures applications incrementally and remembers sizes and signatures.
///
/// State is per instance and in memory only: a relaunch measures everything once more. An entry is reused
/// while the bundle and its Info.plist keep the same inode and modification time; an update or reinstall
/// changes one of them and the app is measured again. Entries for apps that are no longer listed are dropped
/// on the next pass, so the cache never outgrows the inventory.
public actor ApplicationFootprintCache {
    struct Fingerprint: Equatable {
        let bundle: FileIdentity
        let plist: FileIdentity?
    }
    private struct Entry {
        let fingerprint: Fingerprint
        let bytes: Int64
        let signature: ApplicationSignature
    }

    private let probe: any ApplicationFootprintProbing
    private let concurrency: Int
    private var entries: [String: Entry] = [:]

    public init(probe: any ApplicationFootprintProbing = SystemApplicationFootprintProbe(), concurrency: Int = 4) {
        self.probe = probe
        self.concurrency = max(1, concurrency)
    }

    /// Yields cached apps first, then each remaining app as soon as it is measured. Cancelling the consuming
    /// task (or dropping the stream) cancels the measurement.
    public nonisolated func measure(_ applications: [InstalledApplication]) -> AsyncThrowingStream<ApplicationMeasurement, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await self.run(applications) { continuation.yield($0) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    var cachedCount: Int { entries.count }

    private func run(_ applications: [InstalledApplication], yield: @Sendable (ApplicationMeasurement) -> Void) async throws {
        let listed = Set(applications.map(\.id))
        entries = entries.filter { listed.contains($0.key) }
        var pending: [(InstalledApplication, Fingerprint)] = []
        for application in applications {
            try Task.checkCancellation()
            guard let fingerprint = Self.fingerprint(application.url) else { continue }
            if let entry = entries[application.id], entry.fingerprint == fingerprint {
                yield(.init(id: application.id, footprint: .init(bytes: entry.bytes, lastUsed: probe.lastUsed(application.url),
                                                                 signature: entry.signature), cached: true))
            } else {
                pending.append((application, fingerprint))
            }
        }
        let probe = probe
        try await withThrowingTaskGroup(of: (String, Fingerprint, Int64, ApplicationSignature, Date?).self) { group in
            var next = 0
            func enqueue() {
                guard next < pending.count else { return }
                let (application, fingerprint) = pending[next]
                next += 1
                group.addTask {
                    try Task.checkCancellation()
                    let bytes = try await probe.bytes(of: application.url)
                    return (application.id, fingerprint, bytes, probe.signature(application.url), probe.lastUsed(application.url))
                }
            }
            for _ in 0..<min(concurrency, pending.count) { enqueue() }
            while let (id, fingerprint, bytes, signature, lastUsed) = try await group.next() {
                entries[id] = Entry(fingerprint: fingerprint, bytes: bytes, signature: signature)
                yield(.init(id: id, footprint: .init(bytes: bytes, lastUsed: lastUsed, signature: signature), cached: false))
                enqueue()
            }
        }
    }

    static func fingerprint(_ url: URL) -> Fingerprint? {
        guard let bundle = try? FileIdentity.read(url) else { return nil }
        return Fingerprint(bundle: bundle, plist: try? FileIdentity.read(url.appendingPathComponent("Contents/Info.plist")))
    }
}

// MARK: - Catalog query

/// Where an application came from, as the manager groups it.
public enum ApplicationStore: String, Sendable, CaseIterable, Identifiable {
    case appStore, setapp, other
    public var id: String { rawValue }

    public init(_ channel: ApplicationChannel) {
        switch channel {
        case .appStore: self = .appStore
        case .setapp: self = .setapp
        case .system, .sparkle, .unknown: self = .other
        }
    }

    public var localizedTitle: String {
        switch self {
        case .appStore: String(localized: "App Store")
        case .setapp: String(localized: "Setapp")
        case .other: String(localized: "Diğer")
        }
    }
}

public enum ApplicationVendor {
    private static let knownNames = ["apple": "Apple", "google": "Google", "microsoft": "Microsoft", "jetbrains": "JetBrains",
                                     "adobe": "Adobe", "mozilla": "Mozilla", "docker": "Docker", "github": "GitHub",
                                     "openai": "OpenAI", "anthropic": "Anthropic", "autodesk": "Autodesk", "tinyspeck": "Slack"]

    /// Top-level domains that start the reverse-DNS bundle identifiers developers actually use.
    /// A name that starts with anything else (`group.`, a Team ID, `main.kts…`) is not an app's own identifier.
    public static let reverseDNSRoots: Set<String> = [
        "com", "org", "net", "io", "app", "co", "dev", "pro", "info", "edu", "me", "sh", "ai", "tv", "cc", "fm", "im", "is",
        "ly", "to", "gg", "so", "xyz", "de", "us", "ru", "uk", "fr", "jp", "ch", "nl", "se", "eu", "at", "be", "it", "es",
        "pl", "cz", "dk", "fi", "no", "ca", "au", "nz", "kr", "cn", "tw", "hk", "in", "br", "tr", "ua", "il", "sg",
    ]

    /// The organisation part of a reverse-DNS bundle identifier (`com.google.Chrome` → `google`), or nil.
    public static func key(for bundleID: String) -> String? {
        let parts = bundleID.lowercased().split(separator: ".")
        guard parts.count >= 3, reverseDNSRoots.contains(String(parts[0])) else { return nil }
        let key = String(parts[1])
        return key.count >= 2 ? key : nil
    }

    public static func displayName(for key: String) -> String {
        knownNames[key] ?? key.prefix(1).uppercased() + key.dropFirst()
    }
}

public enum ApplicationFilter: Hashable, Sendable {
    case all, unused, suspicious, selected
    case store(ApplicationStore)
    case vendor(String)
}

public enum ApplicationSort: String, Sendable, CaseIterable, Identifiable {
    case name, size, lastUsed
    public var id: String { rawValue }
    public var localizedTitle: String {
        switch self {
        case .name: String(localized: "Ad")
        case .size: String(localized: "Boyut")
        case .lastUsed: String(localized: "Son kullanım")
        }
    }
}

/// Pure filtering, counting and sorting for the application manager; no file system access.
public struct ApplicationCatalogQuery: Sendable {
    /// Not opened for this long: listed as unused.
    public static let unusedInterval: TimeInterval = 90 * 24 * 60 * 60
    /// A vendor gets its own filter only when it has at least this many apps.
    public static let minimumVendorApplications = 2

    public let applications: [InstalledApplication]
    public let footprints: [String: ApplicationFootprint]
    public let selection: Set<String>
    public let now: Date

    public init(applications: [InstalledApplication], footprints: [String: ApplicationFootprint], selection: Set<String>, now: Date = Date()) {
        self.applications = applications
        self.footprints = footprints
        self.selection = selection
        self.now = now
    }

    /// Unknown last use (never opened, or no Spotlight record) is not counted as unused: removing an app needs
    /// evidence.
    public func isUnused(_ application: InstalledApplication) -> Bool {
        guard let lastUsed = footprints[application.id]?.lastUsed else { return false }
        return now.timeIntervalSince(lastUsed) >= Self.unusedInterval
    }

    public func isSuspicious(_ application: InstalledApplication) -> Bool {
        guard let signature = footprints[application.id]?.signature else { return false }
        return signature != .valid
    }

    public func matches(_ application: InstalledApplication, _ filter: ApplicationFilter) -> Bool {
        switch filter {
        case .all: true
        case .unused: isUnused(application)
        case .suspicious: isSuspicious(application)
        case .selected: selection.contains(application.id)
        case .store(let store): ApplicationStore(application.channel) == store
        case .vendor(let key): ApplicationVendor.key(for: application.bundleID) == key
        }
    }

    public func count(_ filter: ApplicationFilter) -> Int { applications.reduce(0) { $0 + (matches($1, filter) ? 1 : 0) } }

    /// Vendors with enough apps for a filter of their own, most apps first.
    public var vendors: [(key: String, count: Int)] {
        var counts: [String: Int] = [:]
        for application in applications { if let key = ApplicationVendor.key(for: application.bundleID) { counts[key, default: 0] += 1 } }
        return counts.filter { $0.value >= Self.minimumVendorApplications }
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .map { (key: $0.key, count: $0.value) }
    }

    public func rows(_ filter: ApplicationFilter, search: String, sort: ApplicationSort) -> [InstalledApplication] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let matching = applications.filter {
            matches($0, filter) && (query.isEmpty || "\($0.name) \($0.bundleID)".localizedCaseInsensitiveContains(query))
        }
        func byName(_ lhs: InstalledApplication, _ rhs: InstalledApplication) -> Bool {
            lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
        switch sort {
        case .name: return matching.sorted(by: byName)
        case .size:
            return matching.sorted {
                let left = footprints[$0.id]?.bytes ?? -1, right = footprints[$1.id]?.bytes ?? -1
                return left != right ? left > right : byName($0, $1)
            }
        case .lastUsed:
            // Oldest use first: the apps most likely to be removed come to the top; never-seen apps go last.
            return matching.sorted {
                let left = footprints[$0.id]?.lastUsed ?? .distantFuture, right = footprints[$1.id]?.lastUsed ?? .distantFuture
                return left != right ? left < right : byName($0, $1)
            }
        }
    }

    /// Total measured size of `ids`; apps still being measured add nothing.
    public func bytes(of ids: Set<String>) -> Int64 {
        ids.reduce(0) { $0 + (footprints[$1]?.bytes ?? 0) }
    }
}

// MARK: - Installer files

/// A disk image or installer package left in Downloads or on the Desktop after an app was installed.
public struct InstallerFile: Identifiable, Sendable, Equatable {
    public var id: String { request.url.path }
    public let request: FileTrashRequest
    public let bytes: Int64
    public let modified: Date
    public var name: String { request.url.lastPathComponent }

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id && lhs.request.identity == rhs.request.identity }
}

public enum InstallerFileScanner {
    public static let extensions: Set<String> = ["dmg", "pkg", "mpkg", "xip"]
    /// The folders users download installers to.
    public static func defaultFolders(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        [home.appendingPathComponent("Downloads"), home.appendingPathComponent("Desktop")]
    }
    static let entryLimit = 5_000

    /// What a scan found, the folders it could not read, and whether disk images were left out because the
    /// mounted ones could not be told.
    public struct Result: Sendable {
        public let files: [InstallerFile]
        public let unreadable: [URL]
        public let diskImagesUnchecked: Bool

        public init(files: [InstallerFile], unreadable: [URL], diskImagesUnchecked: Bool) {
            self.files = files
            self.unreadable = unreadable
            self.diskImagesUnchecked = diskImagesUnchecked
        }
    }

    /// Installer files directly in each folder or one folder below it. Symlinks are skipped, an unreadable
    /// folder is skipped (and reported through `unreadable`), and the walk is bounded and cancellable.
    /// A disk image is never listed when it is encrypted (a personal vault, not an installer) or mounted right
    /// now; with `mountedImages` nil (unknown) no disk image is listed at all.
    public static func scan(folders: [URL] = defaultFolders(), mountedImages: Set<String>?) async throws -> Result {
        let mounted = mountedImages.map { Set($0.map { existingCanonicalPath(URL(fileURLWithPath: $0)) ?? $0 }) }
        return try await withThrowingTaskGroup(of: ([InstallerFile], URL?).self) { group in
            for folder in folders {
                group.addTask {
                    guard let root = try? canonicalFileURL(folder) else { return ([], nil) }
                    guard let files = try scanFolder(root) else { return ([], folder) }
                    return (files.filter { keeps($0, mounted: mounted) }, nil)
                }
            }
            var files: [InstallerFile] = [], unreadable: [URL] = []
            for try await (found, failed) in group {
                files += found
                if let failed { unreadable.append(failed) }
            }
            return Result(files: files.sorted { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.name < $1.name },
                          unreadable: unreadable, diskImagesUnchecked: mountedImages == nil)
        }
    }

    /// Why a disk image must not be deleted right now: it is mounted, or which images are mounted cannot be
    /// told. Nil for anything else.
    public static func reasonToKeep(_ file: InstallerFile, mounted: Set<String>?) -> String? {
        guard file.request.url.pathExtension.lowercased() == "dmg" else { return nil }
        guard let mounted else { return String(localized: "Bağlı disk görüntüleri okunamadı; silinmedi.") }
        let canonical = Set(mounted.map { existingCanonicalPath(URL(fileURLWithPath: $0)) ?? $0 })
        let path = existingCanonicalPath(file.request.url) ?? file.request.url.path
        return canonical.contains(path) ? String(localized: "Disk görüntüsü şu an bağlı; önce çıkar, sonra sil.") : nil
    }

    static func keeps(_ file: InstallerFile, mounted: Set<String>?) -> Bool {
        guard file.request.url.pathExtension.lowercased() == "dmg" else { return true }
        guard let mounted, !mounted.contains(file.request.url.path) else { return false }
        return !isEncryptedDiskImage(file.request.url)
    }

    /// Encrypted disk images start with `encrcdsa` (version 2) or end with `cdsaencr` (version 1). An image that
    /// cannot be read counts as encrypted, so it stays.
    static func isEncryptedDiskImage(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return true }
        defer { try? handle.close() }
        let marker = 8
        guard let head = try? handle.read(upToCount: marker), let end = try? handle.seekToEnd(), end >= UInt64(marker) else { return true }
        if head == Data("encrcdsa".utf8) { return true }
        guard (try? handle.seek(toOffset: end - UInt64(marker))) != nil, let tail = try? handle.read(upToCount: marker) else { return true }
        return tail == Data("cdsaencr".utf8)
    }

    /// The disk images mounted right now, from `hdiutil info`; nil when it does not answer.
    public static func mountedDiskImages() async -> Set<String>? {
        guard let result = try? await BoundedProcess.run("/usr/bin/hdiutil", ["info", "-plist"], timeout: 15), result.status == 0 else { return nil }
        return mountedImagePaths(plist: Data(result.output.utf8))
    }

    static func mountedImagePaths(plist: Data) -> Set<String>? {
        guard let object = try? PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any] else { return nil }
        let images = object["images"] as? [[String: Any]] ?? []
        return Set(images.compactMap { $0["image-path"] as? String })
    }

    private static func scanFolder(_ root: URL) throws -> [InstallerFile]? {
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil,
                                                              options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return nil }
        guard (try? FileManager.default.contentsOfDirectory(atPath: root.path)) != nil else { return nil }
        var files: [InstallerFile] = []
        var count = 0
        while let url = enumerator.nextObject() as? URL {
            count += 1
            if count.isMultiple(of: 128) { try Task.checkCancellation() }
            if count > entryLimit { break }
            // skipDescendants is only ever called on a directory: on anything else it would skip the next folder.
            guard let identity = try? FileIdentity.read(url), !identity.isSymbolicLink else { continue }
            if identity.isDirectory {
                // Look one folder deep; a .pkg bundle (a directory) is itself an installer.
                if extensions.contains(url.pathExtension.lowercased()) {
                    enumerator.skipDescendants()
                } else {
                    if enumerator.level >= 2 { enumerator.skipDescendants() }
                    continue
                }
            }
            guard extensions.contains(url.pathExtension.lowercased()) else { continue }
            var info = stat()
            let bytes: Int64 = identity.isDirectory ? DirectorySizer.measure(url.path, control: StorageScanControl(), links: HardLinkRegistry()).allocatedBytes
                : (lstat(url.path, &info) == 0 ? info.allocatedByteCount : 0)
            let modified = Date(timeIntervalSince1970: TimeInterval(identity.modifiedSeconds))
            files.append(.init(request: .init(url: url, identity: identity, root: root), bytes: bytes, modified: modified))
        }
        return files
    }
}
