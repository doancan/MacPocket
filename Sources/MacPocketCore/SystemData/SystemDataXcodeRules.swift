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
    static func safeRuntimeIdentifiers(runtimes: [SystemDataParsers.SimulatorRuntime], devices: [SystemDataParsers.SimulatorDevice],
                                       matchedBuilds: Set<String>?, outdated: Set<String>?, unused: Set<String>?, now: Date) -> Set<String> {
        guard let matchedBuilds, let outdated, let unused else { return [] }
        let cutoff = now.addingTimeInterval(-Double(runtimeUnusedDays) * 86_400)
        return Set(runtimes.filter { runtime in
            guard runtime.deletable, !runtime.build.isEmpty, !matchedBuilds.contains(runtime.build),
                  outdated.contains(runtime.identifier), unused.contains(runtime.identifier),
                  let lastUsed = runtime.lastUsed, lastUsed < cutoff else { return false }
            let users = devices.filter { $0.runtimeIdentifier == runtime.runtimeIdentifier }
            return !users.contains { $0.isBooted || ($0.lastBooted.map { $0 >= cutoff } ?? false) }
        }.map(\.identifier))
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
}

extension SystemDataScanner {
    static let xcodeBundleID = "com.apple.dt.Xcode"

    // MARK: Previews

    /// The SwiftUI preview simulators, removed through simctl's own preview device set so CoreSimulator keeps
    /// its bookkeeping. Xcode must be closed: it is the only thing that runs them.
    static func previewItems(env: SystemDataEnvironment, control: StorageScanControl, links: HardLinkRegistry,
                             completeness: ScanCompleteness) async -> [SystemDataItem] {
        let folder = env.home.appending(path: "Library/Developer/Xcode/UserData/Previews", directoryHint: .isDirectory)
        guard SystemDataCatalog.isUnlinked(folder, home: env.home), let path = existingCanonicalPath(folder) else { return [] }
        let probe = SystemDataProbe(
            id: "xcode.previews", group: .xcode, title: String(localized: "SwiftUI önizleme aygıtları"),
            detail: String(localized: "Canvas önizlemelerinin kullandığı simülatör kopyaları; Apple’ın simctl aracıyla silinir ve önizleme açılınca yeniden oluşur."),
            safety: .safe, regeneration: .rebuildsLocally, locations: [],
            action: .run(SystemDataCommand("/usr/bin/xcrun", ["simctl", "--set", "previews", "delete", "all"])), busyBundleIDs: [xcodeBundleID])
        return await measure(probe, paths: [path], control: control, links: links, completeness: completeness, flags: env.fileFlags).map { [$0] } ?? []
    }

    // MARK: Compilation cache

    static let compilationCacheFolderName = "CompilationCache.noindex"

    /// Xcode 26's compilation cache, in DerivedData or where Xcode's settings put it, as its own Safe row.
    static func compilationCacheItems(env: SystemDataEnvironment, control: StorageScanControl, links: HardLinkRegistry,
                                      completeness: ScanCompleteness) async -> [SystemDataItem] {
        var paths: [String] = []
        let inDerivedData = env.home.appending(path: SystemDataDerivedData.rootPath + "/" + compilationCacheFolderName, directoryHint: .isDirectory)
        if SystemDataCatalog.isUnlinked(inDerivedData, home: env.home), let path = existingCanonicalPath(inDerivedData) { paths.append(path) }
        let setting = await env.run("/usr/bin/defaults", ["read", xcodeBundleID, "IDECustomCompilationCacheLocation"])
        if let custom = SystemDataXcodeRules.customCompilationCache(setting, home: env.home.path, canonical: { existingCanonicalPath(URL(fileURLWithPath: $0)) }),
           SystemDataProjectFinder.isRealDirectory(custom), !paths.contains(custom) {
            paths.append(custom)
        }
        let probe = SystemDataProbe(
            id: "xcode.compilationCache", group: .xcode, title: String(localized: "Xcode derleme önbelleği"),
            detail: String(localized: "Xcode’un projeler arasında paylaştığı derlenmiş modül önbelleği; sonraki derlemede yeniden oluşur, ilk derleme biraz uzar."),
            safety: .safe, regeneration: .rebuildsLocally, locations: [], action: .removeFolder, busyBundleIDs: [xcodeBundleID])
        return await measure(probe, paths: paths, control: control, links: links, completeness: completeness, flags: env.fileFlags).map { [$0] } ?? []
    }
}
