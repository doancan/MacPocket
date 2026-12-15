import Foundation
import Testing
@testable import MacPocketCore

/// Start-up files and folders in memory; nothing on this Mac is read or run.
private func files(_ contents: [String: String], folders: Set<String> = [], unreadable: Set<String> = []) -> ShellPath.Files {
    ShellPath.Files(
        read: { path in
            if unreadable.contains(path) { throw CocoaError(.fileReadNoPermission) }
            return contents[path]
        },
        directoryContents: { path in
            contents.keys.filter { ($0 as NSString).deletingLastPathComponent == path }.map { ($0 as NSString).lastPathComponent }
        },
        isDirectory: { folders.contains($0) })
}

struct ShellPathTests {
    private let home = "/Users/me"
    private let system = ["/etc/paths": "/usr/local/bin\n/usr/bin\n/bin\n/usr/sbin\n/sbin\n", "/etc/paths.d/10-cryptex": "/System/Cryptexes/App/usr/bin\n"]

    @Test func startUpFilesAreAppliedInOrderAroundPathHelper() {
        var contents = system
        contents["/Users/me/.zshenv"] = "export PATH=\"$HOME/.cargo/bin:$PATH\"\n"
        contents["/Users/me/.zprofile"] = "eval \"$(/opt/homebrew/bin/brew shellenv)\"\n"
        contents["/Users/me/.zshrc"] = "# tools\nexport PATH=$PATH:~/bin\npath=(/opt/tools $path)\n"
        let analysis = ShellPath.analyze(home: home, shell: .zsh, files: files(contents))
        #expect(analysis.entries.map(\.path) == ["/opt/tools", "/opt/homebrew/bin", "/opt/homebrew/sbin", "/usr/local/bin", "/usr/bin", "/bin",
                                                 "/usr/sbin", "/sbin", "/System/Cryptexes/App/usr/bin", "/Users/me/.cargo/bin", "/Users/me/bin"])
        // path_helper moves what ~/.zshenv added behind the system folders.
        #expect(analysis.entries[9].source == .shellFile(file: "~/.zshenv", line: 1))
        #expect(analysis.entries[3].source == .system(file: "/etc/paths"))
        #expect(analysis.unread.isEmpty)
    }

    @Test func repeatsAndMissingFoldersAreFlagged() {
        var contents = system
        contents["/Users/me/.zshrc"] = "export PATH=/usr/bin:/opt/gone:$PATH:/usr/bin/\n"
        let analysis = ShellPath.analyze(home: home, shell: .zsh, files: files(contents, folders: ["/usr/bin", "/bin"]))
        #expect(analysis.entries.first?.duplicateOf == nil)
        #expect(analysis.duplicates.map(\.path) == ["/usr/bin", "/usr/bin/"])
        #expect(analysis.duplicates.allSatisfy { $0.duplicateOf == 0 })
        #expect(analysis.missing.map(\.path).contains("/opt/gone"))
        #expect(!analysis.missing.map(\.path).contains("/bin"))
    }

    @Test func linesOnlyRunningCouldExplainAreListedNotGuessed() {
        var contents = system
        contents["/Users/me/.zshrc"] = """
        export PATH="$(go env GOPATH)/bin:$PATH"
        eval "$(mise activate zsh)"
        source "$NVM_DIR/nvm.sh"
        alias ll='ls -l'
        export EDITOR=vim
        """
        let analysis = ShellPath.analyze(home: home, shell: .zsh, files: files(contents))
        #expect(analysis.unread.map(\.line) == [1, 2, 3])
        #expect(analysis.entries.count == 6, "nothing was guessed")
    }

    @Test func knownSetUpsPutTheirFoldersFirst() {
        var contents = system
        contents["/Users/me/.zshrc"] = "eval \"$(pyenv init -)\"\neval \"$(rbenv init - zsh)\"\n. \"$HOME/.asdf/asdf.sh\"\n"
        let paths = ShellPath.analyze(home: home, shell: .zsh, files: files(contents)).entries.map(\.path)
        #expect(Array(paths.prefix(3)) == ["/Users/me/.asdf/shims", "/Users/me/.rbenv/shims", "/Users/me/.pyenv/shims"])
    }

    @Test func fishAndBashAreReadFromTheirOwnFiles() {
        var contents = system
        contents["/Users/me/.config/fish/config.fish"] = "fish_add_path /opt/homebrew/bin\nset -gx PATH $PATH ~/go/bin\n"
        contents["/Users/me/.zshrc"] = "export PATH=/never:$PATH\n"
        let fish = ShellPath.analyze(home: home, shell: ShellPath.Shell(loginShell: "/opt/homebrew/bin/fish"), files: files(contents))
        #expect(fish.entries.first?.path == "/opt/homebrew/bin")
        #expect(fish.entries.last?.path == "/Users/me/go/bin")
        #expect(!fish.entries.map(\.path).contains("/never"))
        #expect(ShellPath.Shell(loginShell: "/bin/bash") == .bash)
        #expect(ShellPath.Shell(loginShell: nil) == .zsh)
        #expect(ShellPath.Shell(loginShell: "/usr/local/bin/nu") == .zsh)
    }

    @Test func bashReadsOnlyTheFirstLoginFileAndNotBashrc() {
        var contents = system
        contents["/Users/me/.bash_profile"] = "export PATH=/first:$PATH\nsource ~/.bashrc\n"
        contents["/Users/me/.bashrc"] = "export PATH=/rc:$PATH\n"
        contents["/Users/me/.profile"] = "export PATH=/profile:$PATH\n"
        let bash = ShellPath.analyze(home: home, shell: .bash, files: files(contents))
        #expect(bash.entries.first?.path == "/first")
        #expect(!bash.entries.map(\.path).contains("/rc"), "bashrc runs only when sourced, which is listed as unread")
        #expect(!bash.entries.map(\.path).contains("/profile"))
        contents["/Users/me/.bash_profile"] = nil
        let fallback = ShellPath.analyze(home: home, shell: .bash, files: files(contents))
        #expect(fallback.entries.first?.path == "/profile")
    }

    @Test func aStartUpFileThatCannotBeReadIsReported() {
        let analysis = ShellPath.analyze(home: home, shell: .zsh, files: files(system, unreadable: ["/Users/me/.zshrc"]))
        #expect(analysis.unreadableFiles == ["~/.zshrc"])
        let locked = ShellPath.analyze(home: home, shell: .zsh, files: files(system, unreadable: ["/etc/paths"]))
        #expect(locked.unreadableFiles == ["/etc/paths"])
    }
}

