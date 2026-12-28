import Foundation

/// The parts of a Cargo `target` folder that can be removed on their own. A `target` holds one folder per build
/// profile (`debug`, `release`, a custom one), either directly inside or one level down (`<triple>/release`, or a
/// second target folder a script keeps inside), and whatever else a project's scripts put there.
struct CargoTargetLayout: Equatable {
    struct Profile: Equatable {
        let path: String
        /// The incremental compilation cache: only the project's own crates, never a dependency.
        let incremental: String?
    }

    let profiles: [Profile]
    /// Every entry that belongs to no profile.
    let rest: [String]

    static let folderName = "target"
    /// Cargo writes these only when it creates the folder. They are tiny, and without the tag backup tools no
    /// longer know to skip the folder, so they stay.
    static let keptNames: Set<String> = ["CACHEDIR.TAG", ".rustc_info.json"]
    /// What cargo and its common subcommands put next to the profiles and make again.
    static let regeneratedNames: Set<String> = ["doc", "package", "tmp", "criterion", "nextest", "miri", ".future-incompat-report.json",
                                                ".rustdoc_fingerprint.json"]

    /// Nil when no profile is found, so a `target` this rule does not understand stays one row.
    static func read(_ target: String, flags: SystemDataProtection.FlagReader = SystemDataProtection.lstatFlags) -> CargoTargetLayout? {
        var profiles: [Profile] = []
        var rest: [String] = []
        for entry in SystemDataToolchainRules.entries(in: target, flags: flags) where !keptNames.contains(entry.name) {
            if let profile = profile(at: entry.path) { profiles.append(profile); continue }
            let inner = SystemDataProjectFinder.isRealDirectory(entry.path)
                ? SystemDataToolchainRules.entries(in: entry.path, flags: flags).filter { !keptNames.contains($0.name) } : []
            let nested = inner.compactMap { profile(at: $0.path) }
            guard !nested.isEmpty else { rest.append(entry.path); continue }
            profiles += nested
            let nestedPaths = Set(nested.map(\.path))
            rest += inner.map(\.path).filter { !nestedPaths.contains($0) }
        }
        return profiles.isEmpty ? nil : CargoTargetLayout(profiles: profiles, rest: rest)
    }

    /// A folder is a profile when it holds cargo's own bookkeeping; a folder merely named `debug` is not.
    private static func profile(at path: String) -> Profile? {
        guard SystemDataProjectFinder.isRealDirectory(path),
              SystemDataProjectFinder.isRealDirectory(path + "/.fingerprint")
                || [".cargo-lock", ".cargo-build-lock"].contains(where: { FileManager.default.fileExists(atPath: path + "/" + $0) }) else { return nil }
        let incremental = path + "/incremental"
        return Profile(path: path, incremental: SystemDataProjectFinder.isRealDirectory(incremental) ? incremental : nil)
    }

    /// True when every entry outside the profiles is one cargo makes again.
    var restIsRegenerated: Bool { rest.allSatisfy { Self.regeneratedNames.contains(($0 as NSString).lastPathComponent) } }
}

/// A `target` folder's parts with their sizes. The compiler hard-links object files between `incremental` and
/// `deps`; the caches are measured last with the same link registry, so their size is only what removing them
/// alone frees.
struct CargoTargetMeasurement {
    let layout: CargoTargetLayout
    let rest: [StorageMeasurement]
    /// Each profile without its incremental cache, in the layout's order.
    let profiles: [StorageMeasurement]
    /// Each profile's incremental cache; empty for a profile without one.
    let incremental: [StorageMeasurement]

    var all: [StorageMeasurement] { rest + profiles + incremental }

    static func measure(_ layout: CargoTargetLayout, control: StorageScanControl, links: HardLinkRegistry) -> CargoTargetMeasurement {
        let rest = layout.rest.map { DirectorySizer.measure($0, control: control, links: links) }
        let profiles = layout.profiles.map {
            DirectorySizer.measure($0.path, control: control, links: links, excluding: $0.incremental.map { [$0] } ?? [])
        }
        let incremental = layout.profiles.map { profile in
            profile.incremental.map { DirectorySizer.measure($0, control: control, links: links) } ?? StorageMeasurement()
        }
        return CargoTargetMeasurement(layout: layout, rest: rest, profiles: profiles, incremental: incremental)
    }
}

/// Row ids of a split `target` folder.
enum SystemDataCargoRows {
    static let incrementalPrefix = "project.cargoIncremental."
    static let profilePrefix = "project.cargoProfile."
    static let restPrefix = "project.cargoRest."
    private static let prefixes = [incrementalPrefix, profilePrefix, restPrefix]

