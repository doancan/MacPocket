import Foundation

/// Xcode keeps one folder per project in DerivedData, named `<Name>-<28 letters>`, with an `info.plist`
/// that records which workspace it was built for. That is what ties build output to a project folder.
public enum SystemDataDerivedData {
    static let rootPath = "Library/Developer/Xcode/DerivedData"
    /// The single DerivedData row of versions before the split; still honoured when hidden.
    static let legacyID = "xcode.derivedData"
    /// Not a prefix of the project rows' ids, so hiding the shared caches leaves every project row.
    static let remainderID = "xcode.derivedDataShared"
    /// Per-project rows are this plus the DerivedData folder's name.
    static let projectIDPrefix = legacyID + "."

    /// The project name in a per-project folder name; nil for Xcode's shared folders (`ModuleCache.noindex`,
    /// `SymbolCache.noindex`, `Logs`) and anything else that is not a project's own folder.
    static func projectName(folderName: String) -> String? {
        folderName.wholeMatch(of: #/(.+)-[a-z]{28}/#).map { String($0.1) }
    }

    /// The `WorkspacePath` of an `info.plist`; nil when the data is not a plist or has no usable path.
    static func workspacePath(infoPlist: Data) -> String? {
        guard let plist = try? PropertyListSerialization.propertyList(from: infoPlist, format: nil) as? [String: Any],
              let path = plist["WorkspacePath"] as? String, path.hasPrefix("/") else { return nil }
        return path
    }

    /// The project's folder: the one holding an `.xcodeproj`/`.xcworkspace`, or the recorded path itself when
    /// Xcode opened a package folder directly.
    static func projectFolder(workspacePath: String) -> String {
        ["xcodeproj", "xcworkspace", "playground"].contains((workspacePath as NSString).pathExtension)
            ? (workspacePath as NSString).deletingLastPathComponent : workspacePath
    }

    /// Only "no such file" means gone: a folder macOS won't let MacPocket look into (Documents, Desktop without
    /// permission) still exists.
    static func pathIsGone(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) != 0 && errno == ENOENT
    }

    /// A project folder that is certainly gone: missing, and not on a drive that is merely unplugged.
    public static func projectIsGone(_ path: String) -> Bool {
        isOrphaned(workspacePath: path, exists: { !pathIsGone($0) })
    }

    /// True only when the workspace is certainly gone. A workspace on a volume that is not mounted is
    /// unknown, not gone, so its build output is not called orphaned.
    static func isOrphaned(workspacePath: String, exists: (String) -> Bool) -> Bool {
        if exists(workspacePath) { return false }
        let parts = workspacePath.split(separator: "/")
        if parts.first == "Volumes", parts.count > 1, !exists("/Volumes/" + parts[1]) { return false }
        return true
    }
}

