import Foundation

/// The answer a Safe row gets again right before it is removed. It asks the system and the filesystem once
/// more instead of trusting a scan that may be days old, and it fails closed: anything it cannot tell is nil.
extension SystemDataToolchainRules {
    /// True when `item` is still Safe with the same action, false when it no longer is, nil when that cannot
    /// be told. Rows that depend on what projects reference need a fresh `references`; without them they are
    /// nil, because a version a project started using since the scan would be removed. Rows that depend on a
    /// tool, a link or a clock are answered from those alone.
    static func reprove(_ item: SystemDataItem, env: SystemDataEnvironment,
                        references: SystemDataToolchainReferences? = nil) async -> Bool? {
        guard item.safety == .safe else { return false }
        switch item.id {
        case "pkg.homebrew": return await reproveHomebrew(item, env: env)
        // The uv cache is never Safe: with uv it is pruned without a preview, without uv it may still be in use.
        case "pkg.uv": return false
        case "temp.metro": return reproveIdle(item, days: SystemDataScanner.metroIdleDays, env: env)
        case "pkg.gradle.unreferenced": return reproveGradle(item, references: references)
        case "pkg.browsers.oldPlaywright": return reprovePlaywright(item, references: references)
        case "toolchain.terraform.unreferenced": return reproveTerraform(item, references: references)
        case "android.sdkComponents.ndk": return reproveAndroid(item, component: "ndk", references: references)
        case "android.sdkComponents.buildTools": return reproveAndroid(item, component: "build-tools", references: references)
        case let id where id.hasPrefix("toolchain.fvm."): return reproveFlutter(item, env: env, references: references)
        case let id where id.hasPrefix(nextCacheIDPrefix): return reproveIdle(item, days: nextCacheIdleDays, env: env)
        default: return nil
        }
    }

    /// Rows whose verdict rests on what projects reference.
    static let referenceRowIDs: Set<String> = ["pkg.gradle.unreferenced", "pkg.browsers.oldPlaywright", "toolchain.terraform.unreferenced",
                                               "android.sdkComponents.ndk", "android.sdkComponents.buildTools"]
    static let flutterIDPrefix = "toolchain.fvm."
    /// The id prefixes of every Safe row these rules make, for the remover's check.
    static let reprovedPrefixes = ["pkg.homebrew", "pkg.uv", "temp.metro", flutterIDPrefix, nextCacheIDPrefix] + referenceRowIDs.sorted()
    /// How long the project walk may take at removal time; a walk cut short is unknown, so the row is skipped.
    static let referenceRecheckSeconds: TimeInterval = 60

    /// The check the remover uses: rows that rest on project references walk the projects again first.
    static func reproveNow(_ item: SystemDataItem, env: SystemDataEnvironment) async -> Bool? {
        guard referenceRowIDs.contains(item.id) || item.id.hasPrefix(flutterIDPrefix) else { return await reprove(item, env: env) }
        let control = StorageScanControl(maximumDuration: referenceRecheckSeconds)
        let references = await StorageWork.run(control) {
            collectReferences(home: env.home, roots: SystemDataCatalog.projectRoots, control: control)
        }
        return await reprove(item, env: env, references: references)
    }

    // MARK: Tools and clocks

    /// The dry run is asked again: it must still free something and still touch nothing but the download
    /// cache. A failing or unreadable run is unknown, not "yes". The folder row (brew not installed) needs
    /// its folder.
    private static func reproveHomebrew(_ item: SystemDataItem, env: SystemDataEnvironment) async -> Bool? {
        guard case .run(let command) = item.action else {
            // The folder row is only made without brew; once brew is there, its own cleanup is the way.
            guard SystemDataCatalog.executable(named: "brew", in: env.toolSearchPaths) == nil else { return false }
            return directoriesExist(item.paths)
        }
        let cacheFolder = item.paths.first ?? env.home.appending(path: SystemDataScanner.homebrewCacheLocation).path
        guard command.executable == "/usr/bin/env", FileManager.default.isExecutableFile(atPath: command.arguments.dropFirst().first ?? ""),
              let output = await env.run(command.executable, command.arguments + ["--dry-run"]),
              let bytes = homebrewFreedBytes(dryRunOutput: output) else { return nil }
        guard bytes > 0 else { return false }
        guard let scope = homebrewCleanupScope(dryRunOutput: output, cacheFolder: cacheFolder,
                                              logsFolder: env.home.appending(path: SystemDataScanner.homebrewLogsLocation).path) else { return nil }
        return scope == .regenerableOnly
    }

