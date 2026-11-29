import Foundation
import Testing
@testable import MacPocketCore

@Suite struct SystemDataAppFolderTests {
    // MARK: Folder-name rules

    @Test func huggingFaceFolderNamesBecomeRepositoryNames() {
        #expect(SystemDataAppFolders.huggingFaceRepository(folderName: "models--meta-llama--Llama-3.2-1B")
                == .init(kind: .model, displayName: "meta-llama/Llama-3.2-1B"))
        #expect(SystemDataAppFolders.huggingFaceRepository(folderName: "datasets--org--name")
                == .init(kind: .dataset, displayName: "org/name"))
        #expect(SystemDataAppFolders.huggingFaceRepository(folderName: "models--gpt2")
                == .init(kind: .model, displayName: "gpt2"))
        for ignored in [".locks", "version.txt", "models--", "spaces--org--demo", "model"] {
            #expect(SystemDataAppFolders.huggingFaceRepository(folderName: ignored) == nil, "\(ignored)")
        }
    }

    @Test func onlyJetBrainsReleasesWithANewerSiblingAreStale() {
        let names = ["IntelliJIdea2023.3", "IntelliJIdea2024.1", "IntelliJIdea2024.2", "PyCharm2024.1", "PyCharmCE2023.2",
                     "WebStorm2023.3", "WebStorm2023.3.4", "consentOptions", "Toolbox", "bl"]
        #expect(SystemDataAppFolders.staleJetBrainsFolders(names) == ["IntelliJIdea2023.3", "IntelliJIdea2024.1", "WebStorm2023.3"])
        #expect(SystemDataAppFolders.staleJetBrainsFolders(["Rider2024.1"]).isEmpty)
        #expect(SystemDataAppFolders.staleJetBrainsFolders(["GoLand2024.9", "GoLand2024.10"]) == ["GoLand2024.9"])
    }

    @Test func spareXcodeCopiesNeedTheSelectedOneAmongThem() {
        let apps = ["Xcode.app", "Xcode-15.4.app", "Xcode_16_beta.app", "Safari.app", "Xcode Helper.txt"]
        let selected = "/Applications/Xcode.app/Contents/Developer"
        #expect(SystemDataAppFolders.inactiveXcodeApps(applicationNames: apps, selectedDeveloperDirectory: selected)
                == ["Xcode-15.4.app", "Xcode_16_beta.app"])
        #expect(SystemDataAppFolders.inactiveXcodeApps(applicationNames: apps, selectedDeveloperDirectory: "/Library/Developer/CommandLineTools").isEmpty)
        #expect(SystemDataAppFolders.inactiveXcodeApps(applicationNames: apps, selectedDeveloperDirectory: nil).isEmpty)
        #expect(SystemDataAppFolders.inactiveXcodeApps(applicationNames: ["Xcode.app", "Safari.app"], selectedDeveloperDirectory: selected).isEmpty)
    }

    // MARK: Discovery in a temporary home

    private func makeRoot() throws -> URL {
        let base = try #require(existingCanonicalPath(FileManager.default.temporaryDirectory))
        let url = URL(fileURLWithPath: base).appending(path: "sysdata-folders-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func write(_ relative: String, in root: URL, bytes: Int = 50_000) throws {
        let file = root.appending(path: relative)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: bytes).write(to: file)
    }

    private func environment(root: URL, selectedXcode: String? = nil) -> SystemDataEnvironment {
        SystemDataEnvironment(home: root, systemRoot: root, temporaryDirectory: root.appending(path: "tmp"),
                              run: { executable, arguments in
                                  executable == "/usr/bin/xcode-select" && arguments == ["-p"] ? selectedXcode : nil
                              }, capacity: { nil })
    }

    private typealias Finder = (SystemDataEnvironment, StorageScanControl, HardLinkRegistry, ScanCompleteness) async -> [SystemDataItem]

    private func discover(_ find: Finder, env: SystemDataEnvironment) async -> [SystemDataItem] {
        await find(env, StorageScanControl(maximumDuration: 30, maximumEntries: 1_000_000), HardLinkRegistry(), ScanCompleteness())
    }

    @Test func eachHuggingFaceRepositoryIsItsOwnRow() async throws {
        let home = try makeRoot()
        defer { try? FileManager.default.removeItem(at: home) }
        try write(".cache/huggingface/hub/models--org--big/blobs/a", in: home, bytes: 300_000)
        try write(".cache/huggingface/hub/datasets--org--set/blobs/b", in: home)
        try write(".cache/huggingface/hub/.locks/models--org--big/lock", in: home)
        try write(".cache/huggingface/hub/version.txt", in: home)
        let items = await discover(SystemDataScanner.huggingFaceItems, env: environment(root: home))
        #expect(items.map(\.title).sorted() == ["Hugging Face: org/big", "Hugging Face: org/set"])
        let model = try #require(items.first { $0.title == "Hugging Face: org/big" })
        #expect(model.id == "ai.huggingface.models--org--big" && model.safety == .review && model.action == .removeFolder)
        #expect(model.sizeBytes >= 300_000 && model.paths.count == 1 && model.paths[0].hasSuffix("models--org--big"))
    }

    @Test func onlyOlderJetBrainsConfigFoldersAreOffered() async throws {
        let home = try makeRoot()
        defer { try? FileManager.default.removeItem(at: home) }
        try write("Library/Application Support/JetBrains/IntelliJIdea2023.3/options/a.xml", in: home)
        try write("Library/Application Support/JetBrains/IntelliJIdea2024.1/options/a.xml", in: home)
        try write("Library/Application Support/JetBrains/Toolbox/x", in: home)
        let items = await discover(SystemDataScanner.jetBrainsItems, env: environment(root: home))
        let old = try #require(items.first)
        #expect(items.count == 1 && old.id == "jetbrains.oldVersion.IntelliJIdea2023.3")
        #expect(old.safety == .review && old.action == .removeFolder && old.paths[0].hasSuffix("IntelliJIdea2023.3"))
    }

    @Test func spareXcodeIsManualAndOnlyWhenThereIsMoreThanOne() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try write("Applications/Xcode.app/Contents/Info.plist", in: root)
        let env = environment(root: root, selectedXcode: "/Applications/Xcode.app/Contents/Developer")
        let alone = await discover(SystemDataScanner.inactiveXcodeItems, env: env)
        #expect(alone.isEmpty)
        try write("Applications/Xcode-15.4.app/Contents/Info.plist", in: root)
        let items = await discover(SystemDataScanner.inactiveXcodeItems, env: env)
        let spare = try #require(items.first)
        #expect(items.count == 1 && spare.id == "xcode.inactive.Xcode-15.4.app")
        #expect(spare.safety == .manual && !spare.isRemovable)
        let commandLineTools = environment(root: root, selectedXcode: "/Library/Developer/CommandLineTools")
        #expect(await discover(SystemDataScanner.inactiveXcodeItems, env: commandLineTools).isEmpty)
    }

    @Test func finalCutRenderFilesAreSeparatedFromMedia() async throws {
        let home = try makeRoot()
        defer { try? FileManager.default.removeItem(at: home) }
        try write("Movies/Trip.fcpbundle/Event A/Render Files/r1.mov", in: home, bytes: 200_000)
        try write("Movies/Trip.fcpbundle/Event B/Render Files/r2.mov", in: home, bytes: 100_000)
        try write("Movies/Trip.fcpbundle/Event A/Original Media/clip.mov", in: home, bytes: 900_000)
        try write("Movies/Other.mov", in: home)
        let items = await discover(SystemDataScanner.finalCutItems, env: environment(root: home))
        let library = try #require(items.first)
        #expect(items.count == 1 && library.safety == .review && library.action == .removeContents)
        #expect(library.paths.count == 2 && library.paths.allSatisfy { $0.hasSuffix("/Render Files") })
        #expect(library.sizeBytes >= 300_000 && library.sizeBytes < 900_000)
        #expect(library.busyBundleIDs == ["com.apple.FinalCut"])
    }
}