    /// Hiding the `target` row hides the rows it became.
    static func isHidden(_ id: String, in hidden: Set<String>) -> Bool {
        guard let prefix = prefixes.first(where: id.hasPrefix) else { return false }
        let path = id.dropFirst(prefix.count)
        return hidden.contains { parent in
            guard parent.hasPrefix(SystemDataQuietProjects.rowIDPrefix + "/") else { return false }
            let folder = parent.dropFirst(SystemDataQuietProjects.rowIDPrefix.count)
            return path == folder || path.hasPrefix(folder + "/")
        }
    }

    /// Any row that removes something from a `target` folder, whole or split.
    static func isCargoRow(_ id: String) -> Bool {
        prefixes.contains(where: id.hasPrefix)
            || (id.hasPrefix(SystemDataQuietProjects.rowIDPrefix) && id.hasSuffix("/" + CargoTargetLayout.folderName))
    }
}

extension SystemDataScanner {
    /// The rows of a `target` folder whose project is in use: the incremental cache, each profile and what else is
    /// in there. Nil when that would be a single row, so the folder is then listed whole.
    static func cargoRows(entry: ProjectBuildFolder, folder: String, measured: CargoTargetMeasurement, detailSuffix: String,
                          env: SystemDataEnvironment) -> [SystemDataItem]? {
        let layout = measured.layout
        let projectName = URL(fileURLWithPath: entry.project).lastPathComponent
        func total(_ parts: [StorageMeasurement]) -> Int64 { parts.reduce(0) { $0 + $1.allocatedBytes } }
        func row(_ id: String, title: String, detail: String, regeneration: SystemDataRegeneration, paths: [String], bytes: Int64,
                 warning: String) -> SystemDataItem {
            SystemDataItem(id: id, group: .projects, title: title, detail: detail + detailSuffix, safety: .review, regeneration: regeneration,
                           paths: paths, sizeBytes: bytes, lastActivity: entry.lastActivity, action: .removeFolder, warning: warning,
                           projectPath: entry.project)
        }
        var rows: [SystemDataItem] = []
        let incrementalBytes = total(measured.incremental)
        let splitsIncremental = incrementalBytes >= minimumProjectFolderBytes
        if splitsIncremental {
            rows.append(row(SystemDataCargoRows.incrementalPrefix + folder, title: String(localized: "Rust artımlı önbelleği — \(projectName)"),
                            detail: String(localized: "Derleyicinin projenin kendi kodu için tuttuğu ara sonuçlar; eski sürümleri birikir. Bağımlılıkların derlenmiş halleri kalır."),
                            regeneration: .rebuildsLocally, paths: layout.profiles.compactMap(\.incremental), bytes: incrementalBytes,
                            warning: String(localized: "Projenin kendi kodu bir sonraki derlemede baştan derlenir; bağımlılıklar derlenmez.")))
        }
        for (index, profile) in layout.profiles.enumerated() {
            let carved = splitsIncremental ? profile.incremental : nil
            let bytes = measured.profiles[index].allocatedBytes + (carved == nil ? measured.incremental[index].allocatedBytes : 0)
            guard bytes >= minimumProjectFolderBytes else { continue }
            let name = CargoTargetLayout.folderName + profile.path.dropFirst(folder.count)
            rows.append(row(SystemDataCargoRows.profilePrefix + profile.path, title: "\(name) — \(projectName)",
                            detail: String(localized: "Bu Rust profilinin derlenmiş bağımlılıkları ve programları; proje yeniden derlenince oluşur."),
                            regeneration: .rebuildsLocally,
                            paths: carved.map { SystemDataToolchainRules.remainder(of: [profile.path], excluding: [$0], flags: env.fileFlags) } ?? [profile.path],
                            bytes: bytes,
                            warning: String(localized: "Proje bir sonraki derlemede baştan derlenir; ilk derleme uzun sürer.")))
        }
        let restBytes = total(measured.rest)
        if restBytes >= minimumProjectFolderBytes {
            let regenerated = layout.restIsRegenerated
            rows.append(row(SystemDataCargoRows.restPrefix + folder, title: String(localized: "target’taki diğer dosyalar — \(projectName)"),
                            detail: regenerated
                                ? String(localized: "Cargo’nun belge, paket ve test çıktıları; komutları yeniden çalıştırınca oluşur.")
                                : String(localized: "Cargo’nun derleme çıktısı olmayan dosyalar; projenin betikleri ya da başka araçlar koymuş olabilir."),
                            regeneration: regenerated ? .rebuildsLocally : .doesNotReturn, paths: layout.rest, bytes: restBytes,
                            warning: regenerated
                                ? String(localized: "Belgeler ve paketler gerekince yeniden üretilir.")
                                : String(localized: "Yeniden derlemek bu dosyaları geri getirmeyebilir; silmeden önce içine bak.")))
        }
        return rows.count > 1 ? rows : nil
    }
}
