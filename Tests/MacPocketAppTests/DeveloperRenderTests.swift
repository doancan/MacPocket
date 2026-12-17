import SwiftUI
import XCTest
@testable import MacPocketApp
@testable import MacPocketCore
import MacPocketTestSupport
/// Answers simctl from fixtures for page images; nothing runs on this Mac.
private struct FixtureSimctl: SimctlRunning {
    static let devices = """
    {"devices":{
      "com.apple.CoreSimulator.SimRuntime.iOS-27-2":[
        {"udid":"11111111-2222-3333-4444-555555555555","name":"iPhone 18 Pro","dataPath":"/sim/a/data","dataPathSize":3319951360,
         "isAvailable":true,"state":"Booted","lastUsedAt":"2026-12-08T09:00:00Z","deviceTypeIdentifier":"com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro"},
        {"udid":"11111111-2222-3333-4444-555555555556","name":"iPad Air 11-inch (M3)","dataPath":"/sim/b/data","dataPathSize":1200000000,
         "isAvailable":true,"state":"Shutdown","lastUsedAt":"2026-11-20T09:00:00Z","deviceTypeIdentifier":"com.apple.CoreSimulator.SimDeviceType.iPad-Air-11-inch-M3"},
        {"udid":"11111111-2222-3333-4444-555555555557","name":"iPhone 17e","dataPath":"/sim/c/data","dataPathSize":18337792,
         "isAvailable":true,"state":"Shutdown","deviceTypeIdentifier":"com.apple.CoreSimulator.SimDeviceType.iPhone-17e"}],
      "com.apple.CoreSimulator.SimRuntime.watchOS-12-0":[
        {"udid":"11111111-2222-3333-4444-555555555558","name":"Apple Watch Series 11 (46mm)","dataPath":"/sim/d/data","dataPathSize":800000000,
         "isAvailable":true,"state":"Shutdown","lastUsedAt":"2026-10-01T09:00:00Z","deviceTypeIdentifier":"com.apple.CoreSimulator.SimDeviceType.Apple-Watch-Series-11-46mm"}],
      "com.apple.CoreSimulator.SimRuntime.iOS-18-0":[
        {"udid":"11111111-2222-3333-4444-555555555559","name":"iPhone 16","dataPath":"/sim/e/data","isAvailable":false,"state":"Shutdown",
         "deviceTypeIdentifier":"com.apple.CoreSimulator.SimDeviceType.iPhone-16"}]
    }}
    """

    func run(_ arguments: [String], timeout: TimeInterval) async throws(SimulatorControlError) -> String {
        switch arguments.first {
        case "list": arguments.contains("devices") ? Self.devices
            : #"{"runtimes":[{"identifier":"com.apple.CoreSimulator.SimRuntime.iOS-27-2","name":"iOS 27.2"}]}"#
        case "listapps": #"{ "com.example.Demo" = { ApplicationType = User; CFBundleName = Demo; }; }"#
        default: ""
        }
    }
}

/// Answers git from fixtures for page images; nothing runs git on this Mac.
private struct FixtureGit: GitRunning {
    func refusal(for repository: String) async -> SafeGit.Refusal? { nil }

    func run(_ arguments: [String], in repository: String, timeout: TimeInterval) async throws(GitCommandError) -> String {
        let name = (repository as NSString).lastPathComponent
        if name == "legacy-tool" { throw .failed("fatal: detected dubious ownership in repository") }
        switch arguments.first {
        case "status":
            return name == "Storefront"
                ? "# branch.head feature/checkout-redesign\n# branch.upstream origin/feature/checkout-redesign\n# branch.ab +3 -1\n1 .M x\n1 M. y\n? z\n"
                : "# branch.head main\n# branch.upstream origin/main\n# branch.ab +0 -0\n"
        case "for-each-ref":
            if arguments.contains("refs/remotes") { return "refs/remotes/origin/main\n" }
            if arguments.contains(where: { $0.hasPrefix("--merged") }) { return "refs/heads/main\nrefs/heads/fix/login\n" }
            var refs = "refs/heads/main\u{0}origin/main\u{0}\u{0}1796700000\u{0}c1\n"
            if name == "MacApp" { refs += "refs/heads/spike\u{0}\u{0}\u{0}1796600000\u{0}c2\nrefs/stash\u{0}\u{0}\u{0}1796600000\u{0}c3\n" }
            return refs
        case "worktree":
            return name == "MacApp" ? "worktree \(repository)\nbranch refs/heads/main\n\nworktree \(repository)/.tmp/wt-login\nbranch refs/heads/fix/login\n\n"
                : "worktree \(repository)\nbranch refs/heads/main\n\n"
        case "symbolic-ref": return "origin/main\n"
        case "rev-list": return "c2\n"
        case "config": return "user.email\ndev@example.com\u{0}commit.gpgsign\n\(name == "Storefront")\u{0}"
        default: return ""
        }
    }
}

