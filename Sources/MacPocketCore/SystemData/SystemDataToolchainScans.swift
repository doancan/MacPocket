import Foundation

extension SystemDataScanner {
    static let androidStudioBundleID = "com.google.android.studio"

    /// The toolchain rows, and whether the Homebrew row's dry run counts the install logs in `~/Library/Logs`.
    struct ToolchainScan {
        let items: [SystemDataItem]
        let homebrewCountsLogs: Bool
    }

    static func toolchainItems(env: SystemDataEnvironment, control: StorageScanControl, links: HardLinkRegistry,
                               completeness: ScanCompleteness,
                               processEnvironment: [String: String] = ProcessInfo.processInfo.environment) async -> [SystemDataItem] {
        await toolchainScan(env: env, control: control, links: links, completeness: completeness, processEnvironment: processEnvironment).items
    }

    /// Rows for the toolchain leftovers that depend on what the projects reference. The project walk runs once,
    /// and only when one of the tools it serves is installed.
    static func toolchainScan(env: SystemDataEnvironment, control: StorageScanControl, links: HardLinkRegistry,
                              completeness: ScanCompleteness,
                              processEnvironment: [String: String] = ProcessInfo.processInfo.environment) async -> ToolchainScan {
        async let homebrew = homebrewScan(env: env, control: control, links: links, completeness: completeness)
        async let uv = uvItems(env: env, control: control, links: links, completeness: completeness)
        async let metro = metroItems(env: env, control: control, links: links, completeness: completeness)
        let gradleRoots = SystemDataCatalog.resolve([".gradle/wrapper/dists", ".gradle/caches"], home: env.home)
        let androidRoots = SystemDataCatalog.resolve(androidSdkRoots, home: env.home)
        let flutterSDKs = flutterSDKFolders(env: env, processEnvironment: processEnvironment)
        let terraformCache = SystemDataCatalog.resolve([terraformPluginCache], home: env.home).first
        let browserRoots = SystemDataCatalog.resolve(browserCacheLocations, home: env.home)
        let playwrightCache = browserRoots.first { $0.hasSuffix("/ms-playwright") }
        guard !gradleRoots.isEmpty || !androidRoots.isEmpty || !flutterSDKs.sdks.isEmpty || terraformCache != nil || !browserRoots.isEmpty else {
            let brew = await homebrew
            return ToolchainScan(items: brew.items + (await uv).map(Self.warnedIfReview) + (await metro), homebrewCountsLogs: brew.countsLogs)
        }
        let needsReferences = !gradleRoots.isEmpty || !flutterSDKs.sdks.isEmpty || terraformCache != nil || playwrightCache != nil || androidRoots.contains { androidVersionedComponents.contains(($0 as NSString).lastPathComponent) }
        let references = needsReferences ? await StorageWork.run(control) {
            SystemDataToolchainRules.collectReferences(home: env.home, roots: SystemDataCatalog.projectRoots, control: control)
        } : SystemDataToolchainReferences()
        var items = await gradleItems(roots: gradleRoots, references: references, env: env, control: control, links: links, completeness: completeness)
        items += await androidSdkItems(roots: androidRoots, references: references, env: env, control: control, links: links, completeness: completeness)
        items += await flutterItems(flutterSDKs, references: references, env: env, control: control, links: links, completeness: completeness)
        if let terraformCache {
            items += await terraformItems(cacheFolder: terraformCache, references: references, env: env, control: control, links: links, completeness: completeness)
        }
        items += await playwrightItems(roots: browserRoots, references: references, env: env, control: control, links: links, completeness: completeness)
        let brew = await homebrew
        return ToolchainScan(items: brew.items + (await uv).map(Self.warnedIfReview) + (await metro) + items.map(Self.warnedIfReview),
                             homebrewCountsLogs: brew.countsLogs)
    }

    // MARK: Gradle

