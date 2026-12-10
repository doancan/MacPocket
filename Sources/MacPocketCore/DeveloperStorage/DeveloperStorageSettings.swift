import Foundation
import MacPocketShared

public enum DeveloperSettingError: Error, LocalizedError, Equatable {
    case toolMissing(String)
    case commandFailed(String)
    case fileUnwritable(String)
    case notApplied(DeveloperStorageTool)
    case managedBlockDamaged(String)

    public var errorDescription: String? {
        switch self {
        case .toolMissing(let name): String(localized: "\(name) bulunamadı.")
        case .commandFailed(let detail): String(localized: "Ayar yazılamadı: \(detail)")
        case .fileUnwritable(let name): String(localized: "\(name) dosyası yazılamadı.")
        case .notApplied(let tool): String(localized: "\(tool.title) ayarı yazıldı ama geri okunduğunda değişmemişti; eski ayar korundu.")
        case .managedBlockDamaged(let name):
            String(localized: "\(name) dosyasındaki MacPocket bloğunun başlangıç ya da bitiş satırı eksik veya birden fazla; dosya değiştirilmedi. Bloğu dosyadan sil ya da iki satırı da geri ekle, sonra yeniden dene.")
        }
    }
}

/// How long a setting write lasts. Following the volume as it comes and goes changes only what the running
/// session sees; moving and undoing change what is stored.
public enum DeveloperSettingScope: Sendable {
    case persistent
    case session
}

/// Reads and writes each tool's own location setting. The live implementations are injected with paths and
/// command runners so tests use temporary files and throwaway preference domains.
public struct DeveloperSettings: Sendable {
    public typealias CommandRunner = @Sendable (_ executable: String, _ arguments: [String]) async -> (status: Int32, output: String)

    public let preferences: PreferenceSettingStore
    public let goEnvironment: GoEnvironmentSettingStore
    public let npmrc: NpmrcSettingStore
    public let environment: EnvironmentSettingStore

    public init(preferences: PreferenceSettingStore, goEnvironment: GoEnvironmentSettingStore, npmrc: NpmrcSettingStore,
                environment: EnvironmentSettingStore) {
        self.preferences = preferences
        self.goEnvironment = goEnvironment
        self.npmrc = npmrc
        self.environment = environment
    }

    public static func live(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> DeveloperSettings {
        DeveloperSettings(
            preferences: PreferenceSettingStore(),
            goEnvironment: GoEnvironmentSettingStore(run: liveRunner),
            npmrc: NpmrcSettingStore(url: home.appending(path: ".npmrc", directoryHint: .notDirectory)),
            environment: EnvironmentSettingStore(
                shellFile: home.appending(path: ".zshenv", directoryHint: .notDirectory),
                loginJob: home.appending(path: "Library/LaunchAgents/\(EnvironmentSettingStore.label).plist", directoryHint: .notDirectory),
                run: liveRunner))
    }

    public static let liveRunner: CommandRunner = { executable, arguments in
        do {
            let result = try await BoundedProcess.run(executable, arguments, timeout: 30)
            // Only line ends are trimmed: a path may end in a space.
            let message = result.status == 0 ? result.output : result.errorOutput
            return (result.status, message.trimmingCharacters(in: .newlines))
        } catch { return (1, error.localizedDescription) }
    }

    /// The explicit value of the tool's setting; nil when it is not set. Guided tools have none.
    public func read(_ tool: DeveloperStorageTool) async throws -> String? {
        switch tool.setting {
        case .preference(let domain, let key): preferences.read(domain: domain, key: key)
        case .goEnvironment(let key): try await goEnvironment.read(key)
        case .npmConfig(let key): try npmrc.read(key)
        case .environment(let name): await environment.readSession(name)
        case .guided: nil
        }
    }

    /// Writes the value (nil removes the setting) and reads it back.
    public func write(_ tool: DeveloperStorageTool, value: String?, scope: DeveloperSettingScope) async throws {
        switch tool.setting {
        case .preference(let domain, let key): preferences.write(domain: domain, key: key, value: value)
        case .goEnvironment(let key): try await goEnvironment.write(key, value: value)
        case .npmConfig(let key): try npmrc.write(key, value: value)
        case .environment(let name): try await environment.write(name, value: value, scope: scope)
        case .guided: return
        }
        let readBack = try await read(tool)
        var applied = DeveloperStoragePlanner.samePath(readBack, value)
        if case .environment(let name) = tool.setting, scope == .persistent {
            let persisted = try environment.readPersisted(name)
            applied = applied && DeveloperStoragePlanner.samePath(persisted, value)
        }
        guard applied else { throw DeveloperSettingError.notApplied(tool) }
    }

    /// Values for display; a setting that cannot be read counts as not set.
    public func readAll(_ tools: [DeveloperStorageTool]) async -> [DeveloperStorageTool: String] {
        await readChecked(tools).values
    }

    /// Values for decisions: a setting that cannot be read is reported, never mistaken for "not set".
    public func readChecked(_ tools: [DeveloperStorageTool]) async -> (values: [DeveloperStorageTool: String], unreadable: Set<DeveloperStorageTool>) {
        var values: [DeveloperStorageTool: String] = [:]
        var unreadable = Set<DeveloperStorageTool>()
        for tool in tools {
            do { values[tool] = try await read(tool) } catch { unreadable.insert(tool) }
        }
        return (values, unreadable)
    }
}

/// Another app's preferences through CFPreferences, which goes through `cfprefsd` like `defaults` does.
public struct PreferenceSettingStore: Sendable {
    /// Maps a real domain to the one actually used; tests point Xcode's domain at a throwaway one.
    private let domainFor: @Sendable (String) -> String

