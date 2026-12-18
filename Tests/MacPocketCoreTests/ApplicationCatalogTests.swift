import XCTest
@testable import MacPocketCore

final class ApplicationCatalogTests: XCTestCase {
    private func fixture() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("MacPocket-catalog-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return try canonicalFileURL(root)
    }
    @discardableResult
    private func bundle(_ root: URL, name: String = "Example", id: String = "test.macpocket.example", receipt: Bool = false) throws -> URL {
        let app = root.appendingPathComponent("\(name).app")
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        let plist = ["CFBundleIdentifier": id, "CFBundleName": name, "CFBundleShortVersionString": "1.0"]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: app.appendingPathComponent("Contents/Info.plist"))
        if receipt {
            let receiptURL = app.appendingPathComponent("Contents/_MASReceipt/receipt")
            try FileManager.default.createDirectory(at: receiptURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("r".utf8).write(to: receiptURL)
        }
        return app
    }
    private func application(_ url: URL) throws -> InstalledApplication { try XCTUnwrap(ApplicationInventory.read(url)) }
    private func candidate(_ url: URL, root: URL, bundle: Bool = false) throws -> UninstallCandidate {
        UninstallCandidate(title: "x", containsUserData: false,
                           request: .init(url: url, identity: try .read(url), root: bundle ? url : root, applicationBundle: bundle))
    }

    // MARK: Protection

    func testBuiltInAppsAreRefusedWithATypedReason() throws {
        let root = try fixture()
        let app = try application(bundle(root, name: "Chess", id: "com.apple.Chess"))
        let builtIn = InstalledApplication(url: app.url, name: "Chess", bundleID: app.bundleID, version: "1", build: "1",
                                           channel: .system, identity: app.identity, sipProtected: false)
        XCTAssertEqual(builtIn.protectionReason, .builtIn)
        XCTAssertThrowsError(try UninstallPlanner.validateApplication(builtIn)) { error in
            XCTAssertEqual(error as? UninstallError, .protectedApplication(name: "Chess", reason: .builtIn))
        }
        let restricted = InstalledApplication(url: app.url, name: "Chess", bundleID: app.bundleID, version: "1", build: "1",
                                              channel: .unknown, identity: app.identity, sipProtected: true)
        XCTAssertEqual(restricted.protectionReason, .sipProtected)
    }

    func testAppleAppsTheUserInstalledStayRemovable() throws {
        let root = try fixture()
        let pages = try application(bundle(root, name: "Pages", id: "com.apple.iWork.Pages", receipt: true))
        XCTAssertNil(pages.protectionReason)
        XCTAssertNoThrow(try UninstallPlanner.validateApplication(pages))
    }

    func testMacPocketCannotRemoveItself() throws {
        let root = try fixture()
        XCTAssertEqual(try application(bundle(root, name: "MacPocket", id: "com.doancan.MacPocket")).protectionReason, .macPocket)
        XCTAssertEqual(try application(bundle(root, name: "MacPocketDev", id: "com.doancan.MacPocket.dev")).protectionReason, .macPocket)
    }

    // MARK: Scope

    func testScopeAcceptsItemsStrictlyInsideTheAllowedRoots() throws {
        let apps = try fixture(), home = try fixture()
        let app = try bundle(apps)
        let cache = home.appendingPathComponent("Library/Caches/test.macpocket.example")
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        let scope = UninstallScope(applicationRoots: [apps], libraryRoots: [home.appendingPathComponent("Library")])
        XCTAssertNoThrow(try scope.validate(candidate(app, root: apps, bundle: true)))
        XCTAssertNoThrow(try scope.validate(candidate(cache, root: home.appendingPathComponent("Library"))))
    }

    func testScopeRefusesAnAppOutsideTheApplicationRoots() throws {
        let apps = try fixture(), elsewhere = try fixture()
        let app = try bundle(elsewhere)
        let scope = UninstallScope(applicationRoots: [apps], libraryRoots: [])
        XCTAssertThrowsError(try scope.validate(candidate(app, root: elsewhere, bundle: true))) {
            XCTAssertEqual($0 as? UninstallError, .outsideAllowedRoots(path: app.path))
        }
    }