    /// Distributions and version caches no project's wrapper names are Safe; everything else Gradle keeps stays
    /// one Review row, listed child by child so the two rows never cover the same bytes.
    static func gradleItems(roots: [String], references: SystemDataToolchainReferences, env: SystemDataEnvironment,
                            control: StorageScanControl, links: HardLinkRegistry, completeness: ScanCompleteness) async -> [SystemDataItem] {
        let dists = roots.filter { $0.hasSuffix("/wrapper/dists") }.flatMap { SystemDataToolchainRules.entries(in: $0, flags: env.fileFlags) }
        let caches = roots.filter { $0.hasSuffix("/caches") }.flatMap { SystemDataToolchainRules.entries(in: $0, flags: env.fileFlags) }
        let unreferenced = SystemDataToolchainRules.unreferencedGradleFolders(distributions: dists, caches: caches, references: references)
        let doubt = references.doubt(.gradle)
        var items: [SystemDataItem] = []
        let unreferencedProbe = SystemDataProbe(
            id: "pkg.gradle.unreferenced", group: .packages, title: String(localized: "Kullanılmayan Gradle sürümleri"),
            detail: doubt.map { unverified(doubtSentence($0, file: "gradle-wrapper.properties"),
                                           String(localized: "Hiçbir projenin Gradle sarmalayıcısında geçmeyen Gradle sürümleri onaylamadan silinmez; bir proje isterse yeniden indirilir.")) }
                ?? String(localized: "Hiçbir projenin Gradle sarmalayıcısının istemediği Gradle sürümleri ve önbellekleri; bir proje o sürümü isterse yeniden indirilir ve ilk derleme uzar."),
            safety: doubt == nil ? .safe : .review, regeneration: .downloadsAgain, locations: [], action: .removeFolder,
            warning: doubt == nil ? nil : String(localized: "Bu Gradle sürümleri silinir; onları isteyen bir proje ilk derlemede yeniden indirir."),
            busyBundleIDs: [androidStudioBundleID])
        if let item = await measure(unreferencedProbe, paths: unreferenced.map(\.path), control: control, links: links,
                                    completeness: completeness, flags: env.fileFlags) { items.append(item) }
        let remainderProbe = SystemDataProbe(
            id: "pkg.gradle", group: .packages, title: String(localized: "Gradle önbelleği"),
            detail: String(localized: "Gradle’ın bağımlılık ve derleme önbellekleri ile projelerin kullandığı dağıtımlar; kaldırırsan sonraki derlemede yeniden indirilir."),
            safety: .review, regeneration: .downloadsAgain, locations: [], action: .removeFolder, busyBundleIDs: [androidStudioBundleID])
        let rest = SystemDataToolchainRules.remainder(of: roots, excluding: Set(unreferenced.map(\.path)), flags: env.fileFlags)
        if let item = await measure(remainderProbe, paths: rest, control: control, links: links, completeness: completeness, flags: env.fileFlags) {
            items.append(item)
        }
        return items
    }
}

extension SystemDataScanner {
    // MARK: Android SDK

    static let androidSdkRoots = ["platforms", "build-tools", "ndk", "emulator"].map { "Library/Android/sdk/" + $0 }
    static let androidVersionedComponents: Set<String> = ["build-tools", "ndk"]

    /// NDK and build-tools versions that no project pins and that are not the newest installed. They are Safe
    /// only when every Android module found names its versions, because the Android Gradle plugin picks a
    /// default for a module that does not; otherwise they are offered to be confirmed. The rest of the SDK
    /// stays one Review row, listed folder by folder so the rows never cover the same bytes.
    static func androidSdkItems(roots: [String], references: SystemDataToolchainReferences, env: SystemDataEnvironment,
                                control: StorageScanControl, links: HardLinkRegistry, completeness: ScanCompleteness) async -> [SystemDataItem] {
        func entries(_ component: String) -> [SystemDataToolchainRules.Entry] {
            roots.filter { ($0 as NSString).lastPathComponent == component }.flatMap { SystemDataToolchainRules.entries(in: $0, flags: env.fileFlags) }
        }
        let staleNdk = SystemDataToolchainRules.staleSdkVersions(entries("ndk"), referenced: references.ndkVersions)
        let staleBuildTools = SystemDataToolchainRules.staleSdkVersions(entries("build-tools"), referenced: references.buildToolsVersions)
        let reliable = references.isReliable(.android)
        let ndkSafe = reliable && references.everyAndroidModulePinsNdk
        let buildToolsSafe = reliable && references.everyAndroidModulePinsBuildTools
        var items: [SystemDataItem] = []
        let ndkProbe = SystemDataProbe(
            id: "android.sdkComponents.ndk", group: .android, title: String(localized: "Eski Android NDK sürümleri"),
            detail: ndkSafe
                ? String(localized: "Hiçbir projenin istemediği ve en yeni olmayan NDK sürümleri; bir proje isterse SDK Manager yeniden indirir.")
                : String(localized: "Doğrulanamadı: en yeni olmayan ve sabitlenmemiş NDK sürümleri. Bazı projeler NDK sürümünü yazmıyor ve Android Gradle eklentisi onlar için kendi seçtiğini kullanıyor; bu yüzden onaylamadan silinmez. Silinen sürüm gerekirse yeniden indirilir."),
            safety: ndkSafe ? .safe : .review, regeneration: .downloadsAgain, locations: [], action: .removeFolder,
            busyBundleIDs: [androidStudioBundleID])
        let buildToolsProbe = SystemDataProbe(
            id: "android.sdkComponents.buildTools", group: .android, title: String(localized: "Eski Android derleme araçları"),
            detail: buildToolsSafe
                ? String(localized: "Hiçbir projenin istemediği ve en yeni olmayan derleme araçları sürümleri; bir proje isterse SDK Manager yeniden indirir.")
                : String(localized: "Doğrulanamadı: en yeni olmayan ve sabitlenmemiş derleme araçları sürümleri. Bazı projeler sürümü yazmıyor ve Android Gradle eklentisi onlar için kendi seçtiğini kullanıyor; bu yüzden onaylamadan silinmez. Silinen sürüm gerekirse yeniden indirilir."),
            safety: buildToolsSafe ? .safe : .review, regeneration: .downloadsAgain, locations: [], action: .removeFolder,
            busyBundleIDs: [androidStudioBundleID])
        for (probe, stale) in [(ndkProbe, staleNdk), (buildToolsProbe, staleBuildTools)] {
            if let item = await measure(probe, paths: stale.map(\.path), control: control, links: links, completeness: completeness, flags: env.fileFlags) {
                items.append(item)
            }
        }
        let remainderProbe = SystemDataProbe(
            id: "android.sdkComponents", group: .android, title: String(localized: "Android SDK bileşenleri"),
            detail: String(localized: "Platformlar, kullandığın ve en yeni derleme araçları ile NDK sürümleri ve emülatör; SDK Manager ile yeniden indirilir."),
            safety: .review, regeneration: .downloadsAgain, locations: [], action: .removeFolder, busyBundleIDs: [androidStudioBundleID])
        let rest = SystemDataToolchainRules.remainder(of: roots, excluding: Set((staleNdk + staleBuildTools).map(\.path)), flags: env.fileFlags)
        if let item = await measure(remainderProbe, paths: rest, control: control, links: links, completeness: completeness, flags: env.fileFlags) {
            items.append(item)
        }
        return items
    }
}

