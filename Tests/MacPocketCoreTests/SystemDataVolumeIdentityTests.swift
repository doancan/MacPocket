import Foundation
import Testing
@testable import MacPocketCore

/// A row is tied to the drive its folders were on when scanned.
@Suite struct SystemDataVolumeIdentityTests {
    private func fixture() throws -> URL {
        let base = try #require(existingCanonicalPath(FileManager.default.temporaryDirectory))
        let url = URL(fileURLWithPath: base).appending(path: "system-data-volume-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url.appending(path: "node_modules/x"), withIntermediateDirectories: true)
        try Data(count: 1_024).write(to: url.appending(path: "node_modules/x/a.js"))
        return url
    }

    private func row(_ path: String, volumeIDs: [String]?) -> SystemDataItem {
        SystemDataItem(id: "project.\(path)", group: .projects, title: "node_modules", detail: "", safety: .review, regeneration: .downloadsAgain,
                       paths: [path], sizeBytes: 1_024, action: .removeFolder, volumeIDs: volumeIDs)
    }

    private func remove(_ item: SystemDataItem, driveNow: String?) async -> SystemDataRemovalOutcome? {
        await SystemDataRemover(runCommand: { _, _ in (0, "") }, volumeID: { _ in driveNow })
            .remove([item], mode: .deletePermanently, administratorPrompt: nil).first
    }

    @Test func aFolderOnAnotherDriveOfTheSameNameStays() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "node_modules").path
        let outcome = await remove(row(folder, volumeIDs: ["DRIVE-A"]), driveNow: "DRIVE-B")
        #expect(outcome?.status == .skipped && outcome?.error == SystemDataRemovalError.driveChanged.localizedDescription)
        #expect(FileManager.default.fileExists(atPath: folder))
    }

    @Test func aDriveThatCannotBeToldKeepsTheFolder() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "node_modules").path
        let outcome = await remove(row(folder, volumeIDs: ["DRIVE-A"]), driveNow: nil)
        #expect(outcome?.status == .skipped && outcome?.error == SystemDataRemovalError.driveNotVerified.localizedDescription)
        #expect(FileManager.default.fileExists(atPath: folder))
    }

    @Test func theSameDriveRemoves() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "node_modules").path
        let outcome = await remove(row(folder, volumeIDs: ["DRIVE-A"]), driveNow: "DRIVE-A")
        #expect(outcome?.status == .removed)
        #expect(!FileManager.default.fileExists(atPath: folder))
    }

    @Test func anOldReportRowOnADriveIsNotTrustedButOneOnTheStartupDiskIs() {
        let external = row("/Volumes/SSD/Projects/app/node_modules", volumeIDs: nil)
        #expect(SystemDataVolumeIdentity.refusal(for: external, volumeID: { _ in "X" }) == .driveNotVerified)
        let home = row("/Users/me/Projects/app/node_modules", volumeIDs: nil)
        #expect(SystemDataVolumeIdentity.refusal(for: home, volumeID: { _ in "X" }) == nil)
    }

    @Test func theScanRecordsTheDriveOfEveryRow() async throws {
        let home = try fixture()
        defer { try? FileManager.default.removeItem(at: home) }
        let devices = home.appending(path: "Library/Developer/Xcode/UserData/Previews/Simulator Devices/X/data")
        try FileManager.default.createDirectory(at: devices, withIntermediateDirectories: true)
        try Data(count: 2_000_000).write(to: devices.appending(path: "a.bin"))
        let temp = home.appending(path: "tmp", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        var environment = SystemDataEnvironment(home: home, systemRoot: home.appending(path: "system"), temporaryDirectory: temp,
                                                run: { _, _ in nil }, capacity: { nil })
        environment.volumeID = { _ in "DRIVE-A" }
        var report: SystemDataReport?
        for await event in SystemDataScanner(environment: environment, maximumDuration: 60).scan() {
            if case .finished(let finished) = event { report = finished }
        }
        let rows = try #require(report?.items.filter { !$0.paths.isEmpty })
        #expect(!rows.isEmpty)
        #expect(rows.allSatisfy { $0.volumeIDs == Array(repeating: "DRIVE-A", count: $0.paths.count) })
    }

    @Test func aReportSavedBeforeDrivesWereRecordedStillReads() throws {
        let old = row("/x", volumeIDs: nil)
        let data = try JSONEncoder().encode(old)
        #expect(!String(decoding: data, as: UTF8.self).contains("volumeIDs"))
        #expect(try JSONDecoder().decode(SystemDataItem.self, from: data) == old)
    }
}
