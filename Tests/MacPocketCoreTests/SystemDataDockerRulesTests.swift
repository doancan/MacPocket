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

    // MARK: Fake engine

    private static let socket = "/Users/test/.docker/run/docker.sock"
    private static let pin = ["-H", "unix://" + socket]

    private final class Calls: @unchecked Sendable {
        private let lock = NSLock()
        private var lines: [[String]] = []
        func add(_ arguments: [String]) { lock.withLock { lines.append(arguments) } }
        var all: [[String]] { lock.withLock { lines } }
    }

    private static func engineText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS 'x' 'UTC'"
        return formatter.string(from: date).replacingOccurrences(of: "x", with: "+0000")
    }

    private static func isoText(_ date: Date?) -> String {
        guard let date else { return "0001-01-01T00:00:00Z" }
        return ISO8601DateFormatter().string(from: date).replacingOccurrences(of: "Z", with: ".123456789Z")
    }

    private static func hoursAgo(_ hours: Double) -> Date { now.addingTimeInterval(-hours * 3_600) }

    private struct Cache {
        let id: String, hours: Double, bytes: String
        var parent = "", inUse = false, shared = false
        var json: String {
            #"{"ID":"\#(id)","Parent":"\#(parent)","InUse":"\#(inUse)","Shared":"\#(shared)","LastUsedAt":"\#(SystemDataDockerRulesTests.engineText(SystemDataDockerRulesTests.hoursAgo(hours)))","Size":"\#(bytes)"}"#
        }
    }

    private struct Box {
        let id: String, size: String
        var json: String { #"{"ID":"\#(id)\#(String(repeating: "0", count: 52))","Names":"box-\#(id)","Size":"\#(size)","Labels":""}"# }
    }

    /// The same container as `docker inspect` prints it.
    private struct Inspect {
        let id: String, status: String, finishedHoursAgo: Double?, createdHoursAgo: Double
        var line: String {
            "\(id)\(String(repeating: "0", count: 52)) \(status) \(SystemDataDockerRulesTests.isoText(finishedHoursAgo.map(SystemDataDockerRulesTests.hoursAgo))) \(SystemDataDockerRulesTests.isoText(SystemDataDockerRulesTests.hoursAgo(createdHoursAgo))) sha256:img"
        }
    }

    private func usageJSON(cache: [Cache] = [], boxes: [Box] = []) -> String {
        #"{"Images":[],"Containers":[\#(boxes.map(\.json).joined(separator: ","))],"Volumes":[],"BuildCache":[\#(cache.map(\.json).joined(separator: ","))]}"#
    }

    /// A home with an executable `docker`, and a runner that answers by sub-command (after the pinning flags).
    private func scanEngine(home: URL, contextHost: String? = "\"unix://\(Self.socket)\"", usage: String?, inspect: [Inspect]? = [],
                            dangling: String? = "", calls: Calls = Calls()) async throws -> [SystemDataItem] {
        let bin = home.appending(path: "bin", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let docker = bin.appending(path: "docker")
        try Data("#!/bin/sh\n".utf8).write(to: docker)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: docker.path)
        let run: SystemDataEnvironment.CommandRunner = { executable, arguments in
            guard executable == docker.path else { return nil }
            calls.add(arguments)
            if arguments.first == "context" { return contextHost }
            let command = Array(arguments.dropFirst(2))
            switch command.prefix(2).joined(separator: " ") {
            case "system df": return usage
            case "inspect --type": return inspect.map { $0.map(\.line).joined(separator: "\n") }
            case "image ls": return dangling
            default: return nil
            }
        }
        return await scan(home: home, run: run, tools: [bin.path]).filter { $0.group == .docker }
    }

    private func command(_ item: SystemDataItem) -> SystemDataCommand? {
        if case .run(let command) = item.action { command } else { nil }
    }

    // MARK: Endpoint gate

    @Test func onlyALocalUnixSocketIsAnEndpoint() {
        #expect(SystemDataDockerRules.localSocketPath(contextHost: "\"unix:///Users/a/.docker/run/docker.sock\"\n") == "/Users/a/.docker/run/docker.sock")
        #expect(SystemDataDockerRules.localSocketPath(contextHost: "\"tcp://10.0.0.5:2376\"") == nil)
        #expect(SystemDataDockerRules.localSocketPath(contextHost: "\"ssh://me@server\"") == nil)
        #expect(SystemDataDockerRules.localSocketPath(contextHost: "\"unix://relative.sock\"") == nil)
        #expect(SystemDataDockerRules.localSocketPath(contextHost: "\"unix:///a/../etc/x.sock\"") == nil)
        #expect(SystemDataDockerRules.localSocketPath(contextHost: "null") == nil)
        #expect(SystemDataDockerRules.localSocketPath(contextHost: "unix:///no/quotes") == nil)
        #expect(SystemDataDockerRules.localSocketPath(contextHost: nil) == nil)
    }

    @Test func aRemoteOrUnansweredEndpointGetsNoPruneRowsAndNoFurtherCommands() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let usage = usageJSON(cache: [Cache(id: "a", hours: 500, bytes: "1GB")])
        for host in ["\"tcp://10.0.0.5:2376\"", "\"ssh://me@server\"", nil] {
            let calls = Calls()
            let items = try await scanEngine(home: home, contextHost: host, usage: usage, calls: calls)
            #expect(items.isEmpty)
            #expect(calls.all.count == 1 && calls.all[0].first == "context", "nothing else is asked of an engine that may not be local")
        }
    }

    @Test func everyGeneratedCommandIsPinnedToTheSocket() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let usage = usageJSON(cache: [Cache(id: "a", hours: 500, bytes: "1GB"), Cache(id: "b", hours: 5, bytes: "2GB")], boxes: [Box(id: "aaaaaaaaaaaa", size: "10kB")])
        let items = try await scanEngine(home: home, usage: usage, inspect: [Inspect(id: "aaaaaaaaaaaa", status: "exited", finishedHoursAgo: 100, createdHoursAgo: 200)],
                                         dangling: #"{"ID":"sha256:dd","Size":"5MB"}"#)
        let commands = items.compactMap(command)
        #expect(commands.count >= 4)
        #expect(commands.allSatisfy { Array($0.arguments.prefix(2)) == Self.pin })
    }

    // MARK: Build cache

    private func record(_ id: String, hours: Double, bytes: Int64, parent: String = "", inUse: Bool = false, shared: Bool = false) -> SystemDataDockerRules.CacheRecord {
        SystemDataDockerRules.CacheRecord(id: id, parents: parent.isEmpty ? [] : [parent], inUse: inUse, shared: shared, lastUsed: Self.hoursAgo(hours), bytes: bytes)
    }

    @Test func oldBuildCacheCountsOnlyWhatIsUnusedUnsharedAndOlderThanAWeek() {
        let records = [record("old", hours: 200, bytes: 100), record("fresh", hours: 24, bytes: 10), record("busy", hours: 500, bytes: 1_000, inUse: true),
                       record("shared", hours: 500, bytes: 10_000, shared: true)]
        #expect(SystemDataDockerRules.oldBuildCacheBytes(records, now: Self.now) == 100)
        #expect(SystemDataDockerRules.reclaimableBuildCacheBytes(records) == 110)
    }

    @Test func aParentStaysWhileANewerRecordIsBuiltOnIt() {
        let records = [record("base", hours: 500, bytes: 100), record("child", hours: 5, bytes: 10, parent: "base"),
                       record("deepBase", hours: 500, bytes: 7), record("mid", hours: 400, bytes: 3, parent: "deepBase"), record("top", hours: 1, bytes: 1, parent: "mid")]
        #expect(SystemDataDockerRules.oldBuildCacheBytes(records, now: Self.now) == 0)
    }

    @Test func aRecordWithoutALastUseDateIsNotOld() {
        let unknown = SystemDataDockerRules.CacheRecord(id: "x", parents: [], inUse: false, shared: false, lastUsed: nil, bytes: 50)
        #expect(SystemDataDockerRules.oldBuildCacheBytes([unknown], now: Self.now) == 0)
    }

    @Test func theOldAndTheRemainingBuildCacheRowsAddUpToWhatDockerReclaims() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let usage = usageJSON(cache: [Cache(id: "old", hours: 500, bytes: "300MB"), Cache(id: "fresh", hours: 5, bytes: "200MB"),
                                      Cache(id: "shared", hours: 500, bytes: "900MB", shared: true)])
        let items = try await scanEngine(home: home, usage: usage)
        let old = try #require(items.first { $0.id == SystemDataScanner.dockerOldBuildCacheID })
        let rest = try #require(items.first { $0.id == SystemDataScanner.dockerBuildCacheID })
        #expect(old.sizeBytes == 300_000_000 && rest.sizeBytes == 200_000_000)
        #expect(old.safety == .safe && rest.safety == .review)
        #expect(command(old)?.arguments.suffix(3) == ["--force", "--filter", "until=168h"])
        #expect(command(rest)?.arguments.contains("--filter") == false)
    }

    // MARK: Containers

    @Test func aContainerIsOldByWhenItStoppedNotWhenItWasCreated() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let boxes = ["aaaaaaaaaaaa", "bbbbbbbbbbbb", "cccccccccccc", "dddddddddddd", "eeeeeeeeeeee", "ffffffffffff"].map { Box(id: $0, size: "1MB") }
        let inspect = [
            Inspect(id: "aaaaaaaaaaaa", status: "exited", finishedHoursAgo: 100, createdHoursAgo: 900),
            Inspect(id: "bbbbbbbbbbbb", status: "exited", finishedHoursAgo: 10, createdHoursAgo: 900),
            Inspect(id: "cccccccccccc", status: "created", finishedHoursAgo: nil, createdHoursAgo: 100),
            Inspect(id: "dddddddddddd", status: "running", finishedHoursAgo: 500, createdHoursAgo: 900),
            Inspect(id: "eeeeeeeeeeee", status: "paused", finishedHoursAgo: 500, createdHoursAgo: 900),
            Inspect(id: "ffffffffffff", status: "exited", finishedHoursAgo: nil, createdHoursAgo: 900),
        ]
        let items = try await scanEngine(home: home, usage: usageJSON(boxes: boxes), inspect: inspect)
        let old = try #require(items.first { $0.id == SystemDataScanner.dockerOldContainersID })
        let rest = try #require(items.first { $0.id == SystemDataScanner.dockerContainersID })
        #expect(command(old)?.arguments == Self.pin + ["rm", "aaaaaaaaaaaa", "cccccccccccc"])
        #expect(command(rest)?.arguments == Self.pin + ["rm", "bbbbbbbbbbbb", "ffffffffffff"], "recently stopped and unknown-date containers stay by hand")
        #expect(old.safety == .safe && rest.safety == .review)
        #expect(old.sizeBytes == 2_000_000 && rest.sizeBytes == 2_000_000)
        for item in [old, rest] { #expect(command(item)?.arguments.contains("-f") == false && command(item)?.arguments.contains("--force") == false) }
    }

    @Test func withoutReadableContainerDatesNoContainerRowAppears() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let usage = usageJSON(boxes: [Box(id: "aaaaaaaaaaaa", size: "1MB")])
        #expect(try await scanEngine(home: home, usage: usage, inspect: nil).isEmpty)
        let missingLine = try await scanEngine(home: home, usage: usageJSON(boxes: [Box(id: "aaaaaaaaaaaa", size: "1MB"), Box(id: "bbbbbbbbbbbb", size: "1MB")]),
                                               inspect: [Inspect(id: "aaaaaaaaaaaa", status: "exited", finishedHoursAgo: 500, createdHoursAgo: 900)])
        #expect(missingLine.isEmpty, "a short answer leaves every container unknown")
    }

    // MARK: Dangling images and the one-tap clean

    @Test func danglingImagesAreSizedByTheirOwnLayersAndPrunedWithoutAll() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let usage = #"{"Images":[{"ID":"sha256:dd","Repository":"<none>","Tag":"<none>","CreatedAt":"2026-01-01 00:00:00 +0000 UTC","Containers":"0","UniqueSize":"40MB"}],"Containers":[],"Volumes":[],"BuildCache":[]}"#
        let items = try await scanEngine(home: home, usage: usage, dangling: #"{"ID":"sha256:dd","Size":"100MB"}"#)
        let item = try #require(items.first { $0.id == SystemDataScanner.dockerDanglingImagesID })
        #expect(item.sizeBytes == 40_000_000)
        #expect(command(item)?.arguments == Self.pin + ["image", "prune", "--force"])
        #expect(try await scanEngine(home: home, usage: usage, dangling: nil).contains { $0.id == SystemDataScanner.dockerDanglingImagesID } == false)
    }

    @Test func onlyTheThreeNarrowRowsCanRunUnattended() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let usage = #"{"Images":[{"ID":"sha256:dd","Repository":"<none>","Tag":"<none>","CreatedAt":"2026-01-01 00:00:00 +0000 UTC","Containers":"0","UniqueSize":"40MB"},{"ID":"sha256:ee","Repository":"web","Tag":"1","CreatedAt":"2020-01-01 00:00:00 +0000 UTC","Containers":"0","UniqueSize":"90MB"}],"Containers":[\#(Box(id: "aaaaaaaaaaaa", size: "1MB").json),\#(Box(id: "bbbbbbbbbbbb", size: "1MB").json)],"Volumes":[{"Name":"v","Links":"0","Size":"9GB"}],"BuildCache":[{"ID":"o","Parent":"","InUse":"false","Shared":"false","LastUsedAt":"2020-01-01 00:00:00.1 +0000 UTC","Size":"1GB"},{"ID":"n","Parent":"","InUse":"false","Shared":"false","LastUsedAt":"2027-01-15 00:00:00.1 +0000 UTC","Size":"1GB"}]}"#
        let inspect = [Inspect(id: "aaaaaaaaaaaa", status: "exited", finishedHoursAgo: 500, createdHoursAgo: 900),
                       Inspect(id: "bbbbbbbbbbbb", status: "exited", finishedHoursAgo: 1, createdHoursAgo: 900)]
        let items = try await scanEngine(home: home, usage: usage, inspect: inspect, dangling: #"{"ID":"sha256:dd","Size":"100MB"}"#)
        let eligible = SystemDataAutoClean.eligible(items, home: home).map(\.id).sorted()
        #expect(eligible == [SystemDataScanner.dockerOldBuildCacheID, SystemDataScanner.dockerOldContainersID, SystemDataScanner.dockerDanglingImagesID].sorted())
        #expect(items.count > eligible.count, "the remainder rows exist and stay by hand")
    }
}
