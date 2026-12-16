import Foundation
import Testing
@testable import MacPocketCore

@Suite struct HomebrewDiscoverTests {
    private func client(_ fake: FakeBrew, gate: HomebrewOperationGate = HomebrewOperationGate()) -> HomebrewClient {
        HomebrewClient(executable: "/opt/homebrew/bin/brew", runner: fake, gate: gate, modificationDate: { _ in nil })
    }

    @Test func aQueryIsANameNeverAnOption() {
        #expect(HomebrewSearchQuery.validated("  wget ") == "wget")
        #expect(HomebrewSearchQuery.validated("python@3.15") == "python@3.15")
        #expect(HomebrewSearchQuery.validated("owner/tap/tool") == "owner/tap/tool")
        for text in ["", "  ", "-q", "--cask", "/^jq/", "a b", "a;rm", "x'y", String(repeating: "a", count: 65), "ğ"] {
            #expect(HomebrewSearchQuery.validated(text) == nil, "\(text)")
        }
    }

    @Test func searchesBothKindsAndMarksWhatIsInstalled() async throws {
        let fake = FakeBrew()
        fake.reads = ["search --formula docker": .init(output: "docker\ndocker-buildx\ndocker-completion\n"),
                      "search --cask docker": .init(status: 1, errorOutput: "Error: No formulae or casks found for \"docker\".\n")]
        let results = try await client(fake).search("docker", installed: [.init(kind: .formula, name: "docker")])
        #expect(results.formulae.map(\.name) == ["docker", "docker-buildx", "docker-completion"])
        #expect(results.formulae.first?.isInstalled == true)
        #expect(results.formulae.last?.isInstalled == false)
        #expect(results.casks.isEmpty, "no cask found is an empty list, not an error")
        #expect(fake.changeCalls.isEmpty)
    }

    @Test func anExactNameComesFirstAndTheListIsCapped() {
        let names = (0..<150).map { "tool-\($0)" } + ["tool"]
        let results = HomebrewSearchResults.make(query: "tool", formulae: names, casks: [], installed: [])
        #expect(results.formulae.first?.name == "tool")
        #expect(results.formulae.count == HomebrewSearchResults.limit)
        #expect(results.truncated)
    }

    @Test func aSearchThatFailsSaysSo() async {
        let fake = FakeBrew()
        fake.reads = ["search --formula x": .init(status: 1, errorOutput: "Error: Failed to download the package lists\n"),
                      "search --cask x": .init(output: "")]
        await #expect(throws: HomebrewCommandError.failed("Error: Failed to download the package lists")) {
            try await client(fake).search("x", installed: [])
        }
        await #expect(throws: HomebrewCommandError.invalidName) { try await client(fake).search("--help", installed: []) }
    }

    @Test func readsAFormulaThatIsNotInstalled() async throws {
        let fake = FakeBrew()
        fake.reads = ["info --json=v2 --formula wget": .init(output: HomebrewFixtures.text("info-formula-not-installed.json"))]
        let wget = try await client(fake).info(.init(kind: .formula, name: "wget"))
        #expect(!wget.isInstalled)
        #expect(wget.latestVersion == "1.25.0")
        #expect(wget.installedVersion == "—")
        #expect(wget.dependencies == ["libidn2", "libpsl", "openssl@4", "gettext", "libunistring"])
        #expect(wget.tap == "homebrew/core")
        #expect(wget.summary == "Internet file retriever")
    }

    @Test func readsACaskThatIsNotInstalled() throws {
        let packages = try HomebrewParsers.installed(HomebrewFixtures.data("info-cask-not-installed.json"))
        let cask = try #require(packages.first)
        #expect(!cask.isInstalled)
        #expect(cask.title == "Example Desktop")
        #expect(cask.autoUpdates)
        #expect(cask.appNames == ["Example Desktop.app"])
        #expect(cask.dependencies == ["example-helper"])
        #expect(cask.caveats?.hasPrefix("Example Desktop needs") == true)
        let installed = try HomebrewParsers.installed(HomebrewFixtures.data("info-installed.json"))
        #expect(installed.allSatisfy { $0.isInstalled })
        #expect(installed.first { $0.name == "example-editor" }?.appNames == ["Example Editor.app"])
    }

    @Test func installNamesTheKindAndRunsOnce() async throws {
        let fake = FakeBrew()
        let log = OutputLog()
        try await client(fake).perform(.install(.init(kind: .cask, name: "example-desktop")), label: "x", onOutput: log.append)
        #expect(fake.changeCalls == [["install", "--cask", "example-desktop"]])
        #expect(log.text.hasPrefix("$ /opt/homebrew/bin/brew install --cask example-desktop\n"))
        await #expect(throws: HomebrewCommandError.invalidName) {
            try await client(fake).perform(.install(.init(kind: .formula, name: "--HEAD")), label: "x", onOutput: { _ in })
        }
        #expect(fake.changeCalls.count == 1)
    }

    @Test func anInstallThatNeedsAPasswordIsHandedOver() async {
        let fake = FakeBrew()
        fake.changeReply = .init(status: 1, output: HomebrewFixtures.sudoFailure)
        await #expect(throws: HomebrewCommandError.needsPassword(command: "/opt/homebrew/bin/brew install --cask example-driver")) {
            try await client(fake).perform(.install(.init(kind: .cask, name: "example-driver")), label: "x", onOutput: { _ in })
        }
    }

    @Test func aBrewfileIsPrintedNotWritten() async throws {
        let fake = FakeBrew()
        fake.reads = ["bundle dump --file=-": .init(output: "brew \"gh\"\ncask \"example-editor\"\n")]
        #expect(try await client(fake).brewfile() == "brew \"gh\"\ncask \"example-editor\"\n")
        #expect(fake.changeCalls.isEmpty)
    }
}

