import Foundation
import Testing
@testable import MacPocketCore

@Suite struct SystemDataXcodeRulesTests {
    private typealias Rules = SystemDataXcodeRules
    private static let now = Date(timeIntervalSince1970: 1_800_000_000)
    private static let oldID = "55C87D17-CC93-4CBF-BD1A-E576F74DFC6B"
    private static let newID = "7A8EFAF1-4389-4851-BB9B-CFAC49155D63"

    private func runtime(_ id: String = oldID, build: String = "24A434", key: String = "iOS-27-0",
                         lastUsedDaysAgo: Double? = 60) -> SystemDataParsers.SimulatorRuntime {
        SystemDataParsers.SimulatorRuntime(identifier: id, version: "27.0", build: build, platform: "iphonesimulator", sizeBytes: 8_000_000_000,
                                           state: "Ready", deletable: true, runtimeIdentifier: "com.apple.CoreSimulator.SimRuntime.\(key)",
                                           lastUsed: lastUsedDaysAgo.map { Self.now.addingTimeInterval(-$0 * 86_400) })
    }

    private func device(on key: String = "iOS-27-0", booted: Bool = false, lastBootedDaysAgo: Double? = nil) -> SystemDataParsers.SimulatorDevice {
        SystemDataParsers.SimulatorDevice(udid: UUID().uuidString, name: "iPhone", runtimeIdentifier: "com.apple.CoreSimulator.SimRuntime.\(key)",
                                          dataPath: "/x", dataPathSize: 1, isAvailable: true, isBooted: booted,
                                          lastBooted: lastBootedDaysAgo.map { Self.now.addingTimeInterval(-$0 * 86_400) })
    }

    private func safe(_ runtimes: [SystemDataParsers.SimulatorRuntime], devices: [SystemDataParsers.SimulatorDevice] = [],
                      matched: Set<String>? = ["24B8117"], outdated: Set<String>? = [oldID], unused: Set<String>? = [oldID]) -> Set<String> {
        Rules.safeRuntimeIdentifiers(runtimes: runtimes, devices: devices, matchedBuilds: matched, outdated: outdated, unused: unused, now: Self.now) ?? []
    }

