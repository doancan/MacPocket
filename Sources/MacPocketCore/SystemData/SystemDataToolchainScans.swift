import Foundation

extension SystemDataScanner {
    static let androidStudioBundleID = "com.google.android.studio"

    /// Rows for the toolchain leftovers that depend on what the projects reference. The project walk runs once,
    /// and only when one of the tools it serves is installed.
    static func toolchainItems(env: SystemDataEnvironment, control: StorageScanControl, links: HardLinkRegistry,
                               completeness: ScanCompleteness) async -> [SystemDataItem] {
        let gradleRoots = SystemDataCatalog.resolve([".gradle/wrapper/dists", ".gradle/caches"], home: env.home)
        guard !gradleRoots.isEmpty else { return [] }
        let references = await StorageWork.run(control) {
            SystemDataToolchainRules.collectReferences(home: env.home, roots: SystemDataCatalog.projectRoots, control: control)
        }
        return await gradleItems(roots: gradleRoots, references: references, env: env, control: control, links: links, completeness: completeness)
    }

    // MARK: Gradle

    /// Distributions and version caches no project's wrapper names are Safe; everything else Gradle keeps stays
    /// one Review row, listed child by child so the two rows never cover the same bytes.
    static func gradleItems(roots: [String], references: SystemDataToolchainReferences, env: SystemDataEnvironment,
                            control: StorageScanControl, links: HardLinkRegistry, completeness: ScanCompleteness) async -> [SystemDataItem] {
        let dists = roots.filter { $0.hasSuffix("/wrapper/dists") }.flatMap { SystemDataToolchainRules.entries(in: $0, flags: env.fileFlags) }
        let caches = roots.filter { $0.hasSuffix("/caches") }.flatMap { SystemDataToolchainRules.entries(in: $0, flags: env.fileFlags) }
        let unreferenced = SystemDataToolchainRules.unreferencedGradleFolders(distributions: dists, caches: caches, references: references)
        var items: [SystemDataItem] = []
        let unreferencedProbe = SystemDataProbe(
            id: "pkg.gradle.unreferenced", group: .packages, title: String(localized: "Kullanılmayan Gradle sürümleri"),
            detail: String(localized: "Hiçbir projenin Gradle sarmalayıcısının istemediği Gradle sürümleri ve önbellekleri; bir proje o sürümü isterse yeniden indirilir ve ilk derleme uzar."),
            safety: .safe, regeneration: .downloadsAgain, locations: [], action: .removeFolder, busyBundleIDs: [androidStudioBundleID])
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
