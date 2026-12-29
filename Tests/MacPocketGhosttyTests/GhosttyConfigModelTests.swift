import Foundation
import MacPocketCore
@testable import MacPocketGhostty
import Synchronization
import Testing

/// Answers like Ghostty from fixtures; refuses a config that contains "bogus". No process runs.
final class FixtureGhostty: GhosttyControlling {
    let reloads = Mutex(0)
    let onValidate: @Sendable (URL) -> Void

    init(onValidate: @escaping @Sendable (URL) -> Void = { _ in }) { self.onValidate = onValidate }

    func installation() async -> GhosttyInstallation? { GhosttyInstallation(app: URL(filePath: "/nonexistent/Ghostty.app"), version: GhosttyVersion("1.4.0")) }

    func run(_ arguments: [String], of installation: GhosttyInstallation) async throws -> BoundedProcess.Result {
        switch arguments.first {
        case "+show-config":
            let keys = GhosttyCatalog.all.map(\.key).filter { !GhosttySetting.unlisted.contains($0) } + ["theme", "font-family", "font-feature", "title"]
            return .init(status: 0, output: keys.map { "# Docs.\n\($0) = \n" }.joined(), errorOutput: "")
        case "+list-keybinds": return .init(status: 0, output: "keybind = super+t=new_tab\n", errorOutput: "")
        case "+validate-config":
            let url = URL(filePath: String(arguments[1].dropFirst("--config-file=".count)))
            let text = try String(contentsOf: url, encoding: .utf8)
            onValidate(url)
            let errors = text.components(separatedBy: "\n").enumerated().filter { $1.contains("bogus") }.map { "\(url.path):\($0 + 1):\($1): unknown field" }
            return .init(status: errors.isEmpty ? 0 : 1, output: errors.joined(separator: "\n"), errorOutput: "")
        default: return .init(status: 0, output: "", errorOutput: "")
        }
    }

    func reload(_ installation: GhosttyInstallation) async -> GhosttyReload {
        reloads.withLock { $0 += 1 }
        return .reloaded
    }

    func fontFamilies() async -> [GhosttyFontFamily] { [.init(name: "Menlo", isMonospaced: true), .init(name: "JetBrainsMono Nerd Font", isMonospaced: true)] }
}

/// A home folder of its own per test.
struct GhosttyHome: ~Copyable {
    let root: URL
    let store: GhosttyConfigStore

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "ghostty-\(UUID().uuidString)").resolvingSymlinksInPath()
        store = GhosttyConfigStore(home: root, backups: root.appending(path: "backups"))
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    static let app = "Library/Application Support/com.mitchellh.ghostty/"

    @discardableResult func write(_ text: String, to path: String) throws -> URL {
        let url = root.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    func read(_ path: String) throws -> String { try String(contentsOf: root.appending(path: path), encoding: .utf8) }
}

@MainActor @Suite struct GhosttyConfigModelTests {
    @Test func savingBacksUpWritesAndReloads() async throws {
        let home = try GhosttyHome(), ghostty = FixtureGhostty()
        let url = try home.write(sampleConfig, to: GhosttyHome.app + "config")
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        let model = GhosttyConfigModel(store: home.store, controller: ghostty)
        await model.load()
        #expect(model.phase == .loaded)
        #expect(!model.isDirty)
        model.set("font-size", to: "15")
        #expect(model.changes.map(\.text) == ["font-size = 13.5", "font-size = 15"])
        #expect(try home.read(GhosttyHome.app + "config") == sampleConfig, "nothing is written before Save")
        await model.save()
        #expect(try home.read(GhosttyHome.app + "config") == sampleConfig.replacingOccurrences(of: "13.5", with: "15"))
        #expect(!model.isDirty)
        #expect(ghostty.reloads.withLock { $0 } == 1)
        #expect(model.backups.count == 1)
        #expect(home.store.text(of: try #require(model.backups.first)) == sampleConfig)
        #expect(try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int == 0o600)
        #expect(try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path) == ["config"], "no staged file is left")
    }

    @Test func whatGhosttyRefusesIsNotWritten() async throws {
        let home = try GhosttyHome(), ghostty = FixtureGhostty()
        try home.write("old-bogus = 1\nfont-size = 12\n", to: GhosttyHome.app + "config")
        let model = GhosttyConfigModel(store: home.store, controller: ghostty)
        await model.load()
        #expect(model.findings.contains { $0.line == 1 })
        model.set("title", to: "bogus")
        await model.save()
        #expect(model.saveErrors.map(\.line) == [3])
        #expect(try home.read(GhosttyHome.app + "config") == "old-bogus = 1\nfont-size = 12\n")
        #expect(ghostty.reloads.withLock { $0 } == 0)
        // An error the file already had does not keep other settings from being saved.
        model.set("title", to: "fine")
        await model.save()
        #expect(try home.read(GhosttyHome.app + "config") == "old-bogus = 1\nfont-size = 12\ntitle = fine\n")
        #expect(try FileManager.default.contentsOfDirectory(atPath: home.root.appending(path: GhosttyHome.app).path) == ["config"])
    }