extension SystemDataScanner {
    // MARK: Flutter (FVM)

    struct FlutterSDKs {
        let fvm: String
        let cacheFolder: String
        let sdks: [SystemDataToolchainRules.Entry]
        var setting: SystemDataToolchainRules.FvmCacheSetting = .agrees
    }

    /// FVM's installed SDKs, when `fvm` itself is installed and its cache folder is inside the home folder.
    static func flutterSDKFolders(env: SystemDataEnvironment, processEnvironment: [String: String]) -> FlutterSDKs {
        let empty = FlutterSDKs(fvm: "", cacheFolder: "", sdks: [])
        guard let fvm = SystemDataCatalog.executable(named: "fvm", in: env.toolSearchPaths),
              let cache = SystemDataToolchainRules.fvmCacheFolder(home: env.home, environment: processEnvironment),
              SystemDataCatalog.isUnlinked(URL(fileURLWithPath: cache + "/versions"), home: env.home) else { return empty }
        return FlutterSDKs(fvm: fvm, cacheFolder: cache, sdks: SystemDataToolchainRules.installedFlutterSDKs(cacheFolder: cache, flags: env.fileFlags),
                           setting: SystemDataToolchainRules.fvmCacheSetting(home: env.home, cacheFolder: cache))
    }

    /// One row per Flutter SDK no project pins and the global default does not point at, removed with
    /// `fvm remove` so FVM keeps its own bookkeeping. Safe only when every pin was read from a complete walk
    /// and the global default could be resolved; otherwise the same rows wait for confirmation.
    static func flutterItems(_ installed: FlutterSDKs, references: SystemDataToolchainReferences, env: SystemDataEnvironment,
                             control: StorageScanControl, links: HardLinkRegistry, completeness: ScanCompleteness) async -> [SystemDataItem] {
        guard !installed.sdks.isEmpty else { return [] }
        let global = SystemDataToolchainRules.globalFlutter(cacheFolder: installed.cacheFolder)
        let doubt: String? = if installed.setting == .unreadable {
            String(localized: "FVM’in ayar dosyası okunamadı.")
        } else if installed.setting == .differs {
            String(localized: "FVM’in ayarları önbelleği başka bir klasörde gösteriyor.")
        } else if global == .unreadable {
            String(localized: "FVM’in genel varsayılan sürüm bağlantısı (default) okunamadı.")
        } else {
            references.doubt(.flutter).map { doubtSentence($0, file: ".fvmrc / fvm_config.json") }
        }
        var items: [SystemDataItem] = []
        for sdk in SystemDataToolchainRules.unreferencedFlutterSDKs(installed.sdks, references: references, global: global) {
            let probe = SystemDataProbe(
                id: "toolchain.fvm.\(sdk.name)", group: .toolchains, title: String(localized: "Flutter sürümü: \(sdk.name)"),
                detail: doubt.map { unverified($0, String(localized: "Bulunan hiçbir projenin sabitlemediği bu Flutter sürümü onaylamadan silinmez; “fvm remove” ile kaldırılır ve gerekirse FVM yeniden indirir.")) }
                    ?? String(localized: "FVM önbelleğindeki bu Flutter sürümünü hiçbir proje sabitlemiyor ve genel varsayılan değil; “fvm remove” ile kaldırılır, bir proje isterse FVM yeniden indirir."),
                safety: doubt == nil ? .safe : .review, regeneration: .downloadsAgain, locations: [],
                action: .run(SystemDataCommand(installed.fvm, ["remove", sdk.name])),
                warning: doubt == nil ? nil : String(localized: "Flutter \(sdk.name) silinir; onu kullanan bir proje FVM yeniden indirene kadar derlenmez."),
                busyBundleIDs: [androidStudioBundleID, "com.microsoft.VSCode"])
            if let item = await measure(probe, paths: [sdk.path], control: control, links: links, completeness: completeness, flags: env.fileFlags) {
                items.append(item)
            }
        }
        return items
    }
}

extension SystemDataScanner {
    // MARK: Terraform

    static let terraformPluginCache = ".terraform.d/plugin-cache"