    @Test func anUnreadableDeviceListMakesNoRuntimeSafe() {
        #expect(Rules.safeRuntimeIdentifiers(runtimes: [runtime()], devices: nil, matchedBuilds: ["24B8117"], outdated: [Self.oldID],
                                             unused: [Self.oldID], now: Self.now) == nil)
        #expect(SystemDataParsers.readableSimulatorDevices(Data("garbage".utf8)) == nil)
        #expect(SystemDataParsers.readableSimulatorRuntimes(Data("garbage".utf8)) == nil)
    }

    // MARK: Runtimes

    @Test func dryRunOutputNamesRuntimesByIdentifierAndNoOutputNamesNone() {
        let runtimes = [runtime(), runtime(Self.newID, build: "24B8117", key: "iOS-27-2")]
        let listed = Rules.listedRuntimeIdentifiers(dryRunOutput: "Would delete: iOS 27.0 (\(Self.oldID.lowercased()))\n", among: runtimes)
        #expect(listed == [Self.oldID])
        #expect(Rules.listedRuntimeIdentifiers(dryRunOutput: nil, among: runtimes) == nil)
        #expect(Rules.listedRuntimeIdentifiers(dryRunOutput: "No matching images found to delete", among: runtimes) == [])
    }

    @Test func anOutdatedUnusedRuntimeNoSDKUsesIsSafe() {
        #expect(safe([runtime()]) == [Self.oldID])
    }

    @Test func aRuntimeTheSelectedXcodeIsMatchedToStays() {
        #expect(safe([runtime()], matched: ["24A434"]).isEmpty)
    }

    @Test func simctlMustListItAsBothOutdatedAndUnused() {
        #expect(safe([runtime()], outdated: []).isEmpty)
        #expect(safe([runtime()], unused: []).isEmpty)
    }

    @Test func anyUnreadableAnswerMakesNothingSafe() {
        #expect(safe([runtime()], matched: nil).isEmpty)
        #expect(safe([runtime()], outdated: nil).isEmpty)
        #expect(safe([runtime()], unused: nil).isEmpty)
    }

    @Test func recentOrUnknownUseKeepsARuntime() {
        #expect(safe([runtime(lastUsedDaysAgo: 5)]).isEmpty)
        #expect(safe([runtime(lastUsedDaysAgo: nil)]).isEmpty, "never used is not the same as unused for 30 days")
        #expect(safe([runtime()], devices: [device(booted: true)]).isEmpty)
        #expect(safe([runtime()], devices: [device(lastBootedDaysAgo: 3)]).isEmpty)
        #expect(safe([runtime()], devices: [device(lastBootedDaysAgo: 90), device(on: "iOS-27-2", booted: true)]) == [Self.oldID])
    }

    @Test func runtimeListReadsWhenItWasLastUsed() throws {
        let json = #"{"\#(Self.oldID)":{"identifier":"\#(Self.oldID)","deletable":true,"platformIdentifier":"com.apple.platform.iphonesimulator","runtimeIdentifier":"com.apple.CoreSimulator.SimRuntime.iOS-27-0","sizeBytes":1,"state":"Ready","version":"27.0","build":"24A434","lastUsedAt":"2026-11-29T07:59:58Z"},"\#(Self.newID)":{"identifier":"\#(Self.newID)","deletable":true,"runtimeIdentifier":"com.apple.CoreSimulator.SimRuntime.iOS-27-2","sizeBytes":1,"version":"27.2","build":"24B91016s"}}"#
        let runtimes = SystemDataParsers.simulatorRuntimes(Data(json.utf8))
        let used = try #require(runtimes.first { $0.identifier == Self.oldID })
        #expect(used.lastUsed == SystemDataParsers.isoDate("2026-11-29T07:59:58Z"))
        #expect(used.lastUsed != nil)
        #expect(runtimes.first { $0.identifier == Self.newID }?.lastUsed == nil)
    }

    // MARK: Paired devices

    @Test func pairedDevicesAreThePhysicalOnesInEitherShape() throws {
        let current = #"{"result":{"devices":[{"properties":{"hardware":{"reality":"physical","productType":"iPhone19,7"},"software":{"osVersionNumber":{"stringValue":"27.2.1"},"osBuildVersions":{"buildVersion":{"name":"24B156"}}}}},{"properties":{"hardware":{"reality":"simulated","productType":"iPhone19,2"},"software":{"osVersionNumber":{"stringValue":"27.2"},"osBuildVersions":{"buildVersion":{"name":"24B8117"}}}}}]}}"#
        let legacy = #"{"result":{"devices":[{"hardwareProperties":{"reality":"physical","productType":"Watch7,1"},"deviceProperties":{"osVersionNumber":"11.2","osBuildUpdate":"23S100"}}]}}"#
        #expect(try #require(SystemDataParsers.pairedDevices(Data(current.utf8))) == [.init(productType: "iPhone19,7", version: [27, 2, 1], build: "24B156")])
        #expect(try #require(SystemDataParsers.pairedDevices(Data(legacy.utf8))) == [.init(productType: "Watch7,1", version: [11, 2], build: "23S100")])
        #expect(SystemDataParsers.pairedDevices(Data("not json".utf8)) == nil)
        #expect(SystemDataParsers.pairedDevices(Data(#"{"result":{}}"#.utf8)) == nil)
        let unreadable = #"{"result":{"devices":[{"properties":{"hardware":{"reality":"physical","productType":"iPhone19,7"},"software":{}}}]}}"#
        #expect(SystemDataParsers.pairedDevices(Data(unreadable.utf8)) == nil, "a physical device without a version voids the list")
        #expect(SystemDataParsers.pairedDevices(Data(#"{"result":{"devices":[]}}"#.utf8)) == [])
    }

    // MARK: Device support

    private func folder(_ name: String, platform: String = "iOS DeviceSupport") -> Rules.DeviceSupportFolder? {
        Rules.deviceSupportFolder(name: name, path: "/ds/\(platform)/\(name)", platformFolder: platform)
    }

    @Test func deviceSupportNamesAreReadInTheirOldAndNewForms() throws {
        let modern = try #require(folder("iPhone19,7 27.2.1 (24B156)"))
        #expect(modern.model == "iPhone19,7" && modern.version == [27, 2, 1] && modern.build == "24B156")
        let old = try #require(folder("16.4.1 (20E252) arm64e"))
        #expect(old.model == nil && old.version == [16, 4, 1] && old.build == "20E252" && old.family == "iOS DeviceSupport")
        #expect(folder("Some Notes") == nil)
    }

    @Test func theNewestOfEachFamilyAndEveryPairedDevicesSystemStay() throws {
        let folders = try ["iPhone19,7 27.0 (24A300)", "iPhone19,7 27.1 (24A500)", "iPhone19,7 27.2.1 (24B156)",
                           "iPad16,9 26.4 (23E100)", "17.0 (21A329)", "18.0 (22A3354)"].map { try #require(folder($0)) }
        let paired = [SystemDataParsers.PairedDevice(productType: "iPhone19,7", version: [27, 1], build: "24A500")]
        let stale = Rules.staleDeviceSupport(folders, pairedDevices: paired).map(\.name)
        #expect(stale == ["17.0 (21A329)", "iPhone19,7 27.0 (24A300)"])
    }

    @Test func withoutADeviceListNothingIsStale() throws {
        let folders = try ["iPhone19,7 27.0 (24A300)", "iPhone19,7 27.1 (24A500)"].map { try #require(folder($0)) }
        #expect(Rules.staleDeviceSupport(folders, pairedDevices: nil).isEmpty)
        #expect(Rules.staleDeviceSupport(folders, pairedDevices: []).map(\.name) == ["iPhone19,7 27.0 (24A300)"])
    }

    // MARK: Archives

    private func archive(_ path: String, _ id: String, _ version: String, daysAgo: Double) -> Rules.ArchiveInfo {
        Rules.ArchiveInfo(path: path, bundleID: id, version: version, created: Self.now.addingTimeInterval(-daysAgo * 86_400))
    }

    @Test func onlyOlderArchivesOfAVersionWithANewerOneAreSuperseded() {
        let archives = [archive("/a/1", "com.x.app", "1.0", daysAgo: 30), archive("/a/2", "com.x.app", "1.0", daysAgo: 10),
                        archive("/a/3", "com.x.app", "1.1", daysAgo: 40), archive("/a/4", "com.x.other", "1.0", daysAgo: 50)]
        #expect(Rules.supersededArchives(archives).map(\.path) == ["/a/1"])
    }

    @Test func archiveInfoNeedsAnAppAndItsVersion() throws {
        let created = Date(timeIntervalSince1970: 1_700_000_000)
        let plist: [String: Any] = ["ApplicationProperties": ["CFBundleIdentifier": "com.x.app", "CFBundleShortVersionString": "2.0"], "CreationDate": created]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        #expect(Rules.archiveInfo(path: "/a", infoPlist: data) == .init(path: "/a", bundleID: "com.x.app", version: "2.0", created: created))
        let noApp = try PropertyListSerialization.data(fromPropertyList: ["CreationDate": created], format: .xml, options: 0)
        #expect(Rules.archiveInfo(path: "/a", infoPlist: noApp) == nil)
    }

    // MARK: Compilation cache

    @Test func aCustomCacheLocationMustBeAFolderOfItsOwn() {
        let identity: (String) -> String? = { $0 }
        #expect(Rules.customCompilationCache("/Users/me/Caches/Xcode/", home: "/Users/me", canonical: identity) == "/Users/me/Caches/Xcode")
        #expect(Rules.customCompilationCache("/Volumes/Fast/Xcode/Cache", home: "/Users/me", canonical: identity) == "/Volumes/Fast/Xcode/Cache")
        for rejected in ["/", "/Users/me", "/Users/me/Documents", "/Volumes/Fast", "/Volumes/Fast/Cache", "/Library/Caches/X/Y",
                         "relative/path", "/Users/me/a/../b", ""] {
            #expect(Rules.customCompilationCache(rejected, home: "/Users/me", canonical: identity) == nil, "\(rejected)")
        }
        #expect(Rules.customCompilationCache(nil, home: "/Users/me", canonical: identity) == nil)
        #expect(Rules.customCompilationCache("/Users/me/link/Cache", home: "/Users/me", canonical: { _ in "/elsewhere/Cache" }) == nil,
                "a location reached through a link is not removed")
    }
}