@Suite struct SystemDataXcodeCopyTests {
    @Test func onlyXcodeBundlesCountAsCopies() {
        for name in ["Xcode.app", "Xcode-26.2.app", "Xcode_beta.app", "Xcode 27.app", "Xcode-16.3.0-Beta.app"] { #expect(SystemDataAppFolders.isXcodeCopy(name), "\(name)") }
        for name in ["Xcodes.app", "Xcode Helper Tool", "XcodeCleaner.app", "Xcode.app.zip"] { #expect(!SystemDataAppFolders.isXcodeCopy(name), "\(name)") }
    }

    @Test func anXcodeSelectedOutsideApplicationsMakesNoCopySpare() {
        let names = ["Xcode.app", "Xcode-beta.app"]
        #expect(SystemDataAppFolders.inactiveXcodeApps(applicationNames: names,
                                                       selectedDeveloperDirectory: "/Applications/Xcode.app/Contents/Developer") == ["Xcode-beta.app"])
        #expect(SystemDataAppFolders.inactiveXcodeApps(applicationNames: names,
                                                       selectedDeveloperDirectory: "/Users/me/Xcode.app/Contents/Developer").isEmpty)
    }
}

@Suite struct SystemDataCatalogRowTests {
    private let added = ["tool.jetbrainsCaches", "tool.unityCaches", "tool.unityEditors", "app.logicSounds", "app.telegramMedia",
                         "app.whatsappMedia", "app.signalMedia", "sys.daemonContainers", "sys.cryptexes"]