/// Images of Geliştirici › Simülatörler with fixture devices, light and dark. Opt-in (`MACPOCKET_RENDER_DIR`).
@MainActor
final class DeveloperRenderTests: XCTestCase {
    func testSimulatorsTabRenders() async throws {
        let directory = try PageRenderHarness.outputDirectory()
        PageRenderHarness.withPlainChrome(self)
        let model = SimulatorPanelModel(controller: SimulatorController(runner: FixtureSimctl(), lastUsedFallback: { _ in nil }),
                                        defaults: UserDefaults(suiteName: "DeveloperRenderTests") ?? .standard)
        await model.load()
        XCTAssertEqual(model.inventory.devices.count, 5)
        let selection = Binding.constant(DeveloperTab.simulators)
        try PageRenderHarness.render(VStack(alignment: .leading, spacing: PocketSpacing.l) {
            PocketPageHeading(title: "Geliştirici", subtitle: DeveloperTab.simulators.subtitle, icon: PocketPage.developer.icon) {
                DeveloperSimulatorsActions(model: model)
            }
            .pocketPageSections(DeveloperTab.allCases.map { GlassTab(id: $0, title: $0.localizedTitle, symbol: $0.symbol) },
                                selection: selection, label: "Bölüm")
            DeveloperSimulatorsView(model: model)
        }
        .environment(\.pocketTint, PocketPage.developer.tint)
        .buttonStyle(.pocketSecondary)
        .pocketPage(), name: "developer-simulators", into: directory)
    }

    func testProjectsTabRenders() async throws {
        let directory = try PageRenderHarness.outputDirectory()
        PageRenderHarness.withPlainChrome(self)
        let home = NSHomeDirectory()
        let paths = ["Storefront", "MacApp", "api-server", "legacy-tool"].map { home + "/Projects/" + $0 }
        let footprints = [SystemDataProjectFootprint(path: paths[0], name: "", items: [], bytes: 1_840_000_000, idleDays: 0, isDeleted: false)]
        let servers = [
            LocalServer(owner: PortOwner(pid: 41, command: "node", sockets: [ListeningSocket(transport: .tcp, address: "*", port: 5173, isIPv6: false)]),
                        workingDirectory: paths[0], kind: .vite),
            LocalServer(owner: PortOwner(pid: 42, command: "ollama", sockets: [ListeningSocket(transport: .tcp, address: "127.0.0.1", port: 11434, isIPv6: false)]),
                        workingDirectory: nil, kind: .ollama),
        ]
        let model = ProjectsBoardModel(scanner: GitProjectScanner(runner: FixtureGit()), findRepositories: { _ in GitRepositorySearchResult(repositories: paths) }, footprints: { footprints },
                                       scanServers: { LocalServerScan(servers: servers, lanAddress: "192.168.1.20") })
        await model.load()
        let selection = Binding.constant(DeveloperTab.projects)
        try PageRenderHarness.render(VStack(alignment: .leading, spacing: PocketSpacing.l) {
            PocketPageHeading(title: "Geliştirici", subtitle: DeveloperTab.projects.subtitle, icon: PocketPage.developer.icon) {
                DeveloperProjectsActions(model: model)
            }
            .pocketPageSections(DeveloperTab.allCases.map { GlassTab(id: $0, title: $0.localizedTitle, symbol: $0.symbol) },
                                selection: selection, label: "Bölüm")
            DeveloperProjectsView(model: model)
        }
        .environment(\.pocketTint, PocketPage.developer.tint)
        .buttonStyle(.pocketSecondary)
        .pocketPage(), name: "developer-projects", into: directory)
    }

