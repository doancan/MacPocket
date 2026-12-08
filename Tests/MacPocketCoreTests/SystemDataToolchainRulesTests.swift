import Foundation
import Testing
@testable import MacPocketCore

@Suite struct SystemDataToolchainRulesTests {
    private typealias Rules = SystemDataToolchainRules

    // MARK: Fixtures

    private func makeRoot() throws -> URL {
        let base = try #require(existingCanonicalPath(FileManager.default.temporaryDirectory))
        let url = URL(fileURLWithPath: base).appending(path: "system-data-toolchain-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func write(_ relative: String, in root: URL, bytes: Int = 50_000) throws {
        let file = root.appending(path: relative)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: bytes).write(to: file)
    }

    private func writeText(_ relative: String, _ text: String, in root: URL) throws {
        let file = root.appending(path: relative)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: file, atomically: true, encoding: .utf8)
    }

    private func environment(root: URL, run: @escaping SystemDataEnvironment.CommandRunner = { _, _ in nil },
                             toolSearchPaths: [String] = []) -> SystemDataEnvironment {
        SystemDataEnvironment(home: root, systemRoot: root, temporaryDirectory: root.appending(path: "tmp"), toolSearchPaths: toolSearchPaths,
                              run: run, capacity: { nil })
    }

    private func scan(_ env: SystemDataEnvironment) async -> [SystemDataItem] {
        await SystemDataScanner.toolchainItems(env: env, control: StorageScanControl(maximumDuration: 30, maximumEntries: 1_000_000),
                                               links: HardLinkRegistry(), completeness: ScanCompleteness())
    }

    private func bytes(of paths: [String]) -> Int64 {
        let links = HardLinkRegistry()
        return paths.reduce(0) { $0 + DirectorySizer.measure($1, control: StorageScanControl(maximumDuration: 30), links: links).allocatedBytes }
    }

    private func eligible(_ items: [SystemDataItem], root: URL) -> [String] {
        SystemDataAutoClean.eligible(items, home: root, temporaryDirectory: root.appending(path: "tmp")).map(\.id)
    }

    private func wrapper(_ version: String, kind: String = "bin") -> String {
        "distributionBase=GRADLE_USER_HOME\ndistributionUrl=https\\://services.gradle.org/distributions/gradle-\(version)-\(kind).zip\n"
    }

    // MARK: Gradle

    @Test func wrapperVersionComesFromTheDistributionFileName() {
        #expect(Rules.gradleWrapperVersion(wrapper("8.5")) == "8.5")
        #expect(Rules.gradleWrapperVersion(wrapper("8.6-rc-1", kind: "all")) == "8.6-rc-1")
        #expect(Rules.gradleWrapperVersion("distributionUrl = file:///opt/dists/gradle-7.0-bin.zip\n") == "7.0")
        #expect(Rules.gradleWrapperVersion("distributionUrl=https\\://example.com/custom.zip\n") == nil)
        #expect(Rules.gradleWrapperVersion("zipStoreBase=GRADLE_USER_HOME\n") == nil)
    }

    @Test func onlyVersionNamedCacheFoldersAreGradleVersions() {
        for name in ["8.5", "7.0.2", "8.6-rc-1", "7.0-milestone-1"] { #expect(Rules.isGradleVersionFolder(name), "\(name)") }
        for name in ["modules-2", "jars-9", "build-cache-1", "journal-1", "8", "latest"] { #expect(!Rules.isGradleVersionFolder(name), "\(name)") }
    }

    private func gradleHome(wrapperVersions: [String] = ["8.5"]) throws -> URL {
        let home = try makeRoot()
        for (index, version) in wrapperVersions.enumerated() {
            try writeText("Projects/app\(index)/gradle/wrapper/gradle-wrapper.properties", wrapper(version), in: home)
        }
        for folder in ["wrapper/dists/gradle-8.5-bin/h1/gradle-8.5/lib.jar", "wrapper/dists/gradle-7.0-all/h2/gradle-7.0/lib.jar",
                       "caches/8.5/a", "caches/7.0/a", "caches/modules-2/files-2.1/x.jar", "caches/jars-9/y.jar"] {
            try write(".gradle/" + folder, in: home, bytes: 200_000)
        }
        return home
    }

    @Test func gradleVersionsNoWrapperNamesAreSafeAndTheRestStaysOneReviewRow() async throws {
        let home = try gradleHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let items = await scan(environment(root: home))
        let stale = try #require(items.first { $0.id == "pkg.gradle.unreferenced" })
        let rest = try #require(items.first { $0.id == "pkg.gradle" })
        #expect(stale.safety == .safe && stale.action == .removeFolder && stale.busyBundleIDs == ["com.google.android.studio"])
        #expect(stale.paths.map { ($0 as NSString).lastPathComponent }.sorted() == ["7.0", "gradle-7.0-all"])
        #expect(rest.safety == .review && rest.action == .removeFolder)
        #expect(rest.paths.map { ($0 as NSString).lastPathComponent }.sorted() == ["8.5", "gradle-8.5-bin", "jars-9", "modules-2"])
    }

    @Test func gradleRowsPartitionTheFoldersSoNothingIsCountedTwice() async throws {
        let home = try gradleHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let items = await scan(environment(root: home))
        let paths = items.flatMap(\.paths)
        let everyChild = ["wrapper/dists", "caches"].flatMap { Rules.entries(in: home.path + "/.gradle/" + $0).map(\.path) }
        #expect(Set(paths) == Set(everyChild) && paths.count == everyChild.count)
        #expect(items.reduce(0) { $0 + $1.sizeBytes } == bytes(of: everyChild))
    }

    @Test func aWalkThatCouldNotFinishKeepsEveryGradleVersionInTheReviewRow() async throws {
        let home = try gradleHome()
        defer { try? FileManager.default.removeItem(at: home) }
        // Deeper than the walk goes: a wrapper there could name the version.
        try write("Projects/a/b/c/d/e/f/g/x", in: home)
        let items = await scan(environment(root: home))
        #expect(items.map(\.id) == ["pkg.gradle"])
        #expect(items[0].paths.count == 6, "every folder stays in the one row")
        #expect(eligible(items, root: home).isEmpty)
    }

    @Test func anUnreadableWrapperFileKeepsEveryGradleVersionInTheReviewRow() async throws {
        let home = try gradleHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try writeText("Projects/odd/gradle/wrapper/gradle-wrapper.properties", "distributionUrl=https\\://example.com/custom.zip\n", in: home)
        let items = await scan(environment(root: home))
        #expect(items.map(\.id) == ["pkg.gradle"])
    }

    @Test func withoutGradleFoldersThereIsNoRule() async throws {
        let home = try makeRoot()
        defer { try? FileManager.default.removeItem(at: home) }
        try writeText("Projects/app/gradle/wrapper/gradle-wrapper.properties", wrapper("8.5"), in: home)
        #expect(await scan(environment(root: home)).isEmpty)
    }

    @Test func everyReferencedGradleVersionLeavesNothingToCarveOut() async throws {
        let home = try gradleHome(wrapperVersions: ["8.5", "7.0"])
        defer { try? FileManager.default.removeItem(at: home) }
        let items = await scan(environment(root: home))
        #expect(items.map(\.id) == ["pkg.gradle"])
    }

    @Test func onlyTheSafeGradleRowJoinsAOneTapClean() async throws {
        let home = try gradleHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let items = await scan(environment(root: home))
        #expect(eligible(items, root: home) == ["pkg.gradle.unreferenced"])
    }

    @Test func hidingTheOldGradleRowStillHidesTheRowsItBecame() {
        #expect(SystemDataScanner.isHidden("pkg.gradle.unreferenced", in: ["pkg.gradle"]))
        #expect(!SystemDataScanner.isHidden("pkg.gradle.unreferenced", in: ["pkg.gradleX"]))
        #expect(!SystemDataScanner.isHidden("pkg.cargo", in: ["pkg.gradle"]))
    }
}