    public init(domainFor: @escaping @Sendable (String) -> String = { $0 }) { self.domainFor = domainFor }

    public func read(domain: String, key: String) -> String? {
        let domain = domainFor(domain) as CFString
        CFPreferencesAppSynchronize(domain)
        return CFPreferencesCopyAppValue(key as CFString, domain) as? String
    }

    public func write(domain: String, key: String, value: String?) {
        let domain = domainFor(domain) as CFString
        CFPreferencesSetAppValue(key as CFString, value as CFString?, domain)
        CFPreferencesAppSynchronize(domain)
    }
}

/// Go's own environment file, changed only through `go env -w` and `go env -u`.
public struct GoEnvironmentSettingStore: Sendable {
    public static let executableCandidates = ["/opt/homebrew/bin/go", "/usr/local/bin/go", "/usr/local/go/bin/go"]

    private let run: DeveloperSettings.CommandRunner
    private let executable: @Sendable () -> String?

    public init(run: @escaping DeveloperSettings.CommandRunner,
                executable: @escaping @Sendable () -> String? = {
                    GoEnvironmentSettingStore.executableCandidates.first { FileManager.default.isExecutableFile(atPath: $0) }
                }) {
        self.run = run
        self.executable = executable
    }

    public func read(_ key: String) async throws -> String? {
        let file = try await environmentFile()
        // Only a missing file means "not set"; one that cannot be read must not be taken for that.
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let data = try Data(contentsOf: file)
        return GoEnvironmentText.value(of: key, in: String(decoding: data, as: UTF8.self))
    }

    public func write(_ key: String, value: String?) async throws {
        guard let go = executable() else { throw DeveloperSettingError.toolMissing("go") }
        let arguments = value.map { ["env", "-w", "\(key)=\($0)"] } ?? ["env", "-u", key]
        let result = await run(go, arguments)
        guard result.status == 0 else { throw DeveloperSettingError.commandFailed(result.output) }
    }

    private func environmentFile() async throws -> URL {
        guard let go = executable() else { throw DeveloperSettingError.toolMissing("go") }
        let result = await run(go, ["env", "GOENV"])
        let path = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard result.status == 0, path.hasPrefix("/") else { throw DeveloperSettingError.commandFailed(result.output) }
        return URL(fileURLWithPath: path)
    }
}

/// The `cache=` line of `~/.npmrc`.
public struct NpmrcSettingStore: Sendable {
    public let url: URL

    public init(url: URL) { self.url = url }

    public func read(_ key: String) throws -> String? {
        guard let text = try ConfigFile.read(url) else { return nil }
        return NpmrcText.value(of: key, in: text)
    }

    public func write(_ key: String, value: String?) throws {
        let text = try ConfigFile.read(url) ?? ""
        try ConfigFile.write(NpmrcText.setting(key, to: value, in: text), to: url, removeWhenEmpty: false, createMode: 0o600)
    }
}

/// Environment variables in the `~/.zshenv` block, the launchd login job and the running session.
public struct EnvironmentSettingStore: Sendable {
    public static var label: String { PocketIdentity.appBundleIdentifier + ".developer-environment" }
    static let launchctl = "/bin/launchctl"

