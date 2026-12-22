import Foundation
import Testing
@testable import MacPocketCore
import MacPocketTestSupport

@Suite struct SystemDataHistoryTests {
    private static let gb: Int64 = 1_000_000_000
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func report(day: Int, groupGB: [SystemDataGroup: Int64], id: (SystemDataGroup) -> String = { "item-\($0.rawValue)" }) -> SystemDataReport {
        let items = groupGB.map { group, size in
            SystemDataItem(id: id(group), group: group, title: id(group), detail: "", safety: .safe, regeneration: .rebuildsLocally,
                           paths: ["/x"], sizeBytes: size * Self.gb, action: .removeFolder)
        }
        return SystemDataReport(scannedAt: start.addingTimeInterval(Double(day) * 86_400), items: items,
                                totalBytes: 0, freeBytes: 0, purgeableBytes: 0, complete: true)
    }

    private func history(_ sizes: [Int64], group: SystemDataGroup = .xcode) -> SystemDataHistory {
        var history = SystemDataHistory()
        for (day, size) in sizes.enumerated() { history.record(report(day: day, groupGB: [group: size])) }
        return history
    }

    @Test func growthNeedsFiftyPercentAndTwoGigabytesOverTheMedian() {
        let history = history([10, 10, 10, 10, 10, 16])
        let alerts = history.growthAlerts()
        #expect(alerts.count == 1)
        #expect(alerts.first?.group == .xcode)
        #expect(alerts.first?.growthBytes == 6 * Self.gb)
    }

    @Test func smallOrSlowGrowthStaysQuiet() {
        #expect(history([10, 10, 10, 10, 10, 11]).growthAlerts().isEmpty)
        #expect(history([1, 1, 1, 1, 1, 2]).growthAlerts().isEmpty)
        #expect(history([100, 100, 100, 100, 100, 130]).growthAlerts().isEmpty)
    }

    @Test func tooFewScansNeverAlert() {
        #expect(history([10, 10, 30]).growthAlerts().isEmpty)
    }

    @Test func aGroupSpeaksAgainOnlyAfterAnotherTwoGigabytes() throws {
        var history = history([10, 10, 10, 10, 10, 16])
        history.markAlerted(try #require(history.growthAlerts().first))
        history.record(report(day: 6, groupGB: [.xcode: 17]))
        #expect(history.growthAlerts().isEmpty)
        history.record(report(day: 7, groupGB: [.xcode: 19]))
        #expect(history.growthAlerts().count == 1)
    }

    @Test func trendReturnsTheLastSizesOldestFirst() {
        let history = history([1, 2, 3, 4])
        #expect(history.trend(forItem: "item-xcode", limit: 3) == [2, 3, 4].map { $0 * Self.gb })
        #expect(history.trend(forItem: "unknown").isEmpty)
    }

    @Test func changeComparesWithTheNewestScanOldEnough() {
        let history = history([1, 2, 3, 4, 5, 6, 7, 8, 9])
        let now = start.addingTimeInterval(8 * 86_400)
        #expect(history.change(forItem: "item-xcode", currentBytes: 9 * Self.gb, overDays: 7, now: now) == 7 * Self.gb)
        #expect(history.change(forItem: "item-xcode", currentBytes: 9 * Self.gb, overDays: 30, now: now) == nil)
    }

    @Test func deletedItemsThatRegrowAreReported() {
        var history = SystemDataHistory()
        history.recordDeletion(.init(date: start, itemID: "item-xcode", title: "DerivedData", bytes: 12 * Self.gb, paths: ["/x"]))
        history.recordDeletion(.init(date: start, itemID: "item-logs", title: "Logs", bytes: 12 * Self.gb, paths: ["/y"]))
        let now = report(day: 5, groupGB: [.xcode: 9, .logs: 1])
        let returned = history.returnedItems(current: now.items, now: now.scannedAt)
        #expect(returned.map(\.itemID) == ["item-xcode"])
    }

    @Test func oldRecordsAreDroppedAndTheCountIsBounded() {
        var history = SystemDataHistory()
        history.record(report(day: 0, groupGB: [.xcode: 1]))
        history.record(report(day: 400, groupGB: [.xcode: 1]))
        #expect(history.scans.count == 1)
        for day in 401..<(401 + SystemDataHistory.maximumScans + 20) { history.record(report(day: day, groupGB: [.xcode: 1])) }
        #expect(history.scans.count <= SystemDataHistory.maximumScans)
    }

    @Test func medianHandlesEvenAndOddCounts() {
        #expect(SystemDataHistory.median([3, 1, 2]) == 2)
        #expect(SystemDataHistory.median([4, 1, 2, 3]) == 2)
        #expect(SystemDataHistory.median([]) == 0)
    }

    /// Safety levels and owning apps change between versions; a report saved by another catalog is not
    /// shown, since its rows could be offered with yesterday's rules.
    @Test func aSavedReportIsOnlyRestoredByTheCatalogThatWroteIt() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "system-data-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = SystemDataHistoryStore(url: folder.appending(path: "history.json"))
        let saved = report(day: 0, groupGB: [.xcode: 3])
        try await store.saveLastReport(saved)
        #expect(await store.loadLastReport() == saved)

        let reportFile = folder.appending(path: "history-last-report.json")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(saved).write(to: reportFile)
        #expect(await store.loadLastReport() == nil, "a report from before the stamp")

        let stamped = try JSONSerialization.jsonObject(with: encoder.encode(saved))
        try JSONSerialization.data(withJSONObject: ["catalogRevision": "another", "report": stamped]).write(to: reportFile)
        #expect(await store.loadLastReport() == nil, "a report from another catalog")
    }

