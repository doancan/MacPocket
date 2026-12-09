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

    /// The same container as `docker inspect --format` prints it with the JSON format the scan asks for.
    private struct Inspect {
        let id: String, status: String, startedHoursAgo: Double?, createdHoursAgo: Double
        var imageID = "sha256:img"
        var labels: [String: String]? = nil
        var name: String { "box-" + id }
        var fullID: String { id + String(repeating: "0", count: 52) }
        var line: String {
            let labelsJSON = labels.map { String(decoding: try! JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys, .withoutEscapingSlashes]), as: UTF8.self) } ?? "null"
            let started = SystemDataDockerRulesTests.isoText(startedHoursAgo.map(SystemDataDockerRulesTests.hoursAgo))
            let created = SystemDataDockerRulesTests.isoText(SystemDataDockerRulesTests.hoursAgo(createdHoursAgo))
            return #"{"id":"\#(fullID)","name":"/\#(name)","status":"\#(status)","started":"\#(started)","created":"\#(created)","image":"\#(imageID)","labels":\#(labelsJSON)}"#
        }

        /// A container `docker compose up` made from `files` and never started.
        static func composeCreated(_ id: String, hoursAgo: Double, files: [String], oneOff: Bool = false) -> Inspect {
            Inspect(id: id, status: "created", startedHoursAgo: nil, createdHoursAgo: hoursAgo,
                    labels: ["com.docker.compose.project": "shop", "com.docker.compose.service": "db",
                             "com.docker.compose.oneoff": oneOff ? "True" : "False",
                             "com.docker.compose.project.config_files": files.joined(separator: ",")])
        }
    }

    private func usageJSON(cache: [Cache] = [], boxes: [Box] = []) -> String {
        #"{"Images":[],"Containers":[\#(boxes.map(\.json).joined(separator: ","))],"Volumes":[],"BuildCache":[\#(cache.map(\.json).joined(separator: ","))]}"#
    }

    /// A home with an executable `docker`, and a runner that answers by sub-command (after the pinning flags).
    private func scanEngine(home: URL, contextHost: String? = "\"unix://\(Self.socket)\"", usage: String?, inspect: [Inspect]? = [],
                            dangling: String? = "", diff: @escaping @Sendable (String) -> String? = { _ in "" },
                            calls: Calls = Calls()) async throws -> [SystemDataItem] {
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
            case "container diff": return command.count == 3 ? diff(command[2]) : nil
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
        let items = try await scanEngine(home: home, usage: usage, inspect: [Inspect(id: "aaaaaaaaaaaa", status: "exited", startedHoursAgo: 100, createdHoursAgo: 200)],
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

    /// A temporary project folder with a Compose file in it, as a container label names it.
    private func composeFile(in home: URL, folder: String = "shop") throws -> String {
        let directory = home.appending(path: "Projects/\(folder)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appending(path: "compose.yaml")
        try Data("services:\n  db:\n    image: postgres:18\n".utf8).write(to: file)
        return file.path
    }

    @Test func onlyANeverStartedUnchangedComposeContainerWhoseFileExistsGoesUnasked() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let file = try composeFile(in: home)
        let missing = home.path + "/Projects/gone/compose.yaml"
        let ids = ["aaaaaaaaaaaa", "bbbbbbbbbbbb", "cccccccccccc", "dddddddddddd", "eeeeeeeeeeee", "ffffffffffff", "111111111111", "222222222222", "333333333333"]
        let inspect = [
            Inspect.composeCreated("aaaaaaaaaaaa", hoursAgo: 100, files: [file]),
            Inspect.composeCreated("bbbbbbbbbbbb", hoursAgo: 100, files: [file]),
            Inspect.composeCreated("cccccccccccc", hoursAgo: 100, files: [missing]),
            Inspect.composeCreated("dddddddddddd", hoursAgo: 100, files: [file], oneOff: true),
            Inspect.composeCreated("eeeeeeeeeeee", hoursAgo: 10, files: [file]),
            Inspect(id: "ffffffffffff", status: "created", startedHoursAgo: nil, createdHoursAgo: 456),
            Inspect(id: "111111111111", status: "exited", startedHoursAgo: 500, createdHoursAgo: 900),
            Inspect(id: "222222222222", status: "running", startedHoursAgo: 500, createdHoursAgo: 900),
            Inspect.composeCreated("333333333333", hoursAgo: 100, files: [file]),
        ]
        let fullB = inspect[1].fullID, fullC3 = inspect[8].fullID
        let items = try await scanEngine(home: home, usage: usageJSON(boxes: ids.map { Box(id: $0, size: "1MB") }), inspect: inspect, diff: { id in
            if id == fullB { return "A /var/lib/postgresql/seed.sql\n" }
            if id == fullC3 { return nil }
            return ""
        })
        let safe = try #require(items.first { $0.id == SystemDataScanner.dockerOldContainersID })
        let rest = try #require(items.first { $0.id == SystemDataScanner.dockerContainersID })
        #expect(command(safe)?.arguments == Self.pin + ["rm", "aaaaaaaaaaaa"])
        #expect(safe.safety == .safe && safe.regeneration == .rebuildsLocally && safe.warning == nil)
        #expect(safe.title.contains("Hiç başlatılmamış") && safe.detail.contains("box-aaaaaaaaaaaa"))
        #expect(command(rest)?.arguments == Self.pin + ["rm", "bbbbbbbbbbbb", "cccccccccccc", "dddddddddddd", "eeeeeeeeeeee", "ffffffffffff", "111111111111", "333333333333"],
                "written into, file gone, one-off, too new, not Compose, ran, or diff unreadable: each waits for the user")
        #expect(rest.safety == .review && rest.regeneration == .doesNotReturn)
        #expect(safe.sizeBytes == 1_000_000 && rest.sizeBytes == 7_000_000)
        for item in [safe, rest] { #expect(command(item)?.arguments.contains("-f") == false && command(item)?.arguments.contains("--force") == false) }
    }

    @Test func theConfirmRowNamesTheContainersTheirStateAndWhatIsLost() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let file = try composeFile(in: home, folder: "my shop, v2")
        let inspect = [
            Inspect(id: "aaaaaaaaaaaa", status: "created", startedHoursAgo: nil, createdHoursAgo: 456),
            Inspect(id: "bbbbbbbbbbbb", status: "exited", startedHoursAgo: 500, createdHoursAgo: 900),
            Inspect.composeCreated("cccccccccccc", hoursAgo: 100, files: [file]),
        ]
        let boxes = inspect.map { Box(id: $0.id, size: "1MB") }
        let items = try await scanEngine(home: home, usage: usageJSON(boxes: boxes), inspect: inspect)
        let rest = try #require(items.first { $0.id == SystemDataScanner.dockerContainersID })
        #expect(rest.detail.contains("Hiç başlatılmamış: box-aaaaaaaaaaaa, box-cccccccccccc."))
        #expect(rest.detail.contains("Çalışıp durmuş: box-bbbbbbbbbbbb."))
        let warning = try #require(rest.warning)
        #expect(warning.contains("Kalıcı olarak silinir: box-aaaaaaaaaaaa, box-bbbbbbbbbbbb, box-cccccccccccc."))
        #expect(warning.contains("birim bağlantıları): box-aaaaaaaaaaaa, box-bbbbbbbbbbbb, box-cccccccccccc."),
                "a comma inside the Compose file's path splits it into pieces that do not exist, so nothing is promised back")
        #expect(!items.contains { $0.id == SystemDataScanner.dockerOldContainersID })
    }

    @Test func aLongContainerListIsShortened() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let inspect = (1...7).map { Inspect(id: String(repeating: String($0), count: 12), status: "exited", startedHoursAgo: 5, createdHoursAgo: 9) }
        let items = try await scanEngine(home: home, usage: usageJSON(boxes: inspect.map { Box(id: $0.id, size: "1MB") }), inspect: inspect)
        let rest = try #require(items.first { $0.id == SystemDataScanner.dockerContainersID })
        #expect(rest.warning?.contains("box-555555555555 ve 2 tane daha.") == true)
        #expect(command(rest)?.arguments.count == 2 + 1 + 7, "every container is still in the command")
    }

    @Test func inspectLinesAreReadWholeAndAnUnreadableStartDateRefuses() throws {
        let line = #"{"id":"abc","name":"/web 1","status":"created","started":"0001-01-01T00:00:00Z","created":"2026-11-20T19:32:59.07145164Z","image":"sha256:i","labels":{"com.docker.compose.project.config_files":"/a b/compose.yaml,/c/compose.override.yaml","com.docker.compose.project":"p","com.docker.compose.oneoff":"False"}}"#
        let container = try #require(SystemDataDockerRules.inspectedContainers(line, count: 1)?.first)
        #expect(container.name == "web 1" && container.isNeverStarted)
        #expect(container.composeFiles == ["/a b/compose.yaml", "/c/compose.override.yaml"])
        #expect(SystemDataDockerRules.inspectedContainers(line.replacingOccurrences(of: "0001-01-01T00:00:00Z", with: "soon"), count: 1) == nil)
        #expect(SystemDataDockerRules.inspectedContainers(line.replacingOccurrences(of: #""labels":{"#, with: #""labels":[{"#).replacingOccurrences(of: "}}", with: "}]}"), count: 1) == nil)
        #expect(SystemDataDockerRules.inspectedContainers(line.replacingOccurrences(of: #"{"com.docker.compose.project.config_files"#, with: #"{"x":1,"com.docker.compose.project.config_files"#), count: 1) == nil,
                "a label value that is not text is unreadable")
        let unlabelled = line.replacingOccurrences(of: #"{"com.docker.compose.project.config_files":"/a b/compose.yaml,/c/compose.override.yaml","com.docker.compose.project":"p","com.docker.compose.oneoff":"False"}"#, with: "null")
        #expect(SystemDataDockerRules.inspectedContainers(unlabelled, count: 1)?.first?.composeFiles == [])
        #expect(SystemDataDockerRules.hasNoChanges(diffOutput: "") == true && SystemDataDockerRules.hasNoChanges(diffOutput: "C /etc\n") == false)
        #expect(SystemDataDockerRules.hasNoChanges(diffOutput: nil) == nil)
    }

    @Test func withoutReadableContainerDatesNoContainerRowAppears() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let usage = usageJSON(boxes: [Box(id: "aaaaaaaaaaaa", size: "1MB")])
        #expect(try await scanEngine(home: home, usage: usage, inspect: nil).isEmpty)
        let missingLine = try await scanEngine(home: home, usage: usageJSON(boxes: [Box(id: "aaaaaaaaaaaa", size: "1MB"), Box(id: "bbbbbbbbbbbb", size: "1MB")]),
                                               inspect: [Inspect(id: "aaaaaaaaaaaa", status: "exited", startedHoursAgo: 500, createdHoursAgo: 900)])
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
        let inspect = [Inspect.composeCreated("aaaaaaaaaaaa", hoursAgo: 900, files: [try composeFile(in: home)]),
                       Inspect(id: "bbbbbbbbbbbb", status: "exited", startedHoursAgo: 500, createdHoursAgo: 900)]
        let items = try await scanEngine(home: home, usage: usage, inspect: inspect, dangling: #"{"ID":"sha256:dd","Size":"100MB"}"#)
        let eligible = SystemDataAutoClean.eligible(items, home: home).map(\.id).sorted()
        #expect(eligible == [SystemDataScanner.dockerOldBuildCacheID, SystemDataScanner.dockerOldContainersID, SystemDataScanner.dockerDanglingImagesID].sorted())
        #expect(items.count > eligible.count, "the remainder rows exist and stay by hand")
    }

    // MARK: Compose references

    private typealias Compose = SystemDataDockerCompose

    @Test func imageNamesNormaliseAcrossRegistryPrefixesAndDefaultTags() {
        #expect(Compose.normalizedReference("redis") == ("redis", "latest"))
        #expect(Compose.normalizedReference("docker.io/library/redis:8-alpine") == ("redis", "8-alpine"))
        #expect(Compose.normalizedReference("library/postgres:18") == ("postgres", "18"))
        #expect(Compose.normalizedReference("localhost:5000/team/app") == ("localhost:5000/team/app", "latest"))
        #expect(Compose.normalizedReference("ghcr.io/Org/App:v1@sha256:abc") == ("ghcr.io/org/app", "v1"))
    }

    @Test func aComposeFileNamesItsImagesAndWhatItBuilds() {
        let yaml = """
        # app stack
        name: Purlay
        services:
          postgres:
            image: "postgres:18-alpine"   # database
            ports:
              - "5432:5432"
          api:
            build:
              context: .
              dockerfile: Dockerfile
            image: registry.example.com/api:1.2
          web:
            build: ./web
            environment:
              image: not-an-image
        volumes:
          data:
        """
        let found = Compose.references(contents: yaml, folderName: "somefolder")
        #expect(found.images == ["postgres:18-alpine", "registry.example.com/api:1.2"])
        #expect(found.repositories == ["purlay-api", "purlay_api", "purlay-web", "purlay_web"])
        #expect(found.prefixes.isEmpty)
        #expect(found.contains(repository: "docker.io/library/postgres", tag: "18-alpine"))
        #expect(!found.contains(repository: "postgres", tag: "17"))
        #expect(found.contains(repository: "purlay-web", tag: "anything"))
    }

    @Test func theProjectNameDefaultsToTheFolderNameLowercased() {
        let found = Compose.references(contents: "services:\n  Api:\n    build: .\n", folderName: "My App")
        #expect(found.repositories == ["myapp-api", "myapp_api"])
    }

    @Test func anUnreadableOrUnderstoodFileKeepsEverythingItsFolderCouldOwn() {
        #expect(Compose.references(contents: nil, folderName: "Purlay").prefixes == ["purlay"])
        #expect(Compose.references(contents: "{ not: [yaml", folderName: "purlay").prefixes == ["purlay"])
        #expect(Compose.references(contents: "services:\n  a:\n    image: ${REGISTRY}/a:${TAG}\n", folderName: "shop").unresolved)
    }

    @Test func fileShapesTheReaderDoesNotFollowLeaveTheImagesUnknown() {
        let cases: [(String, String)] = [
            ("a variable in an image", "services:\n  a:\n    image: myreg/b:${TAG:-1}\n"),
            ("a merge key", "x-base: &base\n  image: a:1\nservices:\n  a:\n    <<: *base\n"),
            ("extends", "services:\n  a:\n    extends:\n      file: other.yml\n      service: a\n"),
            ("an include", "include:\n  - other.yml\nservices:\n  a:\n    image: a:1\n"),
            ("flow style services", "services: { a: { image: a:1 } }\n"),
            ("a digest-only image", "services:\n  a:\n    image: ghcr.io/x/a@sha256:0123\n"),
        ]
        for (name, yaml) in cases { #expect(Compose.references(contents: yaml, folderName: "shop").unresolved, "\(name)") }
        #expect(!Compose.references(contents: "services:\n  a:\n    image: a:1@sha256:0123\n", folderName: "shop").unresolved, "a tag with a digest is fine")
    }

    @Test func anUnresolvedComposeFileRemovesTheImageRow() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try writeCompose("services:\n  a:\n    image: ${IMAGE}\n", folder: "app", in: home)
        let usage = imageUsage([imageEntry("a1", "other", "1", daysOld: 90)])
        #expect(try await scanEngine(home: home, usage: usage).contains { $0.id == SystemDataScanner.dockerImagesID } == false)
    }

    @Test func aProjectFolderThatCannotBeListedRemovesTheImageRow() async throws {
        let home = try makeHome()
        let root = home.appending(path: "Projects", directoryHint: .isDirectory)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
            try? FileManager.default.removeItem(at: home)
        }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: root.path)
        let usage = imageUsage([imageEntry("a1", "other", "1", daysOld: 90)])
        #expect(try await scanEngine(home: home, usage: usage).contains { $0.id == SystemDataScanner.dockerImagesID } == false)
    }

    @Test func containerLabelsNameTheirComposeFilesAndProject() {
        let labels = "com.docker.compose.config-hash=abc,com.docker.compose.project=Purlay,com.docker.compose.project.config_files=/p/purlay/docker-compose.yml,/p/purlay/docker-compose.dev.yml,com.docker.compose.project.working_dir=/p/purlay,com.docker.compose.service=db"
        let found = Compose.composeLabels(labels)
        #expect(found.project == "purlay")
        #expect(found.files == ["/p/purlay/docker-compose.yml", "/p/purlay/docker-compose.dev.yml"])
        #expect(Compose.composeLabels("desktop.docker.io/ports.scheme=v2").files.isEmpty)
    }

    @Test func composeFileNamesIncludeOverrides() {
        for name in ["compose.yaml", "compose.yml", "docker-compose.yml", "docker-compose.override.yml", "docker-compose.prod.yaml"] { #expect(Compose.isComposeFileName(name), "\(name)") }
        for name in ["docker-compose.yml.bak", "compose.json", "mycompose.yml", "Dockerfile"] { #expect(!Compose.isComposeFileName(name), "\(name)") }
    }

    // MARK: Unused images

    private func imageEntry(_ id: String, _ repository: String, _ tag: String, daysOld: Double, containers: Int = 0, bytes: String = "100MB") -> String {
        #"{"ID":"sha256:\#(id)","Repository":"\#(repository)","Tag":"\#(tag)","CreatedAt":"\#(Self.engineText(Self.now.addingTimeInterval(-daysOld * 86_400)).replacingOccurrences(of: ".000", with: ""))","Containers":"\#(containers)","UniqueSize":"\#(bytes)"}"#
    }

    private func imageUsage(_ entries: [String]) -> String {
        #"{"Images":[\#(entries.joined(separator: ","))],"Containers":[],"Volumes":[],"BuildCache":[]}"#
    }

    private func writeCompose(_ yaml: String, folder: String, in home: URL, file: String = "docker-compose.yml") throws {
        let directory = home.appending(path: "Projects/\(folder)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(yaml.utf8).write(to: directory.appending(path: file))
    }

    @Test func anImageNoProjectNamesAndNothingUsesIsOfferedWithItsTagsByName() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let usage = imageUsage([imageEntry("a1", "tool", "1", daysOld: 60), imageEntry("a1", "tool", "stable", daysOld: 60),
                                imageEntry("b2", "recent", "1", daysOld: 5)])
        let item = try #require(try await scanEngine(home: home, usage: usage).first { $0.id == SystemDataScanner.dockerImagesID })
        #expect(item.safety == .review && item.sizeBytes == 100_000_000, "one image, counted once for its two tags")
        #expect(command(item)?.arguments == Self.pin + ["image", "rm", "tool:1", "tool:stable"])
        #expect(SystemDataAutoClean.eligible([item], home: home).isEmpty)
    }

    @Test func imagesAProjectNamesOrBuildsStayEvenWhenOldAndUnused() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try writeCompose("services:\n  db:\n    image: docker.io/library/postgres:18\n  api:\n    build: .\n  cache:\n    image: redis\n", folder: "Shop", in: home)
        let usage = imageUsage([imageEntry("a1", "postgres", "18", daysOld: 90), imageEntry("a2", "shop-api", "latest", daysOld: 90),
                                imageEntry("a3", "redis", "latest", daysOld: 90), imageEntry("a4", "postgres", "17", daysOld: 90)])
        let item = try #require(try await scanEngine(home: home, usage: usage).first { $0.id == SystemDataScanner.dockerImagesID })
        #expect(command(item)?.arguments == Self.pin + ["image", "rm", "postgres:17"])
    }

    @Test func aComposeFileOutsideTheProjectFoldersIsFoundThroughContainerLabels() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let elsewhere = home.appending(path: "Elsewhere/stack", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try Data("services:\n  db:\n    image: postgres:16\n".utf8).write(to: elsewhere.appending(path: "compose.yaml"))
        let box = #"{"ID":"\#(String(repeating: "c", count: 64))","Names":"stack-db-1","Size":"1MB","Labels":"com.docker.compose.project=stack,com.docker.compose.project.config_files=\#(elsewhere.path)/compose.yaml"}"#
        let usage = #"{"Images":[\#(imageEntry("a1", "postgres", "16", daysOld: 90)),\#(imageEntry("a2", "other", "1", daysOld: 90))],"Containers":[\#(box)],"Volumes":[],"BuildCache":[]}"#
        let items = try await scanEngine(home: home, usage: usage, inspect: [Inspect(id: String(repeating: "c", count: 12), status: "running", startedHoursAgo: nil, createdHoursAgo: 1)])
        #expect(command(try #require(items.first { $0.id == SystemDataScanner.dockerImagesID }))?.arguments == Self.pin + ["image", "rm", "other:1"])
    }

    @Test func aDevContainerComposeFileCounts() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try writeCompose("services:\n  workspace:\n    image: devbox:1\n", folder: "app/.devcontainer", in: home, file: "compose.yaml")
        let usage = imageUsage([imageEntry("a1", "devbox", "1", daysOld: 90), imageEntry("a2", "other", "1", daysOld: 90)])
        let item = try #require(try await scanEngine(home: home, usage: usage).first { $0.id == SystemDataScanner.dockerImagesID })
        #expect(command(item)?.arguments == Self.pin + ["image", "rm", "other:1"])
    }

    @Test func anUnreadableComposeFileKeepsImagesNamedAfterItsFolder() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try writeCompose("services:\n  a:\n    image: a:1\n", folder: "Purlay", in: home)
        let file = home.appending(path: "Projects/Purlay/docker-compose.yml")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
        let usage = imageUsage([imageEntry("a1", "purlay-api", "rehearsal", daysOld: 90), imageEntry("a2", "unrelated", "1", daysOld: 90)])
        let item = try #require(try await scanEngine(home: home, usage: usage).first { $0.id == SystemDataScanner.dockerImagesID })
        #expect(command(item)?.arguments == Self.pin + ["image", "rm", "unrelated:1"])
    }

    @Test func anImageAStoppedContainerUsesStaysAndUnknownContainersMeanNoImageRow() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let box = Box(id: "aaaaaaaaaaaa", size: "1MB")
        let usage = #"{"Images":[\#(imageEntry("a1", "tool", "1", daysOld: 90)),\#(imageEntry("a2", "free", "1", daysOld: 90))],"Containers":[\#(box.json)],"Volumes":[],"BuildCache":[]}"#
        let stopped = Inspect(id: "aaaaaaaaaaaa", status: "exited", startedHoursAgo: 1, createdHoursAgo: 2, imageID: "sha256:a1")
        let items = try await scanEngine(home: home, usage: usage, inspect: [stopped])
        #expect(command(try #require(items.first { $0.id == SystemDataScanner.dockerImagesID }))?.arguments == Self.pin + ["image", "rm", "free:1"])
        #expect(!(try await scanEngine(home: home, usage: usage, inspect: nil).contains { $0.id == SystemDataScanner.dockerImagesID }))
    }

    // MARK: Volumes

    @Test func manyUnusedVolumesBecomeOneManualRowThatNamesTheLargestThree() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        var volumes = (0..<336).map { #"{"Name":"vol\#($0)","Links":"0","Size":"\#(1 + $0 % 5)MB"}"# }
        volumes.append(#"{"Name":"\#(String(repeating: "ab", count: 32))","Links":"0","Size":"2GB"}"#)
        volumes.append(#"{"Name":"big-db","Links":"0","Size":"3GB"}"#)
        volumes.append(#"{"Name":"in-use","Links":"1","Size":"9GB"}"#)
        let usage = #"{"Images":[],"Containers":[],"Volumes":[\#(volumes.joined(separator: ","))],"BuildCache":[]}"#
        let items = try await scanEngine(home: home, usage: usage)
        let rows = items.filter { $0.id == SystemDataScanner.dockerVolumesID }
        #expect(rows.count == 1 && items.count == 1)
        let row = try #require(rows.first)
        #expect(row.safety == .manual && !row.isRemovable && row.warning != nil)
        #expect(row.sizeBytes == 5_000_000_000 + (0..<336).reduce(0) { $0 + (1 + $1 % 5) * 1_000_000 })
        #expect(row.detail.contains("338") && row.detail.contains("big-db") && row.detail.contains("abababababab…"))
        #expect(!row.detail.contains("in-use"))
        #expect(row.action.manualHint?.contains("docker volume rm") == true)
        #expect(SystemDataAutoClean.eligible(items, home: home).isEmpty)
    }

    @Test func noUnusedVolumesMeansNoRow() {
        #expect(SystemDataDockerRules.unusedVolumes([.init(name: "a", links: 1, bytes: 5)]) == nil)
        #expect(SystemDataDockerRules.unusedVolumes([]) == nil)
    }

    // MARK: Parsing real-shaped output

    @Test func theVerboseUsageReadsRealShapedEntries() throws {
        let output = #"{"Images":[{"Containers":"0","CreatedAt":"2026-12-08 01:39:09 +0300 +03","CreatedSince":"18 hours ago","Digest":"","ID":"sha256:3478f8823ae2513719b7990812d836fa343050944d3e409d67f90c4e6521e1ce","Repository":"purlay-api","SharedSize":"2B","Size":"327MB","Tag":"rehearsal","UniqueSize":"326.6MB"}],"Containers":[{"Command":"\"docker-entrypoint.sh postgres\"","CreatedAt":"2026-11-20 22:32:59 +0300 +03","ID":"80aaff1d5673dc7e6e31f56152cebca40a350360bc1d91c5d5f6c1ac0eff61fe","Image":"postgres:18@sha256:e754","Labels":"desktop.docker.io/ports.scheme=v2","Names":"nextpress-dev","Size":"4.1kB","State":"created"}],"Volumes":[{"Driver":"local","Links":"0","Name":"c7b4","Scope":"local","Size":"48.79MB"}],"BuildCache":[{"CacheType":"regular","ID":"js3z","InUse":"false","LastUsedAt":"2026-11-19 11:34:06.00510793 +0000 UTC","Parent":"","Shared":"true","Size":"204MB","UsageCount":"1"}]}"#
        let usage = try #require(SystemDataDockerRules.usage(output))
        #expect(usage.images.first?.uniqueBytes == 326_600_000)
        #expect(usage.images.first?.created == Date(timeIntervalSince1970: 1796683149))
        #expect(usage.containers.first?.writableBytes == 4_100)
        #expect(usage.volumes == [.init(name: "c7b4", links: 0, bytes: 48_790_000)])
        #expect(usage.buildCache.first?.shared == true && usage.buildCache.first?.lastUsed != nil)
        #expect(SystemDataDockerRules.usage(#"{"Images":[{"ID":"x"}],"Containers":[],"Volumes":[],"BuildCache":[]}"#) == nil, "an unreadable image entry fails the whole answer")
        #expect(SystemDataDockerRules.usage("") == nil)
    }

    @Test func engineDatesReadTheZoneTheyCarry() throws {
        let utc = try #require(SystemDataDockerRules.date(fromEngineText: "2026-11-19 11:34:06.00510793 +0000 UTC"))
        let istanbul = try #require(SystemDataDockerRules.date(fromEngineText: "2026-11-19 14:34:06 +0300 +03"))
        #expect(utc == istanbul)
        #expect(SystemDataDockerRules.isoDate("0001-01-01T00:00:00Z") == nil)
        #expect(SystemDataDockerRules.isoDate("2026-11-24T19:17:05.45769225Z") != nil)
    }

    // MARK: Restart hint

    private func row(_ id: String, group: SystemDataGroup = .docker) -> SystemDataItem {
        SystemDataItem(id: id, group: group, title: id, detail: "", safety: .safe, regeneration: .rebuildsLocally, paths: [], sizeBytes: 1,
                       action: .run(SystemDataCommand("/x/docker", Self.pin + ["image", "rm", "a:1"])))
    }

    @Test func theRestartHintAppearsOnlyForDockerRemovalsWithADockerDesktopDiskImage() {
        let disk = row(SystemDataScanner.dockerDesktopDiskImageID)
        #expect(SystemDataDockerRestartHint.suggestion(removed: [row("docker.images")], available: [disk]) != nil)
        #expect(SystemDataDockerRestartHint.suggestion(removed: [row("docker.images")], available: [row(SystemDataScanner.orbStackDiskImageID)]) == nil)
        #expect(SystemDataDockerRestartHint.suggestion(removed: [row("derived", group: .xcode)], available: [disk]) == nil)
        #expect(SystemDataDockerRestartHint.suggestion(removed: [], available: [disk]) == nil)
    }

    // MARK: Review fixes

    @Test func theDiskImageRowKeepsOnlyWhatTheDockerRowsDoNotExplain() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try writeSparse("Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw", in: home, apparent: 9_000_000_000, written: 6_000_000)
        let allocated = try #require(SystemDataDockerRules.diskImageSize(atPath: home.path + "/Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw")).allocatedBytes
        let usage = usageJSON(cache: [Cache(id: "old", hours: 500, bytes: "1MB")])
        let items = try await scanEngine(home: home, usage: usage)
        let disk = try #require(items.first { $0.id == SystemDataScanner.dockerDesktopDiskImageID })
        let engineRows = items.filter { $0.id != disk.id }
        #expect(!engineRows.isEmpty)
        #expect(disk.sizeBytes + engineRows.reduce(0) { $0 + $1.sizeBytes } == allocated, "every byte of the file is counted once")
        let huge = usageJSON(cache: [Cache(id: "old", hours: 500, bytes: "40GB")])
        #expect(try await scanEngine(home: home, usage: huge).first { $0.id == SystemDataScanner.dockerDesktopDiskImageID }?.sizeBytes == 0, "never negative")
    }

    @Test func theRestartHintFollowsTheEngineTheCommandRanAgainst() {
        let disk = row(SystemDataScanner.dockerDesktopDiskImageID)
        func removed(_ socket: String) -> SystemDataItem {
            SystemDataItem(id: "docker.images", group: .docker, title: "t", detail: "", safety: .review, regeneration: .downloadsAgain, paths: [], sizeBytes: 1,
                           action: .run(SystemDataCommand("/x/docker", ["-H", "unix://" + socket, "image", "rm", "a:1"])))
        }
        #expect(SystemDataDockerRestartHint.suggestion(removed: [removed("/Users/a/.docker/run/docker.sock")], available: [disk]) != nil)
        #expect(SystemDataDockerRestartHint.suggestion(removed: [removed("/Users/a/.orbstack/run/docker.sock")], available: [disk]) == nil)
        #expect(SystemDataDockerRestartHint.suggestion(removed: [removed("/Users/a/.colima/default/docker.sock")], available: [disk]) == nil)
    }

    private func reproveEnvironment(_ answer: @escaping @Sendable (String, [String]) async -> String?) -> SystemDataEnvironment {
        SystemDataEnvironment(home: FileManager.default.temporaryDirectory, run: answer, now: { Self.now }, capacity: { nil })
    }

    private func storedRow(_ id: String, _ arguments: [String]) -> SystemDataItem {
        SystemDataItem(id: id, group: .docker, title: "t", detail: "", safety: .safe, regeneration: .doesNotReturn, paths: [], sizeBytes: 1,
                       action: .run(SystemDataCommand("/x/docker", Self.pin + arguments)))
    }

    @Test func theRemoverAsksTheDockerRuleAgainForASafeDockerRow() async {
        let item = storedRow(SystemDataScanner.dockerOldBuildCacheID, ["builder", "prune", "--all", "--force", "--filter", "until=168h"])
        #expect(await SystemDataReproof.decide(item, env: reproveEnvironment { _, _ in nil }) == nil, "an engine that does not answer is never a yes")
    }

    @Test func aStoredContainerRowIsReprovedWithTheSameEvidence() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let file = try composeFile(in: home)
        let item = storedRow(SystemDataScanner.dockerOldContainersID, ["rm", "aaaaaaaaaaaa", "bbbbbbbbbbbb"])
        let a = Inspect.composeCreated("aaaaaaaaaaaa", hoursAgo: 100, files: [file])
        let b = Inspect.composeCreated("bbbbbbbbbbbb", hoursAgo: 100, files: [file])
        func verdict(_ lines: [Inspect], diff: @escaping @Sendable (String) -> String? = { _ in "" }) async -> Bool? {
            let output = lines.map(\.line).joined(separator: "\n")
            return await SystemDataDockerRules.reprove(item, env: reproveEnvironment { _, arguments in
                #expect(Array(arguments.prefix(2)) == Self.pin, "the re-query is pinned too")
                switch arguments[2] {
                case "inspect": return output
                case "container": return diff(arguments[4])
                default: return nil
                }
            })
        }
        #expect(await verdict([a, b]) == true)
        #expect(await verdict([a, Inspect(id: b.id, status: "running", startedHoursAgo: 1, createdHoursAgo: 100)]) == false, "started since")
        #expect(await verdict([a, Inspect(id: b.id, status: "exited", startedHoursAgo: 50, createdHoursAgo: 100, labels: b.labels)]) == false, "ran and stopped since")
        #expect(await verdict([a, b], diff: { $0 == b.fullID ? "A /tmp/x\n" : "" }) == false, "something was written into it")
        #expect(await verdict([a, b], diff: { $0 == b.fullID ? nil : "" }) == nil, "an unanswered diff proves nothing")
        #expect(await verdict([a, b]) == true)
        try FileManager.default.removeItem(atPath: file)
        #expect(await verdict([a, b]) == false, "the Compose file is gone, so nothing would make them again")
        #expect(await verdict([a]) == nil, "a short answer proves nothing")
        #expect(await verdict([b, a]) == nil, "an answer about other containers proves nothing")
    }

    @Test func aFailedTimedOutOrGarbledAnswerIsNeverAYes() async {
        let rows = [storedRow(SystemDataScanner.dockerOldContainersID, ["rm", "aaaaaaaaaaaa"]),
                    storedRow(SystemDataScanner.dockerOldBuildCacheID, ["builder", "prune", "--all", "--force", "--filter", "until=168h"]),
                    storedRow(SystemDataScanner.dockerDanglingImagesID, ["image", "prune", "--force"])]
        for item in rows {
            #expect(await SystemDataDockerRules.reprove(item, env: reproveEnvironment { _, _ in nil }) == nil, "\(item.id): non-zero exit or timeout")
            #expect(await SystemDataDockerRules.reprove(item, env: reproveEnvironment { _, _ in "not json at all" }) == nil, "\(item.id): garbage")
        }
    }

    @Test func theEngineRowsThatOnlyTouchUnusedThingsAreReprovedWhileTheEngineAnswers() async {
        let usage = usageJSON()
        for item in [storedRow(SystemDataScanner.dockerOldBuildCacheID, ["builder", "prune", "--all", "--force", "--filter", "until=168h"]),
                     storedRow(SystemDataScanner.dockerDanglingImagesID, ["image", "prune", "--force"])] {
            #expect(await SystemDataDockerRules.reprove(item, env: reproveEnvironment { _, _ in usage }) == true)
        }
        let review = storedRow("docker.images", ["image", "rm", "a:1"])
        #expect(await SystemDataDockerRules.reprove(review, env: reproveEnvironment { _, _ in usage }) == nil, "only Safe rows are reproved")
        let unpinned = SystemDataItem(id: SystemDataScanner.dockerOldBuildCacheID, group: .docker, title: "t", detail: "", safety: .safe, regeneration: .rebuildsLocally,
                                      paths: [], sizeBytes: 1, action: .run(SystemDataCommand("/x/docker", ["builder", "prune"])))
        #expect(await SystemDataDockerRules.reprove(unpinned, env: reproveEnvironment { _, _ in usage }) == nil, "a command without the socket pin is never reproved")
    }

    @Test func everyReviewAndManualDockerRowSaysWhatIsLost() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try writeSparse("Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw", in: home, apparent: 9_000_000_000, written: 6_000_000)
        let usage = #"{"Images":[\#(imageEntry("a1", "tool", "1", daysOld: 90))],"Containers":[\#(Box(id: "aaaaaaaaaaaa", size: "1MB").json)],"Volumes":[{"Name":"v","Links":"0","Size":"1GB"}],"BuildCache":[\#(Cache(id: "n", hours: 5, bytes: "1GB").json)]}"#
        let items = try await scanEngine(home: home, usage: usage, inspect: [Inspect(id: "aaaaaaaaaaaa", status: "exited", startedHoursAgo: 5, createdHoursAgo: 9)])
        let notSafe = items.filter { $0.safety != .safe }
        #expect(notSafe.count >= 5)
        #expect(notSafe.allSatisfy { $0.warning?.isEmpty == false }, "\(notSafe.filter { $0.warning == nil }.map(\.id))")
        #expect(items.first { $0.id == SystemDataScanner.dockerVolumesID }?.warning == "Veritabanı verisi kalıcı olarak silinir.")
    }
}