@Suite struct HomebrewConfigurationTests {
    private func client(_ fake: FakeBrew) -> HomebrewClient {
        HomebrewClient(executable: "/opt/homebrew/bin/brew", runner: fake, gate: HomebrewOperationGate(), modificationDate: { _ in nil })
    }

    @Test func readsBrewConfigWithoutTheVariablesMacPocketSets() {
        let config = HomebrewConfig.parse(HomebrewFixtures.text("config.txt"))
        #expect(config["HOMEBREW_VERSION"] == "7.0.21")
        #expect(config["Core tap JSON"] == "16 Dec 14:09 UTC")
        #expect(config["Rosetta 2"] == "false")
        #expect(config.commandLineTools == "27.3.0.0.1796019205")
        #expect(config.facts.contains { $0.key == "HOMEBREW_PREFIX" })
        #expect(!config.facts.contains { $0.key == "HOMEBREW_NO_AUTO_UPDATE" })
        #expect(HomebrewConfig.parse("CLT: N/A\n").commandLineTools == nil)
    }

    @Test func readsBrewEnvLikeBrewDoes() {
        let text = "# comment\n  HOMEBREW_NO_ANALYTICS=1\nexport HOMEBREW_NO_ENV_HINTS=1\nHOMEBREW_CASK_OPTS=--appdir=/Users/me/Applications --no-quarantine\nHOMEBREW_NO_ANALYTICS=\nOTHER=1\n"
        let values = HomebrewEnvironment.values(text)
        #expect(values["HOMEBREW_NO_ANALYTICS"] == "", "a later line wins")
        #expect(values["HOMEBREW_NO_ENV_HINTS"] == nil, "brew skips lines with export")
        #expect(values["HOMEBREW_CASK_OPTS"] == "--appdir=/Users/me/Applications --no-quarantine")
        #expect(values["OTHER"] == nil)
    }

    @Test func theUserFileWinsUnlessTheSystemFileTakesPriority() {
        let texts: [HomebrewEnvironmentScope: String] = [.system: "HOMEBREW_NO_AUTO_UPDATE=1\nHOMEBREW_NO_ENV_HINTS=1\n",
                                                         .prefix: "HOMEBREW_AUTO_UPDATE_SECS=3600\n",
                                                         .user: "HOMEBREW_NO_AUTO_UPDATE=\nHOMEBREW_AUTO_UPDATE_SECS=600\n"]
        let effective = HomebrewEnvironment.effective(texts)
        #expect(effective["HOMEBREW_NO_AUTO_UPDATE"] == nil, "an empty value unsets it")
        #expect(effective["HOMEBREW_AUTO_UPDATE_SECS"] == .init(value: "600", scope: .user))
        #expect(effective["HOMEBREW_NO_ENV_HINTS"] == .init(value: "1", scope: .system))
        var priority = texts
        priority[.system] = "HOMEBREW_SYSTEM_ENV_TAKES_PRIORITY=1\nHOMEBREW_AUTO_UPDATE_SECS=86400\n"
        #expect(HomebrewEnvironment.effective(priority)["HOMEBREW_AUTO_UPDATE_SECS"] == .init(value: "86400", scope: .system))
    }