    @Test func restoringASavedReportDropsRowsThatReachAKeptPath() {
        func row(_ id: String, _ path: String) -> SystemDataItem {
            SystemDataItem(id: id, group: .packages, title: id, detail: "", safety: .safe, regeneration: .rebuildsLocally,
                           paths: [path], sizeBytes: 1, action: .removeFolder)
        }
        let saved = SystemDataReport(scannedAt: start, items: [row("holds", "/u/Caches"), row("inside", "/u/Kept/sub"), row("other", "/u/Other")],
                                     totalBytes: 0, freeBytes: 0, purgeableBytes: 0, complete: true)
        let restored = saved.restored(hidden: [], keptPaths: ["/u/Caches/precious", "/u/Kept"], pathExists: { _ in true })
        #expect(restored.items.map(\.id) == ["other"])
    }

    @Test func storePersistsAndEraseRemovesTheFile() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "system-data-\(UUID().uuidString)/history.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = SystemDataHistoryStore(url: url)
        let saved = report(day: 0, groupGB: [.xcode: 3])
        _ = try await store.update { $0.record(saved) }
        #expect(FileManager.default.fileExists(atPath: url.path))
        #expect(await SystemDataHistoryStore(url: url).load().scans.count == 1)
        try await store.erase()
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(await store.load().scans.isEmpty)
    }

    /// The page, the automatic scan and Shortcuts each hold a store on the same file: one that read the file
    /// earlier must not write back over what another wrote since.
    @Test func aStoreKeepsWhatAnotherStoreWroteToTheSameFile() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "system-data-\(UUID().uuidString)/history.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let page = SystemDataHistoryStore(url: url), automation = SystemDataHistoryStore(url: url)
        _ = await page.load()
        let alert = SystemDataGrowthAlert(group: .xcode, currentBytes: 16 * Self.gb, medianBytes: 10 * Self.gb)
        let deletion = SystemDataDeletionRecord(date: start, itemID: "item-xcode", title: "Xcode", bytes: 3 * Self.gb, paths: ["/x"])
        _ = try await automation.update {
            $0.record(report(day: 0, groupGB: [.xcode: 16]))
            $0.recordDeletion(deletion)
            $0.markAlerted(alert)
        }
        _ = try await page.update { $0.record(report(day: 1, groupGB: [.xcode: 13])) }

        let saved = await SystemDataHistoryStore(url: url).load()
        #expect(saved.scans.map(\.date) == [start, start.addingTimeInterval(86_400)])
        #expect(saved.deletions == [deletion])
        #expect(saved.lastAlertBytes == ["xcode": 16 * Self.gb])
    }

    /// Switching "remember what changed" off on the page must not leave a copy in another store that comes back
    /// with its next write.
    @Test func erasedHistoryStaysErasedForEveryStoreOnTheFile() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "system-data-\(UUID().uuidString)/history.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let page = SystemDataHistoryStore(url: url), automation = SystemDataHistoryStore(url: url)
        _ = try await page.update { $0.record(report(day: 0, groupGB: [.xcode: 3])) }
        _ = await automation.load()
        try await page.erase()
        _ = try await automation.update { $0.record(report(day: 1, groupGB: [.xcode: 4])) }

        #expect(await SystemDataHistoryStore(url: url).load().scans.map(\.date) == [start.addingTimeInterval(86_400)])
    }

    @Test func concurrentWritesFromSeveralStoresAreAllKept() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "system-data-\(UUID().uuidString)/history.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let stores = [SystemDataHistoryStore(url: url), SystemDataHistoryStore(url: url)]
        let records = (0..<20).map { SystemDataDeletionRecord(date: start, itemID: "item-\($0)", title: "\($0)", bytes: 1, paths: []) }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for (index, record) in records.enumerated() {
                group.addTask { _ = try await stores[index % stores.count].update { $0.recordDeletion(record) } }
            }
            try await group.waitForAll()
        }

        #expect(Set(await SystemDataHistoryStore(url: url).load().deletions.map(\.itemID)) == Set(records.map(\.itemID)))
    }

    @Test func theLastReportIsKeptBesideTheHistoryAndErasedWithIt() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "system-data-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SystemDataHistoryStore(url: directory.appending(path: "history.json"))
        #expect(await store.loadLastReport() == nil)
        let saved = report(day: 2, groupGB: [.xcode: 3, .packages: 1])
        try await store.saveLastReport(saved)
        #expect(await SystemDataHistoryStore(url: directory.appending(path: "history.json")).loadLastReport() == saved)
        #expect(await SystemDataHistoryStore(url: directory.appending(path: "other.json")).loadLastReport() == nil,
                "each history file has its own report")
        try await store.erase()
        #expect(await store.loadLastReport() == nil)
        #expect((try? FileManager.default.contentsOfDirectory(atPath: directory.path))?.isEmpty ?? true)
    }

    @Test func aDamagedReportIsNoReport() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "system-data-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data("{broken".utf8).write(to: directory.appending(path: "history-last-report.json"))
        #expect(await SystemDataHistoryStore(url: directory.appending(path: "history.json")).loadLastReport() == nil)
    }

    @Test func aRestoredReportDropsGoneAndHiddenRows() {
        func item(_ id: String, _ paths: [String]) -> SystemDataItem {
            SystemDataItem(id: id, group: .packages, title: id, detail: "", safety: .safe, regeneration: .downloadsAgain,
                           paths: paths, sizeBytes: 1, action: paths.isEmpty ? .run(SystemDataCommand("/usr/bin/true")) : .removeContents)
        }
        let saved = SystemDataReport(scannedAt: start, items: [item("kept", ["/a", "/b"]), item("gone", ["/gone"]), item("partly", ["/a", "/gone"]),
                                                               item("hidden", ["/a"]), item("docker.images", []), item("xcode.derivedData.App-x", ["/a"])],
                                     totalBytes: 9, freeBytes: 3, purgeableBytes: 1, complete: true, unreadablePlaces: 2)
        let restored = saved.restored(hidden: ["hidden", "xcode.derivedData"], keptPaths: []) { $0 != "/gone" }
        #expect(restored.items.map(\.id) == ["kept", "docker.images"])
        #expect(restored.scannedAt == saved.scannedAt && restored.freeBytes == 3 && restored.unreadablePlaces == 2)
    }

    @Test func aDamagedFileStartsAnEmptyHistory() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "system-data-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "history.json")
        try Data("{broken".utf8).write(to: url)
        #expect(await SystemDataHistoryStore(url: url).load().scans.isEmpty)
    }

    /// A history that cannot be read (damaged, or written by a newer version) is shown as empty but never
    /// written over, or the records it holds would be lost.
    @Test func aChangeNeverOverwritesAHistoryThatCannotBeRead() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "system-data-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "history.json")
        let stored = Data("{broken".utf8)
        try stored.write(to: url)
        let store = SystemDataHistoryStore(url: url)
        let scan = report(day: 0, groupGB: [.xcode: 3])

        await #expect(throws: SystemDataHistoryError.self) { _ = try await store.update { $0.record(scan) } }
        #expect(try Data(contentsOf: url) == stored)
    }
}

