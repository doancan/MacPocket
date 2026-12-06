import Foundation

public enum StartupActionError: Error, LocalizedError, Equatable {
    /// Only the user's own agents in ~/Library/LaunchAgents are changed here.
    case notManageable
    /// launchctl refused; carries its message.
    case commandFailed(String)
    case removalFailed(String)

    public var errorDescription: String? {
        switch self {
        case .notManageable: String(localized: "Bu öğe yalnız Giriş Öğeleri ayarlarından ya da yönetici olarak değiştirilebilir.")
        case .commandFailed(let message): String(localized: "macOS değişikliği kabul etmedi: \(message)")
        case .removalFailed(let message): String(localized: "Dosya Çöp Sepeti’ne taşınamadı: \(message)")
        }
    }
}

/// Turns the user's own launchd agents on or off and moves leftover ones to the Trash. Only plists directly in
/// ~/Library/LaunchAgents qualify: they load into the user's `gui/<uid>` domain, so no password is needed.
/// Everything else gets a command to copy (`administratorCommand`), never an action.
public struct StartupItemActions: Sendable {
    public typealias Trash = @Sendable ([FileTrashRequest]) async -> [FileTrashResult]

    private let home: URL
    private let uid: uid_t
    private let execute: StartupItems.Execute
    private let trash: Trash

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser, uid: uid_t = getuid(),
                execute: @escaping StartupItems.Execute = StartupItems.systemExecute,
                trash: @escaping Trash = { await FileTrashService().trash($0) }) {
        self.home = home
        self.uid = uid
        self.execute = execute
        self.trash = trash
    }

    // MARK: Eligibility

    public func canChange(_ item: StartupItem) -> Bool {
        item.scope == .userAgent && item.kind == .direct && Self.isSafeLabel(item.label) && isInUserAgents(item.plistURL)
    }

    /// `isValidLaunchdLabel` plus no line break: its pattern's `$` also matches before a trailing newline, which
    /// would split the command shown to copy.
    static func isSafeLabel(_ label: String) -> Bool {
        AdministratorRemover.isValidLaunchdLabel(label) && !label.contains(where: \.isNewline)
    }

    public func canRemove(_ item: StartupItem) -> Bool { canChange(item) && item.isLeftover }

    public func canRemove(_ file: UnreadableStartupFile) -> Bool { file.scope == .userAgent && isInUserAgents(file.url) }

    private var userAgents: URL { home.appendingPathComponent("Library/LaunchAgents", isDirectory: true) }

    /// A plist file directly in ~/Library/LaunchAgents, after resolving links on both sides.
    private func isInUserAgents(_ url: URL) -> Bool {
        guard url.pathExtension == "plist", let identity = try? FileIdentity.read(url), identity.isRegularFile,
              let folder = try? canonicalFileURL(url.deletingLastPathComponent()),
              let agents = try? canonicalFileURL(userAgents) else { return false }
        return folder.path == agents.path
    }

    // MARK: Actions

    /// `launchctl disable|enable` stores the choice across logins; `bootout`/`bootstrap` applies it now. The
    /// second step fails harmlessly when the job is already stopped or loaded, so only the first is checked. The
    /// caller re-reads the state afterwards rather than trusting exit codes.
    public func setEnabled(_ enabled: Bool, _ item: StartupItem) async throws(StartupActionError) {
        guard canChange(item) else { throw .notManageable }
        let target = "gui/\(uid)/\(item.label)"
        try await run([enabled ? "enable" : "disable", target])
        if enabled {
            _ = try? await run(["bootstrap", "gui/\(uid)", item.plistURL.path])
        } else {
            _ = try? await run(["bootout", target])
        }
    }

    /// Checks the plist is still the one the page showed, stops the job, then moves the plist to the Trash
    /// through the protected-path checks.
    public func remove(_ item: StartupItem) async throws(StartupActionError) {
        guard canRemove(item) else { throw .notManageable }
        let request = try trashRequest(item.plistURL, scannedAs: item.plistIdentity)
        _ = try? await run(["bootout", "gui/\(uid)/\(item.label)"])
        try await moveToTrash(request)
    }

    public func remove(_ file: UnreadableStartupFile) async throws(StartupActionError) {
        guard canRemove(file) else { throw .notManageable }
        try await moveToTrash(try trashRequest(file.url, scannedAs: file.identity))
    }

    /// A request carrying the identity captured when the page was read, so a file replaced or edited since is
    /// refused (`FileServiceError.changed`) instead of being removed unseen.
    private func trashRequest(_ url: URL, scannedAs identity: FileIdentity?) throws(StartupActionError) -> FileTrashRequest {
        guard let identity else { throw .removalFailed(FileServiceError.changed.localizedDescription) }
        do {
            let request = FileTrashRequest(url: try canonicalFileURL(url), identity: identity, root: try canonicalFileURL(userAgents))
            try request.validate()
            return request
        } catch {
            throw .removalFailed(error.localizedDescription)
        }
    }

    private func moveToTrash(_ request: FileTrashRequest) async throws(StartupActionError) {
        guard let result = await trash([request]).first else { throw .removalFailed(FileRemovalError.stillExists.localizedDescription) }
        if let error = result.error { throw .removalFailed(error) }
    }

    @discardableResult
    private func run(_ arguments: [String]) async throws(StartupActionError) -> BoundedProcess.Result {
        let result: BoundedProcess.Result
        do {
            result = try await execute(StartupItems.launchctl, arguments, StartupItems.launchctlTimeout)
        } catch {
            throw .commandFailed(error.localizedDescription)
        }
        guard result.status == 0 else {
            let message = result.errorOutput.trimmingCharacters(in: .whitespacesAndNewlines)
            throw .commandFailed(message.isEmpty ? "launchctl \(result.status)" : message)
        }
        return result
    }

    // MARK: Commands to copy

    /// Terminal commands that stop a job installed for every user and move its plist to the Trash. nil for items
    /// this page changes itself, Apple's items, bundled items (their app removes them) and unsafe labels.
    public func administratorCommand(for item: StartupItem) -> String? {
        guard Self.isSafeLabel(item.label), item.kind != .readOnly else { return nil }
        let move = Self.moveToTrashCommand(item.plistURL)
        switch item.scope {
        case .globalDaemon: return "sudo launchctl bootout system/\(item.label); \(move)"
        case .globalAgent: return "launchctl bootout gui/\(uid)/\(item.label); \(move)"
        case .userAgent, .appLoginItem, .appAgent, .appDaemon: return nil
        }
    }

    /// `mv -i` asks before replacing a file of the same name already in the Trash.
    static func moveToTrashCommand(_ url: URL) -> String {
        "sudo mv -i \(AdministratorRemover.shellQuoted(url.path)) ~/.Trash/"
    }

    public func administratorCommand(for file: UnreadableStartupFile) -> String? {
        switch file.scope {
        case .globalAgent, .globalDaemon: Self.moveToTrashCommand(file.url)
        case .userAgent, .appLoginItem, .appAgent, .appDaemon: nil
        }
    }
}