    /// Provider versions in Terraform's plugin cache that no `.terraform.lock.hcl` pins, as one row. Safe only
    /// when every lock file was read from a complete walk; otherwise the row waits for confirmation.
    static func terraformItems(cacheFolder: String, references: SystemDataToolchainReferences, env: SystemDataEnvironment,
                               control: StorageScanControl, links: HardLinkRegistry, completeness: ScanCompleteness) async -> [SystemDataItem] {
        let cached = SystemDataToolchainRules.terraformCachedProviders(cacheFolder: cacheFolder, flags: env.fileFlags)
        let stale = SystemDataToolchainRules.unreferencedTerraformProviders(cached, references: references)
        let doubt = references.doubt(.terraform)
        let probe = SystemDataProbe(
            id: "toolchain.terraform.unreferenced", group: .toolchains, title: String(localized: "Kullanılmayan Terraform sağlayıcı sürümleri"),
            detail: doubt.map { unverified(doubtSentence($0, file: ".terraform.lock.hcl"),
                                           String(localized: "Bulunan hiçbir .terraform.lock.hcl dosyasında geçmeyen sağlayıcı sürümleri onaylamadan silinmez; gerekirse “terraform init” yeniden indirir.")) }
                ?? String(localized: "Hiçbir projenin .terraform.lock.hcl dosyasında geçmeyen sağlayıcı sürümleri; bir proje isterse “terraform init” yeniden indirir."),
            safety: doubt == nil ? .safe : .review, regeneration: .downloadsAgain, locations: [], action: .removeFolder,
            warning: doubt == nil ? nil : String(localized: "Bu sağlayıcı sürümleri silinir; onları kullanan bir proje “terraform init” yeniden indirene kadar çalışmaz."))
        return await measure(probe, paths: stale.map(\.path), control: control, links: links, completeness: completeness, flags: env.fileFlags).map { [$0] } ?? []
    }
}

extension SystemDataScanner {
    // MARK: Homebrew

    static let homebrewCacheLocation = "Library/Caches/Homebrew"
    static let homebrewLogsLocation = "Library/Logs/Homebrew"

    /// Homebrew's own cleanup, sized by its dry run. `HOMEBREW_NO_AUTOREMOVE` keeps `brew cleanup` from also
    /// uninstalling formulae it considers unneeded. The row is Safe only when every path the dry run lists is
    /// inside the download cache; old versions of installed packages, logs or anything else make it wait for
    /// confirmation, and a dry run that fails or cannot be read leaves it unverified. Without brew the
    /// download folder is offered instead.
    static func homebrewScan(env: SystemDataEnvironment, control: StorageScanControl, links: HardLinkRegistry,
                             completeness: ScanCompleteness) async -> (items: [SystemDataItem], countsLogs: Bool) {
        let folders = SystemDataCatalog.resolve([homebrewCacheLocation], home: env.home)
        let title = String(localized: "Homebrew indirmeleri")
        guard let brew = SystemDataCatalog.executable(named: "brew", in: env.toolSearchPaths) else {
            let probe = SystemDataProbe(
                id: "pkg.homebrew", group: .packages, title: title, detail: String(localized: "Homebrew’un indirdiği paket arşivleri."),
                safety: .safe, regeneration: .downloadsAgain, locations: [], action: .removeContents)
            return (await measure(probe, paths: folders, control: control, links: links, completeness: completeness, flags: env.fileFlags).map { [$0] } ?? [], false)
        }
        let arguments = ["HOMEBREW_NO_AUTOREMOVE=1", brew, "cleanup", "--prune=all"]
        let cleanup = SystemDataAction.run(SystemDataCommand("/usr/bin/env", arguments))
        let cacheFolder = folders.first ?? env.home.appending(path: homebrewCacheLocation).path
        let output = await env.run("/usr/bin/env", arguments + ["--dry-run"])
        // A successful dry run with nothing to say, or one that frees nothing, has nothing to clean.
        if let output, output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || SystemDataToolchainRules.homebrewFreedBytes(dryRunOutput: output) == 0 { return ([], false) }
        let logsFolder = env.home.appending(path: homebrewLogsLocation).path
        guard let output, let bytes = SystemDataToolchainRules.homebrewFreedBytes(dryRunOutput: output),
              let scope = SystemDataToolchainRules.homebrewCleanupScope(dryRunOutput: output, cacheFolder: cacheFolder, logsFolder: logsFolder) else {
            guard !folders.isEmpty else { return ([], false) }
            return ([SystemDataItem(
                id: "pkg.homebrew", group: .packages, title: title,
                detail: String(localized: "Doğrulanamadı: “brew cleanup --dry-run” çalışmadı ya da çıktısı okunamadı; neyi sileceği ve ne kadar yer açacağı bilinmiyor."),
                safety: .review, regeneration: .doesNotReturn, paths: folders, sizeBytes: 0, action: cleanup,
                warning: String(localized: "Önbelleğin yanında yüklü paketlerin eski sürümleri de silinebilir; bunlar sonradan yeniden kurulamayabilir."),
                sizeKnown: false)], false)
        }
        let (detail, warning): (String, String?) = switch scope {
        case .regenerableOnly:
            (String(localized: "Homebrew’un tüm indirme önbelleği (yüklü paketlerin indirmeleri dahil), kurulum günlükleri ve artık kullanmadığı eski Ruby sürümleri; “brew cleanup --prune=all” ile silinir ve yüklü paketlere dokunmaz. Paketleri yeniden kurarken Homebrew gerekenleri yeniden indirir."), nil)
        case .beyondCache:
            (String(localized: "“brew cleanup” indirme önbelleğinin yanında Homebrew’un bozuk bağlantılar gibi başka dosyalarını da siler."),
             String(localized: "Önbellek dışındaki Homebrew dosyaları da silinir; bunlar geri gelmez."))
        case .oldInstalledVersions:
            (String(localized: "“brew cleanup” indirme önbelleğinin yanında yüklü paketlerin eski sürümlerini de siler."),
             String(localized: "Yüklü paketlerin eski sürümleri silinir; bunlar sonradan yeniden kurulamayabilir."))
        }
        return ([SystemDataItem(
            id: "pkg.homebrew", group: .packages, title: title, detail: detail,
            safety: warning == nil ? .safe : .review, regeneration: warning == nil ? .downloadsAgain : .doesNotReturn,
            paths: folders, sizeBytes: bytes, action: cleanup, warning: warning)],
                SystemDataToolchainRules.homebrewDryRunListsLogs(dryRunOutput: output, logsFolder: logsFolder))
    }
}