extension SystemDataScanner {
    /// DerivedData split the way Hugging Face repositories are: one Safe row per project folder, plus one row
    /// for what is left in the folder (module and symbol caches, logs). Together they cover the same bytes
    /// the single DerivedData row used to, so nothing is counted twice.
    static func derivedDataItems(env: SystemDataEnvironment, control: StorageScanControl, links: HardLinkRegistry,
                                 completeness: ScanCompleteness) async -> [SystemDataItem] {
        let root = env.home.appending(path: SystemDataDerivedData.rootPath, directoryHint: .isDirectory)
        guard SystemDataProjectFinder.isRealDirectory(root.path), let rootPath = existingCanonicalPath(root) else { return [] }
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: rootPath)) ?? []).sorted()
        let projectFolders = names.filter {
            SystemDataDerivedData.projectName(folderName: $0) != nil && SystemDataProjectFinder.isRealDirectory(rootPath + "/" + $0)
        }
        let projectSet = Set(projectFolders)
        // The compilation cache has its own row (compilationCacheItems).
        let leftovers = names.filter { !projectSet.contains($0) && $0 != compilationCacheFolderName }.map { rootPath + "/" + $0 }

        var items = await concurrentMap(projectFolders) { name -> SystemDataItem? in
            let path = rootPath + "/" + name
            let origin = derivedDataOrigin(folder: path)
            let projectName = SystemDataDerivedData.projectName(folderName: name) ?? name
            var detail = origin?.orphaned == true
                ? String(localized: "Bu konumda artık proje yok (silinmiş veya taşınmış). Xcode’un bu yol için tuttuğu derleme çıktıları ve dizinleri; kaldırması güvenli.")
                : String(localized: "Xcode’un bu proje için derleme çıktıları ve dizinleri; sonraki derlemede yeniden oluşur.")
            // Several checkouts of one project share a name; the folder tells their rows apart.
            if let folder = origin?.projectFolder { detail += " " + (folder as NSString).abbreviatingWithTildeInPath }
            let probe = SystemDataProbe(id: SystemDataDerivedData.projectIDPrefix + name, group: .xcode, title: String(localized: "\(projectName) · DerivedData"),
                                        detail: detail, safety: .safe, regeneration: .rebuildsLocally, locations: [],
                                        action: .removeFolder, busyBundleIDs: ["com.apple.dt.Xcode"])
            return await measure(probe, paths: [path], control: control, links: links, completeness: completeness,
                                 flags: env.fileFlags, projectPath: origin?.projectFolder)
        }
        let leftover = SystemDataProbe(
            id: SystemDataDerivedData.remainderID, group: .xcode, title: String(localized: "DerivedData"),
            detail: String(localized: "Xcode’un projelere ait olmayan ortak önbellekleri (modül ve simge önbelleği, günlükler); bir sonraki derlemede yeniden oluşur."),
            safety: .safe, regeneration: .rebuildsLocally, locations: [], action: .removeFolder, busyBundleIDs: ["com.apple.dt.Xcode"])
        if let item = await measure(leftover, paths: leftovers, control: control, links: links, completeness: completeness, flags: env.fileFlags) {
            items.append(item)
        }
        return items.sorted { $0.id < $1.id }
    }

    /// Where a DerivedData folder came from; nil when its `info.plist` cannot be read, so the folder stays a
    /// plain row.
    private static func derivedDataOrigin(folder: String) -> (projectFolder: String, orphaned: Bool)? {
        guard let data = FileManager.default.contents(atPath: folder + "/info.plist"),
              let workspace = SystemDataDerivedData.workspacePath(infoPlist: data) else { return nil }
        let exists: (String) -> Bool = { !SystemDataDerivedData.pathIsGone($0) }
        return (SystemDataDerivedData.projectFolder(workspacePath: workspace),
                SystemDataDerivedData.isOrphaned(workspacePath: workspace, exists: exists))
    }
}

/// One project's cost on disk: its build folders and DerivedData folders together.
public struct SystemDataProjectFootprint: Sendable, Equatable {
    public let path: String
    public let name: String
    /// Largest part first.
    public let items: [SystemDataItem]
    public let bytes: Int64
    public let idleDays: Int?
    /// The project folder no longer exists, so everything here is left over.
    public let isDeleted: Bool
}

public enum SystemDataProjectGrouping {
    /// Groups every item that knows its project folder. Deleted projects come first because their parts are
    /// the clearest thing to free; within each half the biggest project leads.
    public static func footprints(items: [SystemDataItem], now: Date = Date(),
                                  folderExists: (String) -> Bool) -> [SystemDataProjectFootprint] {
        let byProject = items.reduce(into: [String: [SystemDataItem]]()) { groups, item in
            if let path = item.projectPath { groups[path, default: []].append(item) }
        }
        return byProject.map { path, entries in
            let members = entries.sorted { $0.sizeBytes != $1.sizeBytes ? $0.sizeBytes > $1.sizeBytes : $0.id < $1.id }
            let newest = members.compactMap(\.lastActivity).max()
            return SystemDataProjectFootprint(
                path: path, name: projectName(members) ?? URL(fileURLWithPath: path).lastPathComponent, items: members,
                bytes: members.reduce(0) { $0 + $1.sizeBytes },
                idleDays: newest.map { max(0, Int(now.timeIntervalSince($0) / 86_400)) }, isDeleted: !folderExists(path))
        }.sorted {
            if $0.isDeleted != $1.isDeleted { return $0.isDeleted }
            return $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.path < $1.path
        }
    }

    /// Xcode's own name for the project (the DerivedData folder's prefix) beats the folder name, which for a
    /// project kept in a subfolder is just "Apps" or "ios".
    static func projectName(_ members: [SystemDataItem]) -> String? {
        let prefix = SystemDataDerivedData.projectIDPrefix
        return members.lazy.filter { $0.id.hasPrefix(prefix) }
            .compactMap { SystemDataDerivedData.projectName(folderName: String($0.id.dropFirst(prefix.count))) }.first
    }
}
