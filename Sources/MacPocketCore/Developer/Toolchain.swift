import Foundation

/// One Xcode found in an Applications folder.
public struct XcodeInstallation: Equatable, Sendable, Identifiable {
    /// The app bundle.
    public let path: String
    public let version: String
    /// `17C52`; nil when `version.plist` could not be read.
    public let build: String?
    public var id: String { path }
    public var name: String { ((path as NSString).lastPathComponent as NSString).deletingPathExtension }
    /// What `xcode-select -s` takes.
    public var developerDirectory: String { path + "/Contents/Developer" }

    public init(path: String, version: String, build: String?) {
        self.path = path
        self.version = version
        self.build = build
    }

    public static let bundleIdentifier = "com.apple.dt.Xcode"

    /// From the app's `Info.plist` and `version.plist`; nil for an app that is not Xcode.
    public static func parse(path: String, info: [String: Any], versionInfo: [String: Any]?) -> XcodeInstallation? {
        guard info["CFBundleIdentifier"] as? String == bundleIdentifier,
              let version = info["CFBundleShortVersionString"] as? String, !version.isEmpty else { return nil }
        let build = (versionInfo?["ProductBuildVersion"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return XcodeInstallation(path: path, version: version, build: build)
    }

    /// The command that selects this Xcode. It needs an administrator, so MacPocket copies it and never runs it.
    public var selectCommand: String {
        "sudo xcode-select -s '" + developerDirectory.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Newest version first; equal versions by path.
    public static func ordered(_ installations: [XcodeInstallation]) -> [XcodeInstallation] {
        installations.sorted { lhs, rhs in
            let order = lhs.version.compare(rhs.version, options: .numeric)
            return order == .orderedSame ? lhs.path < rhs.path : order == .orderedDescending
        }
    }
}

/// `swift --version`, read.
public struct SwiftCompilerVersion: Equatable, Sendable {
    /// `6.2`.
    public let version: String
    /// `swiftlang-6.2.0.19.9`, when printed.
    public let build: String?
    /// `arm64-apple-macosx26.0`, when printed.
    public let target: String?

    public static func parse(_ output: String) -> SwiftCompilerVersion? {
        guard let range = output.range(of: #"Swift version ([0-9][0-9A-Za-z.\-]*)"#, options: .regularExpression) else { return nil }
        let version = String(output[range].dropFirst("Swift version ".count))
        let build = output.range(of: #"\((swiftlang|swift)-[^ )]+"#, options: .regularExpression).map { String(output[$0].dropFirst()) }
        let target = output.split(whereSeparator: \.isNewline).first { $0.hasPrefix("Target: ") }
            .map { String($0.dropFirst("Target: ".count)).trimmingCharacters(in: .whitespaces) }
        return SwiftCompilerVersion(version: version, build: build, target: target)
    }
}

/// Which file a command name runs, walking PATH the way the shell does.
public struct CommandResolution: Equatable, Sendable, Identifiable {
    public let command: String
    /// The first executable file named `command` in PATH; nil when there is none.
    public let path: String?
    /// Where a symlink at `path` leads, when it is one.
    public let target: String?
    public var id: String { command }

    /// A command in `/usr/bin` that only hands over to the developer tools (and asks to install them when missing).
    public var isSystemStub: Bool {
        guard let path, path.hasPrefix("/usr/bin/") else { return false }
        return CommandResolution.systemStubs.contains(command)
    }

    public static let inspected = ["swift", "git", "node", "python3", "ruby", "java"]
    static let systemStubs: Set<String> = ["swift", "git", "python3", "java"]

    public static func resolve(_ command: String, in path: [String], isExecutable: (String) -> Bool,
                               resolveLink: (String) -> String?) -> CommandResolution {
        for folder in path {
            let candidate = ShellPath.normalized(folder) + "/" + command
            guard isExecutable(candidate) else { continue }
            let target = resolveLink(candidate).flatMap { $0 == candidate ? nil : $0 }
            return CommandResolution(command: command, path: candidate, target: target)
        }
        return CommandResolution(command: command, path: nil, target: nil)
    }
}

/// A tool that installs or switches language versions, found by its files.
public struct VersionManager: Equatable, Sendable, Identifiable {
    public enum Kind: String, CaseIterable, Sendable {
        case homebrew, nvm, asdf, mise, pyenv, rbenv

        public var name: String {
            switch self {
            case .homebrew: "Homebrew"
            case .nvm: "nvm"
            case .asdf: "asdf"
            case .mise: "mise"
            case .pyenv: "pyenv"
            case .rbenv: "rbenv"
            }
        }

        /// Files whose presence means the tool is installed, in the order they are checked.
        func markers(home: String) -> [String] {
            switch self {
            case .homebrew: ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]
            case .nvm: [home + "/.nvm/nvm.sh"]
            case .asdf: [home + "/.asdf/asdf.sh", home + "/.asdf/bin/asdf", "/opt/homebrew/bin/asdf", "/usr/local/bin/asdf"]
            case .mise: [home + "/.local/bin/mise", "/opt/homebrew/bin/mise", "/usr/local/bin/mise"]
            case .pyenv: [home + "/.pyenv/bin/pyenv", "/opt/homebrew/bin/pyenv", "/usr/local/bin/pyenv", home + "/.pyenv/shims"]
            case .rbenv: [home + "/.rbenv/bin/rbenv", "/opt/homebrew/bin/rbenv", "/usr/local/bin/rbenv", home + "/.rbenv/shims"]
            }
        }

        /// A PATH folder that shows the tool is active in the shell.
        func isActive(_ folder: String, home: String, marker: String) -> Bool {
            switch self {
            case .homebrew: folder == ((marker as NSString).deletingLastPathComponent)
            case .nvm: folder.hasPrefix(home + "/.nvm/")
            case .asdf: folder == home + "/.asdf/shims"
            case .mise: folder.contains("/mise/")
            case .pyenv: folder == home + "/.pyenv/shims"
            case .rbenv: folder == home + "/.rbenv/shims"
            }
        }
    }

    public let kind: Kind
    /// The file that showed it is installed.
    public let location: String
    /// Its folder is in the PATH the start-up files build. nvm and mise add theirs while the shell runs, so for them
    /// false only means the start-up files did not say.
    public let isInPath: Bool
    public var id: Kind { kind }

    public static func detect(home: String, path: [String], exists: (String) -> Bool) -> [VersionManager] {
        Kind.allCases.compactMap { kind in
            guard let marker = kind.markers(home: home).first(where: exists) else { return nil }
            return VersionManager(kind: kind, location: marker,
                                  isInPath: path.contains { kind.isActive(ShellPath.normalized($0), home: home, marker: marker) })
        }
    }
}

/// The command line tools package, when installed.
public struct CommandLineTools: Equatable, Sendable {
    public static let folder = "/Library/Developer/CommandLineTools"
    /// `16.0.0.0.1.1724870825`, from `pkgutil`; nil when it could not be read.
    public let version: String?

    /// `pkgutil --pkg-info=com.apple.pkg.CLTools_Executables`.
    public static func version(fromPackageInfo output: String) -> String? {
        output.split(whereSeparator: \.isNewline).first { $0.hasPrefix("version: ") }
            .map { String($0.dropFirst("version: ".count)).trimmingCharacters(in: .whitespaces) }
    }
}

/// Everything the Araç Zinciri tab shows except the Xcode sizes, which are measured afterwards.
public struct ToolchainReport: Equatable, Sendable {
    public let xcodes: [XcodeInstallation]
    /// What `xcode-select -p` prints; nil when nothing is selected.
    public let selectedDeveloperDirectory: String?
    /// Nil when the command line tools are not installed.
    public let commandLineTools: CommandLineTools?
    public let swift: Result<SwiftCompilerVersion, ToolchainProblem>
    public let path: ShellPath.Analysis
    public let commands: [CommandResolution]
    public let managers: [VersionManager]

    /// The installation `xcode-select` points at.
    public var selectedXcode: XcodeInstallation? {
        guard let selected = selectedDeveloperDirectory.map(ShellPath.normalized) else { return nil }
        return xcodes.first { $0.developerDirectory == selected }
    }
}

public enum ToolchainProblem: Error, Equatable, Sendable, LocalizedError {
    /// No developer directory holds a Swift compiler.
    case swiftMissing
    case timedOut
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .swiftMissing: String(localized: "Swift derleyicisi bulunamadı. Xcode’u ya da komut satırı araçlarını kur.")
        case .timedOut: String(localized: "swift --version zamanında yanıt vermedi.")
        case .failed(let detail): detail.isEmpty ? String(localized: "swift --version okunamadı.") : detail
        }
    }
}

/// What the inspector reads from the machine. `Sendable`: it is used off the main thread.
public protocol ToolchainSystem: Sendable {
    var home: String { get }
    var loginShell: String? { get }
    /// The `xcode-select` link, read without running anything.
    var selectedDeveloperDirectory: String? { get }
    var shellFiles: ShellPath.Files { get }
    func exists(_ path: String) -> Bool
    func isExecutable(_ path: String) -> Bool
    func contentsOfDirectory(_ path: String) -> [String]
    func propertyList(_ path: String) -> [String: Any]?
    func resolvedLink(_ path: String) -> String?
    func run(_ executable: String, _ arguments: [String], timeout: TimeInterval) async throws -> BoundedProcess.Result
}

/// The live machine. Nothing here runs a start-up file or a `/usr/bin` stub (which would ask to install the tools).
public struct LiveToolchainSystem: ToolchainSystem {
    public init() {}

    public var home: String { NSHomeDirectory() }
    public var loginShell: String? { ProcessInfo.processInfo.environment["SHELL"] }
    public var selectedDeveloperDirectory: String? {
        try? FileManager.default.destinationOfSymbolicLink(atPath: "/var/db/xcode_select_link")
    }
    public var shellFiles: ShellPath.Files { .live }
    public func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }
    public func isExecutable(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && !isDirectory.boolValue
            && FileManager.default.isExecutableFile(atPath: path)
    }
    public func contentsOfDirectory(_ path: String) -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? [] }
    public func propertyList(_ path: String) -> [String: Any]? {
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
    }
    public func resolvedLink(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }
    public func run(_ executable: String, _ arguments: [String], timeout: TimeInterval) async throws -> BoundedProcess.Result {
        try await BoundedProcess.run(executable, arguments, timeout: timeout)
    }
}

