import Foundation

extension SystemDataScanner {
    // MARK: Go

    static let goModuleCacheLocation = "go/pkg/mod"
    static let goBuildCacheLocation = "Library/Caches/go-build"
    static let goCacheLocations = [goModuleCacheLocation, goBuildCacheLocation]

    /// Go writes its module cache read-only, so the cache is cleaned by Go itself when it is installed. The
    /// command is pinned to the folders that were measured: a GUI app inherits no shell environment, so Go
    /// left to its own settings could clean another folder than the one the row shows. Without Go the folders
    /// are removed directly.
    static func goItems(env: SystemDataEnvironment, control: StorageScanControl, links: HardLinkRegistry,
                        completeness: ScanCompleteness) async -> [SystemDataItem] {
        let moduleCache = SystemDataCatalog.resolve([goModuleCacheLocation], home: env.home).first
        let buildCache = SystemDataCatalog.resolve([goBuildCacheLocation], home: env.home).first
        let folders = [moduleCache, buildCache].compactMap { $0 }
        guard !folders.isEmpty else { return [] }
        let title = String(localized: "Go modülleri ve derleme önbelleği")
        let probe: SystemDataProbe
        if let go = SystemDataCatalog.executable(named: "go", in: env.toolSearchPaths) {
            probe = SystemDataProbe(
                id: "pkg.go", group: .packages, title: title,
                detail: String(localized: "Go’nun indirdiği modüller ve derleme önbelleği; Go’nun kendi “go clean” komutuyla silinir."),
                safety: .review, regeneration: .downloadsAgain, locations: [],
                action: .run(goCleanCommand(go: go, moduleCache: moduleCache, buildCache: buildCache)), warning: goWarning)
        } else {
            probe = SystemDataProbe(
                id: "pkg.go", group: .packages, title: title,
                detail: String(localized: "Go’nun indirdiği modüller ve derleme önbelleği."),
                safety: .review, regeneration: .downloadsAgain, locations: [], action: .removeContents, warning: goWarning)
        }
        return await measure(probe, paths: folders, control: control, links: links, completeness: completeness, flags: env.fileFlags)
            .map { [$0] } ?? []
    }

    static var goWarning: String {
        String(localized: "İlk derlemelerde modüller yeniden indirilir; özel modüller indirilemezse ve çevrimdışı çalışırken derleme başarısız olabilir.")
    }

    /// `go clean` for exactly the given folders. `GOENV=off` keeps settings saved with `go env -w` out (an
    /// empty variable would fall back to them, and a saved `GOFLAGS=-n` would turn the clean into a dry run);
    /// `GOTOOLCHAIN=local` keeps Go from downloading another toolchain into the cache it is cleaning.
    static func goCleanCommand(go: String, moduleCache: String?, buildCache: String?) -> SystemDataCommand {
        var settings: [String] = []
        var flags: [String] = []
        if let moduleCache {
            settings.append("GOMODCACHE=" + moduleCache)
            flags.append("-modcache")
        }
        if let buildCache {
            settings.append("GOCACHE=" + buildCache)
            flags.append("-cache")
        }
        return SystemDataCommand("/usr/bin/env", settings + ["GOENV=off", "GOTOOLCHAIN=local", "GOFLAGS=", go, "clean"] + flags)
    }
}
