import Foundation

/// What happens to a validated item. Cleaning caches frees space only when it is deleted for good;
/// the Trash keeps the bytes on disk until it is emptied.
public enum RemovalMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case deletePermanently, moveToTrash

    public var id: String { rawValue }

    public var localizedTitle: String {
        switch self {
        case .deletePermanently: String(localized: "Kalıcı Olarak Sil")
        case .moveToTrash: String(localized: "Çöp Sepeti’ne Taşı")
        }
    }

    public var isRecoverable: Bool { self == .moveToTrash }
}

/// The user's choice, remembered across launches. Permanent deletion is the default because the
/// Trash does not give the space back.
public enum RemovalModePreference {
    public static let storageKey = "MacPocket.removal.mode"

    public static func load(_ defaults: UserDefaults = .standard) -> RemovalMode {
        defaults.string(forKey: storageKey).flatMap(RemovalMode.init(rawValue:)) ?? .deletePermanently
    }

    public static func save(_ mode: RemovalMode, _ defaults: UserDefaults = .standard) {
        defaults.set(mode.rawValue, forKey: storageKey)
    }
}

public enum FileRemovalError: Error, LocalizedError, Equatable {
    case administratorRequired
    case administratorDeclined
    case administratorFailed(String)
    case stillExists

    public var errorDescription: String? {
        switch self {
        case .administratorRequired: String(localized: "Bu öğeyi silmek için yönetici izni gerekiyor.")
        case .administratorDeclined: String(localized: "Yönetici izni verilmedi; öğe silinmedi.")
        case .administratorFailed(let detail): String(localized: "Yönetici yetkisiyle silme tamamlanamadı: \(detail)")
        case .stillExists: String(localized: "Silme tamamlandı görünüyor ancak öğe hâlâ duruyor.")
        }
    }
}

enum FileRemovalClassifier {
    /// Deleting something the user does not own (an App Store app, a root-owned helper) or that carries
    /// an immutable flag fails with a permission error; only those are worth an administrator retry.
    static func isPermissionFailure(_ error: Error) -> Bool {
        if let removal = error as? FileRemovalError, removal == .administratorRequired { return true }
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain, nsError.code == NSFileWriteNoPermissionError { return true }
        if nsError.domain == NSPOSIXErrorDomain, [Int(EACCES), Int(EPERM)].contains(nsError.code) { return true }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError { return isPermissionFailure(underlying) }
        return false
    }
}

/// Removes files as root after one system password prompt (`do shell script … with administrator
/// privileges`). Only validated, canonical absolute paths are accepted; they are quoted for the shell
/// and then for AppleScript, and the process is started without a shell of our own.
public struct AdministratorRemover: Sendable {
    public typealias Runner = @Sendable (_ arguments: [String]) async throws -> BoundedProcess.Result
    private let run: Runner

    /// Long enough for the user to type a password, short enough that a forgotten dialog does not hang the
    /// app.
    static let timeout: TimeInterval = 180
    /// osascript reports a cancelled authorization dialog as "User canceled. (-128)"; the parentheses keep a
    /// path that merely contains -128 from being mistaken for it.
    static let cancelledMarker = "(-128)"

    public init() {
        run = { arguments in try await BoundedProcess.run("/usr/bin/osascript", arguments, timeout: Self.timeout) }
    }
    init(run: @escaping Runner) { self.run = run }

    public struct Outcome: Sendable {
        /// Paths that still exist after the attempt; everything else is gone.
        public let remaining: [URL]
        public let diagnostic: String?
    }

    /// Throws only when nothing could run: an unsafe target, a declined password prompt or a tool that failed to start.
    /// A partly successful run (`rm` deletes what it can) is reported through `Outcome.remaining`.
    /// - Parameter launchdLabels: system-domain jobs stopped before their files go away.
    public func remove(_ urls: [URL], launchdLabels: [String] = [], prompt: String) async throws -> Outcome {
        guard !urls.isEmpty else { return Outcome(remaining: [], diagnostic: nil) }
        // The resolved path as the file system spells it: root compares its parent byte for byte with `pwd -P`.
        let paths = try urls.map { url in
            guard Self.isSafeTarget(url), let canonical = existingCanonicalPath(url) else { throw FileServiceError.protectedItem }
            return canonical
        }
        let arguments = ["-e", Self.script(paths: paths, launchdLabels: launchdLabels, prompt: prompt)]
        let result: BoundedProcess.Result
        do { result = try await run(arguments) }
        catch {
            // The privileged rm may have run before the timeout or cancellation, so report what is left.
            let remaining = urls.filter { lstatIdentity($0.path) != nil }
            guard remaining.count < urls.count else { throw FileRemovalError.administratorFailed(error.localizedDescription) }
            return Outcome(remaining: remaining, diagnostic: error.localizedDescription)
        }
        let diagnostic = result.errorOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        if result.status != 0, diagnostic.contains(Self.cancelledMarker) { throw FileRemovalError.administratorDeclined }
        let remaining = urls.filter { lstatIdentity($0.path) != nil }
        return Outcome(remaining: remaining, diagnostic: result.status == 0 ? nil : diagnostic)
    }