extension SystemDataScanner {
    // MARK: User logs

    /// `~/Library/Logs`, measured early with the scan's other fixed places, in two forms: the whole folder, and
    /// the folder less Homebrew's install logs. Which one is the row is decided once the Homebrew row is known.
    struct UserLogsMeasurement: Sendable {
        /// The whole folder, as the catalog describes it.
        let whole: SystemDataItem?
        /// Whether `~/Library/Logs/Homebrew` is there to leave out.
        let hasHomebrewLogs: Bool
        /// The folder's other entries listed one by one; nil when there are none to remove.
        let withoutHomebrewLogs: SystemDataItem?

        /// A Homebrew row whose dry run lists the install logs counts and removes them, so the row leaves them out;
        /// otherwise (no brew, a hidden row, a dry run that could not be read or that lists no logs) it keeps them.
        func item(homebrewCountsLogs: Bool) -> SystemDataItem? {
            homebrewCountsLogs && hasHomebrewLogs ? withoutHomebrewLogs : whole
        }
    }

    static func measureUserLogs(_ probe: SystemDataProbe, env: SystemDataEnvironment, control: StorageScanControl, links: HardLinkRegistry,
                                completeness: ScanCompleteness) async -> UserLogsMeasurement {
        let homebrewLogs = SystemDataCatalog.resolve([homebrewLogsLocation], home: env.home)
        guard !homebrewLogs.isEmpty else {
            return UserLogsMeasurement(whole: await measure(probe, env: env, control: control, links: links, completeness: completeness),
                                       hasHomebrewLogs: false, withoutHomebrewLogs: nil)
        }
        let roots = SystemDataCatalog.resolve(probe.locations, home: env.home, systemRoot: env.systemRoot)
        let rest = SystemDataToolchainRules.remainder(of: roots, excluding: Set(homebrewLogs), flags: env.fileFlags)
        let listed = SystemDataProbe(id: probe.id, group: probe.group, title: probe.title, detail: probe.detail, safety: probe.safety,
                                     regeneration: probe.regeneration, locations: [], action: .removeFolder, warning: probe.warning,
                                     busyBundleIDs: probe.busyBundleIDs)
        let others = await measure(listed, paths: rest, control: control, links: links, completeness: completeness, flags: env.fileFlags, now: env.now())
        let installLogs = await measure(listed, paths: homebrewLogs, control: control, links: links, completeness: completeness,
                                        flags: env.fileFlags, now: env.now())
        let parts = [others, installLogs].compactMap { $0 }
        let size = parts.reduce(0) { $0 + $1.sizeBytes }
        let whole = size > 0 ? SystemDataItem(
            id: probe.id, group: probe.group, title: probe.title, detail: probe.detail, safety: probe.safety, regeneration: probe.regeneration,
            paths: roots, sizeBytes: size, lastActivity: parts.compactMap(\.lastActivity).max(), action: probe.action, warning: probe.warning,
            busyBundleIDs: probe.busyBundleIDs) : nil
        return UserLogsMeasurement(whole: whole, hasHomebrewLogs: true, withoutHomebrewLogs: others)
    }
}

extension SystemDataScanner {
    // MARK: uv

    static let uvCacheLocations = [".cache/uv", "Library/Caches/uv"]

