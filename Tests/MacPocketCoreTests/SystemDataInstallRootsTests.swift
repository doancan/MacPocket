import Foundation
import Testing
@testable import MacPocketCore

/// Folders software is installed in are shown as what they are, never offered for removal.
@Suite struct SystemDataInstallRootsTests {
    private func makeRoot() throws -> URL {
        let base = try #require(existingCanonicalPath(FileManager.default.temporaryDirectory))
        let root = URL(fileURLWithPath: base).appending(path: "system-data-install-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root.appending(path: "home/tmp"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appending(path: "system"), withIntermediateDirectories: true)
        return root
    }

    @Test func homebrewIsShownAsAnInstallationAndNeverOffered() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appending(path: "home"), system = root.appending(path: "system")
        let cellar = system.appending(path: "opt/homebrew/Cellar/node")
        try FileManager.default.createDirectory(at: cellar, withIntermediateDirectories: true)
        try Data(count: Int(SystemDataScanner.homeFolderThreshold) + 1_000_000).write(to: cellar.appending(path: "node.bin"))
        let environment = SystemDataEnvironment(home: home, systemRoot: system, temporaryDirectory: home.appending(path: "tmp"),
                                                run: { _, _ in nil }, capacity: { nil })
        var items: [SystemDataItem] = []
        for await event in SystemDataScanner(environment: environment).scan() { if case .finished(let report) = event { items = report.items } }

        let homebrew = try #require(items.first { $0.paths == [system.appending(path: "opt/homebrew").path] })
        #expect(homebrew.safety == .manual && !homebrew.isRemovable)
        #expect(homebrew.detail == SystemDataInstallRoots.Kind.homebrew.detail)
        #expect(homebrew.action == .manual(hint: SystemDataInstallRoots.Kind.homebrew.hint))
        #expect(homebrew.sizeBytes > SystemDataScanner.homeFolderThreshold, "still counted, so the space is explained")
        let preview = SystemDataRemovalPlanner.preview(items: [homebrew], mode: .deletePermanently, home: home, temporaryDirectory: home.appending(path: "tmp"))
        #expect(preview.lines.isEmpty, "no removal command is ever shown for it")
    }

    @Test func installFoldersAreToldApartFromOtherFolders() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appending(path: "home").path, system = root.appending(path: "system")
        func kind(_ path: String) -> SystemDataInstallRoots.Kind? { SystemDataInstallRoots.kind(of: path, home: home, systemRoot: system) }
        #expect(kind(system.path + "/opt/homebrew") == .homebrew)
        #expect(kind(system.path + "/usr/local/Cellar") == .homebrew)
        #expect(kind(system.path + "/usr/local/Homebrew") == .homebrew)
        #expect(kind(system.path + "/usr/local/Caskroom") == .homebrew)
        #expect(kind(system.path + "/opt/local") == .macPorts)
        #expect(kind(system.path + "/usr/local/lib") == .sharedInstall)
        #expect(kind(system.path + "/opt/anaconda3") == .sharedInstall)
        #expect(kind(home + "/.rustup") == .versionManager("rustup"))
        #expect(kind(home + "/.asdf") == .versionManager("asdf"))
        #expect(kind(home + "/.Trash") == nil)
        #expect(kind(home + "/Library/Caches/Homebrew") == nil, "a cache is not an installation")
        #expect(kind(system.path + "/opt/homebrew/Cellar") == nil, "only the folders directly in the shared roots")
        #expect(kind(system.path + "/Users/Shared/big") == nil)
        #expect(kind("/opt/homebrew") == nil, "the real system is not this fixture's system")
    }

    @Test func aSavedRowForAnInstallFolderIsNeverRemoved() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let system = root.appending(path: "system")
        let folder = system.appending(path: "opt/homebrew")
        try FileManager.default.createDirectory(at: folder.appending(path: "bin"), withIntermediateDirectories: true)
        try Data(count: 10).write(to: folder.appending(path: "bin/brew"))
        // A report saved before install folders were set apart offered this as a plain folder.
        let saved = SystemDataItem(id: "other." + folder.path, group: .other, title: "homebrew", detail: "", safety: .review,
                                   regeneration: .doesNotReturn, paths: [folder.path], sizeBytes: 10, action: .removeFolder)
        let home = root.appending(path: "home").path
        let remover = SystemDataRemover(isInstallFolder: { SystemDataInstallRoots.kind(of: $0, home: home, systemRoot: system) != nil })
        let outcome = await remover.remove([saved], mode: .deletePermanently, administratorPrompt: nil)
        #expect(outcome.first?.status == .skipped)
        #expect(outcome.first?.error == SystemDataRemovalError.notRemovable.localizedDescription)
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: "bin/brew").path))
    }

    @Test func aSavedRowForAnInstallFolderIsShownAsOneWhenTheReportIsRestored() {
        // A report saved before install folders were set apart; the paths are never touched.
        let homebrew = SystemDataItem(id: "other./opt/homebrew", group: .other, title: "homebrew", detail: "", safety: .review,
                                      regeneration: .doesNotReturn, paths: ["/opt/homebrew"], sizeBytes: 5_000_000_000, action: .removeFolder)
        let inside = SystemDataItem(id: "other./opt/homebrew/x", group: .other, title: "x", detail: "", safety: .review,
                                    regeneration: .doesNotReturn, paths: ["/opt/homebrew/x"], sizeBytes: 1, action: .removeFolder)
        let saved = SystemDataReport(scannedAt: Date(), items: [homebrew, inside], totalBytes: 1, freeBytes: 1, purgeableBytes: 0, complete: true)
        let restored = saved.restored(hidden: [], keptPaths: []) { _ in true }.items
        let shown = restored[0]
        #expect(shown.safety == .manual && !shown.isRemovable && !shown.isArchivable && !shown.isShrinkable)
        #expect(shown.action == .manual(hint: SystemDataInstallRoots.Kind.homebrew.hint))
        #expect(shown.sizeBytes == homebrew.sizeBytes && shown.id == homebrew.id)
        #expect(restored[1] == inside, "a folder inside an installation is not the installation")
        #expect(SystemDataInstallRoots.live("/opt/homebrew") && !SystemDataInstallRoots.live("/opt"))
    }
}
