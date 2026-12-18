import Foundation
import Testing
@testable import MacPocketCore

/// Output captured from a real brew 7.0 with read-only commands, trimmed and anonymised; `outdated.json`,
/// `services-states.json`, `autoremove-dry-run.txt` and `doctor-fixes.txt` are written in brew's documented format
/// because the Mac they came from had nothing outdated, no running service, nothing to autoremove, no tap and no
/// unlinked keg. `info-cask-not-installed.json` is a real cask's entry with its names replaced.
enum HomebrewFixtures {
    static func data(_ name: String) -> Data {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/Homebrew/" + name)
        return (try? Data(contentsOf: url)) ?? Data()
    }

    static func text(_ name: String) -> String { String(decoding: data(name), as: UTF8.self) }

    static let sudoFailure = """
    ==> Upgrading 1 outdated package:
    example-driver 2.0 -> 2.1
    ==> Running installer for example-driver with `sudo` (which may request your password)...
    sudo: a terminal is required to read the password; either use the -S option to read from standard input or configure an askpass helper
    sudo: a password is required
    Error: Failure while executing; `/usr/bin/sudo -u root -E -- /usr/sbin/installer -pkg /tmp/x.pkg -target /` exited with 1.
    """

    static let shellLock = """
    Error: Another `brew update` process is already running.
    Please wait for it to finish or terminate it to continue.
    """

    static let kegLock = """
    Error: A `brew install node` process has already locked /opt/homebrew/Cellar/node.
    Please wait for it to finish or terminate it to continue.
    """
}

/// Answers brew from fixtures and records what would have run; nothing runs brew on this Mac.
final class FakeBrew: HomebrewRunning, @unchecked Sendable {
    struct Reply: Sendable {
        var status: Int32 = 0
        var output = ""
        var errorOutput = ""
    }

    // Guarded by `lock`.
    private let lock = NSLock()
    private var recordedReads: [[String]] = []
    private var recordedChanges: [[String]] = []
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var holdChanges = false
    var reads: [String: Reply] = [:]
    var changeReply = Reply()
    var changeError: HomebrewCommandError?

    var readCalls: [[String]] { lock.withLock { recordedReads } }
    var changeCalls: [[String]] { lock.withLock { recordedChanges } }

    /// Changes wait until `release()`; used to hold the gate while a second change is tried.
    func hold() { lock.withLock { holdChanges = true } }

    func release() {
        let continuations = lock.withLock {
            holdChanges = false
            defer { waiting = [] }
            return waiting
        }
        continuations.forEach { $0.resume() }
    }

    var heldCount: Int { lock.withLock { waiting.count } }

    func read(_ arguments: [String], timeout: TimeInterval) async throws(HomebrewCommandError) -> BoundedProcess.Result {
        let reply = lock.withLock {
            recordedReads.append(arguments)
            return reads[arguments.joined(separator: " ")] ?? Reply(status: 1, output: "", errorOutput: "Error: unexpected \(arguments)")
        }
        return .init(status: reply.status, output: reply.output, errorOutput: reply.errorOutput)
    }

    func change(_ arguments: [String], timeout: TimeInterval, environment: [String: String],
                onOutput: @escaping @Sendable (String) -> Void) async throws(HomebrewCommandError) -> BoundedProcess.Result {
        lock.withLock { recordedChanges.append(arguments) }
        if lock.withLock({ holdChanges }) {
            await withCheckedContinuation { continuation in
                let resumeNow = lock.withLock {
                    guard holdChanges else { return true }
                    waiting.append(continuation)
                    return false
                }
                if resumeNow { continuation.resume() }
            }
        }
        if let changeError { throw changeError }
        onOutput(changeReply.output)
        return .init(status: changeReply.status, output: changeReply.output, errorOutput: "")
    }
}

/// Collects streamed text from any thread.
final class OutputLog: @unchecked Sendable {
    // Guarded by `lock`.
    private let lock = NSLock()
    private var parts: [String] = []
    func append(_ text: String) { lock.withLock { parts.append(text) } }
    var text: String { lock.withLock { parts.joined() } }
}

