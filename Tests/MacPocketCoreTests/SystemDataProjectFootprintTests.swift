import Foundation
import Testing
@testable import MacPocketCore

@Suite struct SystemDataProjectFootprintTests {
    @Test func aPackageOpenedAsAFolderIsItsOwnProject() {
        #expect(SystemDataDerivedData.projectFolder(workspacePath: "/Users/u/Projects/MacPocket") == "/Users/u/Projects/MacPocket")
        #expect(SystemDataDerivedData.projectFolder(workspacePath: "/Users/u/P/App/App.xcodeproj") == "/Users/u/P/App")
        #expect(SystemDataDerivedData.projectFolder(workspacePath: "/Users/u/P/App/App.xcworkspace") == "/Users/u/P/App")
    }

    @Test func onlyAMissingPathIsGone() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "system-data-gone-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(!SystemDataDerivedData.pathIsGone(folder.path))
        #expect(SystemDataDerivedData.pathIsGone(folder.appending(path: "missing").path))
        let unplugged = "/Volumes/MacPocket-\(UUID().uuidString)/App"
        #expect(SystemDataDerivedData.pathIsGone(unplugged) && !SystemDataDerivedData.projectIsGone(unplugged),
                "a project on a drive that isn't plugged in is unknown, not gone")
    }

    @Test func hidingAnOldCombinedRowKeepsHidingTheRowsItBecame() {
        #expect(SystemDataScanner.isHidden("ai.huggingface.models--org--x", in: ["ai.huggingface"]))
        #expect(SystemDataScanner.isHidden("xcode.derivedData.App-abc", in: ["xcode.derivedData"]))
        #expect(!SystemDataScanner.isHidden("ai.huggingfaceX", in: ["ai.huggingface"]))
        #expect(!SystemDataScanner.isHidden("xcode.derivedData.App-abc", in: []))
    }

    @Test func hidingTheSharedDerivedDataRowLeavesEveryProjectRow() {
        let shared = SystemDataDerivedData.remainderID
        let project = SystemDataDerivedData.projectIDPrefix + "App-\(hash)"
        #expect(SystemDataScanner.isHidden(shared, in: [shared]))
        #expect(!SystemDataScanner.isHidden(project, in: [shared]))
        // The single DerivedData row of older versions covered both the projects and the shared caches.
        #expect(SystemDataScanner.isHidden(project, in: ["xcode.derivedData"]))
        #expect(SystemDataScanner.isHidden(shared, in: ["xcode.derivedData"]))
    }

    @Test func aCardIsNamedAfterItsXcodeProjectNotItsFolder() {
        let item = SystemDataItem(id: "xcode.derivedData.Purlay-abcdefghijklmnopqrstuvwxyzab", group: .xcode, title: "Purlay · DerivedData",
                                  detail: "", safety: .safe, regeneration: .rebuildsLocally, paths: ["/d"], sizeBytes: 10,
                                  lastActivity: nil, action: .removeFolder, projectPath: "/p/Apps")
        let cards = SystemDataProjectGrouping.footprints(items: [item]) { _ in true }
        #expect(cards.first?.name == "Purlay")
    }

    private let hash = "abcdefghijklmnopqrstuvwxyzab"

    // MARK: info.plist and folder names

    private func plist(_ entries: [String: Any]) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: entries, format: .xml, options: 0)
    }

    @Test func onlyProjectFoldersCarryAProjectName() {
        #expect(SystemDataDerivedData.projectName(folderName: "MacPocket-\(hash)") == "MacPocket")
        #expect(SystemDataDerivedData.projectName(folderName: "My-App-\(hash)") == "My-App")
        for shared in ["ModuleCache.noindex", "SymbolCache.noindex", "Logs", "App-abc", "App-\(hash.uppercased())", "-\(hash)"] {
            #expect(SystemDataDerivedData.projectName(folderName: shared) == nil, "\(shared)")
        }
    }

    @Test func workspacePathComesFromTheInfoPlist() throws {
        let data = try plist(["WorkspacePath": "/Users/me/Projects/App/App.xcodeproj", "LastAccessedDate": Date()])
        let path = try #require(SystemDataDerivedData.workspacePath(infoPlist: data))
        #expect(path == "/Users/me/Projects/App/App.xcodeproj")
        #expect(SystemDataDerivedData.projectFolder(workspacePath: path) == "/Users/me/Projects/App")
        #expect(SystemDataDerivedData.workspacePath(infoPlist: Data("not a plist".utf8)) == nil)
        #expect(SystemDataDerivedData.workspacePath(infoPlist: try plist(["Other": 1])) == nil)
        #expect(SystemDataDerivedData.workspacePath(infoPlist: try plist(["WorkspacePath": "relative/App.xcodeproj"])) == nil)
    }

    @Test func aWorkspaceOnAnUnmountedVolumeIsNotCalledOrphaned() {
        #expect(SystemDataDerivedData.isOrphaned(workspacePath: "/Users/me/Gone/App.xcodeproj", exists: { _ in false }))
        #expect(!SystemDataDerivedData.isOrphaned(workspacePath: "/Users/me/App/App.xcodeproj", exists: { _ in true }))
        #expect(!SystemDataDerivedData.isOrphaned(workspacePath: "/Volumes/Work/App/App.xcodeproj", exists: { _ in false }))
        #expect(SystemDataDerivedData.isOrphaned(workspacePath: "/Volumes/Work/App/App.xcodeproj", exists: { $0 == "/Volumes/Work" }))
    }

    // MARK: Scanning a temporary home

    private func makeHome() throws -> URL {
        let base = try #require(existingCanonicalPath(FileManager.default.temporaryDirectory))
        let url = URL(fileURLWithPath: base).appending(path: "system-data-footprint-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func write(_ relative: String, in root: URL, _ data: Data = Data(count: 50_000)) throws {
        let file = root.appending(path: relative)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file)
    }

    private func scanDerivedData(home: URL) async -> [SystemDataItem] {
        let env = SystemDataEnvironment(home: home, systemRoot: home, temporaryDirectory: home.appending(path: "tmp"),
                                        run: { _, _ in nil }, capacity: { nil })
        return await SystemDataScanner.derivedDataItems(env: env, control: StorageScanControl(maximumDuration: 30, maximumEntries: 1_000_000),
                                                        links: HardLinkRegistry(), completeness: ScanCompleteness())
    }

    @Test func eachProjectFolderIsItsOwnSafeRowAndOrphansSayTheProjectIsGone() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let derived = "Library/Developer/Xcode/DerivedData"
        let live = home.appending(path: "Projects/Live")
        try FileManager.default.createDirectory(at: live.appending(path: "Live.xcodeproj"), withIntermediateDirectories: true)
        try write("\(derived)/Live-\(hash)/Build/a.o", in: home, Data(count: 200_000))
        try write("\(derived)/Live-\(hash)/info.plist", in: home, try plist(["WorkspacePath": live.appending(path: "Live.xcodeproj").path]))
        try write("\(derived)/Gone-\(hash)/Build/b.o", in: home, Data(count: 100_000))
        try write("\(derived)/Gone-\(hash)/info.plist", in: home, try plist(["WorkspacePath": home.appending(path: "Projects/Gone/Gone.xcworkspace").path]))
        try write("\(derived)/Plain-\(hash)/Build/c.o", in: home)
        try write("\(derived)/Plain-\(hash)/info.plist", in: home, Data("garbage".utf8))

        let items = await scanDerivedData(home: home)
        let byTitle = Dictionary(uniqueKeysWithValues: items.map { ($0.title, $0) })
        let liveItem = try #require(byTitle["Live · DerivedData"])
        #expect(liveItem.projectPath == live.path && liveItem.safety == .safe && liveItem.action == .removeFolder)
        #expect(liveItem.sizeBytes >= 200_000 && !liveItem.detail.contains("artık proje yok"))
        let goneItem = try #require(byTitle["Gone · DerivedData"])
        #expect(goneItem.projectPath == home.appending(path: "Projects/Gone").path && goneItem.safety == .safe)
        #expect(goneItem.detail.hasPrefix("Bu konumda artık proje yok"))
        let plain = try #require(byTitle["Plain · DerivedData"])
        #expect(plain.projectPath == nil && plain.safety == .safe)
    }

    @Test func sharedFoldersStayOneRowAndNothingIsCountedTwice() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let derived = "Library/Developer/Xcode/DerivedData"
        try write("\(derived)/App-\(hash)/Build/a.o", in: home, Data(count: 300_000))
        try write("\(derived)/ModuleCache.noindex/x.pcm", in: home, Data(count: 120_000))
        try write("\(derived)/SymbolCache.noindex/y", in: home, Data(count: 80_000))

        let items = await scanDerivedData(home: home)
        let rest = try #require(items.first { $0.id == SystemDataDerivedData.remainderID })
        #expect(rest.title == "DerivedData" && rest.projectPath == nil && rest.paths.count == 2)
        #expect(rest.paths.allSatisfy { !$0.contains("App-") })
        let project = try #require(items.first { $0.title == "App · DerivedData" })
        #expect(items.count == 2 && Set(project.paths).isDisjoint(with: rest.paths))

        let whole = DirectorySizer.measure(home.appending(path: derived).path,
                                           control: StorageScanControl(maximumDuration: 30, maximumEntries: 1_000_000), links: HardLinkRegistry())
        // The rows split the folder; together they cannot exceed it.
        #expect(items.reduce(0) { $0 + $1.sizeBytes } <= whole.allocatedBytes)
        #expect(!SystemDataCatalog.probes().contains { $0.locations.contains(SystemDataDerivedData.rootPath) })
    }

    @Test func noDerivedDataFolderMeansNoRows() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        #expect(await scanDerivedData(home: home).isEmpty)
    }

    // MARK: Grouping

    private func item(_ id: String, project: String?, bytes: Int64, daysAgo: Int? = nil, now: Date) -> SystemDataItem {
        SystemDataItem(id: id, group: .projects, title: id, detail: "", safety: .review, regeneration: .rebuildsLocally, paths: ["/x/\(id)"],
                       sizeBytes: bytes, lastActivity: daysAgo.map { now.addingTimeInterval(-Double($0) * 86_400) },
                       action: .removeFolder, projectPath: project)
    }

    @Test func partsOfOneProjectAreGroupedAndDeletedProjectsComeFirst() {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let items = [
            item("big-build", project: "/p/Big", bytes: 900, daysAgo: 5, now: now),
            item("big-derived", project: "/p/Big", bytes: 100, daysAgo: 70, now: now),
            item("small-build", project: "/p/Small", bytes: 50, daysAgo: 1, now: now),
            item("old-derived", project: "/p/Removed", bytes: 10, daysAgo: 90, now: now),
            item("shared", project: nil, bytes: 5_000, now: now),
        ]
        let groups = SystemDataProjectGrouping.footprints(items: items, now: now) { $0 != "/p/Removed" }
        #expect(groups.map(\.name) == ["Removed", "Big", "Small"])
        #expect(groups.map(\.isDeleted) == [true, false, false])
        let big = groups[1]
        #expect(big.bytes == 1_000 && big.items.map(\.id) == ["big-build", "big-derived"] && big.idleDays == 5)
        #expect(groups[0].idleDays == 90)
        #expect(groups.flatMap(\.items).count == 4)
    }

    @Test func deletedProjectsAreOrderedBySizeAmongThemselves() {
        let now = Date()
        let items = [item("a", project: "/p/A", bytes: 1, now: now), item("b", project: "/p/B", bytes: 2, now: now),
                     item("c", project: "/p/C", bytes: 3, now: now)]
        let groups = SystemDataProjectGrouping.footprints(items: items, now: now) { $0 == "/p/A" }
        #expect(groups.map(\.name) == ["C", "B", "A"])
        #expect(SystemDataProjectGrouping.footprints(items: [], now: now) { _ in true }.isEmpty)
    }
}
