import Foundation

/// Folder-name rules for apps whose data is one row per folder: Hugging Face repositories, old JetBrains
/// IDE versions and spare Xcode copies.
enum SystemDataAppFolders {
    // MARK: Hugging Face

    struct HuggingFaceRepository: Equatable {
        enum Kind { case model, dataset }
        let kind: Kind
        /// `org/name`, or just `name` for repositories without an owner.
        let displayName: String
    }

    /// The repository behind a hub cache folder: `models--org--name` is `org/name`. Anything else in the
    /// hub folder (`.locks`, version markers, spaces) is not a repository this row set explains.
    static func huggingFaceRepository(folderName: String) -> HuggingFaceRepository? {
        for (prefix, kind) in [("models--", HuggingFaceRepository.Kind.model), ("datasets--", .dataset)] where folderName.hasPrefix(prefix) {
            let name = folderName.dropFirst(prefix.count).replacingOccurrences(of: "--", with: "/")
            return name.isEmpty ? nil : HuggingFaceRepository(kind: kind, displayName: name)
        }
        return nil
    }

    // MARK: JetBrains

    /// IDE product folders carry the release in their name (`IntelliJIdea2024.1`, `PyCharmCE2023.3`).
    /// Returns the folders for which a newer release of the same product exists, sorted by name.
    static func staleJetBrainsFolders(_ names: [String]) -> [String] {
        var newest: [String: [Int]] = [:]
        var parsed: [(name: String, product: String, version: [Int])] = []
        for name in names {
            guard let (product, version) = jetBrainsRelease(name) else { continue }
            parsed.append((name, product, version))
            if let known = newest[product], !known.lexicographicallyPrecedes(version) { continue }
            newest[product] = version
        }
        return parsed.filter { entry in newest[entry.product].map { entry.version.lexicographicallyPrecedes($0) } ?? false }
            .map(\.name).sorted()
    }

    private static func jetBrainsRelease(_ name: String) -> (product: String, version: [Int])? {
        let pattern = #/^([A-Za-z]+)(\d{4})\.(\d+)(?:\.(\d+))?$/#
        guard let match = name.wholeMatch(of: pattern) else { return nil }
        let version = ([match.2, match.3] + (match.4.map { [$0] } ?? [])).compactMap { Int($0) }
        return (String(match.1), version)
    }

    // MARK: Xcode

    /// The `Xcode*.app` bundles that are not the one `xcode-select` points at. Empty unless there are at
    /// least two and the selected one is among them: with the command line tools or an Xcode elsewhere
    /// selected, no copy here can be called spare.
    static func inactiveXcodeApps(applicationNames: [String], selectedDeveloperDirectory: String?) -> [String] {
        let copies = applicationNames.filter(isXcodeCopy).sorted()
        // Only an Xcode in /Applications can be matched by name to the copies listed there.
        guard copies.count > 1, let selected = selectedDeveloperDirectory, selected.hasPrefix("/Applications/"),
              let active = selected.split(separator: "/").map(String.init).first(where: { $0.hasSuffix(".app") }),
              copies.contains(active) else { return [] }
        return copies.filter { $0 != active }
    }

    /// `Xcode.app`, `Xcode-26.2.app`, `Xcode_beta.app`, `Xcode 27.app` — not a version manager or helper whose
    /// name merely starts with "Xcode".
    static func isXcodeCopy(_ name: String) -> Bool {
        name.wholeMatch(of: #/Xcode(?:[-_ ][\w.\-]+)?\.app/#) != nil
    }
}

extension SystemDataScanner {
    /// Real (non-symlink) subfolders of `directory` with their canonical paths, sorted by name.
    static func childFolders(of directory: URL) -> [(name: String, path: String)] {
        ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).sorted().compactMap { name in
            let url = directory.appending(path: name, directoryHint: .isDirectory)
            guard SystemDataProjectFinder.isRealDirectory(url.path), let path = existingCanonicalPath(url) else { return nil }
            return (name, path)
        }
    }

    static func huggingFaceItems(env: SystemDataEnvironment, control: StorageScanControl, links: HardLinkRegistry,
                                 completeness: ScanCompleteness) async -> [SystemDataItem] {
        let hub = env.home.appending(path: ".cache/huggingface/hub", directoryHint: .isDirectory)
        let folders = childFolders(of: hub)
        guard folders.contains(where: { SystemDataAppFolders.huggingFaceRepository(folderName: $0.name) != nil }) else { return [] }
        let client = await huggingFaceClient(env: env)
        var items: [SystemDataItem] = []
        for folder in folders {
            guard let repository = SystemDataAppFolders.huggingFaceRepository(folderName: folder.name) else { continue }
            let row = huggingFaceRow(repository: repository, folder: folder.path, client: client, now: env.now())
            let probe = SystemDataProbe(
                id: "ai.huggingface.\(folder.name)", group: .aiModels, title: "Hugging Face: \(repository.displayName)",
                detail: row.detail, safety: .review, regeneration: .downloadsAgain, locations: [], action: row.action)
            if let item = await measure(probe, paths: [folder.path], control: control, links: links, completeness: completeness, flags: env.fileFlags) {
                items.append(item.with(warning: huggingFaceWarning(repository: repository, sizeBytes: item.sizeBytes)))
            }
        }
        return items
    }