    /// uv's cache is cleaned by uv itself: its documentation warns against touching it directly. `uv cache
    /// prune` has no preview, so that row has no size and stays out of the one-tap clean. When uv is not found
    /// on the search paths it may still be installed elsewhere and in use, so the folder is offered only for
    /// confirmation. Whether a `uv` process is running is not checked: the environment only lists apps.
    static func uvItems(env: SystemDataEnvironment, control: StorageScanControl, links: HardLinkRegistry,
                        completeness: ScanCompleteness) async -> [SystemDataItem] {
        let folders = SystemDataCatalog.resolve(uvCacheLocations, home: env.home)
        guard !folders.isEmpty else { return [] }
        let title = String(localized: "uv önbelleği")
        if let uv = SystemDataCatalog.executable(named: "uv", in: env.toolSearchPaths) {
            return [SystemDataItem(
                id: "pkg.uv", group: .packages, title: title,
                detail: String(localized: "Doğrulanamadı: “uv cache prune” ne kadar yer açacağını önceden göstermez. Yalnız kullanılmayan kayıtları siler; silinen bir paket gerekince yeniden indirilir."),
                safety: .review, regeneration: .downloadsAgain, paths: folders, sizeBytes: 0,
                action: .run(SystemDataCommand(uv, ["cache", "prune"])),
                warning: String(localized: "Hiçbir ortamın kullanmadığı paket arşivleri ve derlenmiş wheel dosyaları silinir; bir proje onları yeniden isterse uv tekrar indirir."),
                sizeKnown: false)]
        }
        let probe = SystemDataProbe(
            id: "pkg.uv", group: .packages, title: title,
            detail: String(localized: "Doğrulanamadı: uv arama yollarında bulunamadı, bu yüzden önbellek kendi komutuyla temizlenemez ve kullanımda olup olmadığı bilinemez; onaylarsan klasör doğrudan silinir."),
            safety: .review, regeneration: .downloadsAgain, locations: [], action: .removeContents,
            warning: String(localized: "uv’nin indirdiği tüm paketler, derlenmiş wheel dosyaları ve “uvx” ile çalıştırılan araçların ortamları silinir; sonraki kullanımda hepsi yeniden indirilir."))
        return await measure(probe, paths: folders, control: control, links: links, completeness: completeness, flags: env.fileFlags).map { [$0] } ?? []
    }
}

extension SystemDataScanner {
    // MARK: Hugging Face

    /// The Hub client found for removing repositories: `hf cache rm` exists only from huggingface_hub 1.0.
    enum HuggingFaceClient: Equatable {
        case missing
        /// Installed, but older than 1.0 or its version could not be read.
        case unsupported
        case ready(String)
    }

    /// Asks `hf` its version once (`hf version`, then `hf --version`), read-only and with the runner's timeout.
    static func huggingFaceClient(env: SystemDataEnvironment) async -> HuggingFaceClient {
        guard let hf = SystemDataCatalog.executable(named: "hf", in: env.toolSearchPaths) else { return .missing }
        for arguments in [["version"], ["--version"]] {
            guard let output = await env.run(hf, arguments), let major = SystemDataToolchainRules.huggingFaceMajorVersion(output) else { continue }
            return major >= 1 ? .ready(hf) : .unsupported
        }
        return .unsupported
    }

    /// The row's wording and action for one cached repository. With a Hub client that has `hf cache rm` the
    /// repository is removed through it, and one whose files nobody read for 90 days says so. Its output
    /// format is not documented, so it is only ever run, never parsed.
    static func huggingFaceRow(repository: SystemDataAppFolders.HuggingFaceRepository, folder: String, client: HuggingFaceClient,
                               now: Date) -> (detail: String, action: SystemDataAction) {
        let isModel = repository.kind == .model
        let hf: String
        switch client {
        case .missing:
            return (isModel ? String(localized: "Hugging Face model deposu; bir araç veya betik ihtiyaç duyunca yeniden indirilir.")
                            : String(localized: "Hugging Face veri seti; bir araç veya betik ihtiyaç duyunca yeniden indirilir."), .removeFolder)
        case .unsupported:
            return (String(localized: "Kurulu “hf” komutu 1.0’dan eski ya da sürümü okunamadı, bu yüzden “hf cache rm” kullanılamıyor; onaylarsan klasör doğrudan silinir ve gerekince yeniden indirilir."),
                    .removeFolder)
        case .ready(let path): hf = path
        }
        let unused = SystemDataToolchainRules.isUnusedHuggingFaceRepository(repositoryFolder: folder, now: now)
        let detail = switch (isModel, unused) {
        case (true, false): String(localized: "Hugging Face model deposu; “hf cache rm” ile kaldırılır, bir araç veya betik ihtiyaç duyunca yeniden indirilir.")
        case (false, false): String(localized: "Hugging Face veri seti; “hf cache rm” ile kaldırılır, bir araç veya betik ihtiyaç duyunca yeniden indirilir.")
        case (true, true): String(localized: "Hugging Face model deposu; son 90 günde hiçbir dosyasına erişilmedi. “hf cache rm” ile kaldırılır, gerekince yeniden indirilir.")
        case (false, true): String(localized: "Hugging Face veri seti; son 90 günde hiçbir dosyasına erişilmedi. “hf cache rm” ile kaldırılır, gerekince yeniden indirilir.")
        }
        return (detail, .run(SystemDataCommand(hf, SystemDataToolchainRules.huggingFaceRemoveArguments(repository))))
    }