    private func probe(_ id: String) -> SystemDataProbe? { SystemDataCatalog.probes().first { $0.id == id } }

    @Test func addedRowsKeepTheirSafetyLevels() {
        for id in ["tool.jetbrainsCaches", "tool.unityCaches"] {
            #expect(probe(id)?.safety == .safe && probe(id)?.action == .removeContents, "\(id)")
        }
        for id in ["tool.unityEditors", "app.logicSounds", "app.telegramMedia", "app.whatsappMedia", "app.signalMedia", "sys.daemonContainers", "sys.cryptexes"] {
            let row = probe(id)
            #expect(row?.safety == .manual, "\(id)")
            if case .manual(let hint)? = row?.action { #expect(!hint.isEmpty) } else { Issue.record("\(id) must carry a hint") }
        }
        #expect(probe("ai.huggingface") == nil)
    }

    @Test func addedRowsResolveUnderATemporaryHome() throws {
        let base = try #require(existingCanonicalPath(FileManager.default.temporaryDirectory))
        let home = URL(fileURLWithPath: base).appending(path: "sysdata-catalog-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: home) }
        for folder in ["Library/Caches/JetBrains", "Library/Unity/cache", "Library/Caches/com.unity3d.UnityEditor5.x", "Library/Caches/com.unity3d.unityhub",
                       "Library/Group Containers/6N38VWS5BX.ru.keepcoder.Telegram", "Library/Group Containers/group.net.whatsapp.WhatsApp.shared/Message/Media",
                       "Library/Application Support/Signal/attachments.noindex", "Library/Daemon Containers"] {
            try FileManager.default.createDirectory(at: home.appending(path: folder), withIntermediateDirectories: true)
        }
        func resolved(_ id: String) -> [String] { SystemDataCatalog.resolve(probe(id)?.locations ?? [], home: home) }
        #expect(resolved("tool.jetbrainsCaches").map { $0.hasSuffix("Library/Caches/JetBrains") } == [true])
        #expect(resolved("tool.unityCaches").count == 3)
        #expect(resolved("sys.daemonContainers").count == 1)
        #expect(resolved("app.telegramMedia").count == 1 && resolved("app.whatsappMedia").count == 1 && resolved("app.signalMedia").count == 1)
    }

    @Test func noRowCountsAnotherRowsFolderAgain() {
        let probes = SystemDataCatalog.probes()
        #expect(Set(probes.map(\.id)).count == probes.count)
        func path(_ location: String) -> String {
            (location.hasPrefix("/") ? location : "/home/user/" + location).replacingOccurrences(of: "*", with: "")
        }
        var seen: [(id: String, path: String)] = []
        for probe in probes {
            for location in probe.locations {
                let candidate = path(location)
                for other in seen where other.id != probe.id {
                    let nested = candidate == other.path || candidate.hasPrefix(other.path + "/") || other.path.hasPrefix(candidate + "/")
                    #expect(!nested, "\(probe.id) \(location) overlaps \(other.id)")
                }
                seen.append((probe.id, candidate))
            }
        }
    }

    @Test func addedRowsAreNotAlsoCleanedByTemizlik() {
        let home = URL(fileURLWithPath: "/Users/someone")
        let temizlik = CleanupCatalog.targets(home: home).flatMap(\.roots).map(\.path)
        for id in added {
            for location in probe(id)?.locations ?? [] where !location.hasPrefix("/") {
                let full = home.path + "/" + location.replacingOccurrences(of: "*", with: "")
                // A Temizlik root equal to or inside the row's folder would be counted twice.
                #expect(!temizlik.contains { $0 == full || $0.hasPrefix(full + "/") }, "\(id): \(location)")
            }
        }
    }
}
