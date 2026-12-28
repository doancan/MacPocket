import Foundation

/// What the projects on this Mac still reference, collected in one bounded walk of the usual project folders.
/// A toolchain version that no project names can be removed; whatever the walk could not see is treated as
/// possibly referenced.
struct SystemDataToolchainReferences: Equatable, Sendable {
    /// The kinds of reference a rule depends on, so one unreadable file only holds back its own rule.
    enum Source: Hashable, Sendable { case gradle, android, flutter, terraform, playwright }

    /// False when the directory limit, the depth limit, a cancel or an unreadable folder cut the walk short.
    var walkComplete = true
    /// Sources with a reference file that exists but could not be read or understood.
    var unreadable: Set<Source> = []
    /// Sources with at least one reference file found, readable or not. With none, nothing is known about
    /// which versions are in use.
    var found: Set<Source> = []
    var gradleVersions: Set<String> = []
    /// Gradle modules with an `android { }` block, and how many of them name no NDK or build-tools version in
    /// plain text; the Android Gradle plugin picks a default for those.
    var androidModules = 0
    var modulesWithoutNdkVersion = 0
    var modulesWithoutBuildToolsVersion = 0
    var ndkVersions: Set<String> = []
    var buildToolsVersions: Set<String> = []
    /// Flutter versions (or channels) pinned by `.fvmrc` and `.fvm/fvm_config.json`, flavors included.
    var flutterVersions: Set<String> = []
    /// Provider versions in `.terraform.lock.hcl` files, by `host/namespace/type`.
    var terraformProviderVersions: [String: Set<String>] = [:]
    /// Playwright browser builds an installed `playwright-core` wants, as the cache names them
    /// (`chromium-1155`, `chromium_headless_shell-1155`): every package in Playwright's own registry, and
    /// any project's top-level copy as well.
    var playwrightBrowsers: Set<String> = []

    /// At least one Android module was found and each of them names the version, so none falls back to a default.
    var everyAndroidModulePinsNdk: Bool { androidModules > 0 && modulesWithoutNdkVersion == 0 }
    var everyAndroidModulePinsBuildTools: Bool { androidModules > 0 && modulesWithoutBuildToolsVersion == 0 }

    /// Versions found in `source` can be trusted to be every version in use.
    func isReliable(_ source: Source) -> Bool { walkComplete && !unreadable.contains(source) }

    /// Why a rule that depends on `source` cannot call anything unused.
    enum Doubt: Equatable, Sendable { case walkIncomplete, unreadable, noProject }

    /// Nil when every reference of `source` was read from a complete walk that found at least one project
    /// using it; only then may an unreferenced version be Safe.
    func doubt(_ source: Source) -> Doubt? {
        if !walkComplete { return .walkIncomplete }
        if unreadable.contains(source) { return .unreadable }
        return found.contains(source) ? nil : .noProject
    }

    func proves(_ source: Source) -> Bool { doubt(source) == nil }
}

/// The rules that decide which toolchain leftovers are Safe. Each rule keeps what a project still names and
/// fails closed: when the project walk was cut short or a reference file is unreadable, nothing becomes Safe.
enum SystemDataToolchainRules {
    // MARK: Reference walk

    static let maximumReferenceFileBytes = 1_000_000