    func testToolchainTabRenders() async throws {
        let directory = try PageRenderHarness.outputDirectory()
        PageRenderHarness.withPlainChrome(self)
        let home = "/Users/me"
        let texts = ["/etc/paths": "/usr/local/bin\n/usr/bin\n/bin\n/usr/sbin\n/sbin\n",
                     home + "/.zprofile": "eval \"$(/opt/homebrew/bin/brew shellenv)\"\n",
                     home + "/.zshrc": "export PATH=\"$HOME/.cargo/bin:/usr/bin:$PATH\"\neval \"$(mise activate zsh)\"\n"]
        let files = ShellPath.Files(read: { texts[$0] }, directoryContents: { _ in [] },
                                    isDirectory: { !$0.hasPrefix(home + "/.cargo") })
        let path = ShellPath.analyze(home: home, shell: .zsh, files: files)
        let report = ToolchainReport(
            xcodes: [XcodeInstallation(path: "/Applications/Xcode.app", version: "26.2", build: "17C52"),
                     XcodeInstallation(path: "/Applications/Xcode-beta.app", version: "27.0", build: "18A5241e")],
            selectedDeveloperDirectory: "/Applications/Xcode.app/Contents/Developer",
            commandLineTools: CommandLineTools(version: "26.2.0.0.1.1764812424"),
            swift: .success(SwiftCompilerVersion(version: "6.2.3", build: "swiftlang-6.2.3.3.21", target: "arm64-apple-macosx26.0")),
            path: path,
            commands: [CommandResolution(command: "swift", path: "/usr/bin/swift", target: nil),
                       CommandResolution(command: "git", path: "/opt/homebrew/bin/git", target: "/opt/homebrew/Cellar/git/2.52.0/bin/git"),
                       CommandResolution(command: "node", path: nil, target: nil)],
            managers: [VersionManager(kind: .homebrew, location: "/opt/homebrew/bin/brew", isInPath: true),
                       VersionManager(kind: .mise, location: home + "/.local/bin/mise", isInPath: false)])
        let model = ToolchainModel(inspect: { report }, measure: { _ in .known(12_400_000_000) })
        await model.load()
        let selection = Binding.constant(DeveloperTab.toolchain)
        try PageRenderHarness.render(VStack(alignment: .leading, spacing: PocketSpacing.l) {
            PocketPageHeading(title: "Geliştirici", subtitle: DeveloperTab.toolchain.subtitle, icon: PocketPage.developer.icon) {
                DeveloperToolchainActions(model: model)
            }
            .pocketPageSections(DeveloperTab.allCases.map { GlassTab(id: $0, title: $0.localizedTitle, symbol: $0.symbol) },
                                selection: selection, label: "Bölüm")
            DeveloperToolchainView(model: model)
        }
        .environment(\.pocketTint, PocketPage.developer.tint)
        .buttonStyle(.pocketSecondary)
        .pocketPage(), name: "developer-toolchain", into: directory)
    }

