import Foundation
import Testing
@testable import MacPocketCore

/// The rows that came over from the old quick-clean engine: per-app caches, old downloads and installers, the
/// editor and chat app caches, and the protections that came with them.
@Suite struct SystemDataCleanupRowsTests {
    private static let day: TimeInterval = 86_400

    private func makeHome() throws -> URL {
        let base = try #require(existingCanonicalPath(FileManager.default.temporaryDirectory))
        let url = URL(fileURLWithPath: base).appending(path: "system-data-rows-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url.appending(path: "tmp"), withIntermediateDirectories: true)
        return url
    }

    @discardableResult
    private func write(_ relative: String, in home: URL, megabytes: Int = 2) throws -> URL {
        let file = home.appending(path: relative)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: megabytes * 1_000_000).write(to: file)
        return file
    }

    private func scan(_ home: URL, now: Date = Date(), running: [RunningApplicationInfo] = [], hidden: Set<String> = [],
                      appName: @escaping @Sendable (String) -> String? = { _ in nil }) async -> [SystemDataItem] {
        let environment = SystemDataEnvironment(home: home, systemRoot: home.appending(path: "system"), temporaryDirectory: home.appending(path: "tmp"),
                                                run: { _, _ in nil }, now: { now }, installedAppName: appName, capacity: { nil },
                                                runningApplications: { running })
        var items: [SystemDataItem] = []
        for await event in SystemDataScanner(environment: environment, maximumDuration: 60).scan(hidden: hidden) {
            if case .finished(let report) = event { items = report.items }
        }
        return items
    }

    // MARK: Per-app caches

    /// Older versions listed these folders as `other.<path>` rows; one hidden there stays hidden as its own row.
    @Test func aCacheFolderHiddenAsAnOtherRowStaysHidden() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try write("Library/Caches/com.example.Editor/Cache.db", in: home)
        try write("Library/Caches/com.example.Viewer/data", in: home)
        let editor = home.appending(path: "Library/Caches/com.example.Editor").path
        let ids = await scan(home, hidden: ["other." + editor]).filter { $0.group == .appCaches }.map(\.id)
        #expect(ids == ["appCache.com.example.Viewer"])