@Suite struct SystemDataSummaryTests {
    private let summary = SystemDataSummary(date: Date(timeIntervalSince1970: 1_800_000_000), systemDataBytes: 41_000_000_000,
                                            safeBytes: 3_000_000_000, freeBytes: 167_000_000_000, purgeableBytes: 7_000_000_000)

    @Test func theMenuBarStyleDecidesWhatIsShownBesideTheIcon() {
        #expect(SystemDataMenuBarStyle.off.title(for: summary) == nil && !SystemDataMenuBarStyle.off.showsItem)
        #expect(SystemDataMenuBarStyle.icon.title(for: summary) == nil && SystemDataMenuBarStyle.icon.showsItem)
        #expect(SystemDataMenuBarStyle.systemData.title(for: summary) == 41_000_000_000.formatted(.byteCount(style: .file, spellsOutZero: false)))
        #expect(SystemDataMenuBarStyle.freeSpace.title(for: summary) == Int64(167_000_000_000).formatted(.byteCount(style: .file, spellsOutZero: false)))
        #expect(SystemDataMenuBarStyle.systemData.title(for: nil) == nil, "nothing is shown before the first scan")
    }

    @Test func theSummaryPersistsAndTheStyleDefaultsToOff() throws {
        let store = try TemporaryDefaults()
        defer { #expect(throws: Never.self) { try store.remove() } }
        let defaults = store.defaults
        #expect(SystemDataSummary.load(from: defaults) == nil)
        #expect(SystemDataMenuBarStyle.load(from: defaults) == .off)
        summary.save(to: defaults)
        #expect(SystemDataSummary.load(from: defaults) == summary)
        defaults.set("systemData", forKey: SystemDataMenuBarStyle.key)
        #expect(SystemDataMenuBarStyle.load(from: defaults) == .systemData)
        defaults.set("garbage", forKey: SystemDataMenuBarStyle.key)
        #expect(SystemDataMenuBarStyle.load(from: defaults) == .off)
    }
}