    /// Every Homebrew section from scripted brew output, with a finished change on top of the overview.
    func testHomebrewTabRenders() async throws {
        let directory = try PageRenderHarness.outputDirectory()
        PageRenderHarness.withPlainChrome(self)
        let brew = ScriptedBrew()
        let client = HomebrewClient(executable: "/opt/homebrew/bin/brew", runner: brew, gate: HomebrewOperationGate(), modificationDate: { _ in
            Date().addingTimeInterval(-3 * 3600)
        })
        let defaults = temporaryDefaults()
        let files = MemoryFiles(["/Users/test/.homebrew/brew.env": "HOMEBREW_NO_ENV_HINTS=1\nHOMEBREW_NO_INSTALL_CLEANUP=1\n"])
        var state = HomebrewAutoUpdateState()
        state.record(.init(date: Date(timeIntervalSince1970: 1_797_000_000), outcomes: [
            .init(.init(kind: .formula, name: "node"), .upgraded(from: "26.14.0", to: "26.15.0")),
            .init(.init(kind: .cask, name: "example-editor"), .skipped(.appRunning)),
        ], problem: nil))
        state.save(to: defaults)
        let updater = HomebrewAutoUpdater(defaults: defaults, makeClient: { client }, permitted: { false }, notify: { _ in }, busy: { _ in })
        updater.setChosen(.init(kind: .formula, name: "node"), true)
        updater.setChosen(.init(kind: .cask, name: "example-editor"), true)
        let model = HomebrewModel(makeClient: { client }, measure: { _ in .known(1_300_000_000) }, defaults: defaults, busy: { _ in },
                                  files: files.localFiles(loginPath: ["/usr/bin", "/opt/homebrew/bin"]),
                                  autoUpdater: updater, popularLoader: HomebrewPopularLoader(source: FixedAnalytics(), cache: nil))
        await model.load()
        await model.runDoctor()
        await model.previewCleanup()
        await model.loadConfiguration()
        await model.loadPopular()
        brew.changeReplies = [.init(status: 1, output: "==> Downloading example-editor 3.3.0\nError: Download failed on Cask 'example-editor' with message: The requested URL returned error: 404\n", errorOutput: "")]
        model.perform(.upgrade(.init(kind: .cask, name: "example-editor")))
        while model.isRunning || model.refreshing { try await Task.sleep(for: .milliseconds(20)) }
        let selection = Binding.constant(DeveloperTab.homebrew)
        let variants = [PageRenderHarness.Variant(name: "light", width: 1_000, height: 900, dark: false, scale: 1),
                        PageRenderHarness.Variant(name: "dark", width: 1_000, height: 900, dark: true, scale: 1)]
        let pages: [(HomebrewModel.Section, String?)] = HomebrewModel.Section.allCases.map { ($0, nil) } + [(.discover, "node")]
        for (section, query) in pages {
            model.section = section
            if let query {
                model.discoverQuery = query
                await model.search(query)
                model.showDetails(.init(kind: .formula, name: "wget"))
                while case .loading = model.lookup { try await Task.sleep(for: .milliseconds(20)) }
            }
            try await PageRenderHarness.capture(VStack(alignment: .leading, spacing: PocketSpacing.l) {
                PocketPageHeading(title: "Geliştirici", subtitle: DeveloperTab.homebrew.subtitle, icon: PocketPage.developer.icon) {
                    DeveloperHomebrewActions(model: model)
                }
                .pocketPageSections(DeveloperTab.allCases.map { GlassTab(id: $0, title: $0.localizedTitle, symbol: $0.symbol) },
                                    selection: selection, label: "Bölüm")
                DeveloperHomebrewView(model: model)
            }
            .environment(\.pocketTint, PocketPage.developer.tint)
            .buttonStyle(.pocketSecondary)
            .pocketPage(), name: "developer-homebrew-\(section.rawValue)\(query == nil ? "" : "-search")", into: directory, variants: variants)
        }
    }
}

/// Homebrew's analytics as formulae.brew.sh sends them, for the popular list without the network.
struct FixedAnalytics: HomebrewAnalyticsFetching {
    func data(for kind: HomebrewPackageKind, period: HomebrewAnalyticsPeriod) async throws(HomebrewPopularError) -> Data {
        let text = kind == .formula
            ? #"{"items":[{"number":1,"formula":"node","count":"280,132"},{"number":2,"formula":"wget","count":"120,004"},{"number":3,"formula":"owner/tap/tool","count":"90,000"},{"number":4,"formula":"abseil","count":"1,204"}]}"#
            : #"{"items":[{"number":1,"cask":"example-desktop","count":"242,464"},{"number":2,"cask":"example-editor","count":"98,321"}]}"#
        return Data(text.utf8)
    }
}