    @Test func aFileChangedMeanwhileIsNotOverwrittenUnasked() async throws {
        let home = try GhosttyHome()
        let url = try home.write("font-size = 12\n", to: GhosttyHome.app + "config")
        // Changed as late as possible: while Ghostty checks the new text.
        let changed = Mutex(false)
        let model = GhosttyConfigModel(store: home.store, controller: FixtureGhostty { validated in
            guard validated.lastPathComponent != "config", !changed.withLock({ let old = $0; $0 = true; return old }) else { return }
            try? Data("font-size = 20\n".utf8).write(to: url)
        })
        await model.load()
        model.set("font-size", to: "15")
        await model.save()
        #expect(model.hasConflict)
        #expect(try home.read(GhosttyHome.app + "config") == "font-size = 20\n")
        await model.save(overwritingConflict: true)
        #expect(try home.read(GhosttyHome.app + "config") == "font-size = 15\n")
        #expect(home.store.text(of: try #require(model.backups.first)) == "font-size = 20\n")
    }

    @Test func aLinkedConfigStaysALink() async throws {
        let home = try GhosttyHome()
        let real = try home.write("font-size = 12\n", to: "dotfiles/ghostty")
        try FileManager.default.createDirectory(at: home.root.appending(path: ".config/ghostty"), withIntermediateDirectories: true)
        let link = home.root.appending(path: ".config/ghostty/config")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        let model = GhosttyConfigModel(store: home.store, controller: FixtureGhostty())
        await model.load()
        model.set("font-size", to: "15")
        await model.save()
        #expect(try home.read("dotfiles/ghostty") == "font-size = 15\n")
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == real.path)
    }

    @Test func aFirstConfigIsCreated() async throws {
        let home = try GhosttyHome()
        let model = GhosttyConfigModel(store: home.store, controller: FixtureGhostty())
        await model.load()
        #expect(model.file?.exists == false)
        model.apply(.developer)
        #expect(model.isDirty)
        await model.save()
        #expect(try home.read(GhosttyHome.app + "config.ghostty").contains("copy-on-select = clipboard\n"))
        #expect(model.backups.isEmpty)
    }

    /// The order was read off Ghostty 1.4.0: XDG before Application Support, `config` before `config.ghostty`, then
    /// includes, whose own includes come last.
    @Test func laterFilesWin() async throws {
        let home = try GhosttyHome()
        try home.write("font-size = 1\ntitle = xdg\nconfig-file = ?extra\n", to: ".config/ghostty/config")
        try home.write("font-size = 2\n", to: ".config/ghostty/extra")
        try home.write("font-size = 3\ncursor-style = bar\n", to: GhosttyHome.app + "config")
        #expect(try home.store.files().map { $0.url.lastPathComponent } == ["config", "config", "extra"])
        let model = GhosttyConfigModel(store: home.store, controller: FixtureGhostty())
        await model.load()
        #expect(model.file?.url.path.contains("Application Support") == true)
        #expect(model.value("font-size") == "2")
        #expect(model.overridingFile("font-size")?.url.lastPathComponent == "extra")
        #expect(model.overridingFile("cursor-style") == nil)
        #expect(model.value("title") == "xdg")
    }

    @Test func aDefaultRemovesTheLineUnlessAnotherFileSetsIt() async throws {
        let home = try GhosttyHome()
        try home.write("cursor-style = bar\n", to: ".config/ghostty/config")
        try home.write("link-url = false\ncursor-style = underline\n", to: GhosttyHome.app + "config")
        let model = GhosttyConfigModel(store: home.store, controller: FixtureGhostty())
        await model.load()
        for setting in GhosttyCatalog.all where ["link-url", "cursor-style"].contains(setting.key) { model.set(setting, to: setting.standard) }
        #expect(model.draft.text == "cursor-style = block\n")
    }

    @Test func undoTakesBackOneStepAndASliderDragIsOne() async throws {
        let home = try GhosttyHome()
        try home.write("font-size = 12\n", to: GhosttyHome.app + "config")
        let model = GhosttyConfigModel(store: home.store, controller: FixtureGhostty())
        await model.load()
        for size in 13...18 { model.set("font-size", to: "\(size)") }
        model.set("title", to: "x")
        model.undo()
        #expect(model.draft.text == "font-size = 18\n")
        model.undo()
        #expect(!model.isDirty)
        model.redo()
        #expect(model.draft.text == "font-size = 18\n")
    }

    @Test func leavingThePageKeepsTheDraft() async throws {
        let home = try GhosttyHome()
        try home.write("font-size = 12\n", to: GhosttyHome.app + "config")
        let model = GhosttyConfigModel(store: home.store, controller: FixtureGhostty())
        await model.load()
        model.set("font-size", to: "15")
        await model.loadIfNeeded()
        #expect(model.draft.value("font-size") == "15")
    }

    @Test func oldBackupsAreDropped() throws {
        let home = try GhosttyHome()
        for index in 0..<(GhosttyConfigStore.keptBackups + 3) {
            try home.write("a = \(index)\n", to: GhosttyHome.app + "config")
            let file = try #require(try home.store.files().first)
            try home.store.commit(home.store.stage("b = 1\n", for: file), to: file, now: Date(timeIntervalSince1970: Double(index)))
        }
        #expect(home.store.listBackups().count == GhosttyConfigStore.keptBackups)
        #expect(home.store.text(of: try #require(home.store.listBackups().first)) == "a = \(GhosttyConfigStore.keptBackups + 2)\n")
    }
}