    /// Every path is still untouched for `days`. A walk that cannot finish or a path that is gone is unknown.
    private static func reproveIdle(_ item: SystemDataItem, days: Int, env: SystemDataEnvironment) -> Bool? {
        guard !item.paths.isEmpty else { return nil }
        let cutoff = env.now().addingTimeInterval(-Double(days) * 86_400)
        let control = StorageScanControl(maximumDuration: SystemDataRemover.recheckSeconds)
        var allIdle = true
        for path in item.paths {
            switch SystemDataDownloads.lastUse(path, control: control) {
            case .gone, .unknown: return nil
            case .at(let used): if used >= cutoff { allIdle = false }
            }
        }
        return allIdle
    }

    // MARK: Rows that depend on what projects reference

    private static func directoriesExist(_ paths: [String]) -> Bool? {
        guard !paths.isEmpty else { return nil }
        return paths.allSatisfy(SystemDataProjectFinder.isRealDirectory)
    }

    private static func name(_ path: String) -> String { (path as NSString).lastPathComponent }

    private static func reproveGradle(_ item: SystemDataItem, references: SystemDataToolchainReferences?) -> Bool? {
        guard let references, directoriesExist(item.paths) != nil else { return nil }
        guard references.proves(.gradle), directoriesExist(item.paths) == true else { return false }
        return item.paths.allSatisfy { path in
            let version = gradleDistributionVersion(folderName: name(path)) ?? (isGradleVersionFolder(name(path)) ? name(path) : nil)
            return version.map { !references.gradleVersions.contains($0) } ?? false
        }
    }

    private static func reprovePlaywright(_ item: SystemDataItem, references: SystemDataToolchainReferences?) -> Bool? {
        guard let references, let parent = item.paths.first.map({ ($0 as NSString).deletingLastPathComponent }) else { return nil }
        guard references.proves(.playwright), directoriesExist(item.paths) == true else { return false }
        let stale = Set(oldPlaywrightBuilds(entries(in: parent), references: references).map(\.path))
        return item.paths.allSatisfy(stale.contains)
    }

    private static func reproveTerraform(_ item: SystemDataItem, references: SystemDataToolchainReferences?) -> Bool? {
        guard let references, directoriesExist(item.paths) != nil else { return nil }
        guard references.proves(.terraform), directoriesExist(item.paths) == true else { return false }
        return item.paths.allSatisfy { path in
            let version = name(path)
            let provider = (path as NSString).deletingLastPathComponent.split(separator: "/").suffix(3).joined(separator: "/")
            return !(references.terraformProviderVersions[provider]?.contains(version) ?? false)
        }
    }

    private static func reproveAndroid(_ item: SystemDataItem, component: String, references: SystemDataToolchainReferences?) -> Bool? {
        guard let references, let parent = item.paths.first.map({ ($0 as NSString).deletingLastPathComponent }) else { return nil }
        let pinned = component == "ndk" ? references.everyAndroidModulePinsNdk : references.everyAndroidModulePinsBuildTools
        guard references.isReliable(.android), pinned, directoriesExist(item.paths) == true else { return false }
        let stale = staleSdkVersions(entries(in: parent), referenced: component == "ndk" ? references.ndkVersions : references.buildToolsVersions)
        return Set(item.paths).isSubset(of: Set(stale.map(\.path)))
    }

    /// The SDK folder is still there, `fvm` still runs, its settings still name this cache, the global
    /// default still points elsewhere and no project pins the version.
    private static func reproveFlutter(_ item: SystemDataItem, env: SystemDataEnvironment, references: SystemDataToolchainReferences?) -> Bool? {
        guard let references, case .run(let command) = item.action, let version = command.arguments.last, let sdkFolder = item.paths.first else { return nil }
        guard FileManager.default.isExecutableFile(atPath: command.executable) else { return nil }
        guard references.proves(.flutter), isFlutterVersionName(version), name(sdkFolder) == version,
              SystemDataProjectFinder.isRealDirectory(sdkFolder) else { return false }
        let cache = ((sdkFolder as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent
        guard fvmCacheSetting(home: env.home, cacheFolder: cache) == .agrees else { return false }
        switch globalFlutter(cacheFolder: cache) {
        case .unreadable: return nil
        case .version(let global) where global == version: return false
        default: return !references.flutterVersions.contains(version)
        }
    }
}