struct ToolchainParsingTests {
    @Test func xcodeIsReadFromItsPlistsAndOtherAppsAreNot() {
        let info: [String: Any] = ["CFBundleIdentifier": "com.apple.dt.Xcode", "CFBundleShortVersionString": "26.2"]
        let xcode = XcodeInstallation.parse(path: "/Applications/Xcode-beta.app", info: info, versionInfo: ["ProductBuildVersion": "17C5038g"])
        #expect(xcode == XcodeInstallation(path: "/Applications/Xcode-beta.app", version: "26.2", build: "17C5038g"))
        #expect(xcode?.name == "Xcode-beta")
        #expect(xcode?.developerDirectory == "/Applications/Xcode-beta.app/Contents/Developer")
        #expect(XcodeInstallation.parse(path: "/Applications/Other.app", info: ["CFBundleIdentifier": "com.example"], versionInfo: nil) == nil)
        #expect(XcodeInstallation.parse(path: "/Applications/Xcode.app", info: info, versionInfo: nil)?.build == nil)
    }

    @Test func theSelectCommandQuotesThePath() {
        let xcode = XcodeInstallation(path: "/Applications/Bob's Xcode.app", version: "26.0", build: nil)
        #expect(xcode.selectCommand == #"sudo xcode-select -s '/Applications/Bob'\''s Xcode.app/Contents/Developer'"#)
    }

    @Test func xcodesAreOrderedNewestFirstByNumber() {
        let versions = XcodeInstallation.ordered(["16.4", "26.2", "26.10", "9.3"].map { XcodeInstallation(path: "/A/Xcode-\($0).app", version: $0, build: nil) })
        #expect(versions.map(\.version) == ["26.10", "26.2", "16.4", "9.3"])
    }

    @Test func swiftVersionOutputIsRead() throws {
        let output = """
        swift-driver version: 1.127.14.1 Apple Swift version 6.2.3 (swiftlang-6.2.3.3.21 clang-1700.6.3.2)
        Target: arm64-apple-macosx26.0
        """
        let version = try #require(SwiftCompilerVersion.parse(output))
        #expect(version.version == "6.2.3")
        #expect(version.build == "swiftlang-6.2.3.3.21")
        #expect(version.target == "arm64-apple-macosx26.0")
        #expect(SwiftCompilerVersion.parse("xcrun: error: unable to find utility") == nil)
    }

    @Test func theCommandLineToolsVersionIsReadFromPkgutil() {
        let output = "package-id: com.apple.pkg.CLTools_Executables\nversion: 26.2.0.0.1.1764812424\nvolume: /\n"
        #expect(CommandLineTools.version(fromPackageInfo: output) == "26.2.0.0.1.1764812424")
        #expect(CommandLineTools.version(fromPackageInfo: "No receipt for 'x' found at '/'.") == nil)
    }

    @Test func aCommandResolvesToTheFirstExecutableInPathOrder() {
        let executables: Set<String> = ["/opt/homebrew/bin/git", "/usr/bin/git", "/usr/bin/python3"]
        let path = ["/Users/me/.nvm/versions/node/v22/bin/", "/opt/homebrew/bin", "/usr/bin"]
        let git = CommandResolution.resolve("git", in: path, isExecutable: executables.contains,
                                            resolveLink: { $0 == "/opt/homebrew/bin/git" ? "/opt/homebrew/Cellar/git/2.52.0/bin/git" : $0 })
        #expect(git.path == "/opt/homebrew/bin/git")
        #expect(git.target == "/opt/homebrew/Cellar/git/2.52.0/bin/git")
        #expect(!git.isSystemStub)
        let python = CommandResolution.resolve("python3", in: path, isExecutable: executables.contains, resolveLink: { $0 })
        #expect(python.path == "/usr/bin/python3")
        #expect(python.target == nil)
        #expect(python.isSystemStub)
        #expect(CommandResolution.resolve("node", in: path, isExecutable: executables.contains, resolveLink: { $0 }).path == nil)
    }