    /// What confirming a repository's row costs: which model or data set must be downloaded again, and how much.
    static func huggingFaceWarning(repository: SystemDataAppFolders.HuggingFaceRepository, sizeBytes: Int64) -> String {
        let size = ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
        return repository.kind == .model
            ? String(localized: "“\(repository.displayName)” modeli silinir; onu kullanan bir araç bir dahaki sefere \(size) yeniden indirir.")
            : String(localized: "“\(repository.displayName)” veri seti silinir; onu kullanan bir araç bir dahaki sefere \(size) yeniden indirir.")
    }
}

extension SystemDataScanner {
    // MARK: Playwright

    static let browserCacheLocations = ["Library/Caches/Cypress", "Library/Caches/ms-playwright"]

    /// Playwright browser builds older than the newest of their kind that no installed `playwright-core` in
    /// Playwright's registry (and no project's top-level copy) wants. They are Safe only when the registry
    /// names at least one installed package, every one of them was read and the project walk was complete;
    /// otherwise they wait for confirmation. Cypress and whatever Playwright keeps stay one Review row, listed entry by entry so the
    /// rows never cover the same bytes.
    static func playwrightItems(roots: [String], references: SystemDataToolchainReferences, env: SystemDataEnvironment,
                                control: StorageScanControl, links: HardLinkRegistry, completeness: ScanCompleteness) async -> [SystemDataItem] {
        let installed = roots.filter { $0.hasSuffix("/ms-playwright") }.flatMap { SystemDataToolchainRules.entries(in: $0, flags: env.fileFlags) }
        let old = SystemDataToolchainRules.oldPlaywrightBuilds(installed, references: references)
        let doubt = references.doubt(.playwright)
        var items: [SystemDataItem] = []
        let oldProbe = SystemDataProbe(
            id: "pkg.browsers.oldPlaywright", group: .packages, title: String(localized: "Eski Playwright tarayıcıları"),
            detail: doubt.map { unverified(playwrightDoubtSentence($0),
                                           String(localized: "Her tarayıcının en yenisi dışındaki Playwright derlemeleri onaylamadan silinmez; bir test isterse “npx playwright install” yeniden indirir.")) }
                ?? String(localized: "Her tarayıcının en yenisi ve projelerin istediği sürümler dışındaki Playwright tarayıcı derlemeleri; bir test eskisini isterse “npx playwright install” yeniden indirir."),
            safety: doubt == nil ? .safe : .review, regeneration: .downloadsAgain, locations: [], action: .removeFolder,
            warning: doubt == nil ? nil : String(localized: "Bu tarayıcı derlemeleri silinir; onları isteyen testler “npx playwright install” çalıştırılana kadar başlamaz."))
        if let item = await measure(oldProbe, paths: old.map(\.path), control: control, links: links, completeness: completeness, flags: env.fileFlags) {
            items.append(item)
        }
        let remainderProbe = SystemDataProbe(
            id: "pkg.browsers", group: .packages, title: String(localized: "Cypress ve Playwright tarayıcıları"),
            detail: String(localized: "Test araçlarının indirdiği tarayıcı sürümleri."),
            safety: .review, regeneration: .downloadsAgain, locations: [], action: .removeFolder)
        let rest = SystemDataToolchainRules.remainder(of: roots, excluding: Set(old.map(\.path)), flags: env.fileFlags)
        if let item = await measure(remainderProbe, paths: rest, control: control, links: links, completeness: completeness, flags: env.fileFlags) {
            items.append(item)
        }
        return items
    }
}

extension SystemDataScanner {
    // MARK: Metro and Expo

    static let metroIdleDays = 1

    /// Metro's temporary caches, one row for the ones nobody touched for a day. The day is checked again when
    /// the row is removed, so a bundler that wakes up in between keeps its cache. The "temporary files" row
    /// leaves these names out, so no byte is in both.
    static func metroItems(env: SystemDataEnvironment, control: StorageScanControl, links: HardLinkRegistry,
                           completeness: ScanCompleteness) async -> [SystemDataItem] {
        guard let temporary = existingCanonicalPath(env.temporaryDirectory) else { return [] }
        let cutoff = env.now().addingTimeInterval(-Double(metroIdleDays) * 86_400)
        let found = await StorageWork.run(control) { () -> (paths: [String], measurement: StorageMeasurement, lastUse: Date?) in
            var total = StorageMeasurement()
            var idle: [String] = []
            var newest: Date?
            for entry in SystemDataToolchainRules.entries(in: temporary, flags: env.fileFlags) where SystemDataToolchainRules.isMetroCacheName(entry.name) {
                var info = stat()
                guard lstat(entry.path, &info) == 0, case .at(let lastUse) = SystemDataDownloads.lastUse(entry.path, control: control),
                      lastUse < cutoff else { continue }
                total.add(measureEntry(entry.path, info: info, control: control, links: links))
                idle.append(entry.path)
                newest = max(newest ?? lastUse, lastUse)
            }
            return (idle, total, newest)
        }
        completeness.note(found.measurement)
        guard found.measurement.allocatedBytes > 0 else { return [] }
        return [SystemDataItem(
            id: "temp.metro", group: .temporary, title: String(localized: "Metro ve Expo önbelleği"),
            detail: String(localized: "React Native ve Expo’nun paketleyicisi Metro’nun geçici klasördeki önbelleği; en az bir gündür kullanılmıyor. Sonraki paketlemede yeniden oluşur, ilk paketleme yavaş olur."),
            safety: .safe, regeneration: .rebuildsLocally, paths: found.paths, sizeBytes: found.measurement.allocatedBytes,
            lastActivity: found.lastUse,
            action: .removeIfUntouched(days: metroIdleDays))]
    }
}

