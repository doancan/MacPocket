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
            let appName = SystemDataAppCaches.ownerBundleIDs(folderName: folder.name).lazy.compactMap(env.installedAppName).first
            var busy = SystemDataAppCaches.ownerBundleIDs(folderName: folder.name)
            if let owner = SystemDataAppCaches.runningOwner(of: folder.name, running: running)?.bundleID, !busy.contains(owner) {
                busy.append(owner)
            }
            let probe = SystemDataProbe(
                id: "appCache.\(folder.name)", group: .appCaches,
                title: appName.map { String(localized: "\($0) önbelleği") } ?? folder.name,
                detail: system
                    ? String(localized: "macOS bileşenine ait önbellek. Yalnız ne olduğunu biliyorsan sil.")
                    : String(localized: "Uygulamanın gerektiğinde yeniden oluşturduğu önbellek klasörü."),
                safety: system ? .review : .safe, regeneration: .rebuildsLocally, locations: [], action: .removeContents,
                busyBundleIDs: busy)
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