/// Reads the developer toolchain: the installed Xcodes, the selected one, the command line tools, the Swift compiler,
/// and the PATH a new shell would get. Only the selected toolchain's own `swift` and `pkgutil` are run, each with a
/// time limit.
public struct ToolchainInspector: Sendable {
    public static let processTimeout: TimeInterval = 15
    private let system: any ToolchainSystem

    public init(system: any ToolchainSystem = LiveToolchainSystem()) { self.system = system }

    public func inspect() async -> ToolchainReport {
        let home = system.home
        let path = ShellPath.analyze(home: home, shell: ShellPath.Shell(loginShell: system.loginShell), files: system.shellFiles)
        let folders = path.entries.map(\.path)
        let system = system
        let commands = CommandResolution.inspected.map {
            CommandResolution.resolve($0, in: folders, isExecutable: { system.isExecutable($0) }, resolveLink: { system.resolvedLink($0) })
        }
        let selected = system.selectedDeveloperDirectory
        let tools = await commandLineTools()
        let swift = await swiftVersion(developerDirectory: selected, commandLineToolsInstalled: tools != nil)
        return ToolchainReport(xcodes: xcodes(home: home), selectedDeveloperDirectory: selected, commandLineTools: tools, swift: swift,
                               path: path, commands: commands,
                               managers: VersionManager.detect(home: home, path: folders, exists: { system.exists($0) }))
    }

