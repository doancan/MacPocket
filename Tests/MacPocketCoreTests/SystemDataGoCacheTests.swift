import Foundation
import Testing
@testable import MacPocketCore

@Suite struct SystemDataGoCacheTests {
    private func makeHome() throws -> URL {
        let base = try #require(existingCanonicalPath(FileManager.default.temporaryDirectory))
        let url = URL(fileURLWithPath: base).appending(path: "system-data-go-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func write(_ relative: String, in root: URL, bytes: Int = 50_000) throws {
        let file = root.appending(path: relative)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: bytes).write(to: file)
    }

    private func scan(home: URL, toolSearchPaths: [String]) async -> [SystemDataItem] {
        let env = SystemDataEnvironment(home: home, systemRoot: home, temporaryDirectory: home.appending(path: "tmp"),
                                        toolSearchPaths: toolSearchPaths, run: { _, _ in nil }, capacity: { nil })
        return await SystemDataScanner.goItems(env: env, control: StorageScanControl(maximumDuration: 30), links: HardLinkRegistry(),
                                               completeness: ScanCompleteness())
    }

    private func fakeGo(in home: URL) throws -> String {
        try write("tools/go", in: home, bytes: 10)
        let path = home.appending(path: "tools/go").path
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
        return home.appending(path: "tools").path
    }

    @Test func goCleansItsOwnCachesPinnedToTheMeasuredFolders() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try write("go/pkg/mod/github.com/a/b@v1.0.0/x.go", in: home)
        try write("Library/Caches/go-build/00/abc-d", in: home)
        let tools = try fakeGo(in: home)
        let item = try #require(await scan(home: home, toolSearchPaths: [tools]).first)
        let module = home.appending(path: "go/pkg/mod").path, build = home.appending(path: "Library/Caches/go-build").path
        #expect(item.id == "pkg.go")
        #expect(item.paths == [module, build])
        #expect(item.sizeBytes > 0)
        #expect(item.safety == .review)
        #expect(item.warning?.contains("özel modüller") == true)
        #expect(item.action == .run(SystemDataCommand("/usr/bin/env", ["GOMODCACHE=" + module, "GOCACHE=" + build, "GOENV=off", "GOTOOLCHAIN=local", "GOFLAGS=",
                                                                     tools + "/go", "clean", "-modcache", "-cache"])))
    }

    @Test func onlyTheFolderThatExistsIsCleaned() {
        let command = SystemDataScanner.goCleanCommand(go: "/opt/homebrew/bin/go", moduleCache: "/Users/me/go/pkg/mod", buildCache: nil)
        #expect(command.arguments == ["GOMODCACHE=/Users/me/go/pkg/mod", "GOENV=off", "GOTOOLCHAIN=local", "GOFLAGS=", "/opt/homebrew/bin/go", "clean", "-modcache"])
        #expect(!command.asAdministrator)
    }

    @Test func withoutGoTheFoldersAreRemovedDirectly() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try write("go/pkg/mod/cache/download/a.zip", in: home)
        let item = try #require(await scan(home: home, toolSearchPaths: []).first)
        #expect(item.action == .removeContents)
        #expect(item.paths == [home.appending(path: "go/pkg/mod").path])
    }

    @Test func noGoFoldersNoRow() async throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        #expect(await scan(home: home, toolSearchPaths: [try fakeGo(in: home)]).isEmpty)
    }

    @Test func goFoldersStayExplainedSoTheyAreNotOfferedAgainAsAppCaches() {
        #expect(SystemDataToolchainRules.dynamicRowLocations.contains("go/pkg/mod"))
        #expect(SystemDataToolchainRules.dynamicRowLocations.contains("Library/Caches/go-build"))
        #expect(!SystemDataCatalog.probes().contains { $0.id == "pkg.go" })
    }
}