    public let shellFile: URL
    public let loginJob: URL
    private let jobLabel: String
    private let run: DeveloperSettings.CommandRunner

    public init(shellFile: URL, loginJob: URL, label: String = EnvironmentSettingStore.label, run: @escaping DeveloperSettings.CommandRunner) {
        self.shellFile = shellFile
        self.loginJob = loginJob
        jobLabel = label
        self.run = run
    }

    /// What apps started from now on get: launchd's session environment.
    public func readSession(_ name: String) async -> String? {
        let result = await run(Self.launchctl, ["getenv", name])
        return result.status == 0 && !result.output.isEmpty ? result.output : nil
    }

    /// What the managed block stores for new shells and the next login. Throws for a damaged block, which no
    /// write would touch.
    public func readPersisted(_ name: String) throws -> String? {
        guard let text = try ConfigFile.read(shellFile) else { return nil }
        guard DeveloperEnvironmentText.locateBlock(in: text) != .damaged else {
            throw DeveloperSettingError.managedBlockDamaged(shellFile.lastPathComponent)
        }
        return DeveloperEnvironmentText.variables(in: text).last { $0.name == name }?.value
    }

    public func write(_ name: String, value: String?, scope: DeveloperSettingScope) async throws {
        guard DeveloperEnvironmentText.isValidName(name), value.map(DeveloperEnvironmentText.isValidValue) ?? true else {
            throw DeveloperSettingError.commandFailed(name)
        }
        if scope == .persistent { try persist(name, value: value) }
        let arguments = value.map { ["setenv", name, $0] } ?? ["unsetenv", name]
        let result = await run(Self.launchctl, arguments)
        guard result.status == 0 else { throw DeveloperSettingError.commandFailed(result.output) }
    }

    /// Drops the variable from the block and the login job without touching the running session.
    public func removePersisted(_ name: String) throws { try persist(name, value: nil) }

    private func persist(_ name: String, value: String?) throws {
        let text = try ConfigFile.read(shellFile) ?? ""
        var variables = DeveloperEnvironmentText.variables(in: text).filter { $0.name != name }
        if let value { variables.append((name, value)) }
        guard let updated = DeveloperEnvironmentText.replacingBlock(in: text, with: variables) else {
            throw DeveloperSettingError.managedBlockDamaged(shellFile.lastPathComponent)
        }
        try ConfigFile.write(updated, to: shellFile, removeWhenEmpty: true, createMode: 0o644)
        if variables.isEmpty {
            do { try FileManager.default.removeItem(at: loginJob) } catch let error as CocoaError where error.code == .fileNoSuchFile {}
        } else {
            let data = try DeveloperEnvironmentText.loginJob(label: jobLabel, variables: variables)
            try FileManager.default.createDirectory(at: loginJob.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: loginJob, options: .atomic)
        }
    }
}

/// A dotfile edited in place: a symlink (dotfiles repository) is followed and its target edited, permissions
/// are kept, and contents never reach the log.
enum ConfigFile {
    static func read(_ url: URL) throws -> String? {
        let target = url.resolvingSymlinksInPath()
        guard FileManager.default.fileExists(atPath: target.path) else { return nil }
        // Text that is not UTF-8 is refused rather than rewritten with replacement characters.
        guard let data = try? Data(contentsOf: target), let text = String(data: data, encoding: .utf8) else {
            throw DeveloperSettingError.fileUnwritable(url.lastPathComponent)
        }
        return text
    }

    static func write(_ text: String, to url: URL, removeWhenEmpty: Bool, createMode: Int) throws {
        let target = url.resolvingSymlinksInPath()
        let existing = try? FileManager.default.attributesOfItem(atPath: target.path)
        // Not `target != url`: resolving also drops a `/private` prefix from paths that never were links.
        let isLink = (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil
        do {
            // A linked file stays, even empty: removing its target would leave a dangling link behind.
            if removeWhenEmpty, !isLink, text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if existing != nil { try FileManager.default.removeItem(at: target) }
                return
            }
            try Data(text.utf8).write(to: target, options: .atomic)
            let mode = (existing?[.posixPermissions] as? NSNumber)?.intValue ?? createMode
            try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: target.path)
        } catch { throw DeveloperSettingError.fileUnwritable(url.lastPathComponent) }
    }
}