        let row = SystemDataItem(id: "appCache.com.example.Editor", group: .appCaches, title: "Editor", detail: "", safety: .safe,
                                 regeneration: .rebuildsLocally, paths: [editor], sizeBytes: 1, action: .removeContents)
        let saved = SystemDataReport(scannedAt: Date(), items: [row], totalBytes: 1, freeBytes: 1, purgeableBytes: 0, complete: true)
        #expect(saved.restored(hidden: ["other." + editor], keptPaths: []) { _ in true }.items.isEmpty)
    }

    @Test func everyAppCacheIsItsOwnRowAndCatalogFoldersStayWithTheirRows() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try write("Library/Caches/com.example.Editor/Cache.db", in: home, megabytes: 3)
        try write("Library/Caches/com.example.Viewer/data", in: home)
        try write("Library/Caches/com.apple.Safari/WebKit", in: home)       // the browsers row
        try write("Library/Caches/com.apple.akd/x", in: home)
        try write("Library/Caches/GeoServices/tiles", in: home)
        try write("Library/Caches/Homebrew/downloads/wget.tar.gz", in: home)
        try write("Library/Caches/Google/Chrome/Default/x", in: home)      // holds the browsers row's folder
        try write("Library/Caches/JetBrains/IntelliJIdea2026.1/x", in: home)
        try write("Library/Caches/tiny/x", in: home, megabytes: 0)
        try Data(count: 6_000).write(to: home.appending(path: "Library/Caches/.DS_Store"))
        let items = await scan(home, appName: { $0 == "com.example.Editor" ? "Editor" : nil })
        let caches = items.filter { $0.group == .appCaches }
        #expect(Set(caches.map(\.id)) == ["appCache.com.example.Editor", "appCache.com.example.Viewer", "appCache.com.apple.akd", "appCache.GeoServices"])
        #expect(items.contains { $0.id == "pkg.homebrew" } && items.contains { $0.id == "tool.jetbrainsCaches" } && items.contains { $0.id == "app.browsers" })

        let editor = try #require(caches.first { $0.id == "appCache.com.example.Editor" })
        #expect(editor.title == "Editor önbelleği")
        #expect(editor.safety == .safe && editor.action == .removeContents && editor.sizeBytes >= 3_000_000)
        for system in ["appCache.com.apple.akd", "appCache.GeoServices"] {
            #expect(caches.first { $0.id == system }?.safety == .review, "macOS's own caches are never Safe")
        }
    }

    @Test func noCatalogLocationInTheCachesFolderIsEverAlsoAnAppCacheRow() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let cacheLocations = SystemDataCatalog.probes().flatMap(\.locations).filter { $0.hasPrefix("Library/Caches/") }
        #expect(!cacheLocations.isEmpty)
        for location in cacheLocations { try write(location.replacingOccurrences(of: "*", with: "X") + "/data.bin", in: home) }
        let items = await scan(home)
        let catalogPaths = items.filter { $0.group != .appCaches }.flatMap(\.paths)
        for row in items.filter({ $0.group == .appCaches }) {
            for path in row.paths {
                #expect(!catalogPaths.contains { $0 == path || $0.hasPrefix(path + "/") || path.hasPrefix($0 + "/") }, "\(row.id) overlaps a catalog row")
            }
        }
    }

    @Test func anOpenAppMakesItsCacheBusySoNothingRemovesItWhileItRuns() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try write("Library/Caches/com.example.Editor/Cache.db", in: home)
        try write("Library/Caches/com.example.App.helper/x", in: home)
        try write("Library/Caches/Spotlightish/x", in: home)
        try write("Library/Caches/com.example.Viewer/x", in: home)
        let running = [RunningApplicationInfo(bundleID: "com.example.editor", name: "Editor"),
                       RunningApplicationInfo(bundleID: "org.example.spot", name: "Spotlightish")]
        let items = await scan(home, running: running)
        let editor = try #require(items.first { $0.id == "appCache.com.example.Editor" })
        #expect(editor.busyBundleIDs.contains("com.example.editor"), "matched case-insensitively, then refused by its real identifier")
        #expect(try #require(items.first { $0.id == "appCache.Spotlightish" }).busyBundleIDs == ["org.example.spot"], "matched by app name")
        #expect(try #require(items.first { $0.id == "appCache.com.example.App.helper" }).busyBundleIDs.contains("com.example.App"),
                "a helper's cache waits for its app even when the app opens after the scan")

        let runningIDs: Set<String> = ["com.example.editor", "org.example.spot"]
        #expect(SystemDataAutoClean.eligible(items.filter { $0.group == .appCaches }, runningBundleIDs: [], home: home,
                                             temporaryDirectory: home.appending(path: "tmp")).isEmpty, "an app's own cache waits for a person")
        let outcome = await SystemDataRemover(runningAppName: { runningIDs.contains($0) ? "Editor" : nil })
            .remove([editor], mode: .deletePermanently, administratorPrompt: nil)
        #expect(outcome.first?.succeeded == false)
        #expect(FileManager.default.fileExists(atPath: home.appending(path: "Library/Caches/com.example.Editor/Cache.db").path))
    }

    @Test func runningOwnerAndOwnerIdentifiers() {
        let apps = [RunningApplicationInfo(bundleID: "org.mozilla.firefox", name: "Firefox"), RunningApplicationInfo(bundleID: nil, name: "Spotify")]
        #expect(SystemDataAppCaches.runningOwner(of: "org.mozilla.firefox", running: apps) != nil)
        #expect(SystemDataAppCaches.runningOwner(of: "org.mozilla.firefox.helper", running: apps) != nil)
        #expect(SystemDataAppCaches.runningOwner(of: "Firefox", running: apps) != nil)
        #expect(SystemDataAppCaches.runningOwner(of: "spotify", running: apps) != nil)
        #expect(SystemDataAppCaches.runningOwner(of: "org.mozilla.firefoxdev", running: apps) == nil, "prefix matches stop at a dot")
        #expect(SystemDataAppCaches.runningOwner(of: "", running: [RunningApplicationInfo(bundleID: "", name: "")]) == nil)
        #expect(SystemDataAppCaches.ownerBundleIDs(folderName: "com.example.app.helper") == ["com.example.app.helper", "com.example.app", "com.example"])
        #expect(SystemDataAppCaches.ownerBundleIDs(folderName: "Homebrew").isEmpty)
        #expect(SystemDataAppCaches.isSystemCache("com.apple.Music") && SystemDataAppCaches.isSystemCache("CloudKit"))
        #expect(!SystemDataAppCaches.isSystemCache("com.example.app"))
    }

    // MARK: Browser profiles in the caches folder

    @Test func aCacheFolderHoldingABrowserProfileIsReviewWithItsLossSpelledOut() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try write("Library/Caches/ms-playwright-mcp/mcp-chrome-6f91cc0/Default/Network/Cookies", in: home)
        try write("Library/Caches/ms-playwright-mcp/mcp-chrome-6f91cc0/Default/Login Data", in: home)
        try write("Library/Caches/com.example.Fox/Profiles/abc.default/cookies.sqlite", in: home)
        try write("Library/Caches/com.example.Site/Default/Local Storage/leveldb/000003.log", in: home)
        // A Chromium-style cache and a deep ordinary cache have nothing of a profile and stay Safe.
        for part in ["Cache/Cache_Data/data_0", "Code Cache/js/index", "GPUCache/data_1", "DawnCache/data_0", "Cache.db"] {
            try write("Library/Caches/com.example.Chromish/Default/" + part, in: home, megabytes: 1)
        }
        try write("Library/Caches/com.example.Deep/a/b/c/d/e/f/g/blob", in: home)
        let caches = await scan(home).filter { $0.group == .appCaches }

        for id in ["appCache.ms-playwright-mcp", "appCache.com.example.Fox", "appCache.com.example.Site"] {
            let row = try #require(caches.first { $0.id == id })
            #expect(row.safety == .review && row.regeneration == .doesNotReturn, "\(id) holds a profile")
            #expect(row.warning == String(localized: "Tarayıcı profili: oturumlar ve kayıtlı girişler silinir."))
        }
        for id in ["appCache.com.example.Chromish", "appCache.com.example.Deep"] {
            let row = try #require(caches.first { $0.id == id })
            #expect(row.safety == .safe && row.warning == nil, "\(id) is a plain cache")
        }
    }

    @Test func aCacheFolderThatCannotBeLookedIntoIsNeverSafe() async throws {
        let home = try makeHome()
        let locked = home.appending(path: "Library/Caches/com.example.Locked/private")
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path)
            try? FileManager.default.removeItem(at: home)
        }
        try write("Library/Caches/com.example.Locked/data", in: home)
        try write("Library/Caches/com.example.Locked/private/inner", in: home)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        let row = try #require(await scan(home).first { $0.id == "appCache.com.example.Locked" })
        #expect(row.safety == .review)
        #expect(row.warning == String(localized: "Denetlenemedi: içinde bir tarayıcı profili varsa oturumlar ve kayıtlı girişler silinir."))
    }

    @Test func theProfileLookStaysWithinItsDepthAndEntryLimits() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let folder = home.appending(path: "Library/Caches/com.example.Tool")
        try write("Library/Caches/com.example.Tool/p/Default/Network/Cookies", in: home, megabytes: 0)
        #expect(SystemDataBrowserProfiles.evidence(in: folder.path) == .found)
        #expect(SystemDataBrowserProfiles.evidence(in: folder.path, maximumDepth: 3) == .none, "deeper than the limit is not looked at")
        #expect(SystemDataBrowserProfiles.evidence(in: folder.path, maximumEntries: 2) == .unknown, "over the entry limit is not a clean result")
        #expect(SystemDataBrowserProfiles.evidence(in: folder.path + "/missing") == .unknown)
        #expect(SystemDataBrowserProfiles.evidence(in: home.appending(path: "Library/Caches").path) == .found)
        try write("Library/Caches/com.example.Plain/Cookies-journal-not/x", in: home, megabytes: 0)
        #expect(SystemDataBrowserProfiles.evidence(in: home.appending(path: "Library/Caches/com.example.Plain").path) == .none,
                "names match exactly")
    }

    @Test func aProfileThatAppearsAfterTheScanStopsTheRemoval() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try write("Library/Caches/com.example.Agent/blob", in: home)
        let row = try #require(await scan(home).first { $0.id == "appCache.com.example.Agent" })
        #expect(row.safety == .safe)

        let cookies = try write("Library/Caches/com.example.Agent/profile/Default/Network/Cookies", in: home, megabytes: 0)
        let outcome = await SystemDataRemover().remove([row], mode: .deletePermanently, administratorPrompt: nil)
        #expect(outcome.first?.status == .skipped)
        #expect(outcome.first?.error == SystemDataRemovalError.changedSinceScan.localizedDescription)
        #expect(FileManager.default.fileExists(atPath: cookies.path))
        #expect(FileManager.default.fileExists(atPath: home.appending(path: "Library/Caches/com.example.Agent/blob").path))
    }

    // MARK: Links

    @Test func linksAreNeverFollowedForAppCachesCatalogRowsOrDownloads() async throws {
        let home = try makeHome()
        let outside = try makeHome()
        defer { try? FileManager.default.removeItem(at: home); try? FileManager.default.removeItem(at: outside) }
        try write("precious/data.bin", in: outside, megabytes: 150)   // past the large-folder threshold
        try write("Library/Caches/com.example.Real/x", in: home)
        try FileManager.default.createSymbolicLink(at: home.appending(path: "Library/Caches/linked"), withDestinationURL: outside.appending(path: "precious"))
        try FileManager.default.createSymbolicLink(at: home.appending(path: "Library/Caches/Yarn"), withDestinationURL: outside.appending(path: "precious"))
        try FileManager.default.createSymbolicLink(at: home.appending(path: "Downloads"), withDestinationURL: outside.appending(path: "precious"))
        let found = await scan(home, now: Date().addingTimeInterval(200 * Self.day))
        #expect(found.flatMap(\.paths).allSatisfy { $0.hasPrefix(home.path + "/") }, "nothing outside the home folder is offered")
        let ids = found.map(\.id)
        #expect(ids.contains("appCache.com.example.Real"))
        #expect(!ids.contains("appCache.linked") && !ids.contains("pkg.yarn") && !ids.contains { $0.hasPrefix("downloads.") })

        // The whole caches folder behind a link: nothing in it is offered.
        let linkedHome = try makeHome()
        defer { try? FileManager.default.removeItem(at: linkedHome) }
        try write("Caches/com.example.Real/x", in: outside)
        try FileManager.default.createDirectory(at: linkedHome.appending(path: "Library"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: linkedHome.appending(path: "Library/Caches"), withDestinationURL: outside.appending(path: "Caches"))
        #expect(await scan(linkedHome).filter { $0.group == .appCaches }.isEmpty)
    }

    // MARK: Downloads

    @Test func downloadsListOldEntriesAndInstallersAsReviewRows() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let now = Date().addingTimeInterval(200 * Self.day)   // everything written now is 200 days old then
        try write("Downloads/old.zip", in: home)
        try write("Downloads/Setup.DMG", in: home)
        let recent = try write("Downloads/recent.pdf", in: home)
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-Self.day)], ofItemAtPath: recent.path)
        let nested = try write("Downloads/project/inner/new.txt", in: home)
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-3_600)], ofItemAtPath: nested.path)
        try write("Downloads/small.txt", in: home, megabytes: 0)
        let downloads = await scan(home, now: now).filter { $0.group == .downloads }
        #expect(downloads.map(\.id) == ["downloads.installer.Setup.DMG", "downloads.old.old.zip"])
        #expect(downloads.allSatisfy { $0.safety == .review })
        #expect(downloads.first { $0.id == "downloads.old.old.zip" }?.action == .removeIfUntouched(days: SystemDataDownloads.ageDays))
        #expect(downloads.first { $0.id == "downloads.installer.Setup.DMG" }?.action == .removeFolder)

        // A fresh installer is still an installer; a fresh file is not old.
        let today = await scan(home).filter { $0.group == .downloads }.map(\.id)
        #expect(today == ["downloads.installer.Setup.DMG"])
    }

    @Test func anOldDownloadUsedAfterTheScanIsNotRemoved() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let now = Date().addingTimeInterval(200 * Self.day)
        let file = try write("Downloads/report.zip", in: home)
        let item = try #require(await scan(home, now: now).first { $0.id == "downloads.old.report.zip" })
        let remover = SystemDataRemover(now: { now })

        // Replaced by a new download of the same name since the (saved) scan.
        try FileManager.default.removeItem(at: file)
        try write("Downloads/report.zip", in: home)
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-Self.day)], ofItemAtPath: file.path)
        let refused = await remover.remove([item], mode: .deletePermanently, administratorPrompt: nil)
        #expect(refused.first?.error == SystemDataRemovalError.usedSinceScan.localizedDescription)
        #expect(FileManager.default.fileExists(atPath: file.path))

        // Old by its dates again, but changed after that scan: only a newer scan may offer it.
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-100 * Self.day)], ofItemAtPath: file.path)
        #expect(await remover.remove([item], mode: .deletePermanently, administratorPrompt: nil).first?.error
                == SystemDataRemovalError.usedSinceScan.localizedDescription)
        let rescanned = try #require(await scan(home, now: now).first { $0.id == "downloads.old.report.zip" })
        let removed = await remover.remove([rescanned], mode: .deletePermanently, administratorPrompt: nil)
        #expect(removed.first?.succeeded == true)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func anOldDownloadIsRemovedOnlyWhileStillPastItsAge() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let file = try write("Downloads/report.zip", in: home)
        let item = try #require(await scan(home, now: Date().addingTimeInterval(200 * Self.day)).first { $0.id == "downloads.old.report.zip" })
        // Unchanged since the scan, but removal runs at a time when it is not that old.
        let outcome = await SystemDataRemover().remove([item], mode: .deletePermanently, administratorPrompt: nil)
        #expect(outcome.first?.error == SystemDataRemovalError.usedSinceScan.localizedDescription)
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    @Test func aStoppedScanListsNoDownloadItCouldNotCheck() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try write("Downloads/archive/part.bin", in: home)
        try write("Downloads/Setup.dmg", in: home)
        let now = Date().addingTimeInterval(200 * Self.day)
        let environment = SystemDataEnvironment(home: home, systemRoot: home.appending(path: "system"), temporaryDirectory: home.appending(path: "tmp"),
                                                run: { _, _ in nil }, now: { now }, capacity: { nil })
        let control = StorageScanControl(maximumDuration: 60)
        control.stop()
        let items = await SystemDataScanner.downloadItems(env: environment, control: control, links: HardLinkRegistry(), completeness: ScanCompleteness())
        #expect(items.isEmpty, "after Durdur nothing is walked, so nothing can be called untouched")
    }

    @Test func aWalkCutShortByTheBudgetDoesNotKnowWhenTheEntryWasUsed() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let folder = home.appending(path: "Downloads/many")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for index in 0..<300 { try Data().write(to: folder.appending(path: "f\(index)")) }
        #expect(SystemDataDownloads.lastUse(folder.path, control: StorageScanControl(maximumEntries: 1)) == .unknown)
        if case .at = SystemDataDownloads.lastUse(folder.path, control: StorageScanControl()) {} else { Issue.record("a full walk knows") }
        #expect(SystemDataDownloads.lastUse(folder.appending(path: "missing").path, control: StorageScanControl()) == .gone)
    }

    @Test func anInstallerReplacedAfterTheScanIsNotRemoved() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let file = try write("Downloads/Setup.dmg", in: home)
        let item = try #require(await scan(home).first { $0.id == "downloads.installer.Setup.dmg" })
        let operations = SystemDataRemovalPlanner.preview(items: [item], mode: .deletePermanently).lines.first?.operations ?? []
        #expect(operations.contains { $0.hasPrefix("# ") }, "the plan says the installer goes only if unchanged")

        try FileManager.default.removeItem(at: file)
        try write("Downloads/Setup.dmg", in: home)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(120)], ofItemAtPath: file.path)
        let refused = await SystemDataRemover().remove([item], mode: .deletePermanently, administratorPrompt: nil)
        #expect(refused.first?.error == SystemDataRemovalError.usedSinceScan.localizedDescription)
        #expect(FileManager.default.fileExists(atPath: file.path))

        let unchanged = try #require(await scan(home).first { $0.id == "downloads.installer.Setup.dmg" })
        #expect(await SystemDataRemover().remove([unchanged], mode: .deletePermanently, administratorPrompt: nil).first?.succeeded == true)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    /// The saved report keeps whole seconds; that alone must not look like a change.
    @Test func anUnchangedInstallerFromASavedReportIsRemoved() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let file = try write("Downloads/Setup.dmg", in: home)
        let items = await scan(home)
        let store = SystemDataHistoryStore(url: home.appending(path: "history.json"))
        try await store.saveLastReport(SystemDataReport(scannedAt: Date(), items: items, totalBytes: 1, freeBytes: 1, purgeableBytes: 0, complete: true))
        let saved = try #require(await store.loadLastReport()?.items.first { $0.id == "downloads.installer.Setup.dmg" })
        #expect(await SystemDataRemover().remove([saved], mode: .deletePermanently, administratorPrompt: nil).first?.succeeded == true)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func anOldDownloadAlreadyDeletedHasNothingToRemove() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let now = Date().addingTimeInterval(200 * Self.day)
        let file = try write("Downloads/report.zip", in: home)
        let item = try #require(await scan(home, now: now).first { $0.id == "downloads.old.report.zip" })
        try FileManager.default.removeItem(at: file)
        let outcome = await SystemDataRemover(now: { now }).remove([item], mode: .deletePermanently, administratorPrompt: nil)
        #expect(outcome.first?.error == SystemDataRemovalError.nothingToRemove.localizedDescription)
    }

    // MARK: Catalog rows that came over

    @Test func editorSignalAndChatCachesListOnlyTheirCacheFolders() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        for folder in ["Code/Cache", "Code/CachedExtensionVSIXs", "Cursor/GPUCache", "Signal/DawnCache", "Slack/GPUCache", "Microsoft/Teams/Code Cache"] {
            try write("Library/Application Support/\(folder)/x", in: home)
        }
        // Settings, extensions, messages: never part of a cache row.
        for folder in ["Code/User", "Cursor/User", "Signal/sql", "Slack/Local Storage", "Microsoft/Teams/IndexedDB"] {
            try write("Library/Application Support/\(folder)/keep", in: home)
        }
        let items = await scan(home)
        for id in ["tool.editorCaches", "app.signalCache", "app.slack", "app.zoomTeams"] {
            let row = try #require(items.first { $0.id == id }, "\(id)")
            #expect(row.safety == .safe && !row.busyBundleIDs.isEmpty)
            #expect(row.paths.allSatisfy { path in SystemDataCatalog.electronCacheNames.contains { path.hasSuffix("/" + $0) }
                || path.hasSuffix("/CachedData") || path.hasSuffix("/CachedExtensionVSIXs") }, "\(id): \(row.paths)")
        }
    }

    @Test func editorExtensionsWaitUntilVSCodeAndCursorAreClosed() throws {
        let probes = Dictionary(uniqueKeysWithValues: SystemDataCatalog.probes().map { ($0.id, $0) })
        let extensions = try #require(probes["tool.editors"])
        #expect(extensions.busyBundleIDs.contains("com.microsoft.VSCode"))
        #expect(extensions.busyBundleIDs.contains("com.todesktop.230313mzl4w4u92"), "Cursor")
        #expect(extensions.busyBundleIDs == probes["tool.editorCaches"]?.busyBundleIDs)
    }

    @Test func rowsTheOldEngineCalledSafeButCostADownloadAreReview() {
        let probes = Dictionary(uniqueKeysWithValues: SystemDataCatalog.probes().map { ($0.id, $0) })
        #expect(SystemDataScanner.deviceSupportFolders.contains("macOS DeviceSupport"))
        #expect(probes["simulator.caches"]?.busyBundleIDs.contains("com.apple.iphonesimulator") == true)
    }

    // MARK: Kept paths

    @Test func keptPathsHideEveryRowThatWouldReachThem() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try write("Library/Caches/com.example.Kept/x", in: home)
        try write("Library/Caches/com.example.Other/x", in: home)
        try write("Library/Logs/Kept.log", in: home)
        try write("Library/Caches/Homebrew/downloads/keep.tar", in: home)
        let kept: Set<String> = [home.appending(path: "Library/Caches/com.example.Kept").path, home.appending(path: "Library/Logs/Kept.log").path,
                                 home.appending(path: "Library/Caches/Homebrew/downloads").path]
        let environment = SystemDataEnvironment(home: home, systemRoot: home.appending(path: "system"), temporaryDirectory: home.appending(path: "tmp"),
                                                run: { _, _ in nil }, capacity: { nil })
        var ids: [String] = []
        for await event in SystemDataScanner(environment: environment).scan(keptPaths: kept) {
            if case .finished(let report) = event { ids = report.items.map(\.id) }
        }
        #expect(ids == ["appCache.com.example.Other"], "the kept cache, and the Logs and Homebrew rows that hold kept paths, are left out")
    }

    // MARK: Trash

    @Test func theTrashIsEmptiedForGoodInEitherModeAndLinksInItAreNotFollowed() async throws {
        let home = try makeHome()
        let outside = try makeHome()
        defer { try? FileManager.default.removeItem(at: home); try? FileManager.default.removeItem(at: outside) }
        let target = try write("precious.bin", in: outside)
        try write(".Trash/old.zip", in: home)
        try FileManager.default.createSymbolicLink(at: home.appending(path: ".Trash/link"), withDestinationURL: target)
        let trash = try #require(await scan(home).first { $0.id == "trash.user" })

        let preview = SystemDataRemovalPlanner.preview(items: [trash], mode: .moveToTrash, home: home, temporaryDirectory: home.appending(path: "tmp"))
        #expect(preview.isPermanent)
        #expect(preview.lines.first?.operations.first?.hasPrefix("rm -rf -- ") == true)

        let moved = MovedURLs()
        let remover = SystemDataRemover(trash: FileTrashService(move: { moved.append($0); return $0 }))
        let outcome = await remover.remove([trash], mode: .moveToTrash, administratorPrompt: nil)
        #expect(outcome.first?.succeeded == true)
        #expect(moved.urls.isEmpty, "nothing is moved from the Trash to the Trash")
        #expect(!FileManager.default.fileExists(atPath: home.appending(path: ".Trash/old.zip").path))
        #expect(FileManager.default.fileExists(atPath: target.path), "a link in the Trash never reaches what it points to")
    }
}

