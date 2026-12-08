import Foundation
import Testing
@testable import MacPocketCore

@Suite struct SystemDataDockerRulesTests {
    private static let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func makeHome() throws -> URL {
        let base = try #require(existingCanonicalPath(FileManager.default.temporaryDirectory))
        let url = URL(fileURLWithPath: base).appending(path: "system-data-docker-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// A sparse file: `apparent` bytes long, with only `written` bytes really stored.
    private func writeSparse(_ relative: String, in home: URL, apparent: UInt64, written: Int) throws {
        let file = home.appending(path: relative)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: written).write(to: file)
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: apparent)
        try handle.close()
    }

    private func scan(home: URL, run: @escaping SystemDataEnvironment.CommandRunner = { _, _ in nil },
                      tools: [String] = []) async -> [SystemDataItem] {
        let temp = home.appending(path: "tmp", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        let environment = SystemDataEnvironment(home: home, systemRoot: home.appending(path: "system"), temporaryDirectory: temp,
                                                toolSearchPaths: tools, run: run, now: { Self.now }, capacity: { nil })
        var items: [SystemDataItem] = []
        for await event in SystemDataScanner(environment: environment, maximumDuration: 60).scan() {
            if case .finished(let report) = event { items = report.items }
        }
        return items
    }

    // MARK: Disk images

    @Test func theDiskImageRowShowsApparentAndRealSizeAndIsNeverRemovable() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try writeSparse("Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw", in: home, apparent: 5_000_000_000, written: 2_000_000)
        let item = try #require(await scan(home: home).first { $0.id == SystemDataScanner.dockerDesktopDiskImageID })
        #expect(item.group == .docker && item.safety == .manual && !item.isRemovable)
        #expect(item.sizeBytes < 5_000_000_000, "real allocated bytes, not the sparse length")
        #expect(item.sizeBytes >= 2_000_000)
        #expect(item.detail.contains(Int64(5_000_000_000).formatted(.byteCount(style: .file))))
        #expect(item.detail.contains(item.sizeBytes.formatted(.byteCount(style: .file))))
        #expect(SystemDataAutoClean.eligible([item], home: home).isEmpty)
    }

    @Test func orbStackDiskImageIsFoundInEitherFolderAndOnlyOnce() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try writeSparse(".orbstack/data/data.img", in: home, apparent: 9_000_000_000, written: 1_000_000)
        try writeSparse("Library/Group Containers/HUAQ24HBR6.dev.orbstack/data/data.img", in: home, apparent: 9_000_000_000, written: 1_000_000)
        let items = await scan(home: home).filter { $0.id == SystemDataScanner.orbStackDiskImageID }
        #expect(items.count == 1)
        #expect(items.first?.isRemovable == false)
    }

    @Test func aSymlinkOrFolderIsNotADiskImage() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(at: home.appending(path: "dir"), withIntermediateDirectories: true)
        try Data(count: 10).write(to: home.appending(path: "real"))
        try FileManager.default.createSymbolicLink(at: home.appending(path: "link"), withDestinationURL: home.appending(path: "real"))
        #expect(SystemDataDockerRules.diskImageSize(atPath: home.appending(path: "dir").path) == nil)
        #expect(SystemDataDockerRules.diskImageSize(atPath: home.appending(path: "link").path) == nil)
        #expect(SystemDataDockerRules.diskImageSize(atPath: home.appending(path: "missing").path) == nil)
    }

    @Test func theContainerFolderHoldingTheDiskImageIsShownNotOfferedWhole() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try writeSparse("Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw", in: home, apparent: 5_000_000_000, written: 2_000_000)
        try Data(count: 220_000_000).write(to: home.appending(path: "Library/Containers/com.docker.docker/Data/other.bin"))
        let items = await scan(home: home)
        let folder = try #require(items.first { $0.id.hasPrefix("other.") && $0.id.hasSuffix("com.docker.docker") })
        #expect(folder.safety == .manual && !folder.isRemovable)
    }
}