    /// Config folders of JetBrains IDE versions that a newer release has replaced. Their caches sit under
    /// `Library/Caches/JetBrains` and their logs under `Library/Logs`, both already counted by other rows.
    static func jetBrainsItems(env: SystemDataEnvironment, control: StorageScanControl, links: HardLinkRegistry,
                               completeness: ScanCompleteness) async -> [SystemDataItem] {
        let support = env.home.appending(path: "Library/Application Support/JetBrains", directoryHint: .isDirectory)
        let folders = childFolders(of: support)
        let stale = Set(SystemDataAppFolders.staleJetBrainsFolders(folders.map(\.name)))
        var items: [SystemDataItem] = []
        for folder in folders where stale.contains(folder.name) {
            let name = folder.name
            let probe = SystemDataProbe(
                id: "jetbrains.oldVersion.\(name)", group: .toolchains, title: String(localized: "Eski JetBrains sürümü: \(name)"),
                detail: String(localized: "Aynı IDE’nin daha yeni bir sürümünün ayar klasörü var; bu sürümün ayarları, eklentileri ve dizinleri kalmış. Eski sürüme dönersen ayarları sıfırlanır."),
                safety: .review, regeneration: .doesNotReturn, locations: [], action: .removeFolder,
                busyBundleIDs: SystemDataCatalog.jetBrainsBundleIDs)
            if let item = await measure(probe, paths: [folder.path], control: control, links: links, completeness: completeness, flags: env.fileFlags) { items.append(item) }
        }
        return items
    }

    static func inactiveXcodeItems(env: SystemDataEnvironment, control: StorageScanControl, links: HardLinkRegistry,
                                   completeness: ScanCompleteness) async -> [SystemDataItem] {
        let applications = SystemDataCatalog.absoluteURL("/Applications", systemRoot: env.systemRoot)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: applications.path)) ?? []
        guard names.filter(SystemDataAppFolders.isXcodeCopy).count > 1 else { return [] }
        let selected = await env.run("/usr/bin/xcode-select", ["-p"])?.trimmingCharacters(in: .whitespacesAndNewlines)
        // `/Applications/Xcode.app` is often a link to a versioned copy; the copy it resolves to is the one in use.
        let selectedApp = selected.flatMap { developer -> String? in
            guard let end = developer.range(of: ".app/") ?? developer.range(of: ".app", options: .backwards) else { return nil }
            return existingCanonicalPath(URL(fileURLWithPath: String(developer[..<end.lowerBound]) + ".app"))
        }
        var items: [SystemDataItem] = []
        for name in SystemDataAppFolders.inactiveXcodeApps(applicationNames: names, selectedDeveloperDirectory: selected) {
            let url = applications.appending(path: name, directoryHint: .isDirectory)
            guard SystemDataProjectFinder.isRealDirectory(url.path), let path = existingCanonicalPath(url), path != selectedApp else { continue }
            let probe = SystemDataProbe(
                id: "xcode.inactive.\(name)", group: .xcode, title: String(localized: "Seçili olmayan Xcode: \(name)"),
                detail: String(localized: "Şu an seçili olmayan ikinci bir Xcode kopyası (xcode-select başka bir kopyayı gösteriyor). Başka bir sürüme ihtiyacın yoksa yer açar; MacPocket uygulama silmez."),
                safety: .manual, regeneration: .downloadsAgain, locations: [],
                action: .manual(hint: String(localized: "Uygulamayı Finder’da Çöp Sepeti’ne taşı; gerekirse developer.apple.com’dan yeniden indirilir.")))
            if let item = await measure(probe, paths: [path], control: control, links: links, completeness: completeness, flags: env.fileFlags) { items.append(item) }
        }
        return items
    }

    /// The render caches of each Final Cut Pro library in Movies. Media, projects and proxies are never
    /// part of it.
    static func finalCutItems(env: SystemDataEnvironment, control: StorageScanControl, links: HardLinkRegistry,
                              completeness: ScanCompleteness) async -> [SystemDataItem] {
        let movies = env.home.appending(path: "Movies", directoryHint: .isDirectory)
        var items: [SystemDataItem] = []
        for library in childFolders(of: movies) where library.name.hasSuffix(".fcpbundle") {
            let renders = childFolders(of: URL(fileURLWithPath: library.path)).compactMap { event in
                childFolders(of: URL(fileURLWithPath: event.path)).first { $0.name == "Render Files" }?.path
            }
            let name = String(library.name.dropLast(".fcpbundle".count))
            let probe = SystemDataProbe(
                id: "finalcut.render.\(library.name)", group: .appData, title: String(localized: "Final Cut Pro render dosyaları: \(name)"),
                detail: String(localized: "Kitaplığın önceden işlenmiş efekt ve geçiş görüntüleri; medya ve projeler korunur. Sonraki oynatmada yeniden işlenir, uzun projelerde bu zaman alır."),
                safety: .review, regeneration: .rebuildsLocally, locations: [], action: .removeContents,
                busyBundleIDs: ["com.apple.FinalCut"])
            if let item = await measure(probe, paths: renders, control: control, links: links, completeness: completeness, flags: env.fileFlags) { items.append(item) }
        }
        return items
    }
}
