import XCTest
@testable import MacPocketCore

/// The APFS container reader, run against a trimmed recording of `diskutil apfs list -plist` from a real Mac
/// (a startup container, an iOS simulator image and an external drive; UUIDs and everything but sizes, roles and names removed).
final class APFSContainerTests: XCTestCase {
    private func recording() throws -> Data {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/apfs-list.plist")
        return try Data(contentsOf: url)
    }

    func testStartupContainerIsFoundByItsDataVolume() throws {
        let usage = try XCTUnwrap(APFSContainerReader.parse(recording(), device: "disk3s3"))
        XCTAssertEqual(usage.container, "disk3")
        XCTAssertEqual(usage.volumes.count, 6)
        XCTAssertEqual(usage.bytes(.data), 368_336_728_064)
        XCTAssertEqual(usage.bytes(.system), 13_756_547_072)
        XCTAssertEqual(usage.bytes(.preboot), 9_654_796_288)
        XCTAssertEqual(usage.bytes(.recovery), 1_513_684_992)
        XCTAssertEqual(usage.bytes(.vm), 20_401_954_816)
        XCTAssertEqual(usage.bytes(.other), 26_484_736, "The Update volume has no role the overview names")
        XCTAssertEqual(usage.systemSideBytes, 13_756_547_072 + 9_654_796_288 + 1_513_684_992 + 20_401_954_816 + 26_484_736)
    }

    func testSystemSideRowsListUsedRolesInDisplayOrder() throws {
        let usage = try XCTUnwrap(APFSContainerReader.parse(recording(), device: "disk3s3"))
        XCTAssertEqual(usage.systemSideRows.map(\.role), [.system, .preboot, .recovery, .vm, .other])
        XCTAssertFalse(usage.systemSideRows.contains { $0.role == .data })
    }

    func testVolumeWithoutRolesIsOther() throws {
        let usage = try XCTUnwrap(APFSContainerReader.parse(recording(), device: "disk6s1"))
        XCTAssertEqual(usage.volumes.map(\.role), [.other])
        XCTAssertEqual(usage.systemSideBytes, 18_508_103_680)
    }

    func testUnknownDeviceAndGarbageGiveNil() throws {
        XCTAssertNil(APFSContainerReader.parse(try recording(), device: "disk99s1"))
        XCTAssertNil(APFSContainerReader.parse(Data("not a plist".utf8), device: "disk3s3"))
        XCTAssertNil(APFSContainerReader.parse(Data("<plist><dict/></plist>".utf8), device: "disk3s3"))
    }

    func testReadRunsDiskutilBoundedAndReadOnly() async throws {
        let plist = String(decoding: try recording(), as: UTF8.self)
        actor Calls {
            var calls: [(String, [String], TimeInterval)] = []
            func add(_ call: (String, [String], TimeInterval)) { calls.append(call) }
        }
        let calls = Calls()
        let usage = await APFSContainerReader.read(device: "disk3s3") { path, arguments, timeout in
            await calls.add((path, arguments, timeout))
            return .init(status: 0, output: plist, errorOutput: "")
        }
        XCTAssertNotNil(usage)
        let recorded = await calls.calls
        XCTAssertEqual(recorded.count, 1)
        XCTAssertEqual(recorded.first?.0, "/usr/sbin/diskutil")
        XCTAssertEqual(recorded.first?.1, ["apfs", "list", "-plist"])
        XCTAssertEqual(recorded.first?.2, APFSContainerReader.timeout)
    }

    func testFailedOrTimedOutDiskutilGivesNil() async {
        let failed = await APFSContainerReader.read(device: "disk3s3") { _, _, _ in .init(status: 1, output: "", errorOutput: "x") }
        XCTAssertNil(failed)
        let timedOut = await APFSContainerReader.read(device: "disk3s3") { _, _, _ in throw BoundedProcess.Failure.timedOut }
        XCTAssertNil(timedOut)
    }