    @Test func versionManagersAreFoundByTheirFilesAndTheirShimsInPath() {
        let home = "/Users/me"
        let present: Set<String> = ["/opt/homebrew/bin/brew", "/Users/me/.pyenv/bin/pyenv", "/Users/me/.nvm/nvm.sh"]
        let managers = VersionManager.detect(home: home, path: ["/opt/homebrew/bin", "/usr/bin"], exists: present.contains)
        #expect(managers.map(\.kind) == [.homebrew, .nvm, .pyenv])
        #expect(managers.first { $0.kind == .homebrew }?.isInPath == true)
        #expect(managers.first { $0.kind == .pyenv }?.isInPath == false, "pyenv init is not in the start-up files")
    }

    @Test func theSwiftCompilerIsTakenFromTheSelectedToolchainNeverUsrBin() {
        let candidates = ToolchainInspector.swiftCandidates(developerDirectory: "/Applications/Xcode.app/Contents/Developer/",
                                                            commandLineToolsInstalled: true)
        #expect(candidates.first == "/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swift")
        #expect(candidates.contains("/Library/Developer/CommandLineTools/usr/bin/swift"))
        #expect(!candidates.contains("/usr/bin/swift"))
        #expect(ToolchainInspector.swiftCandidates(developerDirectory: nil, commandLineToolsInstalled: false).isEmpty)
    }
}

/// A machine in memory for the inspector.
private struct FakeToolchainSystem: ToolchainSystem {
    var home = "/Users/me"
    var loginShell: String? = "/bin/zsh"
    var selectedDeveloperDirectory: String? = "/Applications/Xcode.app/Contents/Developer"
    var shellFiles = files(["/etc/paths": "/usr/bin\n/bin\n"])
    var executables: Set<String> = ["/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swift", "/usr/bin/git"]
    var swiftOutput = "Apple Swift version 6.2 (swiftlang-6.2.0.19.9 clang-1700.3.19.1)\nTarget: arm64-apple-macosx26.0\n"
    var ran = Ran()

    final class Ran: @unchecked Sendable {
        // Guarded by `lock`.
        private let lock = NSLock()
        private var names: [String] = []
        func add(_ name: String) { lock.withLock { names.append(name) } }
        var all: [String] { lock.withLock { names } }
    }

    func exists(_ path: String) -> Bool { executables.contains(path) }
    func isExecutable(_ path: String) -> Bool { executables.contains(path) }
    func contentsOfDirectory(_ path: String) -> [String] { path == "/Applications" ? ["Xcode.app", "Xcode-26.0.app", "Safari.app"] : [] }
    func propertyList(_ path: String) -> [String: Any]? {
        switch path {
        case "/Applications/Xcode.app/Contents/Info.plist": ["CFBundleIdentifier": "com.apple.dt.Xcode", "CFBundleShortVersionString": "26.2"]
        case "/Applications/Xcode-26.0.app/Contents/Info.plist": ["CFBundleIdentifier": "com.apple.dt.Xcode", "CFBundleShortVersionString": "26.0"]
        case "/Applications/Xcode.app/Contents/version.plist": ["ProductBuildVersion": "17C52"]
        default: nil
        }
    }
    func resolvedLink(_ path: String) -> String? { path }
    func run(_ executable: String, _ arguments: [String], timeout: TimeInterval) async throws -> BoundedProcess.Result {
        ran.add(executable)
        return BoundedProcess.Result(status: 0, output: swiftOutput, errorOutput: "")
    }
}

struct ToolchainInspectorTests {
    @Test func theReportNamesTheSelectedXcodeAndItsCompiler() async throws {
        let system = FakeToolchainSystem()
        let report = await ToolchainInspector(system: system).inspect()
        #expect(report.xcodes.map(\.version) == ["26.2", "26.0"])
        #expect(report.selectedXcode?.path == "/Applications/Xcode.app")
        #expect(report.commandLineTools == nil)
        #expect(try report.swift.get().version == "6.2")
        #expect(report.commands.first { $0.command == "git" }?.isSystemStub == true)
        #expect(system.ran.all == ["/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swift"],
                "only the selected toolchain's compiler runs; no /usr/bin stub, no shell")
    }

    @Test func withoutAnyToolchainTheCompilerIsMissingAndNothingRuns() async {
        var system = FakeToolchainSystem()
        system.selectedDeveloperDirectory = nil
        system.executables = []
        let report = await ToolchainInspector(system: system).inspect()
        #expect(report.swift == .failure(.swiftMissing))
        #expect(report.selectedXcode == nil)
        #expect(system.ran.all.isEmpty)
    }
}