/// The Xcode rows a scan builds from a fake home and canned tool output.
@Suite struct SystemDataXcodeScanTests {
    private func makeHome() throws -> URL {
        let base = try #require(existingCanonicalPath(FileManager.default.temporaryDirectory))
        let url = URL(fileURLWithPath: base).appending(path: "system-data-xcode-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func write(_ relative: String, in home: URL, megabytes: Int = 1) throws {
        let file = home.appending(path: relative)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: megabytes * 1_000_000).write(to: file)
    }

    private func writeArchive(_ name: String, day: String, version: String, created: Date, in home: URL) throws {
        let folder = "Library/Developer/Xcode/Archives/\(day)/\(name).xcarchive"
        try write(folder + "/dSYMs/App.dSYM", in: home, megabytes: 2)
        let plist: [String: Any] = ["ApplicationProperties": ["CFBundleIdentifier": "com.x.app", "CFBundleShortVersionString": version],
                                    "CreationDate": created]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: home.appending(path: folder + "/Info.plist"))
    }

    private func scan(home: URL, run: @escaping SystemDataEnvironment.CommandRunner) async -> SystemDataReport {
        let temp = home.appending(path: "tmp", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        let environment = SystemDataEnvironment(home: home, systemRoot: home.appending(path: "system"), temporaryDirectory: temp, run: run, capacity: { nil })
        var report: SystemDataReport?
        for await event in SystemDataScanner(environment: environment, maximumDuration: 60).scan() {
            if case .finished(let finished) = event { report = finished }
        }
        return report ?? SystemDataReport(scannedAt: Date(), items: [], totalBytes: 0, freeBytes: 0, purgeableBytes: 0, complete: false)
    }

    private static let devicectl = #"{"result":{"devices":[{"properties":{"hardware":{"reality":"physical","productType":"iPhone19,7"},"software":{"osVersionNumber":{"stringValue":"27.1"},"osBuildVersions":{"buildVersion":{"name":"24A500"}}}}}]}}"#

    @Test func deviceSupportSplitsIntoASafeRowAndARowToPickByHand() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        for name in ["iPhone19,7 27.0 (24A300)", "iPhone19,7 27.1 (24A500)", "iPhone19,7 27.2.1 (24B156)"] {
            try write("Library/Developer/Xcode/iOS DeviceSupport/\(name)/Symbols/dyld", in: home)
        }
        let report = await scan(home: home) { _, arguments in arguments.first == "devicectl" ? Self.devicectl : nil }
        let stale = try #require(report.items.first { $0.id == "xcode.deviceSupport.stale" })
        #expect(stale.safety == .safe && stale.action == .removeFolder)
        #expect(stale.paths.map { URL(fileURLWithPath: $0).lastPathComponent } == ["iPhone19,7 27.0 (24A300)"])
        let kept = try #require(report.items.first { $0.id == "xcode.deviceSupport" })
        #expect(kept.safety == .review && kept.paths.count == 2)
        #expect(Set(stale.paths).isDisjoint(with: kept.paths))
    }

    @Test func withoutDevicectlNoDeviceSupportIsSafe() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        for name in ["iPhone19,7 27.0 (24A300)", "iPhone19,7 27.2.1 (24B156)"] {
            try write("Library/Developer/Xcode/iOS DeviceSupport/\(name)/Symbols/dyld", in: home)
        }
        let report = await scan(home: home) { _, _ in nil }
        #expect(!report.items.contains { $0.id == "xcode.deviceSupport.stale" })
        #expect(report.items.first { $0.id == "xcode.deviceSupport" }?.paths.count == 2)
    }

    @Test func archivesAreNeverRemovableAndOnlyOlderBuildsOfAVersionAreOffered() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let now = Date()
        try writeArchive("App old", day: "2026-10-01", version: "1.0", created: now.addingTimeInterval(-60 * 86_400), in: home)
        try writeArchive("App new", day: "2026-11-01", version: "1.0", created: now.addingTimeInterval(-30 * 86_400), in: home)
        try writeArchive("App next", day: "2026-11-02", version: "1.1", created: now.addingTimeInterval(-29 * 86_400), in: home)
        let report = await scan(home: home) { _, _ in nil }
        let older = try #require(report.items.first { $0.id == "xcode.archives.superseded" })
        #expect(older.safety == .review && older.paths.count == 1 && older.paths[0].hasSuffix("App old.xcarchive"))
        #expect(SystemDataAutoClean.eligible([older]).isEmpty)
        let rest = try #require(report.items.first { $0.id == "xcode.archives" })
        #expect(!rest.isRemovable && rest.safety == .manual)
        #expect(rest.sizeBytes >= 4_000_000 && rest.sizeBytes < 6_000_000, "the offered archive is not counted twice")
    }

    @Test func compilationCacheIsItsOwnRowAndLeavesTheSharedDerivedDataRow() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try write("Library/Developer/Xcode/DerivedData/CompilationCache.noindex/a.bin", in: home, megabytes: 3)
        try write("Library/Developer/Xcode/DerivedData/ModuleCache.noindex/b.bin", in: home, megabytes: 1)
        let report = await scan(home: home) { _, _ in nil }
        let cache = try #require(report.items.first { $0.id == "xcode.compilationCache" })
        #expect(cache.safety == .safe && cache.action == .removeFolder && cache.busyBundleIDs == ["com.apple.dt.Xcode"])
        #expect(cache.sizeBytes >= 3_000_000)
        let shared = try #require(report.items.first { $0.id == SystemDataDerivedData.remainderID })
        #expect(shared.sizeBytes < 3_000_000 && !shared.paths.contains { $0.hasSuffix("CompilationCache.noindex") })
    }

    @Test func aCustomCompilationCacheLocationFromXcodesSettingsIsIncluded() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try write("Caches/XcodeCompilation/builtin/v1.1/a.bin", in: home, megabytes: 2)
        try write("Caches/XcodeCompilation/generic/v1.1/b.bin", in: home, megabytes: 1)
        let custom = home.path + "/Caches/XcodeCompilation"
        let report = await scan(home: home) { executable, arguments in
            executable == "/usr/bin/defaults" && arguments.last == "IDECustomCompilationCacheLocation" ? custom + "\n" : nil
        }
        #expect(report.items.first { $0.id == "xcode.compilationCache" }?.paths == [custom + "/builtin", custom + "/generic"],
                "the stores go, the chosen folder stays")
    }

    @Test func aCustomLocationHoldingOtherFilesIsNotACache() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try write("Work/Projects/builtin/v1.1/a.bin", in: home, megabytes: 2)
        try write("Work/Projects/notes.txt", in: home, megabytes: 1)
        let custom = home.path + "/Work/Projects"
        let report = await scan(home: home) { executable, arguments in
            executable == "/usr/bin/defaults" && arguments.last == "IDECustomCompilationCacheLocation" ? custom + "\n" : nil
        }
        #expect(report.items.first { $0.id == "xcode.compilationCache" } == nil)
    }

    @Test func customCacheStoresAreTheKnownFoldersAndNeverDerivedData() {
        let derived = "/Users/me/Library/Developer/Xcode/DerivedData"
        #expect(SystemDataXcodeRules.customCompilationCacheStores("/Users/me/C", entries: ["builtin", "generic", ".DS_Store"], derivedData: derived)
                == ["/Users/me/C/builtin", "/Users/me/C/generic"])
        #expect(SystemDataXcodeRules.customCompilationCacheStores("/Users/me/C", entries: ["builtin", "src"], derivedData: derived) == nil)
        #expect(SystemDataXcodeRules.customCompilationCacheStores("/Users/me/C", entries: [".DS_Store"], derivedData: derived) == nil)
        for overlapping in [derived, derived + "/Sub", "/Users/me/Library/Developer"] {
            #expect(SystemDataXcodeRules.customCompilationCacheStores(overlapping, entries: ["builtin"], derivedData: derived) == nil, "\(overlapping)")
        }
    }

    @Test func previewDevicesAreRemovedThroughSimctlWhileXcodeIsClosed() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try write("Library/Developer/Xcode/UserData/Previews/Simulator Devices/X/data/a.bin", in: home, megabytes: 2)
        let report = await scan(home: home) { _, _ in nil }
        let previews = try #require(report.items.first { $0.id == "xcode.previews" })
        #expect(previews.safety == .safe && previews.busyBundleIDs == ["com.apple.dt.Xcode"])
        #expect(previews.action == .run(SystemDataCommand("/usr/bin/xcrun", ["simctl", "--set", "previews", "delete", "all"])))
        #expect(SystemDataAutoClean.block(for: previews, runningBundleIDs: ["com.apple.dt.Xcode"], home: home) == .appOpen(bundleID: "com.apple.dt.Xcode"))
    }

    @Test func previewDevicesCountOnlyTheDeviceSetSimctlDeletes() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let previewsFolder = "Library/Developer/Xcode/UserData/Previews/"
        try write(previewsFolder + "Simulator Devices/X/data/a.bin", in: home, megabytes: 2)
        // Preview simulators write their Shortcuts data under a percent-encoded copy of the folder name, which is
        // not a device set: simctl never deletes it.
        try write(previewsFolder + "Simulator%20Devices/X/data/Library/Shortcuts/ToolKit/t.sqlite", in: home, megabytes: 3)
        try write(previewsFolder + "Other/c.bin", in: home, megabytes: 1)
        let report = await scan(home: home) { _, _ in nil }
        let previews = try #require(report.items.first { $0.id == "xcode.previews" })
        #expect(previews.paths.count == 1 && previews.paths.first?.hasSuffix("/Previews/Simulator Devices") == true)
        #expect(previews.sizeBytes >= 2_000_000 && previews.sizeBytes < 3_000_000)
        let misnamed = try #require(report.items.first { $0.id == "xcode.previews.misnamedData" })
        #expect(misnamed.safety == .review && misnamed.action == .removeFolder && misnamed.busyBundleIDs == ["com.apple.dt.Xcode"])
        #expect(misnamed.paths.count == 1 && misnamed.paths.first?.hasSuffix("/Previews/Simulator%20Devices") == true)
        #expect(misnamed.sizeBytes >= 3_000_000 && misnamed.sizeBytes < 4_000_000)
    }

    @Test func aRuntimeSimctlCallsOutdatedAndUnusedBecomesSafe() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let id = "55C87D17-CC93-4CBF-BD1A-E576F74DFC6B"
        let runtimeJSON = #"{"\#(id)":{"identifier":"\#(id)","deletable":true,"platformIdentifier":"com.apple.platform.iphonesimulator","runtimeIdentifier":"com.apple.CoreSimulator.SimRuntime.iOS-26-0","sizeBytes":8000000000,"state":"Ready","version":"26.0","build":"23A300","lastUsedAt":"2025-01-01T00:00:00Z"}}"#
        let report = await scan(home: home) { _, arguments in
            if arguments.contains("--dry-run") { return "Would delete \(id)" }
            if arguments.starts(with: ["simctl", "runtime", "match"]) { return #"{"iphoneos27.2":{"chosenRuntimeBuild":"24B8117"}}"# }
            if arguments.starts(with: ["simctl", "runtime", "list"]) { return runtimeJSON }
            if arguments.starts(with: ["simctl", "list"]) { return #"{"devices":{}}"# }
            return nil
        }
        let runtime = try #require(report.items.first { $0.id == "simulator.runtime.\(id)" })
        #expect(runtime.safety == .safe)
        #expect(runtime.action == .run(SystemDataCommand("/usr/bin/xcrun", ["simctl", "runtime", "delete", id])), "deleted by identifier, never by a filter")
    }

    @Test func aSafeRuntimeIsProvedAgainWithSimctlBeforeItGoes() async throws {
        let id = "55C87D17-CC93-4CBF-BD1A-E576F74DFC6B"
        let runtimeJSON = #"{"\#(id)":{"identifier":"\#(id)","deletable":true,"platformIdentifier":"com.apple.platform.iphonesimulator","runtimeIdentifier":"com.apple.CoreSimulator.SimRuntime.iOS-26-0","sizeBytes":8000000000,"state":"Ready","version":"26.0","build":"23A300","lastUsedAt":"2025-01-01T00:00:00Z"}}"#
        func env(devices: String?, dryRun: String? = "Would delete \(id)") -> SystemDataEnvironment {
            SystemDataEnvironment(run: { _, arguments in
                if arguments.contains("--dry-run") { return dryRun }
                if arguments.starts(with: ["simctl", "runtime", "match"]) { return #"{"iphoneos27.2":{"chosenRuntimeBuild":"24B8117"}}"# }
                if arguments.starts(with: ["simctl", "runtime", "list"]) { return runtimeJSON }
                if arguments.starts(with: ["simctl", "list"]) { return devices }
                return nil
            })
        }
        let item = SystemDataItem(id: "simulator.runtime.\(id)", group: .simulators, title: "r", detail: "", safety: .safe, regeneration: .downloadsAgain,
                                  paths: [], sizeBytes: 1, action: .run(SystemDataCommand("/usr/bin/xcrun", ["simctl", "runtime", "delete", id])))
        #expect(await SystemDataReproof.decide(item, env: env(devices: #"{"devices":{}}"#)) == true)
        let booted = #"{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-26-0":[{"udid":"\#(UUID().uuidString)","dataPath":"/x","state":"Booted"}]}}"#
        #expect(await SystemDataReproof.decide(item, env: env(devices: booted)) == false, "a simulator booted since the scan")
        #expect(await SystemDataReproof.decide(item, env: env(devices: #"{"devices":{}}"#, dryRun: "No matching images")) == false)
        #expect(await SystemDataReproof.decide(item, env: env(devices: nil)) == nil, "simctl did not answer")
    }

    @Test func staleDeviceSupportIsProvedAgainAgainstTheDevicesPairedNow() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        for name in ["iPhone19,7 27.0 (24A300)", "iPhone19,7 27.2.1 (24B156)"] {
            try write("Library/Developer/Xcode/iOS DeviceSupport/\(name)/Symbols/dyld", in: home)
        }
        let report = await scan(home: home) { _, arguments in arguments.first == "devicectl" ? Self.devicectl : nil }
        let stale = try #require(report.items.first { $0.id == "xcode.deviceSupport.stale" })
        let now = SystemDataEnvironment(home: home, run: { _, arguments in arguments.first == "devicectl" ? Self.devicectl : nil })
        #expect(await SystemDataReproof.decide(stale, env: now) == true)
        let oldPhone = Self.devicectl.replacingOccurrences(of: "\"27.1\"", with: "\"27.0\"").replacingOccurrences(of: "24A500", with: "24A300")
        #expect(await SystemDataReproof.decide(stale, env: SystemDataEnvironment(home: home, run: { _, _ in oldPhone })) == false,
                "a device on that version was paired since the scan")
        #expect(await SystemDataReproof.decide(stale, env: SystemDataEnvironment(home: home, run: { _, _ in nil })) == nil)
    }

    @Test func hidingAnOldRowKeepsTheRowsItBecameHidden() {
        #expect(SystemDataScanner.isHidden("xcode.deviceSupport.stale", in: ["xcode.deviceSupport"]))
        #expect(SystemDataScanner.isHidden("xcode.archives.superseded", in: ["xcode.archives"]))
        #expect(SystemDataScanner.isHidden("xcode.compilationCache", in: [SystemDataDerivedData.remainderID]))
        #expect(!SystemDataScanner.isHidden("xcode.compilationCache", in: ["xcode.deviceSupport"]))
    }
}