private final class MovedURLs: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [URL] = []
    var urls: [URL] { lock.withLock { storage } }
    func append(_ url: URL) { lock.withLock { storage.append(url) } }
}

@Suite struct SystemDataUnattendedCleanTests {
    private func item(_ id: String, group: SystemDataGroup) -> SystemDataItem {
        SystemDataItem(id: id, group: group, title: id, detail: "", safety: .safe, regeneration: .rebuildsLocally,
                       paths: [NSHomeDirectory() + "/Library/Caches/" + id], sizeBytes: 1_000, action: .removeFolder)
    }

    /// Every one-tap clean (the button, the weekly clean, Shortcuts) keeps to the known rows; an app's own cache
    /// folder, found by name and possibly holding offline media, waits for a person to tick it.
    @Test func oneTapCleansLeaveAppCacheFoldersForAPerson() {
        let items = [item("pkg.homebrew", group: .packages), item("appCache.com.example.app", group: .appCaches)]
        #expect(SystemDataAutoClean.eligible(items).map(\.id) == ["pkg.homebrew"])
        #expect(items.filter(SystemDataAutoClean.isSafeCandidate).count == 2, "both stay selectable by hand")
    }

    /// Why a Safe row waits: the page names it, so the order matters. A row a person must pick stays that way
    /// whether or not its app is open; a password is needed whether or not the app is open.
    @Test func eachSkippedRowCarriesOneReason() {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        func row(_ id: String, group: SystemDataGroup = .packages, path: String? = nil, busy: [String] = []) -> SystemDataItem {
            SystemDataItem(id: id, group: group, title: id, detail: "", safety: .safe, regeneration: .rebuildsLocally,
                           paths: [path ?? NSHomeDirectory() + "/Library/Caches/" + id], sizeBytes: 1_000, action: .removeFolder, busyBundleIDs: busy)
        }
        let running: Set<String> = ["com.example.editor"]
        func block(_ item: SystemDataItem) -> SystemDataCleanBlock? {
            SystemDataAutoClean.block(for: item, runningBundleIDs: running, home: home)
        }
        #expect(block(row("free")) == nil)
        #expect(block(row("open", busy: ["com.example.editor"])) == .appOpen(bundleID: "com.example.editor"))
        #expect(block(row("closed", busy: ["com.example.other"])) == nil)
        #expect(block(row("root", path: "/Library/Caches/x", busy: ["com.example.editor"])) == .needsPassword)
        #expect(block(row("appCache.x", group: .appCaches, busy: ["com.example.editor"])) == .pickByHand)
    }
}