extension SystemDataScanner {
    // MARK: Next.js cache

    /// The Safe row for `.next/cache` and the paths of everything else in `.next`, when the cache has been
    /// untouched for two weeks and is big enough to list. Nil otherwise: the `.next` row then stays whole.
    static func nextCacheSplit(entry: ProjectBuildFolder, folder: String, env: SystemDataEnvironment, control: StorageScanControl,
                               links: HardLinkRegistry, completeness: ScanCompleteness) async -> (item: SystemDataItem, remainder: [String])? {
        let cache = folder + "/cache"
        guard SystemDataProjectFinder.isRealDirectory(cache) else { return nil }
        let cutoff = env.now().addingTimeInterval(-Double(SystemDataToolchainRules.nextCacheIdleDays) * 86_400)
        let found = await StorageWork.run(control) { () -> (lastUse: Date, measurement: StorageMeasurement)? in
            guard case .at(let lastUse) = SystemDataDownloads.lastUse(cache, control: control), lastUse < cutoff else { return nil }
            return (lastUse, DirectorySizer.measure(cache, control: control, links: links))
        }
        guard let found else { return nil }
        completeness.note(found.measurement)
        guard found.measurement.allocatedBytes >= minimumProjectFolderBytes else { return nil }
        let projectName = URL(fileURLWithPath: entry.project).lastPathComponent
        let item = SystemDataItem(
            id: SystemDataToolchainRules.nextCacheIDPrefix + folder, group: .projects, title: String(localized: "Next.js önbelleği — \(projectName)"),
            detail: String(localized: "Next.js’in derleme önbelleği; iki haftadır dokunulmadı. Sonraki derlemede yeniden oluşur, ilk derleme yavaş olur."),
            safety: .safe, regeneration: .rebuildsLocally, paths: [cache], sizeBytes: found.measurement.allocatedBytes,
            lastActivity: found.lastUse, action: .removeIfUntouched(days: SystemDataToolchainRules.nextCacheIdleDays), projectPath: entry.project)
        return (item, SystemDataToolchainRules.remainder(of: [folder], excluding: [cache], flags: env.fileFlags))
    }
}

extension SystemDataScanner {
    // MARK: What a confirmation says

    /// Playwright's references come from its registry, so its reasons name the registry.
    static func playwrightDoubtSentence(_ doubt: SystemDataToolchainReferences.Doubt) -> String {
        switch doubt {
        case .walkIncomplete: String(localized: "Proje klasörleri tam taranamadı.")
        case .unreadable: String(localized: "Playwright’ın kaydı ya da bir kurulumunun browsers.json dosyası okunamadı.")
        case .noProject: String(localized: "Playwright’ın kaydında hâlâ var olan hiçbir kurulum bulunamadı.")
        }
    }

    /// Why a rule that depends on project references could not be verified, as the first sentence of its note.
    static func doubtSentence(_ doubt: SystemDataToolchainReferences.Doubt, file: String) -> String {
        switch doubt {
        case .walkIncomplete: String(localized: "Proje klasörleri tam taranamadı.")
        case .unreadable: String(localized: "Bir projenin \(file) dosyası okunamadı.")
        case .noProject: String(localized: "Proje klasörlerinde \(file) dosyası olan hiçbir proje bulunamadı.")
        }
    }

    /// A Review row's note: why it could not be verified, then what it holds.
    static func unverified(_ reason: String, _ rest: String) -> String {
        String(localized: "Doğrulanamadı: \(reason) \(rest)")
    }

    /// A Review row that costs a download says, in one sentence, what it costs before it is confirmed.
    static func warnedIfReview(_ item: SystemDataItem) -> SystemDataItem {
        guard item.safety == .review, item.regeneration == .downloadsAgain, item.warning == nil else { return item }
        let warning = item.sizeKnown && item.sizeBytes > 0
            ? String(localized: "\(ByteCountFormatter.string(fromByteCount: item.sizeBytes, countStyle: .file)) yeniden indirilir.")
            : String(localized: "Silinenler gerekince yeniden indirilir.")
        return item.with(warning: warning)
    }
}

extension SystemDataItem {
    func with(warning: String) -> SystemDataItem {
        SystemDataItem(id: id, group: group, title: title, detail: detail, safety: safety, regeneration: regeneration, paths: paths,
                       sizeBytes: sizeBytes, lastActivity: lastActivity, action: action, warning: warning, busyBundleIDs: busyBundleIDs,
                       sizeKnown: sizeKnown, projectPath: projectPath)
    }
}