@Suite struct HomebrewParsingTests {
    @Test func readsInstalledFormulaeAndCasks() throws {
        let packages = try HomebrewParsers.installed(HomebrewFixtures.data("info-installed.json"))
        #expect(packages.count { $0.kind == .formula } == 6)
        #expect(packages.count { $0.kind == .cask } == 2)
        let node = try #require(packages.first { $0.name == "node" })
        #expect(node.installedOnRequest)
        #expect(node.installedVersion == "26.15.0")
        #expect(node.summary == "Open-source, cross-platform JavaScript runtime environment")
        #expect(node.homepage?.host() == "nodejs.org")
        #expect(node.dependencies.contains("abseil"))
        let abseil = try #require(packages.first { $0.name == "abseil" })
        #expect(abseil.isDependency)
        #expect(packages.first { $0.name == "gh" }?.pinned == true)
        #expect(packages.first { $0.name == "icu4c@78" }?.deprecated == true)
        #expect(packages.first { $0.name == "postgresql@18" }?.hasService == true)
        let editor = try #require(packages.first { $0.name == "example-editor" })
        #expect(editor.title == "Example Editor")
        #expect(editor.autoUpdates)
        #expect(editor.installedOnRequest)
    }

    @Test func aKegOnlyFormulaUsesItsInstalledVersion() throws {
        let packages = try HomebrewParsers.installed(HomebrewFixtures.data("info-installed.json"))
        // icu4c@78 has no linked keg.
        #expect(packages.first { $0.name == "icu4c@78" }?.installedVersion == "78.3_1")
    }

    /// brew counts a formula rebuilt without a new version as `<version>_<revision>`; the latest version says the same.
    @Test func theLatestVersionCarriesTheFormulaRevision() throws {
        let packages = try HomebrewParsers.installed(HomebrewFixtures.data("info-installed.json"))
        let icu = try #require(packages.first { $0.name == "icu4c@78" })
        #expect(icu.latestVersion == "78.3_1")
        #expect(icu.latestVersion == icu.installedVersion)
        #expect(packages.first { $0.name == "node" }.map { !$0.latestVersion.contains("_") } == true, "revision 0 adds nothing")
    }

    @Test func dependentsComeFromTheRuntimeDependenciesAlreadyRead() throws {
        let inventory = HomebrewInventory(packages: try HomebrewParsers.installed(HomebrewFixtures.data("info-installed.json")),
                                          outdated: [], services: [])
        #expect(inventory.dependents(of: "abseil") == ["node"])
        #expect(inventory.dependents(of: "node").isEmpty)
        #expect(!inventory.leaves.contains { $0.name == "abseil" }, "node needs it")
        #expect(inventory.leaves.contains { $0.name == "node" })
        #expect(inventory.leaves.allSatisfy { $0.kind == .formula })
    }

    @Test func readsOutdatedWithPins() throws {
        let outdated = try HomebrewParsers.outdated(HomebrewFixtures.data("outdated.json"))
        #expect(outdated.map(\.name) == ["example-editor", "gh", "node"])
        #expect(outdated.first { $0.name == "gh" }?.pinned == true)
        #expect(outdated.first { $0.name == "node" }?.installedVersions == ["26.15.0"])
        #expect(outdated.first { $0.name == "node" }?.latestVersion == "26.16.0")
        let inventory = HomebrewInventory(packages: [], outdated: outdated, services: [])
        #expect(inventory.upgradable.map(\.name) == ["example-editor", "node"])
    }

