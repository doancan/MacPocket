import Foundation

/// An app open at scan time.
public struct RunningApplicationInfo: Sendable, Equatable {
    public let bundleID: String?
    public let name: String?
    public init(bundleID: String?, name: String?) { self.bundleID = bundleID; self.name = name }
}

/// Rules for the per-app folders in `~/Library/Caches`: one row per app, so a person can keep one app's cache
/// and clear the rest.
enum SystemDataAppCaches {
    /// Bookkeeping files never offered for removal.
    static let ignoredNames: Set<String> = [".DS_Store", ".localized", ".com.apple.timemachine.supported"]

    /// Cache folders that belong to macOS components even without a `com.apple.` prefix.
    static let systemCacheNames: Set<String> = [
        "CloudKit", "GeoServices", "FamilyCircle", "PassKit", "Metal", "SiriTTS", "TemporaryItems",
        "familycircled", "storeassetd", "storedownloadd", "nsurlsessiond", "akd", "ColorSync", "Microsoft Edge Updater",
    ]

    static let minimumBytes: Int64 = 1_000_000

    static func isSystemCache(_ name: String) -> Bool {
        name.hasPrefix("com.apple.") || systemCacheNames.contains(name)
    }

    /// The running app that owns a cache folder named `name`, if any: its bundle identifier is the name or a
    /// dotted prefix of it (`com.example.app.helper`), or its name is the folder name, ignoring case.
    static func runningOwner(of name: String, running: [RunningApplicationInfo]) -> RunningApplicationInfo? {
        let lowered = name.lowercased()
        return running.first { app in
            if let id = app.bundleID?.lowercased(), !id.isEmpty, lowered == id || lowered.hasPrefix(id + ".") { return true }
            if let appName = app.name?.lowercased(), !appName.isEmpty, lowered == appName { return true }
            return false
        }
    }

    /// Bundle identifiers that may own a folder named like one: the name and its dotted prefixes down to two
    /// parts (`com.example.app.helper` → `com.example.app.helper`, `com.example.app`, `com.example`). Removal
    /// refuses while any of them is open, also when the app was started after the scan.
    static func ownerBundleIDs(folderName name: String) -> [String] {
        guard name.range(of: #"^[A-Za-z0-9_-]+(\.[A-Za-z0-9_-]+)+$"#, options: .regularExpression) != nil else { return [] }
        let parts = name.split(separator: ".")
        return (2...parts.count).reversed().map { parts.prefix($0).joined(separator: ".") }
    }
}

/// Browser profiles some tools keep under `~/Library/Caches` (a test browser's persistent profile, for one). A
/// profile holds sign-ins and site data, so a cache folder with one in it is never Safe.
enum SystemDataBrowserProfiles {
    /// Names Chromium and Firefox profiles keep cookies, saved logins and site storage under. None of them is
    /// ever a cache: Chromium's own caches are `Cache`, `Code Cache`, `GPUCache` and the like.
    static let evidenceNames: Set<String> = [
        "Local State", "Cookies", "Login Data", "Web Data", "Local Storage", "IndexedDB",   // Chromium
        "cookies.sqlite", "logins.json", "key4.db",                                        // Firefox
        "Cookies.binarycookies",                                                           // WebKit
    ]
    /// Levels below the cache folder that are looked at: `<folder>/<profile>/Default/Network/Cookies` is four.
    static let maximumDepth = 5
    /// Entries looked at before giving up; the largest cache folders on a developer Mac stay well below it.
    static let maximumEntries = 200_000
    private static let cancellationInterval = 1_000
    /// How long the check right before a removal may look.
    static let recheckSeconds: TimeInterval = 60

    enum Evidence: Equatable {
        case none
        case found
        /// The folder could not be looked at in full (unreadable, over the limit, cancelled).
        case unknown
    }

    /// Looks for a browser profile in `path`, down to `maximumDepth` levels. Never follows links. Blocking;
    /// gives up as `.unknown` when `shouldStop` turns true.
    static func evidence(in path: String, maximumDepth: Int = maximumDepth, maximumEntries: Int = maximumEntries,
                         shouldStop: () -> Bool = { false }) -> Evidence {
        var result = Evidence.none
        var visited = 0
        let started = TreeWalker.walk(path) { entry in
            if entry.kind == .directoryPost { return .proceed }
            // Something removed while the walk runs is not part of the folder any more.
            if entry.kind == .unreadable && entry.error == ENOENT && entry.level > 0 { return .proceed }
            if entry.kind == .unreadable { result = .unknown; return .stop }
            visited += 1
            if visited > maximumEntries || visited % cancellationInterval == 0 && shouldStop() { result = .unknown; return .stop }
            if entry.level > 0, evidenceNames.contains((entry.path as NSString).lastPathComponent) { result = .found; return .stop }
            return entry.kind == .directory && entry.level >= maximumDepth ? .skipDescendants : .proceed
        }
        return started ? result : .unknown
    }

