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
                             toolSearchPaths: [String] = [], now: Date = Date()) -> SystemDataEnvironment {
        SystemDataEnvironment(home: root, systemRoot: root, temporaryDirectory: root.appending(path: "tmp"), toolSearchPaths: toolSearchPaths,
                              run: run, now: { now }, capacity: { nil })
    }

    private var inTenDays: Date { Date().addingTimeInterval(10 * 86_400) }
    /// Files are created now, and a folder's "added" date cannot be set: the clock moves past it instead.
    private var inFifteenDays: Date { Date().addingTimeInterval(15 * 86_400) }

    private func scan(_ env: SystemDataEnvironment, processEnvironment: [String: String] = [:]) async -> [SystemDataItem] {
        await SystemDataScanner.toolchainItems(env: env, control: StorageScanControl(maximumDuration: 30, maximumEntries: 1_000_000),
                                               links: HardLinkRegistry(), completeness: ScanCompleteness(), processEnvironment: processEnvironment)
    }

    /// A folder of fake tools, each an executable file, to be searched in place of the real ones.
    private func makeTools(_ names: [String], in root: URL) throws -> String {
        let folder = root.appending(path: "tools", directoryHint: .isDirectory)
        for name in names {
            try write("tools/" + name, in: root, bytes: 10)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.appending(path: name).path)
        }
        return folder.path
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

    @Test func withNoGradleProjectFoundTheUnusedVersionsWaitForConfirmation() async throws {
        let home = try gradleHome(wrapperVersions: [])
        defer { try? FileManager.default.removeItem(at: home) }
        let items = await scan(environment(root: home))
        let stale = try #require(items.first { $0.id == "pkg.gradle.unreferenced" })
        #expect(stale.safety == .review && stale.detail.hasPrefix("Doğrulanamadı:") && stale.detail.contains("hiçbir proje bulunamadı"))
        #expect(stale.warning?.contains("Gradle") == true)
        #expect(eligible(items, root: home).isEmpty)
    }

    @Test func aProjectInAnIdeFolderOutsideTheOldRootsKeepsItsVersion() async throws {
        let home = try gradleHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try writeText("IdeaProjects/tool/gradle/wrapper/gradle-wrapper.properties", wrapper("7.0", kind: "all"), in: home)
        let items = await scan(environment(root: home))
        #expect(items.map(\.id) == ["pkg.gradle"], "7.0 is used by a project in ~/IdeaProjects")
        for root in ["AndroidStudioProjects", "StudioProjects", "IdeaProjects", "XcodeProjects", "GitHub", "git", "work", "Sites"] {
            #expect(SystemDataCatalog.projectRoots.contains(root), "\(root)")
        }
    }

    @Test func hidingTheOldGradleRowStillHidesTheRowsItBecame() {
        #expect(SystemDataScanner.isHidden("pkg.gradle.unreferenced", in: ["pkg.gradle"]))
        #expect(!SystemDataScanner.isHidden("pkg.gradle.unreferenced", in: ["pkg.gradleX"]))
        #expect(!SystemDataScanner.isHidden("pkg.cargo", in: ["pkg.gradle"]))
    }

    // MARK: Android SDK

    @Test func onlyAVersionWrittenAsTextIsAPin() {
        let kotlin = Rules.androidBuildScript("android {\n    ndkVersion = \"26.1.10909125\"\n    buildToolsVersion = \"34.0.0\"\n}\n")
        #expect(kotlin == .init(isModule: true, ndkVersions: ["26.1.10909125"], buildToolsVersions: ["34.0.0"]))
        let groovy = Rules.androidBuildScript("android {\n  ndkVersion '25.1.8937393'\n  buildToolsVersion \"33.0.1\"\n}")
        #expect(groovy.ndkVersions == ["25.1.8937393"] && groovy.buildToolsVersions == ["33.0.1"])
        let indirect = Rules.androidBuildScript("android {\n  ndkVersion rootProject.ext.ndkVersion\n  ndkVersion = \"$ndk\"\n  buildToolsVersion = libs.versions.tools.get()\n}")
        #expect(indirect.isModule && indirect.ndkVersions.isEmpty && indirect.buildToolsVersions.isEmpty)
        let commented = Rules.androidBuildScript("android {\n  // ndkVersion \"25.0.0\"\n  /* buildToolsVersion \"30.0.0\" */\n}")
        #expect(commented.ndkVersions.isEmpty && commented.buildToolsVersions.isEmpty)
        let root = Rules.androidBuildScript("plugins { id 'com.android.application' version '8.1.0' apply false }")
        #expect(!root.isModule)
    }

    @Test func theNewestAndTheReferencedSdkVersionsStay() {
        func folders(_ names: [String]) -> [Rules.Entry] { names.map { .init(name: $0, path: "/sdk/" + $0) } }
        let ndk = folders(["25.1.8937393", "26.1.10909125", "27.0.12077973", "ndk-bundle", ".DS_Store"])
        #expect(Rules.staleSdkVersions(ndk, referenced: []).map(\.name) == ["25.1.8937393", "26.1.10909125"])
        #expect(Rules.staleSdkVersions(ndk, referenced: ["26.1.10909125"]).map(\.name) == ["25.1.8937393"])
        #expect(Rules.staleSdkVersions(folders(["9.0.0", "10.0.0"]), referenced: []).map(\.name) == ["9.0.0"], "10 is newer than 9")
        #expect(Rules.staleSdkVersions(folders(["34.0.0"]), referenced: []).isEmpty)
        #expect(Rules.staleSdkVersions([], referenced: []).isEmpty)
    }

    @Test func aReleaseIsNewerThanItsOwnReleaseCandidates() {
        func folders(_ names: [String]) -> [Rules.Entry] { names.map { .init(name: $0, path: "/sdk/" + $0) } }
        #expect(Rules.staleSdkVersions(folders(["35.0.0", "35.0.0-rc1"]), referenced: []).map(\.name) == ["35.0.0-rc1"])
        #expect(Rules.staleSdkVersions(folders(["35.0.0-rc1", "35.0.0-rc2"]), referenced: []).map(\.name) == ["35.0.0-rc1"])
        #expect(Rules.staleSdkVersions(folders(["34.0.0", "35.0.0-rc1"]), referenced: []).map(\.name) == ["34.0.0"], "a newer candidate is still newer")
        #expect(Rules.sdkVersionPrecedes("35.0.0-rc9", "35.0.0-rc10") && !Rules.sdkVersionPrecedes("35.0.0", "35.0.0"))
    }

    private func androidHome(modules: [String]) throws -> URL {
        let home = try makeRoot()
        for (index, script) in modules.enumerated() {
            try writeText("Projects/app\(index)/app/build.gradle", script, in: home)
        }
        for folder in ["ndk/25.1.8937393", "ndk/26.1.10909125", "ndk/27.0.12077973", "build-tools/33.0.1", "build-tools/34.0.0", "build-tools/35.0.0",
                       "platforms/android-34", "emulator"] {
            try write("Library/Android/sdk/\(folder)/file", in: home, bytes: 200_000)
        }
        return home
    }

    private let pinned = "android {\n  ndkVersion \"26.1.10909125\"\n  buildToolsVersion \"34.0.0\"\n}\n"

    @Test func oldAndroidVersionsAreSafeWhenEveryModuleNamesItsVersions() async throws {
        let home = try androidHome(modules: [pinned])
        defer { try? FileManager.default.removeItem(at: home) }
        let items = await scan(environment(root: home))
        let ndk = try #require(items.first { $0.id == "android.sdkComponents.ndk" })
        let tools = try #require(items.first { $0.id == "android.sdkComponents.buildTools" })
        #expect(ndk.safety == .safe && ndk.action == .removeFolder && ndk.paths.map { ($0 as NSString).lastPathComponent } == ["25.1.8937393"])
        #expect(tools.safety == .safe && tools.paths.map { ($0 as NSString).lastPathComponent } == ["33.0.1"])
        #expect(ndk.busyBundleIDs == ["com.google.android.studio"] && ndk.regeneration == .downloadsAgain)
        #expect(Set(eligible(items, root: home)) == ["android.sdkComponents.ndk", "android.sdkComponents.buildTools"])
    }

    @Test func androidRowsPartitionTheSdkFoldersSoNothingIsCountedTwice() async throws {
        let home = try androidHome(modules: [pinned])
        defer { try? FileManager.default.removeItem(at: home) }
        let items = await scan(environment(root: home))
        let rest = try #require(items.first { $0.id == "android.sdkComponents" })
        #expect(rest.safety == .review && rest.action == .removeFolder)
        #expect(rest.paths.map { ($0 as NSString).lastPathComponent }.sorted()
                == ["26.1.10909125", "27.0.12077973", "34.0.0", "35.0.0", "android-34", "file"])
        let everyChild = ["platforms", "build-tools", "ndk", "emulator"].flatMap { Rules.entries(in: home.path + "/Library/Android/sdk/" + $0).map(\.path) }
        let paths = items.flatMap(\.paths)
        #expect(Set(paths) == Set(everyChild) && paths.count == everyChild.count)
        #expect(items.reduce(0) { $0 + $1.sizeBytes } == bytes(of: everyChild))
    }

    @Test func aModuleWithoutAPinMakesTheOldVersionsReviewRows() async throws {
        let home = try androidHome(modules: [pinned, "android {\n  ndkVersion \"26.1.10909125\"\n}\n"])
        defer { try? FileManager.default.removeItem(at: home) }
        let items = await scan(environment(root: home))
        #expect(try #require(items.first { $0.id == "android.sdkComponents.ndk" }).safety == .safe)
        #expect(try #require(items.first { $0.id == "android.sdkComponents.buildTools" }).safety == .review)
        #expect(eligible(items, root: home) == ["android.sdkComponents.ndk"])
    }

    @Test func noAndroidModuleFoundMeansNothingIsKnownAboutDefaults() async throws {
        let home = try androidHome(modules: [])
        defer { try? FileManager.default.removeItem(at: home) }
        let items = await scan(environment(root: home))
        #expect(items.filter { $0.id.hasPrefix("android.sdkComponents.") }.count == 2 && items.filter { $0.id.hasPrefix("android.sdkComponents.") }.allSatisfy { $0.safety == .review })
        #expect(eligible(items, root: home).isEmpty)
    }

    @Test func anIncompleteWalkOrUnreadableScriptMakesTheOldVersionsReviewRows() async throws {
        let home = try androidHome(modules: [pinned])
        defer { try? FileManager.default.removeItem(at: home) }
        try write("Projects/a/b/c/d/e/f/g/x", in: home)
        let cut = await scan(environment(root: home))
        #expect(eligible(cut, root: home).isEmpty && cut.contains { $0.id == "android.sdkComponents.ndk" })
        try FileManager.default.removeItem(at: home.appending(path: "Projects/a"))
        try write("Projects/big/app/build.gradle", in: home, bytes: SystemDataToolchainRules.maximumReferenceFileBytes + 1)
        let unreadable = await scan(environment(root: home))
        #expect(eligible(unreadable, root: home).isEmpty && unreadable.contains { $0.id == "android.sdkComponents.ndk" })
    }

    @Test func platformsAloneStayOneReviewRowWithoutAnyWalk() async throws {
        let home = try makeRoot()
        defer { try? FileManager.default.removeItem(at: home) }
        try write("Library/Android/sdk/platforms/android-34/x", in: home)
        let items = await scan(environment(root: home))
        #expect(items.map(\.id) == ["android.sdkComponents"])
    }

    @Test func hidingTheOldSdkRowStillHidesTheRowsItBecame() {
        #expect(SystemDataScanner.isHidden("android.sdkComponents.ndk", in: ["android.sdkComponents"]))
    }

    // MARK: Flutter (FVM)

    @Test func fvmConfigsNameTheMainVersionAndEveryFlavor() throws {
        let rc = Data(#"{"flutter": "3.19.0", "flavors": {"dev": "3.22.1", "prod": "stable"}}"#.utf8)
        #expect(Rules.flutterVersions(fvmConfig: rc, key: "flutter") == ["3.19.0", "3.22.1", "stable"])
        let legacy = Data(#"{"flutterSdkVersion": "3.10.0"}"#.utf8)
        #expect(Rules.flutterVersions(fvmConfig: legacy, key: "flutterSdkVersion") == ["3.10.0"])
        #expect(Rules.flutterVersions(fvmConfig: legacy, key: "flutter") == nil)
        #expect(Rules.flutterVersions(fvmConfig: Data("not json".utf8), key: "flutter") == nil)
        #expect(Rules.flutterVersions(fvmConfig: Data(#"{"flutter": ""}"#.utf8), key: "flutter") == nil)
    }

    @Test func theFvmCacheIsInTheHomeFolderUnlessASettingNamesAnotherFolderInsideIt() {
        let home = URL(fileURLWithPath: "/Users/me")
        #expect(Rules.fvmCacheFolder(home: home, environment: [:]) == "/Users/me/fvm")
        #expect(Rules.fvmCacheFolder(home: home, environment: ["FVM_CACHE_PATH": "/Users/me/tools/fvm"]) == "/Users/me/tools/fvm")
        #expect(Rules.fvmCacheFolder(home: home, environment: ["FVM_CACHE_PATH": "/Volumes/x/fvm"]) == nil)
        #expect(Rules.fvmCacheFolder(home: home, environment: ["FVM_CACHE_PATH": "/Users/me/../other"]) == nil)
        #expect(Rules.fvmCacheFolder(home: home, environment: ["FVM_CACHE_PATH": "/Users/me"]) == nil)
    }

    private func fvmHome(pins: [String: String] = ["Projects/app/.fvmrc": #"{"flutter": "3.19.0"}"#], defaultVersion: String? = "3.22.1") throws -> (URL, String) {
        let home = try makeRoot()
        for (path, text) in pins { try writeText(path, text, in: home) }
        for version in ["3.10.0", "3.19.0", "3.22.1", "3.24.0"] { try write("fvm/versions/\(version)/bin/flutter", in: home, bytes: 200_000) }
        for version in ["3.10.0", "3.19.0", "3.22.1", "3.24.0"] {
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: home.path + "/fvm/versions/\(version)/bin/flutter")
        }
        try write("fvm/versions/somefork/3.0.0/bin/flutter", in: home)
        if let defaultVersion {
            try FileManager.default.createSymbolicLink(atPath: home.path + "/fvm/default", withDestinationPath: home.path + "/fvm/versions/" + defaultVersion)
        }
        return (home, try makeTools(["fvm"], in: home))
    }

    private func flutterRows(_ items: [SystemDataItem]) -> [SystemDataItem] { items.filter { $0.id.hasPrefix("toolchain.fvm.") } }

    @Test func eachUnpinnedFlutterVersionIsASafeRowRemovedThroughFvm() async throws {
        let (home, tools) = try fvmHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let rows = flutterRows(await scan(environment(root: home, toolSearchPaths: [tools])))
        #expect(rows.map(\.id) == ["toolchain.fvm.3.10.0", "toolchain.fvm.3.24.0"].sorted(), "3.19.0 is pinned, 3.22.1 is the global default, somefork is no SDK")
        for row in rows {
            #expect(row.safety == .safe && row.sizeKnown && row.sizeBytes >= 200_000)
            let version = String(row.id.dropFirst("toolchain.fvm.".count))
            #expect(row.action == .run(SystemDataCommand(tools + "/fvm", ["remove", version])))
        }
        #expect(Set(eligible(rows, root: home)) == Set(rows.map(\.id)))
    }

    @Test func flavorsKeepTheirVersionsToo() async throws {
        let (home, tools) = try fvmHome(pins: ["Projects/app/.fvmrc": #"{"flutter": "3.19.0", "flavors": {"beta": "3.24.0"}}"#])
        defer { try? FileManager.default.removeItem(at: home) }
        #expect(flutterRows(await scan(environment(root: home, toolSearchPaths: [tools]))).map(\.id) == ["toolchain.fvm.3.10.0"])
    }

    @Test func theOlderConfigFormatPinsVersionsToo() async throws {
        let (home, tools) = try fvmHome(pins: ["Projects/app/.fvm/fvm_config.json": #"{"flutterSdkVersion": "3.10.0"}"#])
        defer { try? FileManager.default.removeItem(at: home) }
        #expect(flutterRows(await scan(environment(root: home, toolSearchPaths: [tools]))).map(\.id) == ["toolchain.fvm.3.19.0", "toolchain.fvm.3.24.0"])
    }

    @Test func anUnreadablePinOrACutWalkMakesTheFlutterRowsReview() async throws {
        let (home, tools) = try fvmHome(pins: ["Projects/app/.fvmrc": #"{"flutter": "3.19.0"}"#, "Projects/odd/.fvmrc": "{broken"])
        defer { try? FileManager.default.removeItem(at: home) }
        let unreadable = flutterRows(await scan(environment(root: home, toolSearchPaths: [tools])))
        #expect(!unreadable.isEmpty && unreadable.allSatisfy { $0.safety == .review })
        #expect(eligible(unreadable, root: home).isEmpty)
        try FileManager.default.removeItem(at: home.appending(path: "Projects/odd"))
        try write("Projects/a/b/c/d/e/f/g/x", in: home)
        let cut = flutterRows(await scan(environment(root: home, toolSearchPaths: [tools])))
        #expect(!cut.isEmpty && cut.allSatisfy { $0.safety == .review })
    }

    @Test func aGlobalDefaultThatCannotBeFollowedMakesTheFlutterRowsReview() async throws {
        let (home, tools) = try fvmHome(defaultVersion: nil)
        defer { try? FileManager.default.removeItem(at: home) }
        try write("fvm/default/marker", in: home)
        let rows = flutterRows(await scan(environment(root: home, toolSearchPaths: [tools])))
        #expect(!rows.isEmpty && rows.allSatisfy { $0.safety == .review })
    }

    @Test func anUnreadableDefaultLinkIsNamedAsTheReasonNotTheScan() async throws {
        let (home, tools) = try fvmHome(defaultVersion: nil)
        defer { try? FileManager.default.removeItem(at: home) }
        try write("fvm/default/marker", in: home)
        let rows = flutterRows(await scan(environment(root: home, toolSearchPaths: [tools])))
        #expect(!rows.isEmpty && rows.allSatisfy { $0.detail.contains("(default)") && !$0.detail.contains("taranamadı") })
        #expect(rows.allSatisfy { $0.warning?.hasPrefix("Flutter ") == true })
    }

    @Test func withNoFlutterProjectFoundTheVersionsWaitForConfirmation() async throws {
        let (home, tools) = try fvmHome(pins: [:])
        defer { try? FileManager.default.removeItem(at: home) }
        let rows = flutterRows(await scan(environment(root: home, toolSearchPaths: [tools])))
        #expect(!rows.isEmpty && rows.allSatisfy { $0.safety == .review && $0.detail.contains("hiçbir proje bulunamadı") })
    }

    @Test func onlyVersionAndChannelNamesAreGivenToFvmRemove() {
        for name in ["3.19.0", "v3.19.0", "3.22.0-0.1.pre", "3.19.0@beta", "stable", "beta", "master", "f4c74a6ec3"] {
            #expect(Rules.isFlutterVersionName(name), "\(name)")
        }
        for name in ["-rf", "--help", "-3.19.0", "3.19", "custom fork", "../3.19.0", "3.19.0 --force", "STABLE", ""] {
            #expect(!Rules.isFlutterVersionName(name), "\(name)")
        }
    }

    @Test func aFolderNamedLikeAnOptionIsNeverOffered() async throws {
        let (home, tools) = try fvmHome()
        defer { try? FileManager.default.removeItem(at: home) }
        for name in ["-rf", "--all"] {
            try write("fvm/versions/\(name)/bin/flutter", in: home)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: home.path + "/fvm/versions/\(name)/bin/flutter")
        }
        let env = environment(root: home, toolSearchPaths: [tools])
        let rows = flutterRows(await scan(env))
        #expect(rows.map(\.id) == ["toolchain.fvm.3.10.0", "toolchain.fvm.3.24.0"])
        let forged = SystemDataItem(id: "toolchain.fvm.-rf", group: .toolchains, title: "x", detail: "", safety: .safe, regeneration: .downloadsAgain,
                                    paths: [home.path + "/fvm/versions/-rf"], sizeBytes: 1, action: .run(SystemDataCommand(tools + "/fvm", ["remove", "-rf"])))
        #expect(await Rules.reprove(forged, env: env, references: freshReferences(home)) == false)
    }

    @Test func fvmSettingsThatNameAnotherCacheOrCannotBeReadMakeTheRowsWait() async throws {
        let (home, tools) = try fvmHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let env = environment(root: home, toolSearchPaths: [tools])
        let safeRow = try #require(flutterRows(await scan(env)).first)
        let settings = "Library/Application Support/fvm/.fvmrc"
        try writeText(settings, #"{"cachePath": "~/fvm"}"#, in: home)
        #expect(flutterRows(await scan(env)).allSatisfy { $0.safety == .safe }, "the setting names the scanned folder")
        try writeText(settings, #"{"cachePath": "/Volumes/Work/fvm"}"#, in: home)
        let moved = flutterRows(await scan(env))
        #expect(!moved.isEmpty && moved.allSatisfy { $0.safety == .review && $0.detail.contains("başka bir klasörde") })
        #expect(await Rules.reprove(safeRow, env: env, references: freshReferences(home)) == false)
        try writeText(settings, "{broken", in: home)
        let broken = flutterRows(await scan(env))
        #expect(!broken.isEmpty && broken.allSatisfy { $0.safety == .review && $0.detail.contains("ayar dosyası okunamadı") })
        try FileManager.default.removeItem(at: home.appending(path: settings))
        try writeText("fvm/.settings", #"{"cachePath": 5}"#, in: home)
        #expect(flutterRows(await scan(env)).allSatisfy { $0.safety == .review }, "an FVM 2 settings file is read too")
        #expect(Rules.fvmCacheSetting(home: home, cacheFolder: home.path + "/fvm") == .unreadable)
    }

    @Test func withoutFvmOrItsCacheThereIsNoFlutterRule() async throws {
        let (home, tools) = try fvmHome()
        defer { try? FileManager.default.removeItem(at: home) }
        #expect(flutterRows(await scan(environment(root: home))).isEmpty, "fvm is not installed")
        try FileManager.default.removeItem(at: home.appending(path: "fvm"))
        #expect(flutterRows(await scan(environment(root: home, toolSearchPaths: [tools]))).isEmpty, "no cache folder")
    }

    @Test func theFvmCachePathSettingIsHonouredInsideTheHomeFolder() async throws {
        let (home, tools) = try fvmHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(at: home.appending(path: "elsewhere"), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: home.appending(path: "fvm"), to: home.appending(path: "elsewhere/cache"))
        let env = environment(root: home, toolSearchPaths: [tools])
        #expect(flutterRows(await scan(env)).isEmpty)
        let honoured = await scan(env, processEnvironment: ["FVM_CACHE_PATH": home.path + "/elsewhere/cache"])
        #expect(!flutterRows(honoured).isEmpty)
        let outside = await scan(env, processEnvironment: ["FVM_CACHE_PATH": "/Volumes/x/cache"])
        #expect(flutterRows(outside).isEmpty)
    }

    // MARK: Terraform

    private func lock(_ providers: [(String, String)]) -> String {
        "# This file is maintained automatically by \"terraform init\".\n\n" + providers.map { provider, version in
            "provider \"\(provider)\" {\n  version     = \"\(version)\"\n  constraints = \"~> 5.0\"\n  hashes = [\n    \"h1:abc=\",\n  ]\n}\n"
        }.joined(separator: "\n")
    }

    @Test func aLockFileNamesEachProviderAndVersion() throws {
        let text = lock([("registry.terraform.io/hashicorp/aws", "5.31.0"), ("registry.opentofu.org/hashicorp/null", "3.2.1")])
        let parsed = try #require(Rules.terraformLockProviders(text))
        #expect(parsed.map { "\($0.provider)@\($0.version)" } == ["registry.terraform.io/hashicorp/aws@5.31.0", "registry.opentofu.org/hashicorp/null@3.2.1"])
        #expect(try #require(Rules.terraformLockProviders("")).isEmpty)
        #expect(Rules.terraformLockProviders("provider \"registry.terraform.io/hashicorp/aws\" {\n  constraints = \"1\"\n}\n") == nil)
    }

    private let awsHost = "registry.terraform.io/hashicorp"

    private func terraformHome(locks: [String: String]? = nil) throws -> URL {
        let home = try makeRoot()
        let files = locks ?? ["Projects/infra/.terraform.lock.hcl": lock([("\(awsHost)/aws", "5.31.0")])]
        for (path, text) in files { try writeText(path, text, in: home) }
        for version in ["5.31.0", "4.67.0"] { try write(".terraform.d/plugin-cache/\(awsHost)/aws/\(version)/darwin_arm64/terraform-provider-aws", in: home, bytes: 200_000) }
        try write(".terraform.d/plugin-cache/\(awsHost)/random/3.6.0/darwin_arm64/terraform-provider-random", in: home, bytes: 200_000)
        try write(".terraform.d/plugin-cache/darwin_arm64/terraform-provider-old_v1.0.0", in: home)
        return home
    }

    private func terraformRow(_ items: [SystemDataItem]) -> SystemDataItem? { items.first { $0.id == "toolchain.terraform.unreferenced" } }

    @Test func providerVersionsNoLockFilePinsAreSafe() async throws {
        let home = try terraformHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let items = await scan(environment(root: home))
        let row = try #require(terraformRow(items))
        #expect(row.safety == .safe && row.action == .removeFolder && row.sizeBytes >= 400_000)
        #expect(row.paths.map { $0.replacingOccurrences(of: home.path + "/.terraform.d/plugin-cache/" + awsHost + "/", with: "") }.sorted()
                == ["aws/4.67.0", "random/3.6.0"], "the pinned aws 5.31.0 and the old flat layout stay")
        #expect(eligible(items, root: home) == ["toolchain.terraform.unreferenced"])
    }

    @Test func aVersionPinnedByAnyProjectStays() async throws {
        let home = try terraformHome(locks: ["Projects/a/.terraform.lock.hcl": lock([("\(awsHost)/aws", "5.31.0")]),
                                           "Documents/b/.terraform.lock.hcl": lock([("\(awsHost)/aws", "4.67.0"), ("\(awsHost)/random", "3.6.0")])])
        defer { try? FileManager.default.removeItem(at: home) }
        #expect(terraformRow(await scan(environment(root: home))) == nil)
    }

    @Test func anUnreadableLockOrACutWalkMakesTheTerraformRowReview() async throws {
        let home = try terraformHome(locks: ["Projects/infra/.terraform.lock.hcl": lock([("\(awsHost)/aws", "5.31.0")]),
                                            "Projects/odd/.terraform.lock.hcl": "provider \"\(awsHost)/aws\" {\n}\n"])
        defer { try? FileManager.default.removeItem(at: home) }
        let unreadable = await scan(environment(root: home))
        #expect(try #require(terraformRow(unreadable)).safety == .review && eligible(unreadable, root: home).isEmpty)
        try FileManager.default.removeItem(at: home.appending(path: "Projects/odd"))
        try write("Projects/a/b/c/d/e/f/g/x", in: home)
        let cut = await scan(environment(root: home))
        #expect(try #require(terraformRow(cut)).safety == .review && eligible(cut, root: home).isEmpty)
    }

    @Test func withNoTerraformProjectFoundTheProvidersWaitForConfirmation() async throws {
        let home = try terraformHome(locks: [:])
        defer { try? FileManager.default.removeItem(at: home) }
        let items = await scan(environment(root: home))
        let row = try #require(terraformRow(items))
        #expect(row.safety == .review && row.detail.contains("hiçbir proje bulunamadı") && row.warning?.contains("terraform init") == true)
        #expect(eligible(items, root: home).isEmpty)
    }

    @Test func withoutAPluginCacheThereIsNoTerraformRule() async throws {
        let home = try makeRoot()
        defer { try? FileManager.default.removeItem(at: home) }
        try writeText("Projects/infra/.terraform.lock.hcl", lock([("\(awsHost)/aws", "5.31.0")]), in: home)
        #expect(await scan(environment(root: home)).isEmpty)
    }

    // MARK: Homebrew

    @Test func theDryRunSizeIsReadInBytes() {
        func parse(_ text: String) -> Int64? { Rules.homebrewFreedBytes(dryRunOutput: text) }
        #expect(parse("==> This operation would free approximately 1.7GB of disk space.\n") == 1_700_000_000)
        #expect(parse("Would remove: /x (3B)\n==> This operation would free approximately 381.8MB of disk space.") == 381_800_000)
        #expect(parse("==> This operation would free approximately 12KB of disk space.") == 12_000)
        #expect(parse("==> This operation would free approximately 0B of disk space.") == 0)
        #expect(parse("==> This operation would free approximately 64B of disk space.") == 64)
        #expect(parse("==> This operation would free approximately 1.2.3GB of disk space.") == nil)
        #expect(parse("==> This operation would free approximately GB of disk space.") == nil)
        #expect(parse("Nothing to clean up") == nil)
        #expect(parse("") == nil)
    }

    private func brewHome() throws -> (URL, String) {
        let home = try makeRoot()
        try write("Library/Caches/Homebrew/downloads/pkg.tar", in: home, bytes: 300_000)
        return (home, try makeTools(["brew"], in: home))
    }

    private func brewRunner(output: String?, log: CommandLog) -> SystemDataEnvironment.CommandRunner {
        { executable, arguments in
            log.add(([executable] + arguments).joined(separator: " "))
            return output
        }
    }

    private final class CommandLog: @unchecked Sendable {
        private let lock = NSLock()
        private var lines: [String] = []
        func add(_ line: String) { lock.withLock { lines.append(line) } }
        var all: [String] { lock.withLock { lines } }
    }

    @Test func homebrewIsOneSafeCommandRowSizedByItsDryRun() async throws {
        let (home, tools) = try brewHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let log = CommandLog()
        let env = environment(root: home, run: brewRunner(output: regenerableDryRun(home), log: log), toolSearchPaths: [tools])
        let items = await scan(env)
        let row = try #require(items.first { $0.id == "pkg.homebrew" })
        #expect(items.filter { $0.id == "pkg.homebrew" }.count == 1)
        #expect(row.safety == .safe && row.sizeKnown && row.sizeBytes == 2_500_000)
        #expect(row.action == .run(SystemDataCommand("/usr/bin/env", ["HOMEBREW_NO_AUTOREMOVE=1", tools + "/brew", "cleanup", "--prune=all"])))
        #expect(log.all == ["/usr/bin/env HOMEBREW_NO_AUTOREMOVE=1 \(tools)/brew cleanup --prune=all --dry-run"])
        #expect(row.paths == [home.path + "/Library/Caches/Homebrew"])
        #expect(eligible(items, root: home) == ["pkg.homebrew"])
    }

    private func regenerableDryRun(_ home: URL) -> String {
        "Would remove: \(home.path)/Library/Caches/Homebrew/downloads/pkg.tar (300KB)\n==> This operation would free approximately 2.5MB of disk space.\n"
    }

    @Test func dryRunLinesAreSortedIntoRegenerableFilesOldVersionsAndEverythingElse() {
        let cache = "/Users/me/Library/Caches/Homebrew"
        let logs = "/Users/me/Library/Logs/Homebrew"
        let ruby = "/opt/homebrew/Library/Homebrew/vendor/portable-ruby"
        func scope(_ lines: [String], current: String? = "4.0.8") -> Rules.HomebrewCleanupScope? {
            Rules.homebrewCleanupScope(dryRunOutput: (lines + ["==> This operation would free approximately 1MB of disk space."]).joined(separator: "\n"),
                                       cacheFolder: cache, logsFolder: logs, currentPortableRuby: { $0 == ruby ? current : nil })
        }
        #expect(scope(["Would remove: \(cache)/downloads/a--b.tar.gz (1.2MB)", "Would remove: \(cache)/Cask/x.dmg (3MB)"]) == .regenerableOnly)
        #expect(scope(["Would remove: \(logs)/node (64B)", "Would remove: \(ruby)/4.0.7 (1,707 files, 34.6MB)",
                       "Would remove: \(ruby)/4.0.7_1 (1,707 files, 34.6MB)", "Would remove: \(cache)/a (1MB)"]) == .regenerableOnly)
        #expect(scope(["Would remove: \(ruby)/4.0.8 (1,707 files, 34.6MB)"]) == .beyondCache, "the Ruby in use is never counted as old")
        #expect(scope(["Would remove: \(ruby)/4.0.7 (1,707 files, 34.6MB)"], current: nil) == .beyondCache, "an unreadable current link proves nothing")
        #expect(scope(["Would remove: \(ruby)/current (1 file, 1B)"]) == .beyondCache)
        #expect(scope(["Would remove: \(ruby)/4.0.7/lib/ruby (1MB)"]) == .beyondCache, "only whole version folders count")
        #expect(scope(["Would remove: /tmp/vendor/portable-ruby/4.0.7 (1MB)"]) == .beyondCache, "only Homebrew's own vendor folder counts")
        #expect(scope(["Would remove: \(logs)/../Other/file (1MB)"]) == .beyondCache, "a path that only looks like it is in the logs")
        #expect(scope(["Would remove: \(cache)/a (1MB)", "Would remove: /opt/homebrew/Cellar/node/22.1.0 (2,345 files, 80MB)"]) == .oldInstalledVersions)
        #expect(scope(["Would remove: /opt/homebrew/Caskroom/firefox/120.0 (1 file, 300MB)", "Would remove: \(logs)/node (64B)"]) == .oldInstalledVersions)
        #expect(scope(["Would remove (broken link): /opt/homebrew/bin/old"]) == .beyondCache)
        #expect(scope(["Would remove: \(cache)/../Other/file (1MB)"]) == .beyondCache, "a path that only looks like it is in the cache")
        #expect(scope(["Would remove: something odd"]) == nil)
        #expect(scope([]) == nil, "nothing listed proves nothing")
    }

    @Test func aDryRunListsTheLogsOnlyWhenALinePointsInsideTheLogsFolder() {
        let logs = "/Users/me/Library/Logs/Homebrew"
        func lists(_ lines: [String]) -> Bool { Rules.homebrewDryRunListsLogs(dryRunOutput: lines.joined(separator: "\n"), logsFolder: logs) }
        #expect(lists(["Would remove: /Users/me/Library/Caches/Homebrew/a (1MB)", "Would remove: \(logs)/node (64B)"]))
        #expect(!lists(["Would remove: /Users/me/Library/Caches/Homebrew/a (1MB)"]))
        #expect(!lists(["Would remove: /var/log/homebrew/node (64B)"]), "logs kept elsewhere (HOMEBREW_LOGS) are not this folder")
        #expect(!lists(["Would remove: \(logs)/../Other/file (1MB)"]), "a path that only looks like it is in the logs")
        #expect(!lists(["\(logs)/node"]), "only the lines that say what would go count")
    }

    @Test func oldVersionsOfInstalledPackagesMakeTheHomebrewRowWaitForConfirmation() async throws {
        let (home, tools) = try brewHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let output = regenerableDryRun(home) + "Would remove: /opt/homebrew/Cellar/node/22.1.0 (2,345 files, 80MB)\n"
        let items = await scan(environment(root: home, run: brewRunner(output: output, log: CommandLog()), toolSearchPaths: [tools]))
        let row = try #require(items.first { $0.id == "pkg.homebrew" })
        #expect(row.safety == .review && row.regeneration == .doesNotReturn && row.warning?.contains("eski sürümleri") == true)
        #expect(!row.detail.contains("dokunmaz") && eligible(items, root: home).isEmpty)
        let logs = regenerableDryRun(home) + "Would remove: \(home.path)/Library/Logs/Homebrew/node (64B)\n"
        let logRow = try #require(await scan(environment(root: home, run: brewRunner(output: logs, log: CommandLog()), toolSearchPaths: [tools])).first)
        #expect(logRow.safety == .safe && logRow.warning == nil, "install logs are made again by brew")
        let links = regenerableDryRun(home) + "Would remove (broken link): /opt/homebrew/bin/old\n"
        let linkRow = try #require(await scan(environment(root: home, run: brewRunner(output: links, log: CommandLog()), toolSearchPaths: [tools])).first)
        #expect(linkRow.safety == .review && linkRow.warning?.contains("Önbellek dışındaki") == true)
    }

    @Test func aFailingOrUnreadableDryRunNeverFallsBackToASafeFolderRow() async throws {
        let (home, tools) = try brewHome()
        defer { try? FileManager.default.removeItem(at: home) }
        for output in [nil, "Error: something\n", "==> This operation would free approximately 2.5MB of disk space.\n"] {
            let items = await scan(environment(root: home, run: brewRunner(output: output, log: CommandLog()), toolSearchPaths: [tools]))
            let rows = items.filter { $0.id == "pkg.homebrew" }
            #expect(rows.count == 1)
            #expect(rows[0].safety == .review && rows[0].detail.hasPrefix("Doğrulanamadı:") && !rows[0].sizeKnown && rows[0].warning != nil)
            #expect(rows[0].action == .run(SystemDataCommand("/usr/bin/env", ["HOMEBREW_NO_AUTOREMOVE=1", tools + "/brew", "cleanup", "--prune=all"])))
            #expect(eligible(items, root: home).isEmpty)
        }
    }

    @Test func withoutBrewTheDownloadFolderIsTheRowAndNothingIsRun() async throws {
        let (home, _) = try brewHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let log = CommandLog()
        let items = await scan(environment(root: home, run: brewRunner(output: "would free approximately 9GB", log: log)))
        #expect(items.map(\.id) == ["pkg.homebrew"] && items[0].action == .removeContents)
        #expect(log.all.isEmpty)
    }

    @Test func aDryRunThatFreesNothingOffersNothing() async throws {
        let (home, tools) = try brewHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let env = environment(root: home, run: brewRunner(output: "==> This operation would free approximately 0B of disk space.", log: CommandLog()), toolSearchPaths: [tools])
        #expect(await scan(env).isEmpty)
        let silent = environment(root: home, run: brewRunner(output: "", log: CommandLog()), toolSearchPaths: [tools])
        #expect(await scan(silent).isEmpty, "brew prints nothing when there is nothing to clean")
    }

    @Test func theFixedCatalogNoLongerHoldsTheHomebrewRow() {
        #expect(!SystemDataCatalog.probes().contains { $0.id == "pkg.homebrew" })
    }

    // MARK: uv

    private func uvHome() throws -> URL {
        let home = try makeRoot()
        try write(".cache/uv/archive-v0/pkg/file", in: home, bytes: 300_000)
        try write("Library/Caches/uv/wheels/w", in: home, bytes: 100_000)
        return home
    }

    @Test func uvsCacheIsNoLongerPartOfThePipRow() throws {
        let pip = try #require(SystemDataCatalog.probes().first { $0.id == "pkg.pip" })
        #expect(!pip.locations.contains { $0.contains("uv") })
        #expect(pip.locations.contains(".cache/pip") && pip.locations.contains("Library/Caches/pip"))
    }

    @Test func withUvTheCacheIsCleanedByUvButAnUnknownSizeIsNeverSafe() async throws {
        let home = try uvHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let tools = try makeTools(["uv"], in: home)
        let items = await scan(environment(root: home, toolSearchPaths: [tools]))
        let row = try #require(items.first { $0.id == "pkg.uv" })
        #expect(items.count == 1 && row.safety == .review && !row.sizeKnown && row.sizeBytes == 0)
        #expect(row.detail.hasPrefix("Doğrulanamadı:") && row.warning?.contains("wheel") == true)
        #expect(row.action == .run(SystemDataCommand(tools + "/uv", ["cache", "prune"])))
        #expect(Set(row.paths) == [home.path + "/.cache/uv", home.path + "/Library/Caches/uv"])
        #expect(eligible(items, root: home).isEmpty)
    }

    @Test func withoutUvTheFolderWaitsForConfirmationWithItsMeasuredSize() async throws {
        let home = try uvHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let items = await scan(environment(root: home))
        let row = try #require(items.first { $0.id == "pkg.uv" })
        #expect(row.safety == .review && row.sizeKnown && row.sizeBytes >= 400_000 && row.action == .removeContents)
        #expect(row.detail.hasPrefix("Doğrulanamadı:") && row.warning?.contains("uvx") == true)
        #expect(eligible(items, root: home).isEmpty)
    }

    @Test func withoutACacheFolderThereIsNoUvRow() async throws {
        let home = try makeRoot()
        defer { try? FileManager.default.removeItem(at: home) }
        let tools = try makeTools(["uv"], in: home)
        #expect(await scan(environment(root: home, toolSearchPaths: [tools])).isEmpty)
    }

    @Test func hidingThePipRowStillHidesTheUvRow() {
        #expect(SystemDataScanner.isHidden("pkg.uv", in: ["pkg.pip"]))
        #expect(!SystemDataScanner.isHidden("pkg.uv", in: ["pkg.npm"]))
    }

    // MARK: Hugging Face

    private func setAccess(_ relative: String, in root: URL, daysAgo: Int) {
        let when = Date().addingTimeInterval(-Double(daysAgo) * 86_400).timeIntervalSince1970
        var times = [timeval(tv_sec: Int(when), tv_usec: 0), timeval(tv_sec: Int(when), tv_usec: 0)]
        utimes(root.appending(path: relative).path, &times)
    }

    private func huggingFaceHome() throws -> URL {
        let home = try makeRoot()
        try write(".cache/huggingface/hub/models--org--old/blobs/a", in: home, bytes: 300_000)
        try write(".cache/huggingface/hub/models--org--old/blobs/b", in: home, bytes: 100_000)
        try write(".cache/huggingface/hub/datasets--org--set/blobs/c", in: home, bytes: 100_000)
        try write(".cache/huggingface/hub/models--org--fresh/blobs/d", in: home, bytes: 100_000)
        setAccess(".cache/huggingface/hub/models--org--old/blobs/a", in: home, daysAgo: 200)
        setAccess(".cache/huggingface/hub/models--org--old/blobs/b", in: home, daysAgo: 120)
        setAccess(".cache/huggingface/hub/datasets--org--set/blobs/c", in: home, daysAgo: 100)
        return home
    }

    private func huggingFaceRows(_ env: SystemDataEnvironment) async -> [String: SystemDataItem] {
        let items = await SystemDataScanner.huggingFaceItems(env: env, control: StorageScanControl(maximumDuration: 30, maximumEntries: 1_000_000),
                                                             links: HardLinkRegistry(), completeness: ScanCompleteness())
        return Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
    }

    @Test func theNewestBlobAccessDecidesWhetherARepositoryIsUnused() throws {
        let home = try huggingFaceHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let hub = home.path + "/.cache/huggingface/hub/"
        #expect(Rules.isUnusedHuggingFaceRepository(repositoryFolder: hub + "models--org--old", now: Date()))
        #expect(!Rules.isUnusedHuggingFaceRepository(repositoryFolder: hub + "models--org--fresh", now: Date()))
        #expect(!Rules.isUnusedHuggingFaceRepository(repositoryFolder: hub + "models--org--missing", now: Date()), "unreadable is not unused")
        setAccess(".cache/huggingface/hub/models--org--old/blobs/b", in: home, daysAgo: 3)
        #expect(!Rules.isUnusedHuggingFaceRepository(repositoryFolder: hub + "models--org--old", now: Date()))
    }

    private func hubRunner(_ version: String?, log: CommandLog = CommandLog()) -> SystemDataEnvironment.CommandRunner {
        { executable, arguments in
            log.add(([executable] + arguments).joined(separator: " "))
            return arguments == ["version"] ? version : nil
        }
    }

    @Test func theHubClientVersionIsReadFromItsOutput() {
        #expect(Rules.huggingFaceMajorVersion("huggingface_hub version: 1.1.4\n") == 1)
        #expect(Rules.huggingFaceMajorVersion("hf version\n  version: 1.2.0\n") == 1)
        #expect(Rules.huggingFaceMajorVersion("huggingface_hub version: 0.36.0") == 0)
        #expect(Rules.huggingFaceMajorVersion("Python 3.12.1 at /opt/hf-1.0.0/bin") == nil, "a number that is not the version")
        #expect(Rules.huggingFaceMajorVersion("version: 0.36.0\nPython version: 3.12.1") == nil, "two majors are not one answer")
        #expect(Rules.huggingFaceMajorVersion("unknown") == nil)
    }

    @Test func withTheHubClientEachRepositoryIsRemovedThroughItAndStaysReview() async throws {
        let home = try huggingFaceHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let tools = try makeTools(["hf"], in: home)
        let log = CommandLog()
        let rows = await huggingFaceRows(environment(root: home, run: hubRunner("huggingface_hub version: 1.1.4", log: log), toolSearchPaths: [tools]))
        #expect(log.all == [tools + "/hf version"], "asked once per scan, read-only")
        #expect(rows["ai.huggingface.models--org--old"]?.action == .run(SystemDataCommand(tools + "/hf", ["cache", "rm", "model/org/old", "--yes"])))
        #expect(rows["ai.huggingface.datasets--org--set"]?.action == .run(SystemDataCommand(tools + "/hf", ["cache", "rm", "dataset/org/set", "--yes"])))
        #expect(rows.count == 3 && rows.values.allSatisfy { $0.safety == .review && $0.sizeBytes > 0 })
        #expect(eligible(Array(rows.values), root: home).isEmpty)
    }

    @Test func aHubClientOlderThanOneOrOfUnknownVersionIsNotUsedAndSaysWhy() async throws {
        let home = try huggingFaceHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let tools = try makeTools(["hf"], in: home)
        for version in ["huggingface_hub version: 0.36.0", nil] {
            let log = CommandLog()
            let rows = await huggingFaceRows(environment(root: home, run: hubRunner(version, log: log), toolSearchPaths: [tools]))
            #expect(rows.count == 3 && rows.values.allSatisfy { $0.safety == .review && $0.action == .removeFolder && $0.detail.contains("1.0") })
            #expect(!log.all.contains { $0.contains("cache") }, "nothing but the version is asked")
        }
    }

    @Test func aRepositoryNobodyReadFor90DaysSaysSoInItsDetail() async throws {
        let home = try huggingFaceHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let tools = try makeTools(["hf"], in: home)
        let rows = await huggingFaceRows(environment(root: home, run: hubRunner("huggingface_hub version: 1.0.0"), toolSearchPaths: [tools]))
        #expect(rows["ai.huggingface.models--org--old"]?.detail.contains("90") == true)
        #expect(rows["ai.huggingface.datasets--org--set"]?.detail.contains("90") == true)
        #expect(rows["ai.huggingface.models--org--fresh"]?.detail.contains("90") == false)
    }

    @Test func withoutTheHubClientTheFolderIsRemovedAsBefore() async throws {
        let home = try huggingFaceHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let rows = await huggingFaceRows(environment(root: home))
        #expect(rows.count == 3 && rows.values.allSatisfy { $0.action == .removeFolder && $0.safety == .review && !$0.detail.contains("hf cache") })
    }

    // MARK: Playwright

    @Test func aBrowsersFileNamesBuildsTheWayTheCacheFoldersDo() throws {
        let json = Data(#"{"comment": "x", "browsers": [{"name": "chromium", "revision": "1155"}, {"name": "chromium-headless-shell", "revision": "1155"}, {"name": "ffmpeg", "revision": "1011"}]}"#.utf8)
        #expect(Rules.playwrightBrowsers(json) == ["chromium-1155", "chromium_headless_shell-1155", "ffmpeg-1011"])
        #expect(Rules.playwrightBrowsers(Data("{}".utf8)) == nil)
        #expect(Rules.playwrightBrowsers(Data("nope".utf8)) == nil)
    }

    private let browserBuilds = ["chromium-1248", "chromium-1255", "chromium_headless_shell-1248", "chromium_headless_shell-1255", "ffmpeg-1013", "webkit-2370"]

    /// Where pnpm and Bun put a package: not the project's top-level `node_modules/playwright-core`.
    private let playwrightPackage = "Projects/web/node_modules/.pnpm/playwright-core@1.50.0/node_modules/playwright-core"

    /// Registers a Playwright package the way `playwright install` does: a file in `.links` holding its path.
    private func link(_ relativePackage: String, named name: String = "a1b2", in home: URL) throws {
        try writeText("Library/Caches/ms-playwright/.links/\(name)", home.path + "/" + relativePackage, in: home)
    }

    private func playwrightHome(projectBrowsers: String? = #"{"browsers": [{"name": "chromium", "revision": "1248"}]}"#) throws -> URL {
        let home = try makeRoot()
        for name in browserBuilds + ["mcp-chrome-ab12", "b"] { try write("Library/Caches/ms-playwright/\(name)/x", in: home, bytes: 200_000) }
        try write("Library/Caches/Cypress/13.0.0/Cypress", in: home, bytes: 200_000)
        try FileManager.default.createDirectory(at: home.appending(path: "Library/Caches/ms-playwright/.links"), withIntermediateDirectories: true)
        if let projectBrowsers {
            try writeText(playwrightPackage + "/browsers.json", projectBrowsers, in: home)
            try link(playwrightPackage, in: home)
        }
        return home
    }

    private func names(_ item: SystemDataItem?) -> [String] { (item?.paths ?? []).map { ($0 as NSString).lastPathComponent }.sorted() }

    @Test func oldPlaywrightBuildsAreSafeAndTheNewestAndReferencedStay() async throws {
        let home = try playwrightHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let items = await scan(environment(root: home))
        let old = try #require(items.first { $0.id == "pkg.browsers.oldPlaywright" })
        #expect(old.safety == .safe && old.action == .removeFolder)
        #expect(names(old) == ["chromium_headless_shell-1248"], "chromium-1248 is wanted by a project; every browser keeps its newest")
        #expect(eligible(items, root: home) == ["pkg.browsers.oldPlaywright"])
    }

    @Test func theRemainderRowKeepsEverythingElseWithoutCountingTwice() async throws {
        let home = try playwrightHome(projectBrowsers: nil)
        defer { try? FileManager.default.removeItem(at: home) }
        let items = await scan(environment(root: home))
        let old = try #require(items.first { $0.id == "pkg.browsers.oldPlaywright" })
        let rest = try #require(items.first { $0.id == "pkg.browsers" })
        #expect(names(old) == ["chromium-1248", "chromium_headless_shell-1248"])
        #expect(rest.safety == .review && rest.action == .removeFolder)
        #expect(names(rest) == [".links", "13.0.0", "b", "chromium-1255", "chromium_headless_shell-1255", "ffmpeg-1013", "mcp-chrome-ab12", "webkit-2370"])
        let everyChild = ["Cypress", "ms-playwright"].flatMap { Rules.entries(in: home.path + "/Library/Caches/" + $0).map(\.path) }
        let paths = items.flatMap(\.paths)
        #expect(Set(paths) == Set(everyChild) && paths.count == everyChild.count)
        #expect(items.reduce(0) { $0 + $1.sizeBytes } == bytes(of: everyChild))
    }

    @Test func aCutWalkOrAnUnreadableBrowsersFileMakesTheOldBuildsReview() async throws {
        let home = try playwrightHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try writeText("Projects/odd/node_modules/playwright-core/browsers.json", "{broken", in: home)
        let unreadable = await scan(environment(root: home))
        #expect(try #require(unreadable.first { $0.id == "pkg.browsers.oldPlaywright" }).safety == .review)
        #expect(eligible(unreadable, root: home).isEmpty)
        try link("Projects/odd/node_modules/playwright-core", named: "odd", in: home)
        try FileManager.default.removeItem(at: home.appending(path: "Projects/odd/node_modules/playwright-core/browsers.json"))
        let registered = await scan(environment(root: home))
        let row = try #require(registered.first { $0.id == "pkg.browsers.oldPlaywright" })
        #expect(row.safety == .review && row.detail.contains("browsers.json"), "a registered package that is there but has no readable browsers.json")
        try FileManager.default.removeItem(at: home.appending(path: "Library/Caches/ms-playwright/.links/odd"))
        try FileManager.default.removeItem(at: home.appending(path: "Projects/odd"))
        try write("Projects/a/b/c/d/e/f/g/x", in: home)
        let cut = await scan(environment(root: home))
        #expect(try #require(cut.first { $0.id == "pkg.browsers.oldPlaywright" }).safety == .review)
        #expect(eligible(cut, root: home).isEmpty)
    }

    @Test func theRegistryKeepsWhatAPnpmProjectUsesWithoutATopLevelCopy() async throws {
        let home = try playwrightHome(projectBrowsers: #"{"browsers": [{"name": "chromium-headless-shell", "revision": "1248"}]}"#)
        defer { try? FileManager.default.removeItem(at: home) }
        #expect(!FileManager.default.fileExists(atPath: home.path + "/Projects/web/node_modules/playwright-core"))
        let old = try #require(await scan(environment(root: home)).first { $0.id == "pkg.browsers.oldPlaywright" })
        #expect(old.safety == .safe && names(old) == ["chromium-1248"], "the headless shell 1248 is wanted through the registry")
    }

    @Test func aPackageOutsideEveryProjectFolderIsStillReadFromTheRegistry() async throws {
        let home = try playwrightHome(projectBrowsers: nil)
        defer { try? FileManager.default.removeItem(at: home) }
        let package = "elsewhere/.cache/tool/node_modules/playwright-core"
        try writeText(package + "/browsers.json", #"{"browsers": [{"name": "chromium", "revision": "1248"}]}"#, in: home)
        try link(package, in: home)
        let old = try #require(await scan(environment(root: home)).first { $0.id == "pkg.browsers.oldPlaywright" })
        #expect(old.safety == .safe && names(old) == ["chromium_headless_shell-1248"])
    }

    @Test func aLinkWhosePackageIsGoneIsSkippedLikePlaywrightDoes() async throws {
        let home = try playwrightHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try link("Projects/deleted/node_modules/playwright-core", named: "gone", in: home)
        let old = try #require(await scan(environment(root: home)).first { $0.id == "pkg.browsers.oldPlaywright" })
        #expect(old.safety == .safe && names(old) == ["chromium_headless_shell-1248"])
    }

    @Test func aPackageThatCannotBeReachedIsNotTakenForGone() async throws {
        let home = try playwrightHome(projectBrowsers: nil)
        let locked = home.appending(path: "locked")
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path)
            try? FileManager.default.removeItem(at: home)
        }
        try writeText("Projects/web/node_modules/playwright-core/browsers.json", #"{"browsers": [{"name": "webkit", "revision": "2370"}]}"#, in: home)
        let reachable = "elsewhere/node_modules/playwright-core"
        try writeText(reachable + "/browsers.json", #"{"browsers": [{"name": "chromium", "revision": "1248"}]}"#, in: home)
        try link(reachable, named: "ok", in: home)
        try writeText("locked/node_modules/playwright-core/browsers.json", #"{"browsers": [{"name": "chromium", "revision": "1248"}]}"#, in: home)
        try link("locked/node_modules/playwright-core", named: "locked", in: home)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        let old = try #require(await scan(environment(root: home)).first { $0.id == "pkg.browsers.oldPlaywright" })
        #expect(old.safety == .review && old.detail.contains("browsers.json"))
    }

    @Test func withoutAnyLivePackageInTheRegistryOldBuildsWaitForConfirmation() async throws {
        let home = try playwrightHome(projectBrowsers: nil)
        defer { try? FileManager.default.removeItem(at: home) }
        try link("Projects/deleted/node_modules/playwright-core", named: "gone", in: home)
        try writeText("Projects/web/node_modules/playwright-core/browsers.json", #"{"browsers": [{"name": "chromium", "revision": "1248"}]}"#, in: home)
        let items = await scan(environment(root: home))
        let old = try #require(items.first { $0.id == "pkg.browsers.oldPlaywright" })
        #expect(old.safety == .review && old.detail.hasPrefix("Doğrulanamadı:") && old.warning?.contains("playwright install") == true)
        #expect(names(old) == ["chromium_headless_shell-1248"], "a top-level copy still keeps what it wants")
        #expect(eligible(items, root: home).isEmpty)
    }

    @Test func aMacRevisionOverrideIsKeptUnderItsSpecialFolderName() throws {
        let json = Data(#"{"browsers": [{"name": "webkit", "revision": "2300", "revisionOverrides": {"mac14": "2251", "mac14-arm64": "2251", "ubuntu20.04-x64": "2092"}}]}"#.utf8)
        #expect(Rules.playwrightBrowsers(json) == ["webkit-2300", "webkit_mac14_special-2251", "webkit_mac14_arm64_special-2251"])
        #expect(Rules.playwrightBrowsers(Data(#"{"browsers": [{"name": "webkit"}]}"#.utf8)) == nil, "an entry without a revision is not understood")
        #expect(Rules.playwrightBrowsers(Data(#"{"browsers": [{"name": "webkit", "revision": "1", "revisionOverrides": {"mac14": 5}}]}"#.utf8)) == nil)
    }

    @Test func onlyCypressMeansNoPlaywrightRowAndNoWalk() async throws {
        let home = try makeRoot()
        defer { try? FileManager.default.removeItem(at: home) }
        try write("Library/Caches/Cypress/13.0.0/Cypress", in: home)
        let items = await scan(environment(root: home))
        #expect(items.map(\.id) == ["pkg.browsers"])
    }

    @Test func hidingTheOldBrowsersRowStillHidesTheRowsItBecame() {
        #expect(SystemDataScanner.isHidden("pkg.browsers.oldPlaywright", in: ["pkg.browsers"]))
    }

    // MARK: Metro and Expo

    @Test func metroCacheNamesAreTheTransformCacheAndTheFileMaps() {
        for name in ["metro-cache", "metro-file-map-ab12", "haste-map-metro-1-2"] { #expect(Rules.isMetroCacheName(name), "\(name)") }
        for name in ["metro-cache-x", "metro", "haste", "my-haste-map-1", "react-native-packager-cache"] { #expect(!Rules.isMetroCacheName(name), "\(name)") }
    }

    private func metroHome() throws -> URL {
        let home = try makeRoot()
        for name in ["metro-cache/a/b", "metro-file-map-ab12", "haste-map-x-1", "other-cache/z"] { try write("tmp/\(name)", in: home, bytes: 200_000) }
        return home
    }

    @Test func idleMetroCachesAreOneSafeRowCheckedAgainWhenRemoved() async throws {
        let home = try metroHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let items = await scan(environment(root: home, now: inTenDays))
        let row = try #require(items.first { $0.id == "temp.metro" })
        #expect(row.safety == .safe && row.action == .removeIfUntouched(days: 1) && row.lastActivity != nil)
        #expect(names(row) == ["haste-map-x-1", "metro-cache", "metro-file-map-ab12"])
        #expect(eligible(items, root: home) == ["temp.metro"])
    }

    @Test func aCacheTouchedWithinTheLastDayIsLeftOut() async throws {
        let home = try metroHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let items = await scan(environment(root: home))
        #expect(items.isEmpty, "everything was written just now")
    }

    @Test func theTemporaryFilesRowLeavesMetroCachesToTheMetroRowSoNothingIsCountedTwice() async throws {
        let home = try metroHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let old = Date().addingTimeInterval(-10 * 86_400)
        for name in ["metro-cache", "metro-file-map-ab12", "haste-map-x-1", "other-cache"] {
            try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: home.path + "/tmp/" + name)
        }
        for file in ["metro-cache/a/b", "metro-file-map-ab12", "haste-map-x-1", "other-cache/z"] {
            try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: home.path + "/tmp/" + file)
        }
        let control = StorageScanControl(maximumDuration: 30, maximumEntries: 1_000_000)
        let env = environment(root: home, now: inTenDays)
        let temporary = try #require(await SystemDataScanner.temporaryItems(env: env, control: control, links: HardLinkRegistry(), completeness: ScanCompleteness()).first)
        let metro = try #require(await SystemDataScanner.metroItems(env: env, control: control, links: HardLinkRegistry(), completeness: ScanCompleteness()).first)
        #expect(temporary.sizeBytes == bytes(of: [home.path + "/tmp/other-cache"]))
        #expect(temporary.sizeBytes < metro.sizeBytes, "only other-cache is left in the temporary row")
        #expect(temporary.sizeBytes + metro.sizeBytes == bytes(of: ["metro-cache", "metro-file-map-ab12", "haste-map-x-1", "other-cache"].map { home.path + "/tmp/" + $0 }))
    }

    @Test func withoutMetroCachesThereIsNoRow() async throws {
        let home = try makeRoot()
        defer { try? FileManager.default.removeItem(at: home) }
        try write("tmp/other/x", in: home)
        #expect(await scan(environment(root: home, now: inTenDays)).isEmpty)
    }

    // MARK: Next.js cache

    private func nextHome(cacheAgeDays: Int) throws -> URL {
        let home = try makeRoot()
        try writeText("Projects/web/package.json", "{}", in: home)
        try write("Projects/web/.next/cache/webpack/pack", in: home, bytes: 21_000_000)
        try write("Projects/web/.next/server/app.js", in: home, bytes: 22_000_000)
        try write("Projects/web/.next/BUILD_ID", in: home, bytes: 100)
        if cacheAgeDays > 0 {
            let old = Date().addingTimeInterval(-Double(cacheAgeDays) * 86_400)
            for path in ["cache/webpack/pack", "cache/webpack", "cache"] {
                try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: home.path + "/Projects/web/.next/" + path)
            }
        }
        return home
    }

    private func projectRows(_ env: SystemDataEnvironment) async -> [SystemDataItem] {
        await SystemDataScanner.projectItems(env: env, control: StorageScanControl(maximumDuration: 60, maximumEntries: 1_000_000),
                                             links: HardLinkRegistry(), completeness: ScanCompleteness())
    }

    @Test func aNextCacheUntouchedForTwoWeeksIsASafeRowAndTheNextRowListsTheRest() async throws {
        let home = try nextHome(cacheAgeDays: 20)
        defer { try? FileManager.default.removeItem(at: home) }
        let rows = await projectRows(environment(root: home, now: inFifteenDays))
        let next = home.path + "/Projects/web/.next"
        let cache = try #require(rows.first { $0.id == "project.nextCache." + next })
        let rest = try #require(rows.first { $0.id == "project." + next })
        #expect(cache.safety == .safe && cache.action == .removeIfUntouched(days: 14) && cache.paths == [next + "/cache"])
        #expect(cache.group == .projects && cache.projectPath == home.path + "/Projects/web" && cache.lastActivity != nil)
        #expect(rest.safety == .review && rest.action == .removeFolder && Set(rest.paths) == [next + "/server", next + "/BUILD_ID"])
        #expect(cache.sizeBytes + rest.sizeBytes <= bytes(of: [next]) && cache.sizeBytes + rest.sizeBytes > bytes(of: [next]) - 20_000,
                "the two rows cover the folder once, less its own directory entry")
        #expect(eligible(rows, root: home) == ["project.nextCache." + next])
    }

    @Test func aRecentNextCacheStaysInTheWholeNextRow() async throws {
        let home = try nextHome(cacheAgeDays: 3)
        defer { try? FileManager.default.removeItem(at: home) }
        let rows = await projectRows(environment(root: home, now: Date().addingTimeInterval(86_400)))
        #expect(rows.map(\.id) == ["project." + home.path + "/Projects/web/.next"])
        #expect(rows[0].paths == [home.path + "/Projects/web/.next"] && rows[0].sizeBytes >= 43_000_000)
    }

    @Test func aSmallNextCacheIsNotSplitOut() async throws {
        let home = try nextHome(cacheAgeDays: 20)
        defer { try? FileManager.default.removeItem(at: home) }
        try Data(count: 100).write(to: home.appending(path: "Projects/web/.next/cache/webpack/pack"))
        let rows = await projectRows(environment(root: home, now: inFifteenDays))
        #expect(rows.map(\.id) == ["project." + home.path + "/Projects/web/.next"])
    }

    @Test func hidingTheNextRowAlsoHidesItsCacheRow() {
        let next = "/Users/me/Projects/web/.next"
        #expect(SystemDataScanner.isHidden("project.nextCache." + next, in: ["project." + next]))
        #expect(!SystemDataScanner.isHidden("project.nextCache." + next, in: ["project./Users/me/Projects/other/.next"]))
        #expect(!SystemDataScanner.isHidden("project." + next, in: ["project.nextCache." + next]))
    }

    // MARK: Warnings and unverified reasons

    @Test func reviewRowsThatCostADownloadSayHowMuchIsLostAndSafeRowsSayNothing() async throws {
        let home = try gradleHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let items = await scan(environment(root: home))
        let rest = try #require(items.first { $0.id == "pkg.gradle" })
        let stale = try #require(items.first { $0.id == "pkg.gradle.unreferenced" })
        #expect(rest.warning?.hasSuffix("yeniden indirilir.") == true && rest.warning?.isEmpty == false)
        #expect(stale.warning == nil)
    }

    @Test func rowsHeldBackByAnIncompleteWalkSayTheyCouldNotBeVerified() async throws {
        let home = try androidHome(modules: [pinned])
        defer { try? FileManager.default.removeItem(at: home) }
        try write("Projects/a/b/c/d/e/f/g/x", in: home)
        let rows = await scan(environment(root: home)).filter { $0.id.hasPrefix("android.sdkComponents.") }
        #expect(rows.count == 2 && rows.allSatisfy { $0.detail.hasPrefix("Doğrulanamadı:") && $0.warning != nil })
    }

    @Test func huggingFaceRowsWarnWhatIsDownloadedAgain() async throws {
        let home = try huggingFaceHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let rows = await huggingFaceRows(environment(root: home))
        #expect(rows["ai.huggingface.models--org--old"]?.warning?.contains("“org/old” modeli") == true)
        #expect(rows["ai.huggingface.datasets--org--set"]?.warning?.contains("“org/set” veri seti") == true)
        #expect(rows.values.allSatisfy { $0.warning?.hasSuffix("yeniden indirir.") == true })
    }

    // MARK: Re-proving a Safe row right before it is removed

    private func reprove(_ item: SystemDataItem?, _ env: SystemDataEnvironment, references: SystemDataToolchainReferences? = nil) async throws -> Bool? {
        await Rules.reprove(try #require(item), env: env, references: references)
    }

    private func freshReferences(_ home: URL) -> SystemDataToolchainReferences {
        Rules.collectReferences(home: home, roots: SystemDataCatalog.projectRoots, control: StorageScanControl(maximumDuration: 30))
    }

    @Test func aWalkPastItsDeadlineIsIncompleteAndProvesNothing() async throws {
        let home = try gradleHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let control = StorageScanControl(maximumDuration: 30)
        let late = Rules.collectReferences(home: home, roots: SystemDataCatalog.projectRoots, control: control,
                                           now: { control.deadline.addingTimeInterval(1) })
        #expect(!late.walkComplete && late.gradleVersions.isEmpty)
        let empty = try makeRoot()
        defer { try? FileManager.default.removeItem(at: empty) }
        #expect(!Rules.collectReferences(home: empty, roots: SystemDataCatalog.projectRoots, control: control,
                                         now: { control.deadline }).walkComplete, "no root to walk is still past the deadline")
        let stopped = StorageScanControl(maximumDuration: 30)
        stopped.stop()
        #expect(!Rules.collectReferences(home: home, roots: SystemDataCatalog.projectRoots, control: stopped).walkComplete)
        let stale = try #require(await scan(environment(root: home)).first { $0.id == "pkg.gradle.unreferenced" })
        #expect(await Rules.reprove(stale, env: environment(root: home), references: late) == false)
    }

    @Test func aRowThatIsNotSafeOrNotOursIsNeverReproved() async throws {
        let home = try gradleHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let env = environment(root: home)
        let items = await scan(env)
        #expect(try await reprove(items.first { $0.id == "pkg.gradle" }, env) == false)
        let stranger = SystemDataItem(id: "pkg.cargo", group: .packages, title: "x", detail: "x", safety: .safe, regeneration: .downloadsAgain,
                                      paths: [home.path], sizeBytes: 1, action: .removeFolder)
        #expect(await Rules.reprove(stranger, env: env) == nil)
    }

    @Test func gradleIsReprovedAgainstFreshReferencesAndUnknownWithoutThem() async throws {
        let home = try gradleHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let env = environment(root: home)
        let stale = try #require(await scan(env).first { $0.id == "pkg.gradle.unreferenced" })
        #expect(await Rules.reprove(stale, env: env) == nil, "references cannot be re-queried")
        #expect(await Rules.reprove(stale, env: env, references: freshReferences(home)) == true)
        try writeText("Projects/late/gradle/wrapper/gradle-wrapper.properties", wrapper("7.0", kind: "all"), in: home)
        #expect(await Rules.reprove(stale, env: env, references: freshReferences(home)) == false, "a project started to use 7.0 since the scan")
        try write("Projects/a/b/c/d/e/f/g/x", in: home)
        #expect(await Rules.reprove(stale, env: env, references: freshReferences(home)) == false, "a cut walk proves nothing")
        try FileManager.default.removeItem(at: home.appending(path: ".gradle/caches/7.0"))
        try FileManager.default.removeItem(at: home.appending(path: ".gradle/wrapper/dists/gradle-7.0-all"))
        #expect(await Rules.reprove(stale, env: env, references: SystemDataToolchainReferences()) == false, "the folders are gone")
    }

    @Test func androidAndPlaywrightAndTerraformAreReprovedAgainstFreshReferences() async throws {
        let home = try androidHome(modules: [pinned])
        defer { try? FileManager.default.removeItem(at: home) }
        let env = environment(root: home)
        let ndk = try #require(await scan(env).first { $0.id == "android.sdkComponents.ndk" })
        #expect(await Rules.reprove(ndk, env: env, references: freshReferences(home)) == true)
        try writeText("Projects/app0/app/build.gradle", "android {\n  ndkVersion \"25.1.8937393\"\n}\n", in: home)
        #expect(await Rules.reprove(ndk, env: env, references: freshReferences(home)) == false)
        try writeText("Projects/app0/app/build.gradle", "android {\n  ndkVersion \"26.1.10909125\"\n}\n", in: home)
        try write("Library/Android/sdk/ndk/28.0.0/file", in: home)
        #expect(await Rules.reprove(ndk, env: env, references: freshReferences(home)) == true, "still not the newest")

        let browsers = try playwrightHome()
        defer { try? FileManager.default.removeItem(at: browsers) }
        let browserEnv = environment(root: browsers)
        let old = try #require(await scan(browserEnv).first { $0.id == "pkg.browsers.oldPlaywright" })
        #expect(await Rules.reprove(old, env: browserEnv, references: freshReferences(browsers)) == true)
        try writeText(playwrightPackage + "/browsers.json", #"{"browsers": [{"name": "chromium-headless-shell", "revision": "1248"}]}"#, in: browsers)
        #expect(await Rules.reprove(old, env: browserEnv, references: freshReferences(browsers)) == false)
        try writeText(playwrightPackage + "/browsers.json", #"{"browsers": [{"name": "chromium", "revision": "1248"}]}"#, in: browsers)
        try FileManager.default.removeItem(at: browsers.appending(path: "Library/Caches/ms-playwright/.links/a1b2"))
        #expect(await Rules.reprove(old, env: browserEnv, references: freshReferences(browsers)) == false, "no registered package left")

        let terraform = try terraformHome()
        defer { try? FileManager.default.removeItem(at: terraform) }
        let terraformEnv = environment(root: terraform)
        let row = try #require(await scan(terraformEnv).first { $0.id == "toolchain.terraform.unreferenced" })
        #expect(await Rules.reprove(row, env: terraformEnv, references: freshReferences(terraform)) == true)
        try writeText("Projects/new/.terraform.lock.hcl", lock([("\(awsHost)/aws", "4.67.0")]), in: terraform)
        #expect(await Rules.reprove(row, env: terraformEnv, references: freshReferences(terraform)) == false)
        try FileManager.default.removeItem(at: terraform.appending(path: "Projects"))
        #expect(await Rules.reprove(row, env: terraformEnv, references: freshReferences(terraform)) == false, "no project left proves nothing")
    }

    @Test func aFlutterVersionIsReprovedAgainstItsPinsItsDefaultLinkAndItsTool() async throws {
        let (home, tools) = try fvmHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let env = environment(root: home, toolSearchPaths: [tools])
        let row = try #require(await scan(env).first { $0.id == "toolchain.fvm.3.24.0" })
        #expect(await Rules.reprove(row, env: env, references: freshReferences(home)) == true)
        try writeText("Projects/late/.fvmrc", #"{"flutter": "3.24.0"}"#, in: home)
        #expect(await Rules.reprove(row, env: env, references: freshReferences(home)) == false)
        try FileManager.default.removeItem(at: home.appending(path: "Projects/late"))
        try FileManager.default.removeItem(atPath: home.path + "/fvm/default")
        try FileManager.default.createSymbolicLink(atPath: home.path + "/fvm/default", withDestinationPath: home.path + "/fvm/versions/3.24.0")
        #expect(await Rules.reprove(row, env: env, references: freshReferences(home)) == false, "it became the global default")
        try FileManager.default.removeItem(atPath: tools + "/fvm")
        #expect(await Rules.reprove(row, env: env, references: freshReferences(home)) == nil, "fvm is gone")
    }

    @Test func homebrewIsReprovedByItsDryRunAndAFailingRunIsUnknown() async throws {
        let (home, tools) = try brewHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let freed = regenerableDryRun(home)
        let row = try #require(await scan(environment(root: home, run: brewRunner(output: freed, log: CommandLog()), toolSearchPaths: [tools])).first)
        #expect(row.safety == .safe)
        func answer(_ output: String?) async -> Bool? {
            await Rules.reprove(row, env: environment(root: home, run: brewRunner(output: output, log: CommandLog()), toolSearchPaths: [tools]))
        }
        #expect(await answer(freed) == true)
        #expect(await answer("==> This operation would free approximately 0B of disk space.") == false)
        #expect(await answer(nil) == nil, "non-zero exit or timeout")
        #expect(await answer("garbage") == nil)
        #expect(await answer(freed + "Would remove: /opt/homebrew/Cellar/node/22.1.0 (80MB)\n") == false, "an old installed version appeared since the scan")
        let folderRow = try #require(await scan(environment(root: home)).first)
        #expect(folderRow.action == .removeContents && folderRow.safety == .safe)
        #expect(await Rules.reprove(folderRow, env: environment(root: home)) == true)
        #expect(await Rules.reprove(folderRow, env: environment(root: home, toolSearchPaths: [tools])) == false, "brew was installed since the scan")
    }

    @Test func aUvRowIsNeverReprovedAsSafe() async throws {
        let home = try uvHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let folder = SystemDataItem(id: "pkg.uv", group: .packages, title: "uv", detail: "", safety: .safe, regeneration: .downloadsAgain,
                                    paths: [home.path + "/.cache/uv"], sizeBytes: 1, action: .removeContents)
        #expect(await Rules.reprove(folder, env: environment(root: home)) == false, "a Safe uv row saved by an older version")
    }

    @Test func idleRowsAreReprovedAgainstTheClock() async throws {
        let home = try metroHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let row = try #require(await scan(environment(root: home, now: inTenDays)).first { $0.id == "temp.metro" })
        #expect(await Rules.reprove(row, env: environment(root: home, now: inTenDays)) == true)
        #expect(await Rules.reprove(row, env: environment(root: home)) == false, "used within the last day")
        try FileManager.default.removeItem(at: home.appending(path: "tmp/metro-cache"))
        #expect(await Rules.reprove(row, env: environment(root: home, now: inTenDays)) == nil, "a path is gone")

        let next = try nextHome(cacheAgeDays: 20)
        defer { try? FileManager.default.removeItem(at: next) }
        let rows = await projectRows(environment(root: next, now: inFifteenDays))
        let cache = try #require(rows.first { $0.id.hasPrefix("project.nextCache.") })
        #expect(await Rules.reprove(cache, env: environment(root: next, now: inFifteenDays)) == true)
        #expect(await Rules.reprove(cache, env: environment(root: next)) == false)
    }

    @Test func theRemoverAsksTheToolchainRuleAgainForEachSafeRow() async throws {
        let home = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "toolchain-reprove-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let silent = SystemDataEnvironment(home: home, run: { _, _ in nil }, capacity: { nil })
        for id in SystemDataToolchainRules.reprovedPrefixes {
            let item = SystemDataItem(id: id == SystemDataToolchainRules.flutterIDPrefix || id == SystemDataToolchainRules.nextCacheIDPrefix ? id + "x" : id,
                                      group: .packages, title: id, detail: "", safety: .safe, regeneration: .downloadsAgain,
                                      paths: [home.path + "/gone"], sizeBytes: 1, action: .removeFolder)
            #expect(await SystemDataReproof.decide(item, env: silent) != true, "\(id) is asked again, and a silent tool or missing folder is never a yes")
        }
    }
}

@Suite struct SystemDataCacheWarningTests {
    @Test(arguments: [("tool.editors", "VSIX"), ("pkg.cargo", "git bağımlılıkları")])
    func reviewRowsThatNeedTheNetworkSayWhatARemovalCosts(id: String, mention: String) throws {
        let probe = try #require(SystemDataCatalog.probes().first { $0.id == id })
        #expect(try #require(probe.warning).contains(mention))
    }
}
