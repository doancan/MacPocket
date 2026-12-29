import Foundation
import MacPocketCore
@testable import MacPocketGhostty
import Testing

/// Asks the Ghostty installed on this Mac whether it takes what the editor can write. Read only: it checks temporary
/// files and never touches the person's config or a running Ghostty. Opt-in (`MACPOCKET_LIVE_GHOSTTY=1`).
@Suite(.enabled(if: ProcessInfo.processInfo.environment["MACPOCKET_LIVE_GHOSTTY"] == "1")) struct GhosttyLiveTests {
    private func complaints(about lines: [String]) async throws -> [String] {
        let controller = LiveGhosttyController(), installation = try #require(await controller.installation())
        let url = FileManager.default.temporaryDirectory.appending(path: "ghostty-live-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(lines.joined(separator: "\n").utf8).write(to: url)
        let result = try await controller.run(["+validate-config", "--config-file=" + url.path], of: installation)
        return GhosttyDiagnostic.parse(result.output + "\n" + result.errorOutput, path: url.path).map { item in
            item.line.map { lines[$0 - 1] + " → " + item.message } ?? item.message
        }
    }

    @Test func everyChoiceIsAccepted() async throws {
        let lines = GhosttyCatalog.all.flatMap { setting -> [String] in
            let values: [String] = switch setting.control {
            case .toggle: ["true", "false"]
            case .choice(let choices): choices.map(\.value)
            case .slider(let scale): [scale.text(scale.range.lowerBound), scale.text(scale.range.upperBound), scale.text(scale.range.lowerBound + scale.step)]
            case .text(let prompt): [prompt]
            case .color: ["#1e1e2e"]
            case .features(let features): features.flatMap { [$0.name, "no-" + $0.name] }
            }
            return (values + [setting.standard]).map { "\(setting.key) = \($0)" }
        }
        #expect(lines.count > 150)
        #expect(try await complaints(about: lines) == [])
    }

    @Test func presetsFixesAndActionsAreAccepted() async throws {
        var lines = GhosttyPreset.allCases.flatMap(\.values).map { "\($0.key) = \($0.value)" }
        lines += ["keybind = \(GhosttyAdvisor.quickTerminalKeys)=toggle_quick_terminal", "font-feature = -calt", "font-feature = -liga", "font-feature = -dlig"]
        lines += GhosttyActionNames.known.enumerated().map { index, name in
            "keybind = ctrl+shift+alt+f\(index % 12 + 1)=\(name)" + (GhosttyActionNames.example(name).map { ":" + $0 } ?? "")
        }
        lines += ["enter", "space", "backspace", "escape", "delete", "arrow_left", "home", "page_down", "f12"].map { "keybind = ctrl+alt+\($0)=ignore" }
        #expect(try await complaints(about: lines) == [])
    }

    /// Asks the real Ghostty, but never signals the one that runs.
    private struct Quiet: GhosttyControlling {
        let live = LiveGhosttyController()
        func installation() async -> GhosttyInstallation? { await live.installation() }
        func run(_ arguments: [String], of installation: GhosttyInstallation) async throws -> BoundedProcess.Result {
            try await live.run(arguments, of: installation)
        }
        func reload(_ installation: GhosttyInstallation) async -> GhosttyReload { .notRunning }
        func fontFamilies() async -> [GhosttyFontFamily] { [] }
    }

    /// Ghostty resolves a relative include next to the real file behind a link, so the checked copy has to lie there.
    @Test @MainActor func aLinkedConfigWithARelativeIncludeIsSaved() async throws {
        let home = try GhosttyHome()
        try home.write("font-size = 11\n", to: "dotfiles/extra")
        let real = try home.write("config-file = extra\ntitle = a\n", to: "dotfiles/ghostty")
        try FileManager.default.createDirectory(at: home.root.appending(path: ".config/ghostty"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: home.root.appending(path: ".config/ghostty/config"), withDestinationURL: real)
        let model = GhosttyConfigModel(store: home.store, controller: Quiet())
        await model.load()
        #expect(model.files.count == 2)
        #expect(model.value("font-size") == "11")
        model.set("title", to: "b")
        await model.save()
        #expect(model.saveErrors.isEmpty)
        #expect(try home.read("dotfiles/ghostty") == "config-file = extra\ntitle = b\n")
        model.replaceText("config-file = missing\n")
        await model.save()
        #expect(!model.saveErrors.isEmpty)
        #expect(try home.read("dotfiles/ghostty") == "config-file = extra\ntitle = b\n")
    }

    @Test func theReferenceIsRead() async throws {
        let controller = LiveGhosttyController(), installation = try #require(await controller.installation())
        let options = GhosttyOption.parse(try await controller.run(["+show-config", "--default", "--docs"], of: installation).output)
        let names = Set(options.map(\.name))
        #expect(options.count > 100)
        #expect(options.first { $0.name == "font-size" }?.documentation.isEmpty == false)
        #expect(GhosttyCatalog.all.map(\.key).filter { !names.contains($0) && !GhosttySetting.unlisted.contains($0) } == [])
        // The default shown in a control must be the one Ghostty uses.
        let wrong = GhosttyCatalog.all.filter { setting in
            guard !setting.standard.isEmpty, let real = options.first(where: { $0.name == setting.key })?.defaults.first else { return false }
            return (setting.aliases[real] ?? real) != setting.standard
        }
        #expect(wrong.map(\.key) == [])
        #expect(GhosttyAction.parse(try await controller.run(["+list-actions", "--docs"], of: installation).output).count > 60)
        #expect(GhosttyConfigDocument(text: try await controller.run(["+list-keybinds", "--default"], of: installation).output).keybinds.count > 50)
        #expect(GhosttyTheme.load(custom: URL(filePath: "/nonexistent"), builtIn: installation.themes).count > 300)
    }
}