/// A runtime delete would shut a booted simulator down, so it waits until none runs.
@Suite struct SystemDataSimctlRemovalTests {
    private func item(_ arguments: [String], size: Int64 = 8_000_000_000) -> SystemDataItem {
        SystemDataItem(id: "simulator.runtime.x", group: .simulators, title: "Runtime", detail: "", safety: .safe, regeneration: .downloadsAgain,
                       paths: [], sizeBytes: size, action: .run(SystemDataCommand("/usr/bin/xcrun", arguments)))
    }

    @Test func anUnknownSimulatorCountRefusesARuntimeDeleteButNotOtherCommands() async {
        let remover = SystemDataRemover(runCommand: { _, _ in (0, "") }, bootedSimulatorCount: { nil }, freeSpace: { nil }, reprove: { _ in true })
        let runtime = await remover.remove([item(["simctl", "runtime", "delete", "ABC"])], mode: .deletePermanently, administratorPrompt: nil).first
        #expect(runtime?.status == .skipped && runtime?.error == SystemDataRemovalError.simulatorsOpenForRuntime.localizedDescription)
        let other = await remover.remove([item(["simctl", "delete", "unavailable"])], mode: .deletePermanently, administratorPrompt: nil).first
        #expect(other?.status == .removed)
    }

    @Test func aRuntimeIsNotDeletedUnderABootedSimulator() async {
        let remover = SystemDataRemover(runCommand: { _, _ in (0, "") }, bootedSimulatorCount: { 1 }, reprove: { _ in true })
        let outcome = await remover.remove([item(["simctl", "runtime", "delete", "X"])], mode: .deletePermanently, administratorPrompt: nil).first
        #expect(outcome?.error == SystemDataRemovalError.simulatorsOpenForRuntime.localizedDescription)
    }
}