    static func isSafeTarget(_ url: URL) -> Bool {
        let path = url.path
        guard path.hasPrefix("/"), path.count > 1, !path.contains("\0"), !path.split(separator: "/").contains("..") else { return false }
        return existingCanonicalPath(url) == path && !isProtected(path)
    }

    /// Roots and system trees that are never removed with administrator rights, whoever the caller is.
    /// Mirrors `FileTrashRequest.validate`, so this type is safe on its own and not only behind that check.
    private static func isProtected(_ path: String) -> Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let roots: Set<String> = ["/", "/Users", "/Applications", "/Library", "/System", "/usr", "/bin", "/sbin", "/private", "/dev",
                                  home, home + "/Library", home + "/Library/Caches", home + "/Library/Logs"]
        if roots.contains(path) { return true }
        let trees = ["/System", "/usr", "/bin", "/sbin", "/private", "/dev"]
        guard trees.contains(where: { path.hasPrefix($0 + "/") }) else { return false }
        // Owned fixtures live under the per-user temporary directory, which is below /private.
        guard let temporary = existingCanonicalPath(FileManager.default.temporaryDirectory) else { return true }
        return !path.hasPrefix(temporary + "/")
    }

    static func shellQuoted(_ value: String) -> String { "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    static func appleScriptQuoted(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    static func script(paths: [String], launchdLabels: [String], prompt: String) -> String {
        var commands = launchdLabels.filter(Self.isValidLaunchdLabel).map {
            "/bin/launchctl bootout \(shellQuoted("system/" + $0)) >/dev/null 2>&1 || true"
        }
        commands.append(removalCommand(paths: paths))
        return "do shell script \(appleScriptQuoted(commands.joined(separator: "; "))) with prompt \(appleScriptQuoted(prompt)) with administrator privileges"
    }

    /// The paths were checked before the password prompt, which can stay open for minutes; meanwhile a process of
    /// the user could replace a folder on the way with a link to somewhere only root may delete. So root enters
    /// each parent folder, removes the item only when that folder still resolves to the checked path, and
    /// deletes by name inside it: a later swap of the path no longer changes which folder it works in. Each item
    /// runs in its own subshell, so a refused one leaves the others to go ahead; the exit status reports it.
    /// `paths` are canonical absolute paths.
    static func removalCommand(paths: [String]) -> String {
        let removals = paths.map { path -> String in
            let slash = path.lastIndex(of: "/") ?? path.startIndex
            let parent = slash == path.startIndex ? "/" : String(path[..<slash])
            let name = String(path[path.index(after: slash)...])
            let quotedParent = shellQuoted(parent)
            return "(cd -P -- \(quotedParent) && [ \"$(pwd -P)\" = \(quotedParent) ] && /bin/rm -rf -- \(shellQuoted("./" + name))) || status=1"
        }
        return (["status=0"] + removals + ["exit $status"]).joined(separator: "; ")
    }

    static func isValidLaunchdLabel(_ label: String) -> Bool {
        !label.isEmpty && label.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]*$"#, options: .regularExpression) != nil
    }
}

public enum LaunchdJobs {
    /// Stops a per-user job before its property list is deleted; a job that is not loaded is not an error.
    public static func stopUserAgent(label: String, uid: uid_t = getuid()) async {
        guard AdministratorRemover.isValidLaunchdLabel(label) else { return }
        _ = try? await BoundedProcess.run("/bin/launchctl", ["bootout", "gui/\(uid)/\(label)"], timeout: 10)
    }
}

