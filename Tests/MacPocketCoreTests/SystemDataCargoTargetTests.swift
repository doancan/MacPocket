import Foundation
import Testing
@testable import MacPocketCore

@Suite struct SystemDataCargoTargetTests {
    private static let mb = 1_000_000

    private func write(_ path: String, in root: URL, bytes: Int = 10) throws {
        let url = root.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 1, count: bytes).write(to: url)
    }

    /// `Projects/app` with a debug profile: 30 MB of dependencies, 25 MB of incremental cache and a 22 MB object
    /// file hard-linked into both.
    private func makeHome() throws -> (home: URL, target: String) {
        let base = FileManager.default.temporaryDirectory.appending(path: "cargo-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let home = URL(fileURLWithPath: try #require(existingCanonicalPath(base)))
        for file in ["Cargo.toml", "Cargo.lock", "target/CACHEDIR.TAG", "target/.rustc_info.json", "target/debug/.cargo-lock",
                     "target/debug/.fingerprint/app/x"] { try write("Projects/app/" + file, in: home) }
        try write("Projects/app/target/debug/deps/libdep.rlib", in: home, bytes: 30 * Self.mb)
        try write("Projects/app/target/debug/deps/shared.o", in: home, bytes: 22 * Self.mb)
        try write("Projects/app/target/debug/incremental/app-1/s/work.bin", in: home, bytes: 25 * Self.mb)
        let target = home.path + "/Projects/app/target"
        try FileManager.default.linkItem(atPath: target + "/debug/deps/shared.o", toPath: target + "/debug/incremental/app-1/s/shared.o")
        return (home, target)
    }

    private func rows(_ home: URL) async -> [SystemDataItem] {
        let env = SystemDataEnvironment(home: home, systemRoot: home.appending(path: "system"), temporaryDirectory: home.appending(path: "tmp"),
                                        toolSearchPaths: [], run: { _, _ in nil })
        return await SystemDataScanner.projectItems(env: env, control: StorageScanControl(maximumDuration: 60, maximumEntries: 1_000_000),
                                                    links: HardLinkRegistry(), completeness: ScanCompleteness())
    }

    @Test func anActiveTargetIsListedAsItsIncrementalCacheAndItsProfiles() async throws {
        let (home, target) = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let found = await rows(home)
        #expect(Set(found.map(\.id)) == ["project.cargoIncremental." + target, "project.cargoProfile." + target + "/debug"])
        let cache = try #require(found.first { $0.id.hasPrefix(SystemDataCargoRows.incrementalPrefix) })
        let debug = try #require(found.first { $0.id.hasPrefix(SystemDataCargoRows.profilePrefix) })
        #expect(cache.paths == [target + "/debug/incremental"])
        #expect(cache.sizeBytes >= 25_000_000 && cache.sizeBytes < 26_000_000, "the file shared with deps stays on disk, so it is not promised")
        #expect(debug.sizeBytes >= 52_000_000 && debug.sizeBytes < 53_000_000)
        #expect(Set(debug.paths) == Set([".cargo-lock", ".fingerprint", "deps"].map { target + "/debug/" + $0 }))
        #expect(debug.title == "target/debug — app")
        #expect(found.allSatisfy { $0.safety == .review && $0.action == .removeFolder && $0.projectPath == home.path + "/Projects/app" })
        #expect(!cache.isShrinkable && !cache.isArchivable && debug.isShrinkable)
        #expect(SystemDataAutoClean.eligible(found, home: home).isEmpty, "an active project is never cleaned without asking")
    }

    @Test func nestedProfilesAreFoundAndFilesOfOtherToolsAreARowThatMayNotComeBack() async throws {
        let (home, target) = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try write("Projects/app/target/aarch64-apple-darwin/release/.cargo-lock", in: home)
        try write("Projects/app/target/aarch64-apple-darwin/release/deps/a.rlib", in: home, bytes: 21 * Self.mb)
        try write("Projects/app/target/aarch64-apple-darwin/release/incremental/x/y", in: home, bytes: 5 * Self.mb)
        try write("Projects/app/target/packages/incremental/installer.pkg", in: home, bytes: 23 * Self.mb)
        let found = await rows(home)
        let cache = try #require(found.first { $0.id.hasPrefix(SystemDataCargoRows.incrementalPrefix) })
        #expect(Set(cache.paths) == [target + "/debug/incremental", target + "/aarch64-apple-darwin/release/incremental"],
                "a folder named incremental outside a profile is not cargo's")
        #expect(found.contains { $0.title == "target/aarch64-apple-darwin/release — app" })
        let rest = try #require(found.first { $0.id == "project.cargoRest." + target })
        #expect(rest.paths == [target + "/packages"] && rest.regeneration == .doesNotReturn)
        #expect(Set(found.flatMap(\.paths)).count == found.flatMap(\.paths).count)
        #expect(!FreeUpPlanner.plan(items: found, targetBytes: 90_000_000).selectedIDs.contains(rest.id), "never picked to reach an amount")
        #expect(FreeUpPlanner.plan(items: [cache, rest], targetBytes: 28_000_000).selectedIDs == [cache.id])
    }

    @Test func documentationAndPackagesComeBack() throws {
        #expect(CargoTargetLayout(profiles: [], rest: ["/t/doc", "/t/package"]).restIsRegenerated)
        #expect(!CargoTargetLayout(profiles: [], rest: ["/t/doc", "/t/runtime"]).restIsRegenerated)
    }

    @Test func aTargetWithoutACargoProfileStaysWhole() async throws {
        let (home, target) = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.removeItem(atPath: target + "/debug/.cargo-lock")
        try FileManager.default.removeItem(atPath: target + "/debug/.fingerprint")
        let found = await rows(home)
        #expect(found.map(\.id) == ["project." + target] && found.first?.paths == [target])
    }

    @Test func removingTheIncrementalCacheKeepsTheDependenciesAndWaitsForABuild() async throws {
        let (home, target) = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let cache = try #require(await rows(home).first { $0.id.hasPrefix(SystemDataCargoRows.incrementalPrefix) })
        func remover(running: Set<String>) -> SystemDataRemover {
            SystemDataRemover(runCommand: { _, _ in (0, "") }, runningProcesses: { $0.intersection(running) }, keptOldCopies: { [] })
        }
        let refused = await remover(running: ["rustc"]).remove([cache], mode: .deletePermanently, administratorPrompt: nil)
        #expect(refused.first?.error == SystemDataRemovalError.toolRunning("rustc").localizedDescription)
        #expect(FileManager.default.fileExists(atPath: target + "/debug/incremental"))

        let removed = await remover(running: []).remove([cache], mode: .deletePermanently, administratorPrompt: nil)
        #expect(removed.first?.status == .removed)
        #expect(!FileManager.default.fileExists(atPath: target + "/debug/incremental"))
        #expect(FileManager.default.fileExists(atPath: target + "/debug/deps/shared.o"))
        #expect(FileManager.default.fileExists(atPath: target + "/debug/deps/libdep.rlib"))
    }

    @Test func everyTargetRowWaitsForCargoAndHidingTheFolderHidesItsParts() {
        let target = "/Users/me/Projects/app/target"
        let parts = ["project.cargoIncremental." + target, "project.cargoProfile." + target + "/debug", "project.cargoRest." + target]
        for id in parts + ["project." + target] {
            let item = SystemDataItem(id: id, group: .projects, title: "", detail: "", safety: .review, regeneration: .rebuildsLocally,
                                      paths: [], sizeBytes: 1, action: .removeFolder)
            #expect(SystemDataBusyTools.processNames(for: item).contains("cargo"))
        }
        for id in parts {
            #expect(SystemDataScanner.isHidden(id, in: ["project." + target]))
            #expect(!SystemDataScanner.isHidden(id, in: ["project./Users/me/Projects/app/targ", "project./Users/me/Projects/web/target"]))
        }
        #expect(!SystemDataScanner.isHidden(parts[1], in: [parts[2]]), "hiding one part keeps the others")
    }
}
