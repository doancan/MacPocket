import Foundation
import Testing
@testable import MacPocketCore

/// Data the Developer page removes is shown in Disk Temizleyici with its size and a link, never offered there
/// (ADR 0016): simulator device data, and the old copy of a tool moved to the developer disk.
@Suite struct SystemDataDeveloperManagedTests {
    private func makeHome() throws -> URL {
        let base = try #require(existingCanonicalPath(FileManager.default.temporaryDirectory))
        let url = URL(fileURLWithPath: base).appending(path: "developer-managed-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func write(_ relative: String, in home: URL, bytes: Int = 200_000) throws {
        let file = home.appending(path: relative)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: bytes).write(to: file)
    }

    private func scan(home: URL, keptOldCopies: [String] = [],
                      run: @escaping SystemDataEnvironment.CommandRunner = { _, _ in nil }) async -> SystemDataReport {
        let temp = home.appending(path: "tmp", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        var environment = SystemDataEnvironment(home: home, systemRoot: home.appending(path: "system"), temporaryDirectory: temp, run: run,
                                                installedAppName: { _ in nil }, capacity: { nil })
        environment.keptOldCopies = { keptOldCopies }
        var report: SystemDataReport?
        for await event in SystemDataScanner(environment: environment, maximumDuration: 60).scan() {
            if case .finished(let finished) = event { report = finished }
        }
        return report ?? SystemDataReport(scannedAt: Date(), items: [], totalBytes: 0, freeBytes: 0, purgeableBytes: 0, complete: false)
    }

    private func item(_ id: String, paths: [String] = [], safety: SystemDataSafety = .safe, action: SystemDataAction) -> SystemDataItem {
        SystemDataItem(id: id, group: .packages, title: id, detail: "", safety: safety, regeneration: .rebuildsLocally,
                       paths: paths, sizeBytes: 1_000, action: action)
    }

    private func entry(_ tool: DeveloperStorageTool, at location: String, phase: DeveloperStorageEntry.Phase = .active,
                       oldCopyRemoved: Bool = false) -> DeveloperStorageEntry {
        DeveloperStorageEntry(tool: tool, originalValue: nil, originalLocation: location, relativePath: tool.rawValue,
                              appliedValue: "/Volumes/Fast/MacPocket Developer/\(tool.rawValue)", phase: phase, dataCopied: false,
                              oldCopyRemoved: oldCopyRemoved, movedAt: Date(timeIntervalSince1970: 0))
    }

    // MARK: Simulators

    @Test func simulatorDeviceDataIsMeasuredButLeftToTheDeveloperPage() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let devices = #"{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-27-0":[{"udid":"AC3F48EB-2EDE-4471-8EAE-538698A57971","name":"iPhone","dataPath":"/x","dataPathSize":4000000000,"isAvailable":true,"state":"Shutdown"}]}}"#
        let report = await scan(home: home) { _, arguments in arguments.starts(with: ["simctl", "list"]) ? devices : nil }
        let row = try #require(report.items.first { $0.id == "simulator.devices" })
        #expect(row.sizeBytes == 4_000_000_000, "the size still counts in the totals")
        #expect(!row.isRemovable && row.safety == .manual && row.managedBy == .developerSimulators)
        #expect(report.reviewBytes == 0 && report.safeBytes == 0, "nothing here offers to erase every simulator")
    }