    /// Walks the project folders under `home` once and reads every reference file next to a project marker.
    /// Dot-folders, dependency folders and build output are not entered; `readFile` returns nil for a file
    /// that is missing, too large or unreadable. A cancel, a stop or the control's deadline ends the walk and
    /// marks it incomplete, so the rules that depend on it fail closed.
    static func collectReferences(home: URL, roots: [String], control: StorageScanControl,
                                  readFile: (String) -> Data? = readSmallFile,
                                  now: () -> Date = Date.init) -> SystemDataToolchainReferences {
        let fm = FileManager.default
        var references = SystemDataToolchainReferences()
        var visited = 0
        let buildNames = Set(SystemDataProjectFinder.kinds.map(\.folderName))
        func mustStop() -> Bool { control.isCancelled || control.isStopped || now() >= control.deadline }

        func walk(_ directory: String, depth: Int) {
            guard !mustStop(), visited < SystemDataProjectFinder.maximumDirectories else { references.walkComplete = false; return }
            guard let names = try? fm.contentsOfDirectory(atPath: directory) else { references.walkComplete = false; return }
            visited += 1
            read(directory, names: names)
            for name in names.sorted() where !buildNames.contains(name) && !name.hasPrefix(".")
                && !SystemDataProjectFinder.skippedDirectoryNames.contains(name)
                && !SystemDataProjectFinder.leafExtensions.contains((name as NSString).pathExtension.lowercased()) {
                let child = directory + "/" + name
                guard SystemDataProjectFinder.isRealDirectory(child) else { continue }
                if depth >= SystemDataProjectFinder.maximumDepth { references.walkComplete = false; break }
                walk(child, depth: depth + 1)
            }
        }

        func read(_ directory: String, names: [String]) {
            let present = Set(names)
            if present.contains("gradle"), SystemDataProjectFinder.isRealDirectory(directory + "/gradle/wrapper") {
                let file = directory + "/gradle/wrapper/gradle-wrapper.properties"
                if fm.fileExists(atPath: file) { references.found.insert(.gradle) }
                if let text = readFile(file).flatMap({ String(data: $0, encoding: .utf8) }) {
                    if let version = gradleWrapperVersion(text) { references.gradleVersions.insert(version) } else { references.unreadable.insert(.gradle) }
                } else if fm.fileExists(atPath: file) { references.unreadable.insert(.gradle) }
            }
            if present.contains(".fvmrc") {
                references.found.insert(.flutter)
                if let versions = readFile(directory + "/.fvmrc").flatMap({ flutterVersions(fvmConfig: $0, key: "flutter") }) {
                    references.flutterVersions.formUnion(versions)
                } else { references.unreadable.insert(.flutter) }
            }
            if present.contains(".fvm"), fm.fileExists(atPath: directory + "/.fvm/fvm_config.json") {
                references.found.insert(.flutter)
                if let versions = readFile(directory + "/.fvm/fvm_config.json").flatMap({ flutterVersions(fvmConfig: $0, key: "flutterSdkVersion") }) {
                    references.flutterVersions.formUnion(versions)
                } else { references.unreadable.insert(.flutter) }
            }
            let browsersFile = directory + "/node_modules/playwright-core/browsers.json"
            // Only adds what is kept: whether a build is in use is proven by Playwright's registry.
            if present.contains("node_modules"), fm.fileExists(atPath: browsersFile) {
                if let browsers = readFile(browsersFile).flatMap(playwrightBrowsers) {
                    references.playwrightBrowsers.formUnion(browsers)
                } else { references.unreadable.insert(.playwright) }
            }
            if present.contains(".terraform.lock.hcl") {
                references.found.insert(.terraform)
                if let providers = readFile(directory + "/.terraform.lock.hcl").flatMap({ String(data: $0, encoding: .utf8) }).flatMap(terraformLockProviders) {
                    for (provider, version) in providers { references.terraformProviderVersions[provider, default: []].insert(version) }
                } else { references.unreadable.insert(.terraform) }
            }
            for scriptName in ["build.gradle", "build.gradle.kts"] where present.contains(scriptName) {
                guard let text = readFile(directory + "/" + scriptName).flatMap({ String(data: $0, encoding: .utf8) }) else {
                    references.unreadable.insert(.android)
                    continue
                }
                let script = androidBuildScript(text)
                references.ndkVersions.formUnion(script.ndkVersions)
                references.buildToolsVersions.formUnion(script.buildToolsVersions)
                guard script.isModule else { continue }
                references.androidModules += 1
                if script.ndkVersions.isEmpty { references.modulesWithoutNdkVersion += 1 }
                if script.buildToolsVersions.isEmpty { references.modulesWithoutBuildToolsVersion += 1 }
            }
        }

        guard !mustStop() else { references.walkComplete = false; return references }
        for root in roots {
            let path = home.appending(path: root, directoryHint: .isDirectory).path
            if SystemDataProjectFinder.isRealDirectory(path) { walk(path, depth: 0) }
        }
        readPlaywrightRegistry(linksFolder: home.appending(path: playwrightLinksFolder).path, into: &references, readFile: readFile)
        return references
    }

    static let playwrightLinksFolder = "Library/Caches/ms-playwright/.links"

    enum PathState { case present, missing, unreachable }

    /// Whether `path` is there. Only "no such file" means it is gone; a path that cannot be reached
    /// (no permission, a volume that is not mounted the usual way) is unknown, not missing.
    static func pathState(_ path: String, follow: Bool = true) -> PathState {
        var info = stat()
        if (follow ? stat(path, &info) : lstat(path, &info)) == 0 { return .present }
        return errno == ENOENT || errno == ENOTDIR ? .missing : .unreachable
    }

