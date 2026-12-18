import Foundation

/// The rules that decide which Xcode and simulator leftovers are Safe. Each rule keeps what something still
/// uses (the selected Xcode's SDKs, a paired device, the newest build of an app version) and fails closed: when
/// a tool's answer is missing or unreadable, nothing becomes Safe.
enum SystemDataXcodeRules {
    // MARK: Simulator runtimes

    static let runtimeUnusedDays = 30

    /// The runtime identifiers a `simctl runtime delete … --dry-run` run lists. Nil output (the tool failed, or
    /// found nothing and exited non-zero) lists nothing.
    static func listedRuntimeIdentifiers(dryRunOutput: String?, among runtimes: [SystemDataParsers.SimulatorRuntime]) -> Set<String>? {
        guard let dryRunOutput else { return nil }
        let mentioned = Set(dryRunOutput.matches(of: #/[0-9A-Fa-f]{8}(?:-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}/#).map { $0.output.uppercased() })
        return Set(runtimes.map(\.identifier).filter { mentioned.contains($0.uppercased()) })
    }

    /// Runtimes that can go without asking: a newer one of the same kind exists and simctl itself lists the
    /// runtime as both outdated and unused for 30 days, no SDK of the selected Xcode is matched to its build, it
    /// was last used over 30 days ago (never-used runtimes stay, since that date is unknown), and no simulator on
    /// it is booted or was booted within those days.
    /// Nil when any answer is missing: then no runtime can be called Safe or proved Safe again.
    static func safeRuntimeIdentifiers(runtimes: [SystemDataParsers.SimulatorRuntime]?, devices: [SystemDataParsers.SimulatorDevice]?,
                                       matchedBuilds: Set<String>?, outdated: Set<String>?, unused: Set<String>?, now: Date) -> Set<String>? {
        guard let runtimes, let devices, let matchedBuilds, let outdated, let unused else { return nil }
        let cutoff = now.addingTimeInterval(-Double(runtimeUnusedDays) * 86_400)
        return Set(runtimes.filter { runtime in
            guard runtime.deletable, !runtime.build.isEmpty, !matchedBuilds.contains(runtime.build),
                  outdated.contains(runtime.identifier), unused.contains(runtime.identifier),
                  let lastUsed = runtime.lastUsed, lastUsed < cutoff else { return false }
            let users = devices.filter { $0.runtimeIdentifier == runtime.runtimeIdentifier }
            return !users.contains { $0.isBooted || ($0.lastBooted.map { $0 >= cutoff } ?? false) }
        }.map(\.identifier))
    }

    // MARK: Device support

    struct DeviceSupportFolder: Equatable {
        let name: String
        let path: String
        /// `iPhone19,7` in `iPhone19,7 27.2.1 (24B156)`; nil in the older `17.0 (21A329)` form.
        let model: String?
        let version: [Int]
        let build: String?
        /// The platform folder it sits in (`iOS DeviceSupport`), so model-less folders of one platform compare.
        let platformFolder: String

        var family: String { model ?? platformFolder }
    }

    /// Reads a DeviceSupport folder name. Nil for anything else, which then always stays.
    static func deviceSupportFolder(name: String, path: String, platformFolder: String) -> DeviceSupportFolder? {
        let pattern = #/^(?:([A-Za-z]+\d+,\d+) )?(\d+(?:\.\d+){0,3})(?: \(([0-9A-Za-z]+)\))?(?: [A-Za-z0-9_]+)?$/#
        guard let match = name.wholeMatch(of: pattern) else { return nil }
        let version = match.2.split(separator: ".").compactMap { Int($0) }
        return DeviceSupportFolder(name: name, path: path, model: match.1.map(String.init), version: version,
                                   build: match.3.map(String.init), platformFolder: platformFolder)
    }

    /// Folders that can go: not the newest of their device family, and not the system of any paired device.
    /// Without a readable device list nothing goes, because a device that is plugged in right now would lose
    /// its symbols.
    static func staleDeviceSupport(_ folders: [DeviceSupportFolder], pairedDevices: [SystemDataParsers.PairedDevice]?) -> [DeviceSupportFolder] {
        guard let pairedDevices else { return [] }
        let newest = Dictionary(grouping: folders, by: \.family).compactMapValues { members in
            members.max { isOlder($0, than: $1) }?.path
        }
        return folders.filter { folder in
            guard newest[folder.family] != folder.path else { return false }
            return !pairedDevices.contains { device in
                if let build = folder.build { return build == device.build }
                return folder.version == device.version && (folder.model == nil || folder.model == device.productType)
            }
        }.sorted { $0.path < $1.path }
    }

    private static func isOlder(_ lhs: DeviceSupportFolder, than rhs: DeviceSupportFolder) -> Bool {
        if lhs.version != rhs.version { return lhs.version.lexicographicallyPrecedes(rhs.version) }
        return (lhs.build ?? "").compare(rhs.build ?? "", options: .numeric) == .orderedAscending
    }

    // MARK: Archives

    struct ArchiveInfo: Equatable {
        let path: String
        let bundleID: String
        let version: String
        let created: Date
    }

    /// Reads the `Info.plist` of an `.xcarchive`; nil when it does not name an app and its version.
    static func archiveInfo(path: String, infoPlist: Data) -> ArchiveInfo? {
        guard let plist = try? PropertyListSerialization.propertyList(from: infoPlist, format: nil) as? [String: Any],
              let app = plist["ApplicationProperties"] as? [String: Any],
              let bundleID = app["CFBundleIdentifier"] as? String, !bundleID.isEmpty,
              let version = app["CFBundleShortVersionString"] as? String, !version.isEmpty,
              let created = plist["CreationDate"] as? Date else { return nil }
        return ArchiveInfo(path: path, bundleID: bundleID, version: version, created: created)
    }

    /// Archives that have a newer archive of the same app and version. The newest of each version stays: its
    /// dSYMs symbolicate the crash reports of that version.
    static func supersededArchives(_ archives: [ArchiveInfo]) -> [ArchiveInfo] {
        Dictionary(grouping: archives) { [$0.bundleID, $0.version] }.values.flatMap { builds -> [ArchiveInfo] in
            guard let newest = builds.max(by: { ($0.created, $0.path) < ($1.created, $1.path) }) else { return [] }
            return builds.filter { $0 != newest }
        }.sorted { $0.path < $1.path }
    }

    // MARK: Compilation cache

    /// A custom compilation cache location from Xcode's settings, accepted only when it is a real folder of its
    /// own: an absolute path without links, not the home folder or the disk root, at least two folders below
    /// the home folder or a drive. Anything else is ignored, because removing it would take the person's files.
    static func customCompilationCache(_ raw: String?, home: String, canonical: (String) -> String?) -> String? {
        guard var path = raw?.trimmingCharacters(in: .whitespacesAndNewlines), path.hasPrefix("/"), !path.contains("\0") else { return nil }
        while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
        guard !path.split(separator: "/").contains(where: { $0 == ".." || $0 == "." }), canonical(path) == path else { return nil }
        // A drive's own folder counts as the first level below "/Volumes".
        for (base, minimumDepth) in [(home, 2), ("/Volumes", 3)] where path.hasPrefix(base + "/") {
            return path.dropFirst(base.count + 1).split(separator: "/").count >= minimumDepth ? path : nil
        }
        return nil
    }

    /// The folders Xcode's compilation cache keeps at its top level.
    static let compilationCacheStores: Set<String> = ["builtin", "generic"]
    private static let finderMetadata: Set<String> = [".DS_Store"]

    /// The cache stores inside a custom location, removed one by one so the chosen folder itself stays. Nil when
    /// the folder holds anything else, or overlaps DerivedData, whose rows already cover it: then it is someone's
    /// folder, not a cache.
    static func customCompilationCacheStores(_ path: String, entries: [String], derivedData: String) -> [String]? {
        guard path != derivedData, !path.hasPrefix(derivedData + "/"), !derivedData.hasPrefix(path + "/") else { return nil }
        let names = Set(entries).subtracting(finderMetadata)
        guard !names.isEmpty, names.isSubset(of: compilationCacheStores) else { return nil }
        return names.sorted().map { path + "/" + $0 }
    }
}

extension SystemDataScanner {
    static let xcodeBundleID = "com.apple.dt.Xcode"

    // MARK: Previews

    static let previewsFolder = "Library/Developer/Xcode/UserData/Previews"
    /// simctl's preview device set: what `simctl --set previews delete all` removes.
    static let previewDeviceSetName = "Simulator Devices"
    /// Preview simulators write their Shortcuts data under this percent-encoded copy of the device set's name. It
    /// holds no devices, so simctl never removes it.
    static let misnamedPreviewDataName = "Simulator%20Devices"

    /// The SwiftUI preview simulators, removed through simctl's own preview device set so CoreSimulator keeps
    /// its bookkeeping. Xcode must be closed: it is the only thing that runs them. Only the device set is
    /// measured, since that is all simctl removes; the misnamed data folder beside it is a row of its own.
    static func previewItems(env: SystemDataEnvironment, control: StorageScanControl, links: HardLinkRegistry,
                             completeness: ScanCompleteness) async -> [SystemDataItem] {
        let folder = env.home.appending(path: previewsFolder, directoryHint: .isDirectory)
        guard SystemDataCatalog.isUnlinked(folder, home: env.home) else { return [] }
        func realFolder(_ name: String) -> String? {
            let url = folder.appending(path: name, directoryHint: .isDirectory)
            guard SystemDataCatalog.isUnlinked(url, home: env.home), let path = existingCanonicalPath(url),
                  SystemDataProjectFinder.isRealDirectory(path) else { return nil }
            return path
        }
        var items: [SystemDataItem] = []
        if let deviceSet = realFolder(previewDeviceSetName) {
            let probe = SystemDataProbe(
                id: "xcode.previews", group: .xcode, title: String(localized: "SwiftUI önizleme aygıtları"),
                detail: String(localized: "Canvas önizlemelerinin kullandığı simülatör kopyaları; Apple’ın simctl aracıyla silinir ve önizleme açılınca yeniden oluşur."),
                safety: .safe, regeneration: .rebuildsLocally, locations: [],
                action: .run(SystemDataCommand("/usr/bin/xcrun", ["simctl", "--set", "previews", "delete", "all"])), busyBundleIDs: [xcodeBundleID])
            if let item = await measure(probe, paths: [deviceSet], control: control, links: links, completeness: completeness, flags: env.fileFlags) {
                items.append(item)
            }
        }
        if let misnamed = realFolder(misnamedPreviewDataName) {
            let probe = SystemDataProbe(
                id: "xcode.previews.misnamedData", group: .xcode, title: String(localized: "SwiftUI önizleme Kestirmeler verisi"),
                detail: String(localized: "Önizleme simülatörlerinin Kestirmeler verisini yazdığı “\(misnamedPreviewDataName)” klasörü. Aygıt içermez, bu yüzden simctl silmez; önizleme açılınca yeniden oluşur."),
                safety: .review, regeneration: .rebuildsLocally, locations: [], action: .removeFolder, busyBundleIDs: [xcodeBundleID])
            if let item = await measure(probe, paths: [misnamed], control: control, links: links, completeness: completeness, flags: env.fileFlags) {
                items.append(item)
            }
        }
        return items
    }

    // MARK: Compilation cache

    static let compilationCacheFolderName = "CompilationCache.noindex"

    /// Xcode 26's compilation cache, in DerivedData or where Xcode's settings put it, as its own Safe row.
    static func compilationCacheItems(env: SystemDataEnvironment, control: StorageScanControl, links: HardLinkRegistry,
                                      completeness: ScanCompleteness) async -> [SystemDataItem] {
        let paths = await compilationCachePaths(env: env)
        let probe = SystemDataProbe(
            id: "xcode.compilationCache", group: .xcode, title: String(localized: "Xcode derleme önbelleği"),
            detail: String(localized: "Xcode’un projeler arasında paylaştığı derlenmiş modül önbelleği; sonraki derlemede yeniden oluşur, ilk derleme biraz uzar."),
            safety: .safe, regeneration: .rebuildsLocally, locations: [], action: .removeFolder, busyBundleIDs: [xcodeBundleID])
        return await measure(probe, paths: paths, control: control, links: links, completeness: completeness, flags: env.fileFlags).map { [$0] } ?? []
    }

    /// The cache folders as they are now: DerivedData's, and the stores in the location Xcode's settings name.
    static func compilationCachePaths(env: SystemDataEnvironment) async -> [String] {
        var paths: [String] = []
        let inDerivedData = env.home.appending(path: SystemDataDerivedData.rootPath + "/" + compilationCacheFolderName, directoryHint: .isDirectory)
        if SystemDataCatalog.isUnlinked(inDerivedData, home: env.home), let path = existingCanonicalPath(inDerivedData) { paths.append(path) }
        let setting = await env.run("/usr/bin/defaults", ["read", xcodeBundleID, "IDECustomCompilationCacheLocation"])
        let derivedData = env.home.appending(path: SystemDataDerivedData.rootPath, directoryHint: .isDirectory)
        if let custom = SystemDataXcodeRules.customCompilationCache(setting, home: env.home.path, canonical: { existingCanonicalPath(URL(fileURLWithPath: $0)) }),
           SystemDataProjectFinder.isRealDirectory(custom),
           let entries = try? FileManager.default.contentsOfDirectory(atPath: custom),
           let stores = SystemDataXcodeRules.customCompilationCacheStores(
               custom, entries: entries, derivedData: existingCanonicalPath(derivedData) ?? derivedData.path) {
            paths += stores.filter(SystemDataProjectFinder.isRealDirectory)
        }
        return paths
    }

    // MARK: Device support

    static let deviceSupportFolders = ["iOS DeviceSupport", "watchOS DeviceSupport", "tvOS DeviceSupport", "visionOS DeviceSupport", "macOS DeviceSupport"]

    /// One Safe row for the symbol folders no paired device needs (not the newest of their device family), one
    /// row to pick by hand for the rest.
    static func deviceSupportItems(env: SystemDataEnvironment, control: StorageScanControl, links: HardLinkRegistry,
                                   completeness: ScanCompleteness) async -> [SystemDataItem] {
        let (all, knownStale) = await deviceSupport(env: env)
        guard !all.isEmpty else { return [] }
        let stale = knownStale ?? []
        let staleProbe = SystemDataProbe(
            id: "xcode.deviceSupport.stale", group: .xcode, title: String(localized: "Eski aygıt desteği dosyaları"),
            detail: String(localized: "Aynı aygıt türünün daha yeni bir sürümü olan ve eşlenmiş hiçbir aygıtın kullanmadığı simge dosyaları; o sürümde bir aygıt bağlanırsa yeniden oluşur."),
            safety: .safe, regeneration: .rebuildsLocally, locations: [], action: .removeFolder, busyBundleIDs: [xcodeBundleID])
        let keptProbe = SystemDataProbe(
            id: "xcode.deviceSupport", group: .xcode, title: String(localized: "Aygıt desteği dosyaları"),
            detail: String(localized: "Bağladığın iPhone, iPad, Watch ve TV aygıtlarının simge dosyaları; her aygıt türünün en yenisi ve eşlenmiş aygıtların sürümleri. Aygıt yeniden bağlanınca oluşur ve ilk bağlanma yavaş olur."),
            safety: .review, regeneration: .rebuildsLocally, locations: [], action: .removeFolder,
            warning: String(localized: "Bu aygıtlardan biri yeniden bağlanınca Xcode simge dosyalarını baştan kopyalar; ilk bağlantı uzun sürer."),
            busyBundleIDs: [xcodeBundleID])
        var items: [SystemDataItem] = []
        if let item = await measure(staleProbe, paths: all.filter(stale.contains), control: control, links: links,
                                    completeness: completeness, flags: env.fileFlags) { items.append(item) }
        if let item = await measure(keptProbe, paths: all.filter { !stale.contains($0) }, control: control, links: links,
                                    completeness: completeness, flags: env.fileFlags) { items.append(item) }
        return items
    }

    /// Every device support folder, and the stale ones among them; nil stale when the paired devices cannot be
    /// read.
    static func deviceSupport(env: SystemDataEnvironment) async -> (all: [String], stale: Set<String>?) {
        let xcodeFolder = env.home.appending(path: "Library/Developer/Xcode", directoryHint: .isDirectory)
        var all: [(name: String, path: String, platform: String)] = []
        for platform in deviceSupportFolders {
            let url = xcodeFolder.appending(path: platform, directoryHint: .isDirectory)
            guard SystemDataCatalog.isUnlinked(url, home: env.home) else { continue }
            all += childFolders(of: url).map { ($0.name, $0.path, platform) }
        }
        guard !all.isEmpty else { return ([], []) }
        let parsed = all.compactMap { SystemDataXcodeRules.deviceSupportFolder(name: $0.name, path: $0.path, platformFolder: $0.platform) }
        guard let devices = await env.run("/usr/bin/xcrun", ["devicectl", "list", "devices", "--json-output", "/dev/stdout", "-q"])
            .flatMap({ SystemDataParsers.pairedDevices(Data($0.utf8)) }) else { return (all.map(\.path), nil) }
        return (all.map(\.path), Set(SystemDataXcodeRules.staleDeviceSupport(parsed, pairedDevices: devices).map(\.path)))
    }

    // MARK: Archives

    /// Archives are never removed in one go: the newest archive of each app version stays out of reach, and
    /// only older archives of a version that has a newer one are offered, to be confirmed by hand.
    static func archiveItems(env: SystemDataEnvironment, control: StorageScanControl, links: HardLinkRegistry,
                             completeness: ScanCompleteness) async -> [SystemDataItem] {
        let root = env.home.appending(path: "Library/Developer/Xcode/Archives", directoryHint: .isDirectory)
        guard SystemDataCatalog.isUnlinked(root, home: env.home), SystemDataProjectFinder.isRealDirectory(root.path),
              let rootPath = existingCanonicalPath(root) else { return [] }
        let archives = childFolders(of: URL(fileURLWithPath: rootPath)).flatMap { day in
            childFolders(of: URL(fileURLWithPath: day.path)).filter { $0.name.hasSuffix(".xcarchive") }.compactMap { archive in
                FileManager.default.contents(atPath: archive.path + "/Info.plist")
                    .flatMap { SystemDataXcodeRules.archiveInfo(path: archive.path, infoPlist: $0) }
            }
        }
        let superseded = SystemDataXcodeRules.supersededArchives(archives).map(\.path)
        var items: [SystemDataItem] = []
        let olderProbe = SystemDataProbe(
            id: "xcode.archives.superseded", group: .xcode, title: String(localized: "Eski Xcode arşivleri"),
            detail: String(localized: "Aynı uygulama sürümünün daha yeni bir arşivi olan eski derlemeler. Her sürümün en yeni arşivi ve dSYM dosyaları korunur; bu derlemelerin hata raporlarını çözmen gerekmiyorsa kaldırabilirsin."),
            safety: .review, regeneration: .doesNotReturn, locations: [], action: .removeFolder,
            warning: String(localized: "dSYM dosyaları da silinir; bu derlemelerin çökme raporları artık çözülemez."),
            busyBundleIDs: [xcodeBundleID])
        if let item = await measure(olderProbe, paths: superseded, control: control, links: links, completeness: completeness, flags: env.fileFlags) {
            items.append(item)
        }
        control.setCurrent(String(localized: "Xcode arşivleri"))
        let excluded = Set(superseded)
        let rest = await StorageWork.run(control) { DirectorySizer.measure(rootPath, control: control, links: links, excluding: excluded) }
        completeness.note(rest)
        if rest.allocatedBytes > 0 {
            items.append(SystemDataItem(
                id: "xcode.archives", group: .xcode, title: String(localized: "Xcode arşivleri"),
                detail: String(localized: "Dağıtım için aldığın arşivler ve dSYM dosyaları; her uygulama sürümünün en yenisi. Kaldırırsan o sürümlerin hata raporlarını çözemezsin, bu yüzden MacPocket silmez."),
                safety: .manual, regeneration: .doesNotReturn, paths: [rootPath], sizeBytes: rest.allocatedBytes,
                lastActivity: rest.newestModification > 0 ? Date(timeIntervalSince1970: Double(rest.newestModification)) : nil,
                action: .manual(hint: String(localized: "Gerekmeyen arşivleri Xcode’da Window ▸ Organizer ▸ Archives bölümünden sil.")),
                busyBundleIDs: [xcodeBundleID]))
        }
        return items
    }
}

// MARK: - Removal time

extension SystemDataXcodeRules {
    static let runtimePrefix = "simulator.runtime."

    /// A Safe runtime row still holds when simctl, asked again, gives the same verdict for the same runtime.
    static func reproveRuntime(_ item: SystemDataItem, env: SystemDataEnvironment) async -> Bool? {
        let identifier = String(item.id.dropFirst(runtimePrefix.count))
        guard item.action == .run(SystemDataCommand("/usr/bin/xcrun", ["simctl", "runtime", "delete", identifier])) else { return false }
        return await SystemDataScanner.runtimeVerdicts(env: env).safe?.contains(identifier)
    }

    /// The stale device support row holds while every folder in it is still stale for the devices paired now.
    static func reproveDeviceSupport(_ item: SystemDataItem, env: SystemDataEnvironment) async -> Bool? {
        guard let stale = await SystemDataScanner.deviceSupport(env: env).stale else { return nil }
        return !item.paths.isEmpty && Set(item.paths).isSubset(of: stale)
    }

    /// The compilation cache row holds while its folders are still the cache folders Xcode's settings point to.
    static func reproveCompilationCache(_ item: SystemDataItem, env: SystemDataEnvironment) async -> Bool? {
        let current = Set(await SystemDataScanner.compilationCachePaths(env: env))
        return !item.paths.isEmpty && Set(item.paths).isSubset(of: current)
    }
}