/// Go and some other tools write their caches read-only. A folder without write permission keeps its entries,
/// so deleting such a tree stops halfway with a permission error although the person owns every file in it.
/// This gives the owner read, write and search permission back on the folders they own, inside the item only.
enum OwnedTreeAccess {
    /// Adds `u+rwx` to the item's folder (and, with `recursive`, to every folder below it) where the person owns
    /// the folder and lacks one of those bits. Works on descriptors from the parent down and never follows a
    /// symbolic link: a link is never changed nor entered, and neither is a folder of another user or on another
    /// volume. Files keep their modes; deleting a file needs only its folder to be writable.
    /// - Returns: how many folders were changed.
    @discardableResult
    static func grantOwnerAccess(to url: URL, recursive: Bool, owner: uid_t = getuid()) throws -> Int {
        let parent = open(url.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard parent >= 0 else { throw posixError() }
        defer { close(parent) }
        var info = stat()
        guard fstatat(parent, url.lastPathComponent, &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw posixError() }
        guard info.st_mode & S_IFMT == S_IFDIR else { return 0 }
        return try grant(parent: parent, name: url.lastPathComponent, device: info.st_dev, owner: owner, recursive: recursive)
    }

    private static let ownerAccess = mode_t(S_IRWXU)

    private static func grant(parent: Int32, name: String, device: dev_t, owner: uid_t, recursive: Bool) throws -> Int {
        var info = stat()
        guard fstatat(parent, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw posixError() }
        guard info.st_mode & S_IFMT == S_IFDIR, info.st_dev == device else { return 0 }
        var changed = 0
        let owned = info.st_uid == owner
        if owned, info.st_mode & ownerAccess != ownerAccess {
            // AT_SYMLINK_NOFOLLOW: had the folder been swapped for a link since fstatat, only the link would change.
            guard fchmodat(parent, name, (info.st_mode & 0o7777) | ownerAccess, AT_SYMLINK_NOFOLLOW) == 0 else { throw posixError() }
            changed += 1
        }
        guard recursive else { return changed }
        let descriptor = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else {
            // Another user's folder stays as it is; its removal fails and says so.
            if !owned, errno == EACCES { return changed }
            throw posixError()
        }
        var opened = stat()
        guard fstat(descriptor, &opened) == 0, opened.st_dev == info.st_dev, opened.st_ino == info.st_ino else {
            close(descriptor)
            throw POSIXError(.EAGAIN)
        }
        guard let directory = fdopendir(descriptor) else {
            close(descriptor)
            throw posixError()
        }
        defer { closedir(directory) }
        while true {
            errno = 0
            guard let entry = readdir(directory) else {
                if errno != 0 { throw posixError() }
                break
            }
            let child = withUnsafeBytes(of: entry.pointee.d_name) { String(decoding: $0.prefix(Int(entry.pointee.d_namlen)), as: UTF8.self) }
            guard child != ".", child != "..", entry.pointee.d_type == DT_DIR || entry.pointee.d_type == DT_UNKNOWN else { continue }
            changed += try grant(parent: dirfd(directory), name: child, device: device, owner: owner, recursive: true)
        }
        return changed
    }

    private static func posixError() -> POSIXError { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }

    /// Deletes the item for good; when a folder the person owns refuses for lack of permission, gives the owner
    /// access to the folders in the item and tries once more. A second failure is reported as it is, with the
    /// item's own mode put back: the administrator retry checks the item is unchanged since the scan.
    static func deleteOwned(_ url: URL, owner: uid_t = getuid()) throws {
        do { try FileManager.default.removeItem(at: url) } catch where FileRemovalClassifier.isPermissionFailure(error) {
            let original = try FileIdentity.read(url).mode
            guard try grantOwnerAccess(to: url, recursive: true, owner: owner) > 0 else { throw error }
            do { try FileManager.default.removeItem(at: url) } catch {
                restoreMode(of: url, to: original)
                throw error
            }
        }
    }

    /// Best effort: the item may be partly or wholly gone by now, and the failure being reported matters more.
    private static func restoreMode(of url: URL, to mode: UInt16) {
        let parent = open(url.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard parent >= 0 else { return }
        defer { close(parent) }
        var info = stat()
        guard fstatat(parent, url.lastPathComponent, &info, AT_SYMLINK_NOFOLLOW) == 0, info.st_mode & S_IFMT == S_IFDIR else { return }
        _ = fchmodat(parent, url.lastPathComponent, mode_t(mode) & 0o7777, AT_SYMLINK_NOFOLLOW)
    }

    /// Moves the item to the Trash. Moving a folder rewrites its `..` entry, which macOS refuses for a folder
    /// without write permission; only that folder is given its owner access back, nothing inside it.
    static func trashOwned(_ url: URL, owner: uid_t = getuid()) throws -> URL {
        func trash() throws -> URL {
            var destination: NSURL?
            try FileManager.default.trashItem(at: url, resultingItemURL: &destination)
            guard let destination else { throw FileServiceError.unreadable }
            return destination as URL
        }
        do { return try trash() } catch where FileRemovalClassifier.isPermissionFailure(error) {
            let original = try FileIdentity.read(url).mode
            guard try grantOwnerAccess(to: url, recursive: false, owner: owner) > 0 else { throw error }
            do { return try trash() } catch {
                restoreMode(of: url, to: original)
                throw error
            }
        }
    }
}