    /// Every Xcode at the top of `/Applications` and `~/Applications`, newest first.
    func xcodes(home: String) -> [XcodeInstallation] {
        let found = ["/Applications", home + "/Applications"].flatMap { folder in
            system.contentsOfDirectory(folder).filter { $0.hasSuffix(".app") && $0.hasPrefix("Xcode") }.compactMap { name -> XcodeInstallation? in
                let app = folder + "/" + name
                guard let info = system.propertyList(app + "/Contents/Info.plist") else { return nil }
                return XcodeInstallation.parse(path: app, info: info, versionInfo: system.propertyList(app + "/Contents/version.plist"))
            }
        }
        return XcodeInstallation.ordered(found)
    }

    func commandLineTools() async -> CommandLineTools? {
        guard system.isExecutable(CommandLineTools.folder + "/usr/bin/clang") else { return nil }
        let output = try? await system.run("/usr/sbin/pkgutil", ["--pkg-info=com.apple.pkg.CLTools_Executables"], timeout: Self.processTimeout)
        return CommandLineTools(version: output.flatMap { $0.status == 0 ? CommandLineTools.version(fromPackageInfo: $0.output) : nil })
    }

    /// The selected toolchain's own compiler, never `/usr/bin/swift`.
    func swiftVersion(developerDirectory: String?, commandLineToolsInstalled: Bool) async -> Result<SwiftCompilerVersion, ToolchainProblem> {
        let candidates = Self.swiftCandidates(developerDirectory: developerDirectory, commandLineToolsInstalled: commandLineToolsInstalled)
        guard let compiler = candidates.first(where: { system.isExecutable($0) }) else { return .failure(.swiftMissing) }
        do {
            let result = try await system.run(compiler, ["--version"], timeout: Self.processTimeout)
            // The version goes to standard error on some releases.
            let text = result.output + "\n" + result.errorOutput
            guard result.status == 0, let version = SwiftCompilerVersion.parse(text) else {
                return .failure(.failed(result.errorOutput.trimmingCharacters(in: .whitespacesAndNewlines)))
            }
            return .success(version)
        } catch BoundedProcess.Failure.timedOut {
            return .failure(.timedOut)
        } catch {
            return .failure(.failed(error.localizedDescription))
        }
    }

    static func swiftCandidates(developerDirectory: String?, commandLineToolsInstalled: Bool) -> [String] {
        var directories: [String] = []
        if let developerDirectory { directories.append(ShellPath.normalized(developerDirectory)) }
        if commandLineToolsInstalled { directories.append(CommandLineTools.folder) }
        return directories.flatMap { [$0 + "/Toolchains/XcodeDefault.xctoolchain/usr/bin/swift", $0 + "/usr/bin/swift"] }
    }
}