    /// The pre-removal check for per-app cache rows: false once a profile is found in one of the row's folders,
    /// nil when a folder cannot be looked at.
    static func reprove(_ item: SystemDataItem, _ env: SystemDataEnvironment) async -> Bool? {
        let control = StorageScanControl(maximumDuration: recheckSeconds)
        let deadline = Date().addingTimeInterval(recheckSeconds)
        let findings = await StorageWork.run(control) {
            item.paths.map { evidence(in: $0) { control.isCancelled || Date() >= deadline } }
        }
        var verdict: Bool? = true
        for finding in findings {
            switch finding {
            case .found: return false
            case .unknown: verdict = nil
            case .none: break
            }
        }
        return verdict
    }
}

/// Rules for `~/Downloads`. These are the person's own files, so every row is Review, one per entry.
enum SystemDataDownloads {
    static let ageDays = 90
    static let installerExtensions: Set<String> = ["dmg", "pkg", "iso", "xip"]

    static func isInstaller(_ name: String) -> Bool {
        installerExtensions.contains((name as NSString).pathExtension.lowercased())
    }

    enum LastUse: Equatable {
        case gone
        /// The walk was stopped or ran out of budget, or the entry itself could not be looked at: anything
        /// inside may be newer, so it is never taken as untouched.
        case unknown
        case at(Date)
    }

    /// When the entry was last used: the newest of its own change, any change inside it and when it arrived
    /// in the folder. A file downloaded yesterday keeps the change date the server gave it, so the change
    /// date alone would call it old. Blocking; bounded by `control`.
    static func lastUse(_ path: String, control: StorageScanControl) -> LastUse {
        var info = stat()
        guard lstat(path, &info) == 0 else { return errno == ENOENT ? .gone : .unknown }
        guard !control.isCancelled, !control.isStopped else { return .unknown }
        var newest = Double(info.st_mtimespec.tv_sec)
        if (info.st_mode & S_IFMT) == S_IFDIR {
            var pending = 0
            var cutShort = false
            TreeWalker.walk(path) { entry in
                pending += 1
                if pending >= DirectorySizer.batch {
                    guard control.record(entries: pending, bytes: 0) else { cutShort = true; return .stop }
                    pending = 0
                }
                if entry.kind == .file || entry.kind == .directory { newest = max(newest, Double(entry.modified)) }
                return .proceed
            }
            // A walk that finished counts even when its last batch crosses the budget.
            if cutShort || !control.record(entries: pending, bytes: 0) && (control.isCancelled || control.isStopped) { return .unknown }
        }
        let added = (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.addedToDirectoryDateKey]))?.addedToDirectoryDate
        return .at(Date(timeIntervalSince1970: max(newest, added?.timeIntervalSince1970 ?? 0)))
    }
}

