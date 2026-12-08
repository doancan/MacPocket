import Foundation

/// What the projects on this Mac still reference, collected in one bounded walk of the usual project folders.
/// A toolchain version that no project names can be removed; whatever the walk could not see is treated as
/// possibly referenced.
struct SystemDataToolchainReferences: Equatable, Sendable {
    /// The kinds of reference a rule depends on, so one unreadable file only holds back its own rule.
    enum Source: Hashable, Sendable { case gradle }

    /// False when the directory limit, the depth limit, a cancel or an unreadable folder cut the walk short.
    var walkComplete = true
    /// Sources with a reference file that exists but could not be read or understood.
    var unreadable: Set<Source> = []
    var gradleVersions: Set<String> = []

    /// Versions found in `source` can be trusted to be every version in use.
    func isReliable(_ source: Source) -> Bool { walkComplete && !unreadable.contains(source) }
}

/// The rules that decide which toolchain leftovers are Safe. Each rule keeps what a project still names and
/// fails closed: when the project walk was cut short or a reference file is unreadable, nothing becomes Safe.
enum SystemDataToolchainRules {
    // MARK: Reference walk

    static let maximumReferenceFileBytes = 1_000_000

    /// Walks the project folders under `home` once and reads every reference file next to a project marker.
    /// Dot-folders, dependency folders and build output are not entered; `readFile` returns nil for a file
    /// that is missing, too large or unreadable.
    static func collectReferences(home: URL, roots: [String], control: StorageScanControl,
                                  readFile: (String) -> Data? = readSmallFile) -> SystemDataToolchainReferences {
        let fm = FileManager.default
        var references = SystemDataToolchainReferences()
        var visited = 0
        let buildNames = Set(SystemDataProjectFinder.kinds.map(\.folderName))

        func walk(_ directory: String, depth: Int) {
            guard !control.isCancelled, visited < SystemDataProjectFinder.maximumDirectories else { references.walkComplete = false; return }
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
                if let text = readFile(file).flatMap({ String(data: $0, encoding: .utf8) }) {
                    if let version = gradleWrapperVersion(text) { references.gradleVersions.insert(version) } else { references.unreadable.insert(.gradle) }
                } else if fm.fileExists(atPath: file) { references.unreadable.insert(.gradle) }
            }
        }

        for root in roots {
            let path = home.appending(path: root, directoryHint: .isDirectory).path
            if SystemDataProjectFinder.isRealDirectory(path) { walk(path, depth: 0) }
        }
        return references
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
    /// trusted.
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
    // MARK: Rows that used to be one

    /// Rows whose folders these rules split out keep the id of the row they came from, with a suffix.
    /// Hiding the old row keeps hiding the rows it became.
    static let legacyPrefixes = ["pkg.gradle"]

    static func isHidden(_ id: String, in hidden: Set<String>) -> Bool {
        legacyPrefixes.contains { id.hasPrefix($0 + ".") && hidden.contains($0) }
    }
}