    /// Reads Playwright's own registry the way its install-time cleanup does: each file in `.links` holds the
    /// path of an installed `playwright-core` package, and that package's `browsers.json` lists the builds it
    /// uses. A link whose package is gone is skipped, as Playwright skips it; a package that is there but
    /// whose `browsers.json` cannot be read, or a link that cannot be read, makes the references unreliable.
    static func readPlaywrightRegistry(linksFolder: String, into references: inout SystemDataToolchainReferences,
                                       readFile: (String) -> Data?) {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: linksFolder, isDirectory: &isDirectory) else { return }
        guard isDirectory.boolValue, let names = try? fm.contentsOfDirectory(atPath: linksFolder) else {
            references.unreadable.insert(.playwright)
            return
        }
        for name in names.sorted() where !name.hasPrefix(".") {
            guard let target = readFile(linksFolder + "/" + name).flatMap({ String(data: $0, encoding: .utf8) })?
                    .trimmingCharacters(in: .whitespacesAndNewlines), target.hasPrefix("/") else {
                references.unreadable.insert(.playwright)
                continue
            }
            switch pathState(target) {
            case .missing: continue
            case .unreachable: references.unreadable.insert(.playwright); continue
            case .present: break
            }
            guard let browsers = readFile(target + "/browsers.json").flatMap(playwrightBrowsers) else {
                references.unreadable.insert(.playwright)
                continue
            }
            references.found.insert(.playwright)
            references.playwrightBrowsers.formUnion(browsers)
        }
    }

    /// The contents of a regular file up to `maximumReferenceFileBytes`, nil otherwise.
    static func readSmallFile(_ path: String) -> Data? {
        var info = stat()
        guard stat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_size <= maximumReferenceFileBytes else { return nil }
        return FileManager.default.contents(atPath: path)
    }

    // MARK: Folder entries

    struct Entry: Equatable {
        let name: String
        let path: String
    }

    /// The real files and folders directly inside `directory`, without links and without what macOS
    /// protects, sorted by name.
    static func entries(in directory: String, flags: SystemDataProtection.FlagReader = SystemDataProtection.lstatFlags) -> [Entry] {
        ((try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? []).sorted().compactMap { name in
            let path = directory + "/" + name
            var info = stat()
            guard lstat(path, &info) == 0, [S_IFDIR, S_IFREG].contains(info.st_mode & S_IFMT),
                  !(flags(path).map(SystemDataProtection.isProtected(flags:)) ?? false) else { return nil }
            return Entry(name: name, path: path)
        }
    }

    /// What is left of `roots` once the carved-out paths are taken: every entry directly inside a root that is
    /// not carved out. The row that owned the roots lists these instead, so nothing is measured or removed
    /// twice.
    static func remainder(of roots: [String], excluding carvedOut: Set<String>,
                          flags: SystemDataProtection.FlagReader = SystemDataProtection.lstatFlags) -> [String] {
        roots.flatMap { entries(in: $0, flags: flags).map(\.path) }.filter { !carvedOut.contains($0) }
    }

    // MARK: Gradle

    /// The Gradle version a `gradle-wrapper.properties` downloads, from the file name in `distributionUrl`.
    /// Nil when the file names no distribution this rule can read.
    static func gradleWrapperVersion(_ properties: String) -> String? {
        guard let line = properties.split(whereSeparator: \.isNewline).first(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("distributionUrl") }),
              let value = line.split(separator: "=", maxSplits: 1).last,
              let file = value.split(separator: "/").last,
              let match = file.trimmingCharacters(in: .whitespaces).wholeMatch(of: #/gradle-(.+)-(?:bin|all)\.zip/#) else { return nil }
        return String(match.1)
    }

    /// `8.5` for a `wrapper/dists` folder named `gradle-8.5-bin` or `gradle-8.5-all`.
    static func gradleDistributionVersion(folderName: String) -> String? {
        folderName.wholeMatch(of: #/gradle-(.+)-(?:bin|all)/#).map { String($0.1) }
    }

    /// A `caches` folder Gradle names after its own version (`8.5`, `8.6-rc-1`); `modules-2`, `jars-9` and
    /// the like are not.
    static func isGradleVersionFolder(_ name: String) -> Bool {
        name.wholeMatch(of: #/\d+(?:\.\d+){1,2}(?:-[A-Za-z0-9]+)*/#) != nil
    }

    /// The Gradle distribution and cache folders no project names. Nothing when the references cannot be
    /// trusted. Whether they are Safe also needs a project that uses Gradle (`proves(.gradle)`).
    static func unreferencedGradleFolders(distributions: [Entry], caches: [Entry], references: SystemDataToolchainReferences) -> [Entry] {
        guard references.isReliable(.gradle) else { return [] }
        let dists = distributions.filter { entry in
            gradleDistributionVersion(folderName: entry.name).map { !references.gradleVersions.contains($0) } ?? false
        }
        let versioned = caches.filter { isGradleVersionFolder($0.name) && !references.gradleVersions.contains($0.name) }
        return dists + versioned
    }
}

extension SystemDataToolchainRules {
    // MARK: Next.js

    static let nextFolderName = ".next"
    static let nextCacheIdleDays = 14
    static let nextCacheIDPrefix = "project.nextCache."

    /// The `.next` folder a cache row's id names, so hiding the `.next` row hides its cache row too.
    static func nextFolder(ofCacheRowID id: String) -> String? {
        id.hasPrefix(nextCacheIDPrefix) ? String(id.dropFirst(nextCacheIDPrefix.count)) : nil
    }

    // MARK: Metro

    /// The caches Metro and the Expo tools keep in the temporary folder: the transform cache and the
    /// file-system maps (`metro-file-map-…`, `haste-map-…`). All of them are rebuilt on the next bundle.
    static func isMetroCacheName(_ name: String) -> Bool {
        name == "metro-cache" || name.hasPrefix("metro-file-map-") || name.hasPrefix("haste-map-")
    }

    // MARK: Playwright

    /// The browser builds a `playwright-core/browsers.json` lists, named like the folders in
    /// `~/Library/Caches/ms-playwright` (`chromium-headless-shell` there is `chromium_headless_shell`). A
    /// `revisionOverrides` entry for a macOS platform makes Playwright use `<name>_<platform>_special-<revision>`
    /// instead; every macOS override is kept along with the plain build, since which one this Mac's platform
    /// picks is not worked out here. Nil when the file lists none or an entry is not understood.
    static func playwrightBrowsers(_ json: Data) -> Set<String>? {
        guard let object = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any],
              let browsers = object["browsers"] as? [[String: Any]], !browsers.isEmpty else { return nil }
        func folder(_ prefix: String, _ revision: String) -> String { prefix.replacingOccurrences(of: "-", with: "_") + "-" + revision }
        var names = Set<String>()
        for browser in browsers {
            guard let name = browser["name"] as? String, let revision = browser["revision"] as? String, !name.isEmpty, !revision.isEmpty else { return nil }
            names.insert(folder(name, revision))
            guard let overrides = browser["revisionOverrides"] else { continue }
            guard let byPlatform = overrides as? [String: String] else { return nil }
            for (platform, override) in byPlatform where platform.hasPrefix("mac") {
                names.insert(folder("\(name)_\(platform)_special", override))
            }
        }
        return names
    }

    /// Installed builds that can go: not the newest revision of their browser and not wanted by a project.
    /// Folders not named `<browser>-<revision>` (profiles, locks) are never touched.
    static func oldPlaywrightBuilds(_ installed: [Entry], references: SystemDataToolchainReferences) -> [Entry] {
        let builds = installed.compactMap { entry -> (entry: Entry, browser: String, revision: Int)? in
            guard let match = entry.name.wholeMatch(of: #/([a-z][a-z_]*)-(\d+)/#), let revision = Int(match.output.2) else { return nil }
            return (entry, String(match.output.1), revision)
        }
        let newest = Dictionary(grouping: builds, by: \.browser).mapValues { $0.map(\.revision).max() ?? 0 }
        return builds.filter { $0.revision != newest[$0.browser] && !references.playwrightBrowsers.contains($0.entry.name) }.map(\.entry)
    }

    // MARK: Hugging Face

    static let huggingFaceUnusedDays = 90
    static let maximumBlobsRead = 20_000

    /// The newest access time among the files in a repository's `blobs` folder; nil when there are none. The
    /// hub cache stores each downloaded file once there, and `snapshots` only links to them.
    static func lastBlobAccess(repositoryFolder: String) -> Date? {
        var newest: Int = 0
        var seen = 0
        for name in (try? FileManager.default.contentsOfDirectory(atPath: repositoryFolder + "/blobs")) ?? [] {
            seen += 1
            if seen > maximumBlobsRead { return nil }
            var info = stat()
            guard lstat(repositoryFolder + "/blobs/" + name, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { continue }
            newest = max(newest, info.st_atimespec.tv_sec)
        }
        return newest > 0 ? Date(timeIntervalSince1970: Double(newest)) : nil
    }

    /// True when the repository's files were last read more than `huggingFaceUnusedDays` ago. A folder whose
    /// access times cannot be read is not called unused.
    static func isUnusedHuggingFaceRepository(repositoryFolder: String, now: Date) -> Bool {
        guard let access = lastBlobAccess(repositoryFolder: repositoryFolder) else { return false }
        return now.timeIntervalSince(access) > Double(huggingFaceUnusedDays) * 86_400
    }

    /// The major version in `hf version` output: a full `x.y.z` on a line that says "version"
    /// (`huggingface_hub version: 0.36.0`, `version: 1.1.4`). Nil when there is none, or when the lines name
    /// different majors, so a Python or tool version printed alongside is never taken for it.
    static func huggingFaceMajorVersion(_ output: String) -> Int? {
        let majors = Set(output.matches(of: #/(?i)\bversion\b[^0-9\n]*v?(\d+)\.\d+\.\d+/#).compactMap { Int($0.output.1) })
        return majors.count == 1 ? majors.first : nil
    }

    /// `hf cache rm model/org/name --yes`: the Hub client deletes the repository and its bookkeeping itself.
    static func huggingFaceRemoveArguments(_ repository: SystemDataAppFolders.HuggingFaceRepository) -> [String] {
        ["cache", "rm", (repository.kind == .model ? "model" : "dataset") + "/" + repository.displayName, "--yes"]
    }

    // MARK: Homebrew

    /// The size `brew cleanup --dry-run` reports ("This operation would free approximately 1.7GB of disk
    /// space"), in bytes, read with the same parser as the Homebrew page so both show one number. Nil when
    /// the output has no such line.
    static func homebrewFreedBytes(dryRunOutput: String) -> Int64? {
        guard let match = dryRunOutput.firstMatch(of: #/would free approximately (\S+)/#) else { return nil }
        return HomebrewParsers.bytes(String(match.output.1))
    }

    /// What `brew cleanup --dry-run` would remove besides what Homebrew makes again on its own.
    enum HomebrewCleanupScope: Equatable {
        /// Every listed path is something Homebrew makes again: its download cache, its install logs, or a
        /// bundled Ruby it no longer uses.
        case regenerableOnly
        /// Something else that is not an installed package, such as broken links.
        case beyondCache
        /// An old version of an installed formula or cask (`Cellar`, `Caskroom`).
        case oldInstalledVersions
    }

    /// Classifies every "Would remove" line of a dry run. Nil when a line names no path that can be read, or
    /// when no path is listed: then what the cleanup would touch is unknown.
    /// - Parameters:
    ///   - logsFolder: `~/Library/Logs/Homebrew`; brew writes a log folder per install and makes it again.
    ///   - currentPortableRuby: the version folder the `current` link in a `portable-ruby` folder points to,
    ///     nil when unreadable. A bundled Ruby counts as old only when it is not the one in use.
    static func homebrewCleanupScope(dryRunOutput: String, cacheFolder: String, logsFolder: String,
                                     currentPortableRuby: (String) -> String? = currentPortableRubyVersion) -> HomebrewCleanupScope? {
        let regenerablePrefixes = [cacheFolder, logsFolder].map { URL(fileURLWithPath: $0).standardized.path + "/" }
        var scope = HomebrewCleanupScope.regenerableOnly
        var listed = 0
        for line in dryRunOutput.split(whereSeparator: \.isNewline) {
            let text = line.trimmingCharacters(in: .whitespaces)
            guard text.hasPrefix("Would ") else { continue }
            guard let path = homebrewRemovedPath(text) else { return nil }
            listed += 1
            if regenerablePrefixes.contains(where: path.hasPrefix) || isOldPortableRuby(path, current: currentPortableRuby) { continue }
            let components = path.split(separator: "/")
            if components.contains("Cellar") || components.contains("Caskroom") {
                scope = .oldInstalledVersions
            } else if scope == .regenerableOnly {
                scope = .beyondCache
            }
        }
        return listed > 0 ? scope : nil
    }

    /// A version folder right inside Homebrew's `vendor/portable-ruby` that the `current` link does not point to.
    static func isOldPortableRuby(_ path: String, current: (String) -> String?) -> Bool {
        let url = URL(fileURLWithPath: path)
        let parent = url.deletingLastPathComponent().path
        let name = url.lastPathComponent
        guard parent.hasSuffix("/Library/Homebrew/vendor/portable-ruby"), !name.isEmpty, name != "current", !name.hasPrefix("."),
              let inUse = current(parent) else { return false }
        return name != inUse
    }

    /// The version folder `<folder>/current` links to.
    static func currentPortableRubyVersion(_ folder: String) -> String? {
        guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: folder + "/current") else { return nil }
        return URL(fileURLWithPath: target).lastPathComponent
    }

    /// The absolute path in `Would remove: /path (12KB)` or `Would remove (broken link): /path`, standardized.
    /// True when a dry run lists something inside `logsFolder` (`~/Library/Logs/Homebrew`): its size then holds
    /// the install logs. Logs that `HOMEBREW_LOGS` keeps elsewhere are not in that folder.
    static func homebrewDryRunListsLogs(dryRunOutput: String, logsFolder: String) -> Bool {
        let prefix = URL(fileURLWithPath: logsFolder).standardized.path + "/"
        return dryRunOutput.split(whereSeparator: \.isNewline).contains { line in
            let text = line.trimmingCharacters(in: .whitespaces)
            return text.hasPrefix("Would ") && homebrewRemovedPath(text)?.hasPrefix(prefix) == true
        }
    }

    static func homebrewRemovedPath(_ line: String) -> String? {
        guard let colon = line.range(of: ": ") else { return nil }
        var path = String(line[colon.upperBound...])
        if path.hasSuffix(")"), let size = path.range(of: " (", options: .backwards) { path = String(path[..<size.lowerBound]) }
        guard path.hasPrefix("/") else { return nil }
        return URL(fileURLWithPath: path).standardized.path
    }

    // MARK: Terraform

    /// The provider versions a `.terraform.lock.hcl` pins, as `host/namespace/type` and version. Nil when a
    /// provider block names no version, which means the file is not understood.
    static func terraformLockProviders(_ lock: String) -> [(provider: String, version: String)]? {
        var providers: [(provider: String, version: String)] = []
        var current: String?
        var currentHasVersion = false
        for line in lock.split(whereSeparator: \.isNewline) {
            if let block = line.firstMatch(of: #/^\s*provider\s+"([^"]+)"\s*\{/#) {
                if current != nil, !currentHasVersion { return nil }
                current = String(block.output.1)
                currentHasVersion = false
            } else if let current, !currentHasVersion, let version = line.firstMatch(of: #/^\s*version\s*=\s*"([^"]+)"/#) {
                providers.append((current, String(version.output.1)))
                currentHasVersion = true
            }
        }
        if current != nil, !currentHasVersion { return nil }
        return providers
    }

    struct TerraformProviderVersion: Equatable {
        /// `registry.terraform.io/hashicorp/aws`
        let provider: String
        let version: String
        let path: String
    }

    /// The provider versions in a plugin cache laid out as `<host>/<namespace>/<type>/<version>`.
    static func terraformCachedProviders(cacheFolder: String, flags: SystemDataProtection.FlagReader = SystemDataProtection.lstatFlags) -> [TerraformProviderVersion] {
        func folders(_ path: String) -> [Entry] { entries(in: path, flags: flags).filter { SystemDataProjectFinder.isRealDirectory($0.path) } }
        return folders(cacheFolder).flatMap { host in
            folders(host.path).flatMap { namespace in
                folders(namespace.path).flatMap { type in
                    folders(type.path).map { TerraformProviderVersion(provider: "\(host.name)/\(namespace.name)/\(type.name)", version: $0.name, path: $0.path) }
                }
            }
        }
    }

    /// Cached provider versions no lock file pins.
    static func unreferencedTerraformProviders(_ cached: [TerraformProviderVersion], references: SystemDataToolchainReferences) -> [TerraformProviderVersion] {
        cached.filter { !(references.terraformProviderVersions[$0.provider]?.contains($0.version) ?? false) }
    }

    // MARK: Flutter (FVM)

    /// The Flutter versions an FVM config pins: the main one under `key` (`flutter` in `.fvmrc`,
    /// `flutterSdkVersion` in the older `fvm_config.json`) and every flavor's. Nil when the file is not a
    /// config that names one.
    static func flutterVersions(fvmConfig: Data, key: String) -> Set<String>? {
        guard let object = (try? JSONSerialization.jsonObject(with: fvmConfig)) as? [String: Any],
              let main = object[key] as? String, !main.isEmpty else { return nil }
        let flavors = (object["flavors"] as? [String: Any])?.values.compactMap { $0 as? String } ?? []
        return Set([main] + flavors)
    }

    /// FVM's cache folder: `FVM_CACHE_PATH` when set (only a folder inside the home folder is accepted, since
    /// removal runs there), else `~/fvm`. Nil for an unusable setting, which leaves the rule off.
    static func fvmCacheFolder(home: URL, environment: [String: String]) -> String? {
        guard let custom = environment["FVM_CACHE_PATH"], !custom.isEmpty else { return home.appending(path: "fvm").path }
        guard custom.hasPrefix(home.path + "/"), !custom.split(separator: "/").contains(where: { $0 == ".." || $0 == "." }) else { return nil }
        return custom
    }

    /// Where FVM keeps its own settings: FVM 3 on macOS, FVM 3 with an XDG layout, and FVM 2.
    static let fvmSettingsLocations = ["Library/Application Support/fvm/.fvmrc", ".config/fvm/.fvmrc", "fvm/.settings"]

    /// What FVM's own settings say about its cache folder.
    enum FvmCacheSetting: Equatable {
        /// No settings file names another folder.
        case agrees
        /// A `cachePath` setting names a folder other than the one scanned.
        case differs
        /// A settings file exists but cannot be read or understood.
        case unreadable
    }

    /// Checks every FVM settings file for a `cachePath` other than `cacheFolder`. A file that is there but not
    /// a JSON object, or whose `cachePath` is not text, is unreadable.
    static func fvmCacheSetting(home: URL, cacheFolder: String, readFile: (String) -> Data? = readSmallFile) -> FvmCacheSetting {
        func normalized(_ path: String) -> String {
            let expanded = path == "~" || path.hasPrefix("~/") ? home.path + path.dropFirst() : path
            let url = URL(fileURLWithPath: expanded).standardized
            return existingCanonicalPath(url) ?? url.path
        }
        var result = FvmCacheSetting.agrees
        for location in fvmSettingsLocations {
            let file = home.appending(path: location).path
            switch pathState(file, follow: false) {
            case .missing: continue
            case .unreachable: return .unreadable
            case .present: break
            }
            guard let object = readFile(file).flatMap({ try? JSONSerialization.jsonObject(with: $0) }) as? [String: Any] else { return .unreadable }
            guard let value = object["cachePath"] else { continue }
            guard let cachePath = value as? String else { return .unreadable }
            if !cachePath.isEmpty, normalized(cachePath) != normalized(cacheFolder) { result = .differs }
        }
        return result
    }

    /// A folder name `fvm remove` may be given: a release (`3.19.0`, `v3.19.0-0.1.pre`, `3.19.0@beta`), a
    /// channel or a commit. Anything else, a name starting with "-" above all, is never passed to it.
    static func isFlutterVersionName(_ name: String) -> Bool {
        name.wholeMatch(of: #/(?:stable|beta|dev|master|main)|v?\d+\.\d+\.\d+(?:[-+][0-9A-Za-z.+\-]*)?(?:@(?:stable|beta|dev|master|main))?|[0-9a-f]{7,40}/#) != nil
    }

    /// Installed SDKs in `<cache>/versions`: real folders holding `bin/flutter`. A fork's folder, which holds
    /// versions of its own, is not one.
    static func installedFlutterSDKs(cacheFolder: String, flags: SystemDataProtection.FlagReader = SystemDataProtection.lstatFlags) -> [Entry] {
        entries(in: cacheFolder + "/versions", flags: flags).filter {
            SystemDataProjectFinder.isRealDirectory($0.path) && FileManager.default.isExecutableFile(atPath: $0.path + "/bin/flutter")
        }
    }

    /// The version `<cache>/default` links to, the one `flutter` runs outside any project. Nil when there is
    /// no default; `.unreadable` when the link exists but cannot be followed.
    enum GlobalFlutter: Equatable {
        case none
        case version(String)
        case unreadable
    }

    static func globalFlutter(cacheFolder: String) -> GlobalFlutter {
        let link = cacheFolder + "/default"
        var info = stat()
        guard lstat(link, &info) == 0 else { return .none }
        guard (info.st_mode & S_IFMT) == S_IFLNK, let target = try? FileManager.default.destinationOfSymbolicLink(atPath: link),
              let name = target.split(separator: "/").last else { return .unreadable }
        return .version(String(name))
    }

    /// SDKs no project pins and that are not the global default, with a name `fvm remove` may be given.
    static func unreferencedFlutterSDKs(_ installed: [Entry], references: SystemDataToolchainReferences, global: GlobalFlutter) -> [Entry] {
        installed.filter { sdk in
            guard isFlutterVersionName(sdk.name) else { return false }
            if case .version(let name) = global, name == sdk.name { return false }
            return !references.flutterVersions.contains(sdk.name)
        }
    }

    // MARK: Android SDK

    struct AndroidBuildScript: Equatable {
        /// Has an `android { }` block: an app or library module, not a build's root script.
        let isModule: Bool
        let ndkVersions: Set<String>
        let buildToolsVersions: Set<String>
    }

    /// What a `build.gradle` or `build.gradle.kts` says about the NDK and build-tools versions. Only a version
    /// written out as text counts as pinned (`ndkVersion = "25.1.8937393"`); a property or an expression is
    /// not, because it cannot be resolved here. Comments are ignored so a commented-out pin pins nothing.
    static func androidBuildScript(_ text: String) -> AndroidBuildScript {
        let code = text.replacing(#/(?s:/\*.*?\*/)|//[^\n]*/#, with: "")
        let ndk = code.matches(of: #/\bndkVersion\s*=?\s*["']([0-9][^"'$\s]*)["']/#).map { String($0.output.1) }
        let buildTools = code.matches(of: #/\bbuildToolsVersion\s*=?\s*["']([0-9][^"'$\s]*)["']/#).map { String($0.output.1) }
        return AndroidBuildScript(isModule: code.contains(#/\bandroid\s*\{/#), ndkVersions: Set(ndk), buildToolsVersions: Set(buildTools))
    }

    /// `25.1.8937393` or `35.0.0-rc1`: a folder named after an SDK component version.
    static func isSdkVersionFolder(_ name: String) -> Bool {
        name.wholeMatch(of: #/\d+(?:\.\d+)+(?:-[A-Za-z0-9.]+)?/#) != nil
    }

    /// SDK version order: the numbers first, then a release above its own pre-releases (`35.0.0-rc1` comes
    /// before `35.0.0`), then pre-releases by their own numbers.
    static func sdkVersionPrecedes(_ lhs: String, _ rhs: String) -> Bool {
        func parts(_ version: String) -> (core: String, preRelease: String?) {
            let split = version.split(separator: "-", maxSplits: 1)
            return (String(split[0]), split.count > 1 ? String(split[1]) : nil)
        }
        let (left, right) = (parts(lhs), parts(rhs))
        let order = left.core.compare(right.core, options: .numeric)
        if order != .orderedSame { return order == .orderedAscending }
        switch (left.preRelease, right.preRelease) {
        case (nil, _): return false
        case (_?, nil): return true
        case let (leftTag?, rightTag?): return leftTag.compare(rightTag, options: .numeric) == .orderedAscending
        }
    }

    /// The version folders of one SDK component that can go: not referenced by a project and not the newest.
    static func staleSdkVersions(_ folders: [Entry], referenced: Set<String>) -> [Entry] {
        let versions = folders.filter { isSdkVersionFolder($0.name) }
        guard let newest = versions.max(by: { sdkVersionPrecedes($0.name, $1.name) }) else { return [] }
        return versions.filter { $0.name != newest.name && !referenced.contains($0.name) }
    }

    // MARK: Rows that used to be one

    /// Rows whose folders these rules split out keep the id of the row they came from, with a suffix.
    /// Hiding the old row keeps hiding the rows it became.
    /// Folders that rows made by these rules own (they left the fixed catalog), so the per-app cache and
    /// unexplained-folder rows still treat them as explained.
    /// The Ollama rows remove models through `ollama rm`, so they name no folder; the rest of `.ollama` is
    /// Ollama's key pair and history, never a folder to delete whole.
    /// Rancher Desktop and Podman hold their machines' disks there; the Docker rows count what is inside while the
    /// engine runs, and removing the folder would take every image, container and volume.
    static let dynamicRowLocations = SystemDataScanner.goCacheLocations + ["Library/Caches/Homebrew", "Library/Caches/Cypress", "Library/Caches/ms-playwright", ".cache/uv", "Library/Caches/uv", ".gradle/caches", ".gradle/wrapper/dists"]
        + ["platforms", "build-tools", "ndk", "emulator"].map { "Library/Android/sdk/" + $0 }
        + [".ollama", "Library/Application Support/rancher-desktop", ".local/share/containers"]

    static let legacyPrefixes = ["pkg.gradle", "android.sdkComponents", "pkg.browsers"]

    /// The uv cache used to be part of the pip row.
    static let legacyParents = ["pkg.uv": "pkg.pip"]

    static func isHidden(_ id: String, in hidden: Set<String>) -> Bool {
        if let parent = legacyParents[id], hidden.contains(parent) { return true }
        if let folder = nextFolder(ofCacheRowID: id), hidden.contains("project." + folder) { return true }
        if SystemDataCargoRows.isHidden(id, in: hidden) { return true }
        return legacyPrefixes.contains { id.hasPrefix($0 + ".") && hidden.contains($0) }
    }
}