    func testScopeRefusesALeftoverReachedThroughASymlinkedFolder() throws {
        let home = try fixture(), outside = try fixture()
        let library = home.appendingPathComponent("Library")
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        let target = outside.appendingPathComponent("victim")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: library.appendingPathComponent("Caches"), withDestinationURL: outside)
        let through = library.appendingPathComponent("Caches/victim")
        let request = FileTrashRequest(url: through, identity: try .read(target), root: library)
        let scope = UninstallScope(applicationRoots: [], libraryRoots: [library])
        XCTAssertThrowsError(try scope.validate(.init(title: "x", containsUserData: false, request: request))) {
            XCTAssertEqual($0 as? UninstallError, .symbolicLink(path: through.path))
        }
    }

    func testScopeRefusesASymlinkItselfAndPathTraversal() throws {
        let home = try fixture(), outside = try fixture()
        let library = home.appendingPathComponent("Library/Caches")
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        let link = library.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        let scope = UninstallScope(applicationRoots: [], libraryRoots: [home.appendingPathComponent("Library")])
        XCTAssertThrowsError(try scope.validate(candidate(link, root: library))) {
            XCTAssertEqual($0 as? UninstallError, .symbolicLink(path: link.path))
        }
        let traversal = URL(fileURLWithPath: library.path + "/../../../" + outside.lastPathComponent)
        let request = FileTrashRequest(url: traversal, identity: try .read(outside), root: library)
        XCTAssertThrowsError(try scope.validate(.init(title: "x", containsUserData: false, request: request))) {
            XCTAssertEqual($0 as? UninstallError, .outsideAllowedRoots(path: traversal.path))
        }
    }

    // MARK: Inventory

    func testParallelInventoryReadsEveryRootAndListsABundleReachableTwiceOnce() async throws {
        let first = try fixture(), second = try fixture()
        try bundle(first, name: "Alpha", id: "test.alpha.one")
        try bundle(second, name: "Beta", id: "test.beta.two")
        let nested = first.appendingPathComponent("Folder")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try bundle(nested, name: "Gamma", id: "test.gamma.three")
        let applications = try await ApplicationInventory().scan(roots: [first, second, first])
        XCTAssertEqual(applications.map(\.name), ["Alpha", "Beta", "Gamma"])
    }

    /// Regression: a symlinked app ahead of a folder used to make the enumerator skip that folder's contents.
    func testSymlinkedAppDoesNotHideTheNextFolder() async throws {
        let root = try fixture(), elsewhere = try fixture()
        let target = try bundle(elsewhere, name: "Linked", id: "test.linked.app")
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("A Linked.app"), withDestinationURL: target)
        let folder = root.appendingPathComponent("B Folder")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try bundle(folder, name: "Inner", id: "test.inner.app")
        let applications = try await ApplicationInventory().scan(roots: [root])
        XCTAssertEqual(applications.map(\.name), ["Inner"])
    }

    func testCancelledInventoryScanThrows() async throws {
        let root = try fixture()
        for index in 0..<40 { try bundle(root, name: "App\(index)", id: "test.app.n\(index)") }
        let task = Task { try await ApplicationInventory().scan(roots: [root]) }
        task.cancel()
        do { _ = try await task.value; XCTFail("a cancelled scan must not return a partial list") }
        catch { XCTAssertTrue(error is CancellationError) }
    }

    // MARK: Footprints

    private final class CountingProbe: ApplicationFootprintProbing, @unchecked Sendable {
        // Guarded by `lock`; the cache calls the probe from several child tasks at once.
        private let lock = NSLock()
        private var calls: [String: Int] = [:]
        var lastUsed: Date?
        func bytes(of url: URL) async throws -> Int64 {
            lock.withLock { calls[url.lastPathComponent, default: 0] += 1 }
            return 1_000
        }
        func lastUsed(_ url: URL) -> Date? { lastUsed }
        func signature(_ url: URL) -> ApplicationSignature { url.lastPathComponent.hasPrefix("Bad") ? .unsigned : .valid }
        func count(_ name: String) -> Int { lock.withLock { calls[name] ?? 0 } }
    }

    private func drain(_ cache: ApplicationFootprintCache, _ apps: [InstalledApplication]) async throws -> [ApplicationMeasurement] {
        var all: [ApplicationMeasurement] = []
        for try await measurement in cache.measure(apps) { all.append(measurement) }
        return all
    }

    func testFootprintsAreCachedUntilTheBundleChanges() async throws {
        let root = try fixture()
        let one = try bundle(root, name: "One", id: "test.one.app"), bad = try bundle(root, name: "Bad", id: "test.bad.app")
        let probe = CountingProbe()
        let cache = ApplicationFootprintCache(probe: probe)
        var apps = [try application(one), try application(bad)]
        let first = try await drain(cache, apps)
        XCTAssertEqual(first.count, 2)
        XCTAssertFalse(first.contains(where: \.cached))
        XCTAssertEqual(first.first { $0.id == bad.path }?.footprint.signature, .unsigned)

        let second = try await drain(cache, apps)
        XCTAssertTrue(second.allSatisfy(\.cached), "unchanged bundles are not measured again")
        XCTAssertEqual(probe.count("One.app"), 1)

        // An update rewrites Info.plist: only that app is measured again.
        try await Task.sleep(for: .milliseconds(20))
        let plist = one.appendingPathComponent("Contents/Info.plist")
        try FileManager.default.removeItem(at: plist)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "test.one.app", "CFBundleShortVersionString": "2.0"],
                                           format: .xml, options: 0).write(to: plist)
        apps[0] = try application(one)
        let third = try await drain(cache, apps)
        XCTAssertEqual(third.first { $0.id == one.path }?.cached, false)
        XCTAssertEqual(third.first { $0.id == bad.path }?.cached, true)
        XCTAssertEqual(probe.count("One.app"), 2)
        XCTAssertEqual(probe.count("Bad.app"), 1)

        // Apps that disappear from the inventory leave the cache.
        _ = try await drain(cache, [apps[0]])
        let remaining = await cache.cachedCount
        XCTAssertEqual(remaining, 1)
    }

    func testRealProbeMeasuresAllocatedBytes() async throws {
        let root = try fixture()
        let app = try bundle(root)
        try Data(repeating: 7, count: 64 * 1024).write(to: app.appendingPathComponent("Contents/payload"))
        let bytes = try await SystemApplicationFootprintProbe().bytes(of: app)
        XCTAssertGreaterThanOrEqual(bytes, 64 * 1024)
    }

    // MARK: Query

    private func syntheticApp(_ name: String, id: String, channel: ApplicationChannel = .unknown) throws -> InstalledApplication {
        let root = try fixture()
        return InstalledApplication(url: root.appendingPathComponent("\(name).app"), name: name, bundleID: id, version: "1", build: "1",
                                    channel: channel, identity: try .read(root), sipProtected: false)
    }

    func testQueryCountsFiltersVendorsAndSorts() throws {
        let now = Date(timeIntervalSince1970: 1_000_000_000)
        let chrome = try syntheticApp("Chrome", id: "com.google.Chrome")
        let drive = try syntheticApp("Drive", id: "com.google.drivefs", channel: .appStore)
        let tool = try syntheticApp("Tool", id: "org.example.tool", channel: .setapp)
        let footprints: [String: ApplicationFootprint] = [
            chrome.id: .init(bytes: 500, lastUsed: now.addingTimeInterval(-100 * 86_400), signature: .valid),
            drive.id: .init(bytes: 900, lastUsed: now.addingTimeInterval(-1 * 86_400), signature: .valid),
            tool.id: .init(bytes: nil, lastUsed: nil, signature: .invalid),
        ]
        let query = ApplicationCatalogQuery(applications: [tool, drive, chrome], footprints: footprints, selection: [drive.id], now: now)
        XCTAssertEqual(query.count(.all), 3)
        XCTAssertEqual(query.count(.unused), 1, "never-seen apps are not called unused")
        XCTAssertEqual(query.count(.suspicious), 1)
        XCTAssertEqual(query.count(.selected), 1)
        XCTAssertEqual(query.count(.store(.appStore)), 1)
        XCTAssertEqual(query.count(.store(.setapp)), 1)
        XCTAssertEqual(query.count(.store(.other)), 1)
        XCTAssertEqual(query.vendors.map(\.key), ["google"])
        XCTAssertEqual(query.rows(.vendor("google"), search: "", sort: .name).map(\.name), ["Chrome", "Drive"])
        XCTAssertEqual(query.rows(.all, search: "", sort: .size).map(\.name), ["Drive", "Chrome", "Tool"])
        XCTAssertEqual(query.rows(.all, search: "", sort: .lastUsed).map(\.name), ["Chrome", "Drive", "Tool"])
        XCTAssertEqual(query.rows(.all, search: "drivefs", sort: .name).map(\.name), ["Drive"])
        XCTAssertEqual(query.bytes(of: [chrome.id, drive.id, tool.id]), 1_400)
        XCTAssertEqual(ApplicationVendor.key(for: "com"), nil)
        XCTAssertEqual(ApplicationVendor.displayName(for: "jetbrains"), "JetBrains")
    }

    // MARK: Installer files

    func testInstallerScanFindsImagesAndPackagesOneFolderDeepWithoutFollowingLinks() async throws {
        let downloads = try fixture(), outside = try fixture()
        try Data(count: 4096).write(to: downloads.appendingPathComponent("Tool.dmg"))
        try Data(count: 10).write(to: downloads.appendingPathComponent("notes.txt"))
        let sub = downloads.appendingPathComponent("Sub")
        try FileManager.default.createDirectory(at: sub.appendingPathComponent("Deeper"), withIntermediateDirectories: true)
        try Data(count: 4096).write(to: sub.appendingPathComponent("Setup.pkg"))
        try Data(count: 4096).write(to: sub.appendingPathComponent("Deeper/TooDeep.dmg"))
        try Data(count: 4096).write(to: outside.appendingPathComponent("Linked.dmg"))
        try FileManager.default.createSymbolicLink(at: downloads.appendingPathComponent("Linked.dmg"),
                                                   withDestinationURL: outside.appendingPathComponent("Linked.dmg"))
        let missing = downloads.appendingPathComponent("does-not-exist")
        let result = try await InstallerFileScanner.scan(folders: [downloads, missing], mountedImages: [])
        XCTAssertEqual(Set(result.files.map(\.name)), ["Tool.dmg", "Setup.pkg"])
        XCTAssertTrue(result.files.allSatisfy { $0.bytes > 0 })
        XCTAssertNoThrow(try result.files.forEach { try $0.request.validate() })
    }

    func testEncryptedAndMountedDiskImagesAreNeverListed() async throws {
        let downloads = try fixture()
        try Data(count: 4096).write(to: downloads.appendingPathComponent("Tool.dmg"))
        try (Data("encrcdsa".utf8) + Data(count: 4096)).write(to: downloads.appendingPathComponent("Vault.dmg"))
        try (Data(count: 4096) + Data("cdsaencr".utf8)).write(to: downloads.appendingPathComponent("OldVault.dmg"))
        try Data(count: 4096).write(to: downloads.appendingPathComponent("Open.dmg"))
        let open = try XCTUnwrap(existingCanonicalPath(downloads.appendingPathComponent("Open.dmg")))
        let result = try await InstallerFileScanner.scan(folders: [downloads], mountedImages: [open])
        XCTAssertEqual(result.files.map(\.name), ["Tool.dmg"])
        XCTAssertFalse(result.diskImagesUnchecked)
    }

    func testWhenMountedImagesCannotBeReadNoDiskImageIsListed() async throws {
        let downloads = try fixture()
        try Data(count: 4096).write(to: downloads.appendingPathComponent("Tool.dmg"))
        try Data(count: 4096).write(to: downloads.appendingPathComponent("Setup.pkg"))
        let result = try await InstallerFileScanner.scan(folders: [downloads], mountedImages: nil)
        XCTAssertEqual(result.files.map(\.name), ["Setup.pkg"])
        XCTAssertTrue(result.diskImagesUnchecked)
    }

    func testMountedImagePathsAreReadFromHdiutil() {
        let plist = #"<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>images</key><array><dict><key>image-path</key><string>/Users/me/Downloads/Open.dmg</string></dict><dict><key>other</key><true/></dict></array></dict></plist>"#
        XCTAssertEqual(InstallerFileScanner.mountedImagePaths(plist: Data(plist.utf8)), ["/Users/me/Downloads/Open.dmg"])
        XCTAssertEqual(InstallerFileScanner.mountedImagePaths(plist: Data(#"<plist version="1.0"><dict/></plist>"#.utf8)), [])
        XCTAssertNil(InstallerFileScanner.mountedImagePaths(plist: Data("garbage".utf8)))
    }
}