    @Test func unavailableDevicesHaveARowAtAnySize() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let devices = #"{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-18-0":[{"udid":"AC3F48EB-2EDE-4471-8EAE-538698A57971","name":"Old","dataPath":"/x","dataPathSize":0,"isAvailable":false,"state":"Shutdown"}]}}"#
        let report = await scan(home: home) { _, arguments in arguments.starts(with: ["simctl", "list"]) ? devices : nil }
        let row = try #require(report.items.first { $0.id == SystemDataScanner.unavailableSimulatorsID },
                               "this row is the only way MacPocket removes these devices")
        #expect(row.isRemovable && row.managedBy == nil && row.title == SystemDataScanner.unavailableSimulatorsTitle)
        #expect(row.action == .run(SystemDataCommand("/usr/bin/xcrun", ["simctl", "delete", "unavailable"])))
    }

    @Test func aSavedEraseEverySimulatorRowComesBackShownOnly() {
        let saved = SystemDataItem(id: "simulator.devices", group: .simulators, title: "Sim", detail: "", safety: .review,
                                   regeneration: .doesNotReturn, paths: [], sizeBytes: 5,
                                   action: .run(SystemDataCommand("/usr/bin/xcrun", ["simctl", "erase", "all"])))
        let report = SystemDataReport(scannedAt: Date(), items: [saved], totalBytes: 5, freeBytes: 0, purgeableBytes: 0, complete: true)
        let restored = report.restored(hidden: [], keptPaths: []).items.first
        #expect(restored?.isRemovable == false && restored?.managedBy == .developerSimulators && restored?.sizeBytes == 5)
    }

    @Test func theRemoverRefusesAnEraseEverySimulatorRowFromAnOlderReport() async {
        let calls = Calls()
        let remover = SystemDataRemover(runCommand: { _, _ in calls.add(); return (0, "") }, bootedSimulatorCount: { 0 },
                                        reprove: { _ in true }, keptOldCopies: { [] })
        let saved = item("simulator.devices", safety: .review, action: .run(SystemDataCommand("/usr/bin/xcrun", ["simctl", "erase", "all"])))
        let outcome = await remover.remove([saved], mode: .deletePermanently, administratorPrompt: nil).first
        #expect(calls.count == 0)
        #expect(outcome?.status == .skipped && outcome?.error == SystemDataRemovalError.managedByDeveloper.localizedDescription)
    }

    @Test func deletingUnavailableDevicesDoesNotWaitForBootedSimulators() async {
        let calls = Calls()
        let remover = SystemDataRemover(runCommand: { _, _ in calls.add(); return (0, "") }, bootedSimulatorCount: { 3 },
                                        reprove: { _ in true }, keptOldCopies: { [] })
        let row = item("simulator.unavailable", action: .run(SystemDataCommand("/usr/bin/xcrun", ["simctl", "delete", "unavailable"])))
        let outcome = await remover.remove([row], mode: .deletePermanently, administratorPrompt: nil).first
        #expect(calls.count == 1 && outcome?.succeeded == true)
    }

    // MARK: Old copies of moved tools

    @Test func anOldCopyIsShownWithItsSizeButNotOffered() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try write(".npm/_cacache/index", in: home)
        let report = await scan(home: home, keptOldCopies: [home.appending(path: ".npm").path])
        let row = try #require(report.items.first { $0.id == "pkg.npm" })
        #expect(row.sizeBytes > 0 && !row.isRemovable && row.managedBy == .developerStorageLocation)
        #expect(report.safeBytes == 0, "automation and Free Up count only what Disk Temizleyici removes")
    }

    @Test func withoutAMoveTheSameFolderIsAnOrdinarySafeRow() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try write(".npm/_cacache/index", in: home)
        let report = await scan(home: home)
        let row = try #require(report.items.first { $0.id == "pkg.npm" })
        #expect(row.isRemovable && row.safety == .safe && row.managedBy == nil)
    }

    @Test func aSavedReportHonoursAMoveMadeAfterIt() {
        let saved = item("pkg.npm", paths: ["/Users/a/.npm/_cacache"], action: .removeContents)
        let report = SystemDataReport(scannedAt: Date(), items: [saved], totalBytes: 1, freeBytes: 0, purgeableBytes: 0, complete: true)
        let restored = report.restored(hidden: [], keptPaths: [], keptOldCopies: ["/Users/a/.npm"], pathExists: { _ in true }).items
        #expect(restored.first?.managedBy == .developerStorageLocation && restored.first?.isRemovable == false)
    }

    @Test func theRemoverReadsTheOldCopiesAtRemovalAndLeavesThemAlone() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try write(".npm/_cacache/index", in: home)
        let cache = home.appending(path: ".npm/_cacache").path
        let remover = SystemDataRemover(reprove: { _ in true }, keptOldCopies: { [home.appending(path: ".npm").path] })
        let row = item("pkg.npm", paths: [cache], action: .removeContents)
        let outcome = await remover.remove([row], mode: .deletePermanently, administratorPrompt: nil).first
        #expect(outcome?.status == .skipped && outcome?.error == SystemDataRemovalError.managedByDeveloper.localizedDescription)
        #expect(FileManager.default.fileExists(atPath: cache + "/index"), "the moved tool's old copy is untouched")
    }

    @Test func onlyOldCopiesStillManagedAreKept() {
        let record = DeveloperStorageRecord(volumeUUID: "U", volumeName: "Fast", entries: [
            entry(.npmCache, at: "/Users/a/.npm"),
            entry(.xcodeDerivedData, at: "/Users/a/Library/Developer/Xcode/DerivedData", phase: .fallback),
            entry(.homebrewCache, at: "/Users/a/Library/Caches/Homebrew", oldCopyRemoved: true),
            entry(.goBuildCache, at: "/Users/a/Library/Caches/go-build", phase: .changedElsewhere),
        ])
        #expect(record.keptOldCopies == ["/Users/a/.npm", "/Users/a/Library/Developer/Xcode/DerivedData"])
        let other = DeveloperStorageRecord(volumeUUID: "U", volumeName: "Fast", entries: [entry(.ollamaModels, at: "/Users/a/.ollama/models")])
        let context = DeveloperStorageContext(home: "/Users/a")
        #expect(DeveloperStorageRecordStore.keptOldCopies(in: [.success(record), .success(other), .success(nil)], context: context).count == 3,
                "both builds' records count")
    }

    @Test func aFallbackKeepsTheOldLocationEvenAfterTheOldCopyWasDeleted() {
        var fellBack = entry(.ollamaModels, at: "/Users/a/.ollama/models", oldCopyRemoved: true)
        fellBack.lastFallbackAt = Date(timeIntervalSince1970: 10)
        let record = DeveloperStorageRecord(volumeUUID: "U", volumeName: "Fast", entries: [
            fellBack, entry(.huggingFaceHub, at: "/Users/a/.cache/huggingface/hub", phase: .fallback, oldCopyRemoved: true),
        ])
        #expect(record.keptOldCopies == ["/Users/a/.ollama/models", "/Users/a/.cache/huggingface/hub"],
                "data written there while the drive was away may exist nowhere else")
    }

    @Test func anUnreadableRecordKeepsEveryLocationAToolCanBeMovedFrom() {
        struct Unreadable: Error {}
        let context = DeveloperStorageContext(home: "/Users/a")
        let kept = DeveloperStorageRecordStore.keptOldCopies(in: [.success(nil), .failure(Unreadable())], context: context)
        #expect(kept.contains("/Users/a/Library/Developer/Xcode/DerivedData") && kept.contains("/Users/a/.npm"))
        #expect(kept.count == DeveloperStorageTool.allCases.count - 1, "Docker is never moved, so its disk image is not held back")
    }

    private final class Calls: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        func add() { lock.withLock { value += 1 } }
        var count: Int { lock.withLock { value } }
    }
}