    /// `brew outdated` names a cask by its token, `brew info` by its full token (`owner/tap/token` for a tap's cask).
    @Test func aTapCaskStillShowsItsUpdate() throws {
        let installed = try HomebrewParsers.installed(Data(#"{"formulae":[],"casks":[{"token":"example-tool","full_token":"owner/tap/example-tool","installed":"1.0","version":"1.1"}]}"#.utf8))
        let outdated = try HomebrewParsers.outdated(Data(#"{"formulae":[],"casks":[{"name":"example-tool","installed_versions":["1.0"],"current_version":"1.1"}]}"#.utf8))
        let inventory = HomebrewInventory(packages: installed, outdated: outdated, services: [])
        let package = try #require(installed.first)
        #expect(package.name == "owner/tap/example-tool")
        #expect(inventory.outdatedItem(for: package)?.latestVersion == "1.1")
    }

    @Test func aCaskWithoutVersionsIsNeverOutdated() throws {
        let outdated = try HomebrewParsers.outdated(Data(#"{"formulae":[],"casks":[{"name":"nightly-browser","installed_versions":["latest"],"current_version":"latest"},{"name":"example-editor","installed_versions":["3.2.1"],"current_version":"3.3.0"}]}"#.utf8))
        #expect(outdated.map(\.name) == ["example-editor"])
        let installed = try HomebrewParsers.installed(Data(#"{"formulae":[],"casks":[{"token":"nightly-browser","installed":"latest","version":"latest"}]}"#.utf8))
        #expect(HomebrewInventory(packages: installed, outdated: outdated, services: []).unversionedCasks.map(\.name) == ["nightly-browser"])
    }

    @Test func readsServicesLeniently() throws {
        let real = try HomebrewParsers.services(HomebrewFixtures.data("services-list.json"))
        #expect(real.map(\.name) == ["postgresql@18"])
        #expect(real.first?.status == HomebrewService.Status.none)
        let states = try HomebrewParsers.services(HomebrewFixtures.data("services-states.json"))
        #expect(states.first { $0.name == "postgresql@18" }?.isRunning == true)
        #expect(states.first { $0.name == "redis" }?.status == .error)
        #expect(states.first { $0.name == "redis" }?.exitCode == 78)
        #expect(states.first { $0.name == "dnsmasq" }?.runsAsRoot == true)
        #expect(states.first { $0.name == "postgresql@18" }?.runsAsRoot == false)
        #expect(states.first { $0.name == "unbound" }?.status == .other("scheduled-later"))
        #expect(try HomebrewParsers.services(Data()).isEmpty)
        #expect(throws: HomebrewParsers.ParseError.malformed) { try HomebrewParsers.services(Data("Error: nope".utf8)) }
    }

    @Test func splitsDoctorIntoWarnings() {
        let report = HomebrewParsers.doctor(HomebrewFixtures.text("doctor-warnings.txt"))
        #expect(report.warnings.count == 2)
        #expect(report.warnings[0].title == "Some installed formulae are deprecated or disabled.")
        #expect(report.warnings[0].detail.contains("icu4c@78"))
        #expect(report.warnings[1].title == "/usr/bin occurs before /opt/homebrew/bin in your PATH.")
        #expect(!report.warnings[0].detail.contains("Please note"))
        #expect(HomebrewParsers.doctor("Your system is ready to brew.\n").isHealthy)
    }

    @Test func readsTheCleanupDryRun() {
        let preview = HomebrewParsers.cleanup(HomebrewFixtures.text("cleanup-dry-run.txt"))
        #expect(preview.items.count == 4)
        #expect(preview.items[0].path == "/Users/me/Library/Logs/Homebrew/python@3.15")
        #expect(preview.items[0].bytes == 64)
        #expect(preview.items[1].sizeText == "1,707 files, 34.6MB")
        #expect(preview.items[1].bytes == 34_600_000)
        #expect(preview.totalBytes == 103_900_000)
        #expect(HomebrewParsers.cleanup("").isEmpty)
    }

    @Test func readsTheAutoremoveDryRun() {
        #expect(HomebrewParsers.autoremove(HomebrewFixtures.text("autoremove-dry-run.txt")) == ["icu4c@78", "libunistring"])
        #expect(HomebrewParsers.autoremove("").isEmpty)
    }

    @Test func readsVersionAndSizes() {
        #expect(HomebrewParsers.version("Homebrew 7.0.21\n") == "7.0.21")
        #expect(HomebrewParsers.version("bash: brew: not found") == nil)
        #expect(HomebrewParsers.bytes("1.2GB") == 1_200_000_000)
        #expect(HomebrewParsers.bytes("12KB") == 12_000)
        #expect(HomebrewParsers.bytes("abc") == nil)
    }

    @Test func checksNames() {
        for name in ["node", "postgresql@18", "owner/tap/tool", "c++utilities", "font-sf-mono", "python@3.15"] {
            #expect(HomebrewNames.isValid(name), "\(name)")
        }
        for name in ["", "-force", "--ignore-dependencies", "a b", "../x", "a;rm", "a/b/c/d", "x'y", "a\nb"] {
            #expect(!HomebrewNames.isValid(name), "\(name)")
        }
    }

    @Test func locatesBrewInTheStandardPlacesThenThePath() {
        #expect(HomebrewLocator.locate(path: "/usr/bin", isExecutable: { $0 == "/usr/local/bin/brew" }) == "/usr/local/bin/brew")
        #expect(HomebrewLocator.locate(path: "/usr/bin:/custom/bin", isExecutable: { $0 == "/custom/bin/brew" }) == "/custom/bin/brew")
        #expect(HomebrewLocator.locate(path: "relative:/usr/bin", isExecutable: { _ in false }) == nil)
    }
}

@Suite struct HomebrewOutputTests {
    @Test func detectsAPasswordPrompt() {
        let error = HomebrewOutputClassifier.error(status: 1, output: HomebrewFixtures.sudoFailure, command: "brew upgrade --cask example-driver")
        #expect(error == .needsPassword(command: "brew upgrade --cask example-driver"))
    }

    @Test func detectsBothLocks() {
        #expect(HomebrewOutputClassifier.error(status: 1, output: HomebrewFixtures.shellLock, command: "brew update") == .locked)
        #expect(HomebrewOutputClassifier.error(status: 1, output: HomebrewFixtures.kegLock, command: "brew upgrade") == .locked)
    }

    @Test func aFailureKeepsBrewsErrorLines() {
        let error = HomebrewOutputClassifier.error(status: 1, output: "==> Fetching\nError: No such keg: /opt/homebrew/Cellar/x\n", command: "brew")
        #expect(error == .failed("Error: No such keg: /opt/homebrew/Cellar/x"))
        #expect(HomebrewOutputClassifier.error(status: 0, output: HomebrewFixtures.sudoFailure, command: "brew") == nil)
    }

    @Test func theEnvironmentIsBrewsOwn() {
        let read = BrewProcessRunner.environment(executable: "/opt/homebrew/bin/brew", read: true, home: "/Users/me", temporaryDirectory: "/tmp/",
                                                 user: "me", cache: "/Volumes/Dev/Homebrew")
        #expect(read["HOMEBREW_NO_AUTO_UPDATE"] == "1")
        #expect(read["HOMEBREW_NO_ENV_HINTS"] == "1")
        #expect(read["NONINTERACTIVE"] == "1")
        #expect(read["HOMEBREW_CACHE"] == "/Volumes/Dev/Homebrew")
        #expect(read["PATH"]?.hasPrefix("/opt/homebrew/bin:") == true)
        #expect(read["SUDO_ASKPASS"] == nil)
        #expect(read["HOMEBREW_NO_AUTOREMOVE"] == "1", "uninstall and cleanup never remove unlisted dependencies")
        #expect(read.keys.allSatisfy { !$0.contains("ANALYTICS") }, "the person's analytics setting is left alone")
        let change = BrewProcessRunner.environment(executable: "/opt/homebrew/bin/brew", read: false)
        #expect(change["HOMEBREW_NO_AUTO_UPDATE"] == nil)
    }

    @Test func operationArgumentsNeverForce() {
        let node = HomebrewPackageID(kind: .formula, name: "node")
        let editor = HomebrewPackageID(kind: .cask, name: "example-editor")
        #expect(HomebrewOperation.uninstall(node).steps == [["uninstall", "--formula", "node"]])
        #expect(HomebrewOperation.upgrade(editor).steps == [["upgrade", "--cask", "example-editor"]])
        #expect(HomebrewOperation.pin(editor).steps == [["pin", "--cask", "example-editor"]])
        #expect(HomebrewOperation.upgrade(node).timeout == 30 * 60)
        let root = HomebrewService(name: "dnsmasq", status: .started, user: "root", file: nil, exitCode: 0)
        #expect(HomebrewOperation.service(.stop, root).commandLine(brew: "/opt/homebrew/bin/brew") == "sudo /opt/homebrew/bin/brew services stop dnsmasq")
        #expect(HomebrewOperation.reinstall(node).steps == [["reinstall", "--formula", "node"]])
        #expect(HomebrewOperation.update.commandLine(brew: "/Users/me/my tools/brew") == "'/Users/me/my tools/brew' update")
    }
}

@Suite struct HomebrewClientTests {
    private func client(_ fake: FakeBrew, gate: HomebrewOperationGate = HomebrewOperationGate()) -> HomebrewClient {
        HomebrewClient(executable: "/opt/homebrew/bin/brew", runner: fake, gate: gate, modificationDate: { path in
            path.hasSuffix("FETCH_HEAD") ? Date(timeIntervalSince1970: 1_797_000_000) : nil
        })
    }

    @Test func readsTheInventory() async throws {
        let fake = FakeBrew()
        fake.reads = ["info --json=v2 --installed": .init(output: HomebrewFixtures.text("info-installed.json")),
                      "outdated --json=v2 --greedy-auto-updates": .init(output: HomebrewFixtures.text("outdated.json")),
                      "services list --json": .init(output: HomebrewFixtures.text("services-states.json"))]
        let inventory = try await client(fake).inventory()
        #expect(inventory.formulaCount == 6)
        #expect(inventory.caskCount == 2)
        #expect(inventory.outdated.count == 3)
        #expect(inventory.runningServiceCount == 2)
    }

    @Test func aBrokenListIsMalformedNotEmpty() async {
        let fake = FakeBrew()
        fake.reads = ["info --json=v2 --installed": .init(output: "not json"), "outdated --json=v2 --greedy-auto-updates": .init(output: "{}"),
                      "services list --json": .init(output: "[]")]
        await #expect(throws: HomebrewCommandError.malformed) { try await client(fake).inventory() }
    }

    @Test func readsTheSummary() async {
        let fake = FakeBrew()
        fake.reads = ["--version": .init(output: "Homebrew 7.0.21\n"), "--prefix": .init(output: "/opt/homebrew\n"),
                      "--cache": .init(output: "/Users/me/Library/Caches/Homebrew\n"), "--repository": .init(output: "/opt/homebrew\n")]
        let summary = await client(fake).summary()
        #expect(summary.version == "7.0.21")
        #expect(summary.prefix == "/opt/homebrew")
        #expect(summary.cachePath == "/Users/me/Library/Caches/Homebrew")
        #expect(summary.lastUpdate == Date(timeIntervalSince1970: 1_797_000_000))
    }

    /// Homebrew 7 keeps the package lists as `api/formula_names.txt` and `api/internal/…`; `formula.jws.json` is gone.
    @Test func theLastUpdateComesFromTheCurrentPackageLists() {
        let brew = HomebrewClient(executable: "/opt/homebrew/bin/brew", runner: FakeBrew(), gate: HomebrewOperationGate(), modificationDate: { path in
            path == "/cache/api/formula_names.txt" ? Date(timeIntervalSince1970: 1_797_100_000) : nil
        })
        #expect(brew.lastUpdate(repository: "/opt/homebrew", cache: "/cache") == Date(timeIntervalSince1970: 1_797_100_000))
    }

    @Test func doctorWarningsAreAReportEvenThoughBrewExitsWithOne() async throws {
        let fake = FakeBrew()
        fake.reads = ["doctor": .init(status: 1, output: "\n", errorOutput: HomebrewFixtures.text("doctor-warnings.txt"))]
        let report = try await client(fake).doctor()
        #expect(report.warnings.count == 2)
    }

    @Test func dryRunsReadOnly() async throws {
        let fake = FakeBrew()
        fake.reads = ["cleanup -n": .init(output: HomebrewFixtures.text("cleanup-dry-run.txt")),
                      "autoremove -n": .init(output: HomebrewFixtures.text("autoremove-dry-run.txt"))]
        let brew = client(fake)
        #expect(try await brew.cleanupPreview().items.count == 4)
        #expect(try await brew.autoremovePreview() == ["icu4c@78", "libunistring"])
        #expect(fake.changeCalls.isEmpty)
    }

    @Test func uninstallRefusesWhenInstalledPackagesNeedIt() async {
        let fake = FakeBrew()
        fake.reads = ["uses --installed --recursive abseil": .init(output: "node\n")]
        await #expect(throws: HomebrewCommandError.hasDependents(["node"])) {
            try await client(fake).perform(.uninstall(.init(kind: .formula, name: "abseil")), label: "x", onOutput: { _ in })
        }
        #expect(fake.changeCalls.isEmpty, "nothing was removed")
    }

    @Test func uninstallRunsWhenNothingNeedsIt() async throws {
        let fake = FakeBrew()
        fake.reads = ["uses --installed --recursive actionlint": .init(output: "")]
        let log = OutputLog()
        try await client(fake).perform(.uninstall(.init(kind: .formula, name: "actionlint")), label: "x", onOutput: log.append)
        #expect(fake.changeCalls == [["uninstall", "--formula", "actionlint"]])
        #expect(log.text.hasPrefix("$ /opt/homebrew/bin/brew uninstall --formula actionlint\n"))
    }

    /// A bare `brew upgrade` decides for itself (self-updating casks, `HOMEBREW_UPGRADE_GREEDY`); Upgrade All names
    /// exactly what the list showed, formulae and casks in one run each.
    @Test func upgradeAllNamesExactlyTheListedPackages() async throws {
        let fake = FakeBrew()
        let log = OutputLog()
        let ids = [HomebrewPackageID(kind: .formula, name: "node"), .init(kind: .cask, name: "example-editor"), .init(kind: .formula, name: "owner/tap/tool")]
        try await client(fake).perform(.upgradeAll(ids), label: "x", onOutput: log.append)
        #expect(fake.changeCalls == [["upgrade", "--formula", "node", "owner/tap/tool"], ["upgrade", "--cask", "example-editor"]])
        #expect(log.text.contains("$ /opt/homebrew/bin/brew upgrade --cask example-editor\n"))
        #expect(HomebrewOperation.upgradeAll(ids).commandLine(brew: "/opt/homebrew/bin/brew")
            == "/opt/homebrew/bin/brew upgrade --formula node owner/tap/tool && /opt/homebrew/bin/brew upgrade --cask example-editor")
    }

    @Test func aPasswordInTheCaskStepHandsOverThatStep() async {
        let fake = FakeBrew()
        fake.changeReply = .init(status: 1, output: HomebrewFixtures.sudoFailure)
        let ids = [HomebrewPackageID(kind: .formula, name: "node"), .init(kind: .cask, name: "example-driver")]
        await #expect(throws: HomebrewCommandError.needsPassword(command: "/opt/homebrew/bin/brew upgrade --formula node")) {
            try await client(fake).perform(.upgradeAll(ids), label: "x", onOutput: { _ in })
        }
    }

    @Test func aPasswordPromptBecomesAHandOff() async {
        let fake = FakeBrew()
        fake.changeReply = .init(status: 1, output: HomebrewFixtures.sudoFailure)
        let id = HomebrewPackageID(kind: .cask, name: "example-driver")
        await #expect(throws: HomebrewCommandError.needsPassword(command: "/opt/homebrew/bin/brew upgrade --cask example-driver")) {
            try await client(fake).perform(.upgrade(id), label: "x", onOutput: { _ in })
        }
    }

    @Test func aRootServiceIsHandedOffWithoutRunning() async {
        let fake = FakeBrew()
        let service = HomebrewService(name: "dnsmasq", status: .started, user: "root", file: nil, exitCode: 0)
        await #expect(throws: HomebrewCommandError.needsPassword(command: "sudo /opt/homebrew/bin/brew services stop dnsmasq")) {
            try await client(fake).perform(.service(.stop, service), label: "x", onOutput: { _ in })
        }
        #expect(fake.changeCalls.isEmpty)
    }

    @Test func anotherBrewsLockIsReported() async {
        let fake = FakeBrew()
        fake.changeReply = .init(status: 1, output: HomebrewFixtures.shellLock)
        await #expect(throws: HomebrewCommandError.locked) { try await client(fake).perform(.update, label: "x", onOutput: { _ in }) }
    }

    @Test func invalidNamesNeverReachBrew() async {
        let fake = FakeBrew()
        await #expect(throws: HomebrewCommandError.invalidName) {
            try await client(fake).perform(.pin(.init(kind: .formula, name: "--force")), label: "x", onOutput: { _ in })
        }
        #expect(fake.changeCalls.isEmpty)
        #expect(fake.readCalls.isEmpty)
    }

    @Test func onlyOneChangeRunsAtATime() async throws {
        let fake = FakeBrew()
        fake.hold()
        let gate = HomebrewOperationGate()
        let brew = client(fake, gate: gate)
        let first = Task { try await brew.perform(.update, label: "brew update", onOutput: { _ in }) }
        while fake.heldCount == 0 { try await Task.sleep(for: .milliseconds(10)) }
        await #expect(throws: HomebrewCommandError.busy(running: "brew update")) {
            try await brew.perform(.cleanup, label: "brew cleanup", onOutput: { _ in })
        }
        fake.release()
        try await first.value
        try await brew.perform(.cleanup, label: "brew cleanup", onOutput: { _ in })
        #expect(fake.changeCalls == [["update"], ["cleanup"]])
        #expect(await gate.running == nil)
    }

    @Test func aFailedChangeFreesTheGate() async throws {
        let fake = FakeBrew()
        fake.changeError = .cancelled
        let gate = HomebrewOperationGate()
        await #expect(throws: HomebrewCommandError.cancelled) { try await client(fake, gate: gate).perform(.update, label: "x", onOutput: { _ in }) }
        #expect(await gate.running == nil)
    }
}

/// `BrewProcessRunner` against a stand-in script, so stopping and the time limit are real processes, not brew.
@Suite struct BrewProcessRunnerTests {
    private func script(_ body: String) throws -> String {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("brew-runner-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("brew")
        try ("#!/bin/sh\n" + body + "\n").write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        return file.path
    }

    @Test func streamsAChangeAndPassesTheEnvironment() async throws {
        let path = try script(#"echo "update=$HOMEBREW_NO_AUTO_UPDATE hints=$HOMEBREW_NO_ENV_HINTS args=$*""#)
        let runner = BrewProcessRunner(executable: path, environment: BrewProcessRunner.environment(executable: path, read: true))
        let log = OutputLog()
        let result = try await runner.change(["upgrade", "--formula", "node"], timeout: 10, environment: [:], onOutput: log.append)
        #expect(result.status == 0)
        #expect(log.text == "update= hints=1 args=upgrade --formula node\n", "a change may auto-update")
        let read = try await runner.read(["info"], timeout: 10)
        #expect(read.output == "update=1 hints=1 args=info\n")
    }

    /// As sudo does with `-A`: brew's environment names the helper, which is run with the prompt and prints the password.
    @Test func aChangeCarriesThePasswordHelperToSudo() async throws {
        let helper = try script(#"echo "answer for $HOMEBREW_MACPOCKET_PROMPT_RUN to $1""#)
        let path = try script(#"echo "got: $("$SUDO_ASKPASS" "Password:")""#)
        let runner = BrewProcessRunner(executable: path, environment: BrewProcessRunner.environment(executable: path, read: true))
        let log = OutputLog()
        let run = HomebrewAskpass.newRun()
        _ = try await runner.change(["install", "--cask", "x"], timeout: 10,
                                    environment: HomebrewAskpass.environment(helper: helper, run: run), onOutput: log.append)
        #expect(log.text == "got: answer for \(run) to Password:\n")
        let read = try await runner.read(["info"], timeout: 10)
        #expect(read.status == 0)
        let plain = try await runner.change(["upgrade"], timeout: 10, environment: [:], onOutput: { _ in })
        #expect(!plain.output.contains("answer"), "no helper unless it is added")
    }

    @Test func aChangePastItsLimitIsATimeout() async throws {
        let path = try script("trap 'exit 130' INT; while true; do sleep 0.05; done")
        let runner = BrewProcessRunner(executable: path, environment: [:])
        await #expect(throws: HomebrewCommandError.timedOut) { try await runner.change(["upgrade"], timeout: 0.5, environment: [:], onOutput: { _ in }) }
    }

    @Test func cancellingAChangeStopsBrew() async throws {
        let path = try script("echo started; trap 'echo interrupted; exit 130' INT; while true; do sleep 0.05; done")
        let runner = BrewProcessRunner(executable: path, environment: [:])
        let log = OutputLog()
        let task = Task { try await runner.change(["upgrade"], timeout: 30, environment: [:], onOutput: log.append) }
        while !log.text.contains("started") { try await Task.sleep(for: .milliseconds(20)) }
        task.cancel()
        await #expect(throws: HomebrewCommandError.cancelled) { try await task.value }
        #expect(log.text.contains("interrupted"), "brew got SIGINT first")
    }
}

/// The real brew on this Mac, read-only: no change is ever performed. Opt-in (`MACPOCKET_LIVE_HOMEBREW=1`).
@Suite(.enabled(if: ProcessInfo.processInfo.environment["MACPOCKET_LIVE_HOMEBREW"] == "1", "Set MACPOCKET_LIVE_HOMEBREW=1 to read this Mac's Homebrew"))
struct HomebrewLiveTests {
    @Test func readsThisMacsHomebrew() async throws {
        let executable = try #require(HomebrewLocator.locate(), "Homebrew is not installed")
        let runner = BrewProcessRunner(executable: executable, environment: BrewProcessRunner.environment(executable: executable, read: true))
        let client = HomebrewClient(executable: executable, runner: runner, gate: HomebrewOperationGate())
        let summary = await client.summary()
        #expect(summary.version != nil)
        #expect(summary.prefix != nil)
        let inventory = try await client.inventory()
        // An independent count of the same installation: the Cellar and Caskroom folders.
        let prefix = try #require(summary.prefix)
        let cellar = (try? FileManager.default.contentsOfDirectory(atPath: prefix + "/Cellar").filter { !$0.hasPrefix(".") }) ?? []
        let caskroom = (try? FileManager.default.contentsOfDirectory(atPath: prefix + "/Caskroom").filter { !$0.hasPrefix(".") }) ?? []
        #expect(inventory.formulaCount == cellar.count)
        #expect(inventory.caskCount == caskroom.count)
        _ = try await client.doctor()
        _ = try await client.cleanupPreview()
        _ = try await client.autoremovePreview()
        if let formula = inventory.packages.first(where: { $0.kind == .formula && $0.isDependency }) {
            // brew's answer and the one worked out from the runtime dependencies already read agree.
            let dependents = try await client.dependents(of: formula.id)
            #expect(Set(dependents).isSuperset(of: inventory.dependents(of: formula.name)))
        }
    }
}