    func testDeviceOfRealMountPoint() throws {
        // "/" is always mounted from some /dev/diskNsM on a Mac; a path that is not a mount still resolves to its volume.
        let device = try XCTUnwrap(APFSContainerReader.deviceIdentifier(mountedAt: "/"))
        XCTAssertNotNil(device.range(of: #"^disk[0-9]+s[0-9]+"#, options: .regularExpression))
        XCTAssertNil(APFSContainerReader.deviceIdentifier(mountedAt: "/definitely/not/here"))
    }
}

/// The overview's remainder arithmetic and its category folding, on hand-built reports.
final class StorageBreakdownTests: StorageFixtureCase {
    private let gigabyte: Int64 = 1_000_000_000

    private func usage(_ category: StorageCategory, bytes: Int64, items: [StorageItemUsage] = [], roots: [String] = []) -> StorageCategoryUsage {
        var measurement = StorageMeasurement()
        measurement.allocatedBytes = bytes
        return StorageCategoryUsage(category: category, measurement: measurement, largestItems: items, measuredRoots: roots)
    }

    private func report(_ categories: [StorageCategoryUsage], used: Int64, apfs: APFSContainerUsage? = nil) -> StorageOverviewReport {
        StorageOverviewReport(scannedAt: Date(), duration: 1,
                              volume: VolumeCapacity(name: "Test", totalBytes: used * 2, availableBytes: used, importantAvailableBytes: used),
                              categories: categories, limitReached: false, homePath: "/h", apfs: apfs)
    }

    func testUnexplainedExcludesWhatApfsAccountsFor() {
        let apfs = APFSContainerUsage(container: "disk3", volumes: [
            APFSVolumeUsage(name: "Data", role: .data, bytes: 300 * gigabyte),
            APFSVolumeUsage(name: "Macintosh HD", role: .system, bytes: 14 * gigabyte),
            APFSVolumeUsage(name: "VM", role: .vm, bytes: 20 * gigabyte),
        ])
        let report = report([usage(.documents, bytes: 100 * gigabyte)], used: 400 * gigabyte, apfs: apfs)
        XCTAssertEqual(report.systemAndOtherBytes, 300 * gigabyte)
        XCTAssertEqual(report.unexplainedBytes(usedBytes: 400 * gigabyte), 266 * gigabyte)
        XCTAssertEqual(report.unexplainedBytes(usedBytes: 110 * gigabyte), 0, "never negative")
    }

    func testUnexplainedIsTheWholeRemainderWithoutApfs() {
        let report = report([usage(.documents, bytes: 100 * gigabyte)], used: 400 * gigabyte)
        XCTAssertEqual(report.unexplainedBytes(usedBytes: 400 * gigabyte), 300 * gigabyte)
    }

    func testSmallCategoriesFoldIntoOneEntry() {
        let used = 1_000 * gigabyte
        let report = report([usage(.documents, bytes: 200 * gigabyte), usage(.logs, bytes: 2 * gigabyte),
                             usage(.media, bytes: 4 * gigabyte), usage(.trash, bytes: 0), usage(.photos, bytes: 30 * gigabyte)],
                            used: used)
        let split = report.splitSmall(usedBytes: used)
        XCTAssertEqual(split.large.map(\.category), [.documents, .photos])
        XCTAssertEqual(split.small.map(\.category), [.media, .logs], "largest first; empty categories vanish")
    }

    func testSingleSmallCategoryIsNotFolded() {
        let used = 1_000 * gigabyte
        let report = report([usage(.documents, bytes: 200 * gigabyte), usage(.logs, bytes: 2 * gigabyte)], used: used)
        let split = report.splitSmall(usedBytes: used)
        XCTAssertEqual(split.large.map(\.category), [.documents, .logs])
        XCTAssertTrue(split.small.isEmpty)
    }

    func testBoundaryOfHalfPercent() {
        let used = 1_000 * gigabyte
        let report = report([usage(.documents, bytes: 200 * gigabyte), usage(.logs, bytes: 5 * gigabyte),
                             usage(.media, bytes: 5 * gigabyte - 1), usage(.trash, bytes: 4 * gigabyte)], used: used)
        let split = report.splitSmall(usedBytes: used)
        XCTAssertEqual(Set(split.large.map(\.category)), [.documents, .logs], "exactly 0.5 % stays")
        XCTAssertEqual(Set(split.small.map(\.category)), [.media, .trash])
    }

    func testMapOpensTheRootHoldingTheLargestItemNotTheFirstRoot() {
        let roots = ["/Users/x/Documents", "/Users/x/Desktop", "/Users/x/Library/Mobile Documents"]
        let icloud = StorageItemUsage(path: "/Users/x/Library/Mobile Documents/iCloud~books", allocatedBytes: 10, isPackage: false)
        XCTAssertEqual(usage(.documents, bytes: 10, items: [icloud], roots: roots).mapFolder(), "/Users/x/Library/Mobile Documents")
        let library = StorageItemUsage(path: "/Users/x/Pictures/Photos Library.photoslibrary", allocatedBytes: 10, isPackage: true)
        XCTAssertEqual(usage(.photos, bytes: 10, items: [library], roots: ["/Users/x/Pictures"]).mapFolder(), "/Users/x/Pictures",
                       "a package is never opened from inside")
        XCTAssertEqual(usage(.photos, bytes: 0, roots: ["/root"]).mapFolder(), "/root", "no items: the first root")
        XCTAssertNil(usage(.photos, bytes: 0).mapFolder())
    }

    func testNewCategoriesHaveTheSpecifiedRoots() {
        let home = URL(fileURLWithPath: "/Users/someone", isDirectory: true)
        XCTAssertEqual(StorageCategory.appContainers.roots(home: home).map(\.path),
                       ["/Users/someone/Library/Containers", "/Users/someone/Library/Group Containers"])
        XCTAssertEqual(StorageCategory.systemLibrary.roots(home: home).map(\.path), ["/Library", "/opt", "/usr/local", "/Users/Shared"])
        XCTAssertFalse(StorageCategory.otherUser.roots(home: home).isEmpty)
        XCTAssertEqual(StorageCategory.otherUser.excludedPaths(home: home), ["/Users/someone/Library"], "~/Library is never walked wholesale")
    }

    func testReportRoundTripsThroughTheCacheWithApfsAndHome() async throws {
        let home = try fixture()
        try write(home.appendingPathComponent("Documents/a"), bytes: 5_000)
        var options = StorageOverviewOptions(home: home)
        options.categories = [.documents]
        options.volume = VolumeCapacity(name: "Test", totalBytes: 4_000_000, availableBytes: 3_000_000, importantAvailableBytes: 3_000_000)
        let apfs = APFSContainerUsage(container: "disk3", volumes: [APFSVolumeUsage(name: "VM", role: .vm, bytes: 123)])
        options.apfsUsage = { _ in apfs }
        let scanned = try await StorageOverviewScanner().scan(options, control: control())
        XCTAssertEqual(scanned.apfs, apfs)
        let cache = StorageOverviewCache(url: home.appendingPathComponent("cache/overview.json"))
        try cache.save(scanned)
        let loaded = try XCTUnwrap(cache.load())
        XCTAssertEqual(loaded.apfs, apfs)
        XCTAssertEqual(loaded.homePath, home.path)
    }
}