    @Test func editingKeepsEveryOtherLine() {
        let text = "# mine\nHOMEBREW_NO_ENV_HINTS=1\nHOMEBREW_AUTO_UPDATE_SECS=60\nHOMEBREW_AUTO_UPDATE_SECS=90\n"
        #expect(HomebrewEnvironment.setting("HOMEBREW_AUTO_UPDATE_SECS", to: "3600", in: text)
            == "# mine\nHOMEBREW_NO_ENV_HINTS=1\nHOMEBREW_AUTO_UPDATE_SECS=3600\n")
        #expect(HomebrewEnvironment.setting("HOMEBREW_AUTO_UPDATE_SECS", to: nil, in: text) == "# mine\nHOMEBREW_NO_ENV_HINTS=1\n")
        #expect(HomebrewEnvironment.setting("HOMEBREW_NO_AUTO_UPDATE", to: "1", in: "") == "HOMEBREW_NO_AUTO_UPDATE=1\n")
        #expect(HomebrewEnvironment.setting("HOMEBREW_NO_AUTO_UPDATE", to: "1", in: "# no newline") == "# no newline\nHOMEBREW_NO_AUTO_UPDATE=1\n")
        #expect(HomebrewEnvironment.setting("HOMEBREW_NO_AUTO_UPDATE", to: nil, in: "HOMEBREW_NO_AUTO_UPDATE=1\n") == "")
    }

    @Test func settingsTakeOnlyTheirOwnValues() {
        #expect(HomebrewSetting.noAutoUpdate.validated("1") == "1")
        #expect(HomebrewSetting.noAutoUpdate.validated("yes") == nil)
        #expect(HomebrewSetting.autoUpdateSeconds.validated("3600") == "3600")
        #expect(HomebrewSetting.autoUpdateSeconds.validated("-1") == nil)
        #expect(HomebrewSetting.autoUpdateSeconds.validated("1\nHOMEBREW_X=1") == nil)
        #expect(HomebrewSetting.caskOptions.validated("--appdir=/Users/me/Applications --no-quarantine") != nil)
        #expect(HomebrewSetting.caskOptions.validated("--appdir=~/Applications") == nil, "brew.env does not expand ~")
        #expect(HomebrewSetting.caskOptions.validated("--appdir=\"/a b\"") == nil)
        #expect(HomebrewSetting.caskOptions.validated("--appdir=$HOME/Applications") == nil)
    }

    @Test func editsOnlyTheAppFolderOfTheCaskOptions() {
        #expect(HomebrewCaskOptions.appFolder(in: "--no-quarantine --appdir=/Users/me/Applications") == "/Users/me/Applications")
        #expect(HomebrewCaskOptions.setting(appFolder: "/Users/me/Applications", in: "--no-quarantine --appdir=/Old")
            == "--no-quarantine --appdir=/Users/me/Applications")
        #expect(HomebrewCaskOptions.setting(appFolder: nil, in: "--appdir=/Old") == nil)
        #expect(HomebrewCaskOptions.isUsableFolder("/Users/me/Applications"))
        #expect(!HomebrewCaskOptions.isUsableFolder("/Users/me/My Apps"))
        #expect(!HomebrewCaskOptions.isUsableFolder("~/Applications"))
    }

    @Test func doctorWarningsCarryTheirFixes() throws {
        let report = HomebrewParsers.doctor(HomebrewFixtures.text("doctor-fixes.txt"))
        #expect(report.warnings.count == 3)
        #expect(report.warnings[0].fixes == [.link(["libyaml", "openssl@4"])])
        #expect(report.warnings[1].fixes == [.command("sudo rm -rf /Library/Developer/CommandLineTools"), .installCommandLineTools])
        let path = try #require(report.warnings[2].fixes.first)
        guard case .command(let text) = path else { Issue.record("not a command"); return }
        #expect(text.hasPrefix("printf"), "a line that writes to a start-up file is only copied")
        #expect(HomebrewOperation.link(["libyaml", "openssl@4"]).steps == [["link", "--formula", "libyaml", "openssl@4"]])
    }

    @Test func onlyKnownRepairsRunInMacPocket() {
        #expect(HomebrewDoctorFix.fix(forLine: "brew link example") == .link(["example"]))
        #expect(HomebrewDoctorFix.fix(forLine: "brew reinstall example") == .run(.reinstall(.init(kind: .formula, name: "example"))))
        #expect(HomebrewDoctorFix.fix(forLine: "brew install --cask example-app") == .run(.install(.init(kind: .cask, name: "example-app"))))
        #expect(HomebrewDoctorFix.fix(forLine: "xcode-select --install") == .installCommandLineTools)
        for line in ["brew link --overwrite example", "brew update-reset", "brew cleanup --prune=all", "sudo brew link example",
                     "brew install a b", "brew install ../x", "sudo softwareupdate --install --all",
                     "sudo xcode-select --switch /Applications/Xcode.app"] {
            #expect(HomebrewDoctorFix.fix(forLine: line) == .command(line), "\(line) is only shown")
        }
        #expect(HomebrewDoctorFix.terminalCommand("brew link example", brew: "/opt/homebrew/bin/brew") == "/opt/homebrew/bin/brew link example")
        #expect(HomebrewDoctorFix.terminalCommand("sudo xcode-select --install", brew: "/opt/homebrew/bin/brew") == "sudo xcode-select --install")
        #expect(HomebrewShellCheck.shellenvLine(brew: "/opt/homebrew/bin/brew", fish: true) == "/opt/homebrew/bin/brew shellenv | source")
    }

    @Test func readsAnalyticsAndTaps() {
        #expect(HomebrewParsers.analyticsEnabled("InfluxDB analytics are enabled.\nGoogle Analytics were destroyed.\n") == true)
        #expect(HomebrewParsers.analyticsEnabled("InfluxDB analytics are disabled.\n") == false)
        #expect(HomebrewParsers.analyticsEnabled("Error: x") == nil)
        #expect(HomebrewParsers.taps("homebrew/services\nowner/tools\nnot a tap\n") == ["homebrew/services", "owner/tools"])
        for name in ["owner/repo", "my-org/homebrew-tools", "a.b/c_d"] { #expect(HomebrewNames.isTap(name), "\(name)") }
        for name in ["owner", "owner/repo/x", "https://example.com/x.git", "-f/x", "owner/../x", "owner/re po"] {
            #expect(!HomebrewNames.isTap(name), "\(name)")
        }
    }

    @Test func tapsAreAddedByNameAndUntapNeverForces() async throws {
        let fake = FakeBrew()
        let brew = client(fake)
        try await brew.perform(.tap("owner/tools"), label: "x", onOutput: { _ in })
        await #expect(throws: HomebrewCommandError.invalidName) {
            try await brew.perform(.tap("https://example.com/repo.git"), label: "x", onOutput: { _ in })
        }
        fake.reads = ["info --json=v2 --installed": .init(output: #"{"formulae":[{"name":"tool","full_name":"owner/tools/tool","tap":"owner/tools","installed":[{"version":"1"}]}],"casks":[]}"#)]
        await #expect(throws: HomebrewCommandError.hasDependents(["owner/tools/tool"])) {
            try await brew.perform(.untap("owner/tools"), label: "x", onOutput: { _ in })
        }
        fake.reads = ["info --json=v2 --installed": .init(output: #"{"formulae":[],"casks":[]}"#)]
        try await brew.perform(.untap("owner/tools"), label: "x", onOutput: { _ in })
        #expect(fake.changeCalls == [["tap", "owner/tools"], ["untap", "owner/tools"]])
        try await brew.perform(.analytics(enabled: false), label: "x", onOutput: { _ in })
        #expect(fake.changeCalls.last == ["analytics", "off"])
    }

    @Test func checksTheLoginShellsPath() {
        #expect(HomebrewShellCheck.finding(brewFolder: "/opt/homebrew/bin", path: ["/opt/homebrew/bin", "/usr/bin"]) == .fine)
        #expect(HomebrewShellCheck.finding(brewFolder: "/opt/homebrew/bin", path: ["/usr/bin", "/opt/homebrew/bin"]) == .afterSystem)
        #expect(HomebrewShellCheck.finding(brewFolder: "/opt/homebrew/bin", path: ["/usr/bin"]) == .missing)
        #expect(HomebrewShellCheck.shellenvLine(brew: "/opt/homebrew/bin/brew") == #"eval "$(/opt/homebrew/bin/brew shellenv)""#)
        #expect(HomebrewShellCheck.setsXDGConfigHome(["# export XDG_CONFIG_HOME=x", "export PATH=x"]) == false)
        #expect(HomebrewShellCheck.setsXDGConfigHome(["export XDG_CONFIG_HOME=\"$HOME/.config\""]))
    }
}