extension SystemDataScanner {
    /// One row per app folder in `~/Library/Caches` that no catalog row explains. A folder that is, holds or
    /// sits in a catalog location is left to that row, so nothing is counted or removed twice and that row's
    /// own rules (busy apps, safety) stay in charge.
    static func appCacheItems(env: SystemDataEnvironment, control: StorageScanControl, links: HardLinkRegistry,
                              completeness: ScanCompleteness, catalogPaths: [String]) async -> [SystemDataItem] {
        let caches = env.home.appending(path: "Library/Caches", directoryHint: .isDirectory)
        // A cache folder reached through a link points somewhere MacPocket did not choose; it is never walked.
        guard SystemDataProjectFinder.isRealDirectory(caches.path), SystemDataCatalog.isUnlinked(caches, home: env.home) else { return [] }
        let running = env.runningApplications()
        let folders = childFolders(of: caches).filter { folder in
            !SystemDataAppCaches.ignoredNames.contains(folder.name) && !catalogPaths.contains { covered in
                covered == folder.path || covered.hasPrefix(folder.path + "/") || folder.path.hasPrefix(covered + "/")
            }
        }
        let items = await concurrentMap(folders) { folder -> SystemDataItem? in
            let system = SystemDataAppCaches.isSystemCache(folder.name)
            var busy = SystemDataAppCaches.ownerBundleIDs(folderName: folder.name)
            let appName = busy.lazy.compactMap(env.installedAppName).first
            if let owner = SystemDataAppCaches.runningOwner(of: folder.name, running: running)?.bundleID, !busy.contains(owner) {
                busy.append(owner)
            }
            // macOS's own caches are Review anyway; only a row that would be Safe is looked into.
            let profile = system ? nil : await StorageWork.run(control) {
                SystemDataBrowserProfiles.evidence(in: folder.path) { control.isCancelled || control.isStopped || control.limitReached }
            }
            let title = appName.map { String(localized: "\($0) önbelleği") } ?? folder.name
            let probe: SystemDataProbe
            switch profile {
            case nil:
                probe = SystemDataProbe(
                    id: "appCache.\(folder.name)", group: .appCaches, title: title,
                    detail: String(localized: "macOS bileşenine ait önbellek. Yalnız ne olduğunu biliyorsan sil."),
                    safety: .review, regeneration: .rebuildsLocally, locations: [], action: .removeContents, busyBundleIDs: busy)
            case .none?:
                probe = SystemDataProbe(
                    id: "appCache.\(folder.name)", group: .appCaches, title: title,
                    detail: String(localized: "Uygulamanın gerektiğinde yeniden oluşturduğu önbellek klasörü."),
                    safety: .safe, regeneration: .rebuildsLocally, locations: [], action: .removeContents, busyBundleIDs: busy)
            case .found?:
                probe = SystemDataProbe(
                    id: "appCache.\(folder.name)", group: .appCaches, title: title,
                    detail: String(localized: "Önbellek klasöründe bir tarayıcı profili var (çerezler, kayıtlı girişler, site verileri); bunlar yeniden oluşmaz."),
                    safety: .review, regeneration: .doesNotReturn, locations: [], action: .removeContents,
                    warning: String(localized: "Tarayıcı profili: oturumlar ve kayıtlı girişler silinir."), busyBundleIDs: busy)
            case .unknown?:
                probe = SystemDataProbe(
                    id: "appCache.\(folder.name)", group: .appCaches, title: title,
                    detail: String(localized: "Uygulamanın önbellek klasörü; içinde tarayıcı profili olup olmadığı denetlenemedi."),
                    safety: .review, regeneration: .doesNotReturn, locations: [], action: .removeContents,
                    warning: String(localized: "Denetlenemedi: içinde bir tarayıcı profili varsa oturumlar ve kayıtlı girişler silinir."), busyBundleIDs: busy)
            }
            guard let item = await measure(probe, paths: [folder.path], control: control, links: links, completeness: completeness, flags: env.fileFlags),
                  item.sizeBytes >= SystemDataAppCaches.minimumBytes else { return nil }
            return item
        }
        return items.sorted { $0.id < $1.id }
    }

    /// Old entries and installers in `~/Downloads`, one Review row each. An installer is listed as one at any
    /// age; anything else only once it is untouched for `SystemDataDownloads.ageDays` days.
    static func downloadItems(env: SystemDataEnvironment, control: StorageScanControl, links: HardLinkRegistry,
                              completeness: ScanCompleteness) async -> [SystemDataItem] {
        let downloads = env.home.appending(path: "Downloads", directoryHint: .isDirectory)
        guard SystemDataProjectFinder.isRealDirectory(downloads.path), SystemDataCatalog.isUnlinked(downloads, home: env.home),
              let root = existingCanonicalPath(downloads) else { return [] }
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []).sorted()
            .filter { !SystemDataAppCaches.ignoredNames.contains($0) }
        let cutoff = env.now().addingTimeInterval(-Double(SystemDataDownloads.ageDays) * 86_400)
        let items = await concurrentMap(names) { name -> SystemDataItem? in
            let path = root + "/" + name
            let installer = SystemDataDownloads.isInstaller(name)
            guard !control.isCancelled else { return nil }
            let found = await StorageWork.run(control) { () -> (lastUsed: Date, measurement: StorageMeasurement)? in
                var info = stat()
                // Links are never followed, measured or offered.
                guard lstat(path, &info) == 0, (info.st_mode & S_IFMT) != S_IFLNK,
                      case .at(let lastUsed) = SystemDataDownloads.lastUse(path, control: control),
                      installer || lastUsed < cutoff else { return nil }
                control.setCurrent(name)
                return (lastUsed, measureEntry(path, info: info, control: control, links: links))
            }
            guard let (lastUsed, measurement) = found else { return nil }
            completeness.note(measurement)
            guard measurement.allocatedBytes >= SystemDataAppCaches.minimumBytes else { return nil }
            return SystemDataItem(
                id: (installer ? "downloads.installer." : "downloads.old.") + name, group: .downloads, title: name,
                detail: installer
                    ? String(localized: "İndirilenler’deki kurulum dosyası; uygulama kurulduysa genellikle gerekmez.")
                    : String(localized: "İndirilenler’de \(SystemDataDownloads.ageDays) günden uzun süredir dokunulmamış öğe. Silmeden önce içine bak."),
                safety: .review, regeneration: installer ? .downloadsAgain : .doesNotReturn, paths: [path],
                sizeBytes: measurement.allocatedBytes, lastActivity: lastUsed,
                action: installer ? .removeFolder : .removeIfUntouched(days: SystemDataDownloads.ageDays))
        }
        return items.sorted { $0.id < $1.id }
    }
}
