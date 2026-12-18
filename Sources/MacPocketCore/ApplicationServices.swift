import Foundation

public enum ApplicationChannel: String, Codable, Sendable {
    case system = "macOS", appStore = "App Store", setapp = "Setapp", sparkle = "Uygulama içi", unknown = "Üretici"

    /// Display name; the raw value is the stable identifier.
    public var localizedTitle: String {
        switch self {
        case .system: String(localized: "macOS")
        case .appStore: String(localized: "App Store")
        case .setapp: String(localized: "Setapp")
        case .sparkle: String(localized: "Uygulama içi")
        case .unknown: String(localized: "Üretici")
        }
    }
}

public struct InstalledApplication: Identifiable, Sendable, Equatable {
    public var id: String { url.path }
    public let url: URL
    public let name: String
    public let bundleID: String
    public let version: String
    public let build: String
    public let channel: ApplicationChannel
    public let identity: FileIdentity
    /// The bundle carries System Integrity Protection's restricted flag; nobody can delete it, not even an
    /// administrator.
    public let sipProtected: Bool
    /// Ships with macOS and can't be removed. Apple apps from the App Store or a download (Xcode, Compressor)
    /// are not.
    public var builtIn: Bool { channel == .system || sipProtected }
    public var protected: Bool { protectionReason != nil }

    /// Why the application can't be uninstalled here, or nil when it can.
    public var protectionReason: ApplicationProtectionReason? {
        if sipProtected { return .sipProtected }
        if channel == .system { return .builtIn }
        if bundleID.lowercased().hasPrefix("com.doancan.macpocket") { return .macPocket }
        // Apple apps that ship with macOS live in /System or carry SIP's flag (Safari in /Applications is a
        // restricted symlink into a system cryptex, which the inventory never follows). Apple apps the user
        // installed (Xcode, Pages, Compressor) are theirs to remove.
        return nil
    }

    /// Whether the item at `url` (not a symlink's target) has SIP's restricted flag set.
    static func isSIPRestricted(_ url: URL) -> Bool {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return false }
        return info.st_flags & UInt32(SF_RESTRICTED) != 0
    }
}

public enum ApplicationProtectionReason: String, Sendable, Equatable {
    case sipProtected, builtIn, macPocket

    public var localizedDescription: String {
        switch self {
        case .sipProtected: String(localized: "Sistem Bütünlüğü Koruması bu uygulamayı kilitliyor.")
        case .builtIn: String(localized: "macOS ile gelen uygulamalar kaldırılamaz.")
        case .macPocket: String(localized: "MacPocket kendini kaldıramaz.")
        }
    }
}

/// Why an uninstall was refused before anything moved. Every case names what it refers to, so the message
/// shown to the user says which app or path stopped the operation.
public enum UninstallError: Error, LocalizedError, Equatable {
    case protectedApplication(name: String, reason: ApplicationProtectionReason)
    case applicationRunning(name: String)
    case outsideAllowedRoots(path: String)
    case symbolicLink(path: String)
    case alreadyInProgress
    /// Homebrew is installed but its list of apps could not be read, so a cask's app cannot be told apart.
    case homebrewUnreadable(String)
    /// The person cancelled the password Homebrew asked for, so the cask was not removed.
    case administratorPasswordDeclined

    public var errorDescription: String? {
        switch self {
        case .homebrewUnreadable(let detail):
            String(localized: "Homebrew’un kurduğu uygulamalar okunamadı, bu yüzden hiçbir şey silinmedi. Biraz sonra yeniden dene. (\(detail))")
        case .administratorPasswordDeclined:
            String(localized: "Yönetici parolası verilmediği için Homebrew uygulamayı kaldırmadı; hiçbir şey silinmedi.")
        case .protectedApplication(let name, let reason): String(localized: "\(name) kaldırılamaz. \(reason.localizedDescription)")
        case .applicationRunning(let name):
            String(localized: "\(name) veya yardımcı süreçleri çalışıyor. Dosyalar kaldırılmadan önce kapatılmaları gerekiyor.")
        case .outsideAllowedRoots(let path): String(localized: "Bu öğe izin verilen konumların dışında olduğu için dokunulmadı: \(path)")
        case .symbolicLink(let path): String(localized: "Bağlantı üzerinden erişilen öğe kaldırılmaz: \(path)")
        case .alreadyInProgress: String(localized: "Başka bir kaldırma işlemi sürüyor.")
        }
    }
}

/// The only places an uninstall may take something from. Every candidate is resolved with `realpath` and must
/// sit strictly inside one of these canonical roots: a symlinked folder along the way, a `..` component or an
/// item that moved since the scan is refused.
public struct UninstallScope: Sendable, Equatable {
    public let applicationRoots: [URL]
    public let libraryRoots: [URL]

    public init(applicationRoots: [URL], libraryRoots: [URL]) {
        self.applicationRoots = applicationRoots.compactMap { try? canonicalFileURL($0) }
        self.libraryRoots = libraryRoots.compactMap { try? canonicalFileURL($0) }
    }

    /// /Applications, ~/Applications and any folder the user added; ~/Library and /Library for leftovers.
    /// /System is never a root.
    public static func standard(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                                additionalApplicationRoots: [URL] = [], systemLibrary: URL? = UninstallPlanner.defaultSystemLibrary) -> Self {
        .init(applicationRoots: [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")] + additionalApplicationRoots,
              libraryRoots: [home.appendingPathComponent("Library")] + (systemLibrary.map { [$0] } ?? []))
    }

    public func validate(_ candidate: UninstallCandidate) throws {
        let url = candidate.request.url
        let path = url.path
        // `standardizedFileURL` would also rewrite /private/var to /var, so "." and ".." are rejected directly.
        guard path.hasPrefix("/"), !url.pathComponents.contains(".."), !url.pathComponents.contains("."),
              !path.contains("//") else { throw UninstallError.outsideAllowedRoots(path: path) }
        if let identity = lstatIdentity(path), identity.isSymbolicLink { throw UninstallError.symbolicLink(path: path) }
        guard let canonical = existingCanonicalPath(url) else { throw UninstallError.outsideAllowedRoots(path: path) }
        guard canonical == path else { throw UninstallError.symbolicLink(path: path) }
        let roots = candidate.request.applicationBundle ? applicationRoots : libraryRoots
        guard roots.contains(where: { canonical.hasPrefix($0.path + "/") }) else { throw UninstallError.outsideAllowedRoots(path: path) }
    }
}

public actor ApplicationInventory {
    public init() {}
    public static var defaultRoots: [URL] {
        [URL(fileURLWithPath: "/Applications"),
         FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications"),
         URL(fileURLWithPath: "/System/Applications")]
    }
    /// Roots are walked concurrently and bundles are read on a bounded task group, so a large /Applications
    /// does not hold up the rest. Cancelling the calling task stops every walker. A bundle reachable from two
    /// roots (a hard link or a nested root) is listed once, from the first root that holds it.
    public func scan(roots: [URL]? = nil) async throws -> [InstalledApplication] {
        let roots = (roots ?? Self.defaultRoots).compactMap { try? canonicalFileURL($0) }
        let bundles = try await withThrowingTaskGroup(of: (Int, [URL]).self) { group in
            for (index, root) in roots.enumerated() { group.addTask { (index, try Self.bundleURLs(in: root)) } }
            var found = [[URL]](repeating: [], count: roots.count)
            for try await (index, urls) in group { found[index] = urls }
            return found.flatMap { $0 }
        }
        let read = try await withThrowingTaskGroup(of: (Int, InstalledApplication?).self) { group in
            var results = [InstalledApplication?](repeating: nil, count: bundles.count)
            var next = 0
            func enqueue() {
                guard next < bundles.count else { return }
                let index = next, url = bundles[index]
                next += 1
                group.addTask { try Task.checkCancellation(); return (index, Self.read(url)) }
            }
            for _ in 0..<min(Self.readConcurrency, bundles.count) { enqueue() }
            while let (index, application) = try await group.next() {
                results[index] = application
                enqueue()
            }
            return results
        }
        var seen = Set<String>()
        let applications = read.compactMap { $0 }.filter { seen.insert($0.identity.objectKey).inserted }
        return applications.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static let readConcurrency = 8
    static let entryLimit = 20_000

    /// `.app` directories under `root`, at most four levels deep; symlinks are never followed.
    static func bundleURLs(in root: URL) throws -> [URL] {
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles], errorHandler: { _, _ in true }) else { return [] }
        var urls: [URL] = []
        var count = 0
        while let url = enumerator.nextObject() as? URL {
            count += 1
            if count.isMultiple(of: 256) { try Task.checkCancellation() }
            if count > entryLimit { break }
            if enumerator.level > 4 { enumerator.skipDescendants(); continue }
            guard let identity = try? FileIdentity.read(url) else { continue }
            // The enumerator never descends into a symlink. Calling skipDescendants on one would carry over to the
            // next directory and hide its apps.
            if identity.isSymbolicLink { continue }
            guard url.pathExtension.lowercased() == "app", identity.isDirectory else { continue }
            enumerator.skipDescendants()
            urls.append(url)
        }
        return urls
    }

    static func read(_ url: URL) -> InstalledApplication? {
        guard let data = try? Data(contentsOf: url.appendingPathComponent("Contents/Info.plist")),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let id = plist["CFBundleIdentifier"] as? String, !id.isEmpty,
              let identity = try? FileIdentity.read(url) else { return nil }
        let name = plist["CFBundleDisplayName"] as? String ?? plist["CFBundleName"] as? String ?? url.deletingPathExtension().lastPathComponent
        let channel: ApplicationChannel
        if url.path.hasPrefix("/System/") { channel = .system }
        else if url.pathComponents.contains("Setapp") || id.hasSuffix("-setapp") { channel = .setapp }
        else if FileManager.default.fileExists(atPath: url.appendingPathComponent("Contents/_MASReceipt/receipt").path) { channel = .appStore }
        else if plist["SUFeedURL"] != nil || FileManager.default.fileExists(atPath: url.appendingPathComponent("Contents/Frameworks/Sparkle.framework").path) { channel = .sparkle }
        else { channel = .unknown }
        return .init(url: url, name: name, bundleID: id,
                     version: plist["CFBundleShortVersionString"] as? String ?? "—",
                     build: plist["CFBundleVersion"] as? String ?? "—", channel: channel, identity: identity,
                     sipProtected: InstalledApplication.isSIPRestricted(url))
    }
}

public struct UninstallCandidate: Identifiable, Sendable {
    public var id: String { request.url.path }
    public let title: String
    public let containsUserData: Bool
    public private(set) var request: FileTrashRequest
    /// Lives in /Library rather than the user's Library: removing it asks for an administrator password.
    public var isSystemLevel = false
    /// Found by the app's exact name rather than its bundle identifier.
    public var matchedByName = false
    /// launchd job that must be stopped before its property list is removed.
    public var launchdLabel: String?
    /// Another installed copy with the same bundle identifier, which reads and writes this item too.
    public var usedByOtherCopy: URL?
    /// Ownership is proven by the bundle identifier and no other copy uses it: safe to take in a complete removal.
    /// A name match can be another app's or a command-line tool's folder, so it is only ever ticked by hand.
    public var isInCompleteRemoval: Bool { !matchedByName && usedByOtherCopy == nil }

    /// This item checked against what is on disk now, after a refused attempt (`FileTrashRequest.refreshed`).
    public func refreshed() -> UninstallCandidate {
        var copy = self
        copy.request = request.refreshed()
        return copy
    }
}

public struct UninstallPlan: Identifiable, Sendable {
    public var id: String { application.id }
    public let application: InstalledApplication
    public let candidates: [UninstallCandidate]
    public let createdAt: Date
    public let home: URL
    /// The machine-wide Library that was searched; nil when only the user's Library was.
    public var systemLibrary: URL?
    /// Bundle identifiers of the other installed applications the search steered clear of.
    public var siblingIDs: Set<String> = []
    /// The rest of the inventory, so a fresh plan keeps telling this app's data from theirs.
    public var others: [InstalledApplication] = []

    /// "Remove everything": the app and every leftover provably its own, user data included.
    public var completeSelection: Set<String> { Set(completeCandidates.map(\.id)) }
    public var completeCandidates: [UninstallCandidate] { candidates.filter(\.isInCompleteRemoval) }
    public var requiresAdministrator: Bool { candidates.contains(where: \.isSystemLevel) }
}

public enum UninstallPlanner {
    public static let defaultSystemLibrary = URL(fileURLWithPath: "/Library", isDirectory: true)

    public static func validateApplication(_ application: InstalledApplication) throws {
        if let reason = application.protectionReason { throw UninstallError.protectedApplication(name: application.name, reason: reason) }
        guard application.url.pathExtension.lowercased() == "app", application.identity.isDirectory,
              !application.identity.isSymbolicLink else { throw FileServiceError.outsideScope }
        guard try FileIdentity.read(application.url) == application.identity,
              ApplicationInventory.read(application.url)?.bundleID == application.bundleID else { throw FileServiceError.changed }
    }

    private struct Rule {
        let folder: String
        let title: String
        let userData: Bool
        let matches: (String) -> Bool
    }

    /// Bundle identifiers are case-insensitive on disk; `name` and `id` are lowercased before comparison.
    private static func rules(id: String, system: Bool) -> [Rule] {
        let id = id.lowercased()
        // A short identifier ("com", "net.x") is a prefix of countless unrelated names, so it only ever
        // matches exactly.
        let specific = id.split(separator: ".").count >= minimumIdentifierComponents
        func exact(_ name: String) -> Bool { name == id }
        func family(_ name: String) -> Bool { name == id || (specific && name.hasPrefix(id + ".")) }
        func plist(_ name: String) -> Bool { name.hasSuffix(".plist") && (name == id + ".plist" || (specific && name.hasPrefix(id + "."))) }
        func group(_ name: String) -> Bool { name == "group." + id || (specific && name.hasSuffix("." + id)) }
        if system {
            return [
                Rule(folder: "LaunchDaemons", title: String(localized: "Sistem arka plan hizmeti"), userData: false, matches: plist),
                Rule(folder: "LaunchAgents", title: String(localized: "Sistem başlangıç öğesi"), userData: false, matches: plist),
                Rule(folder: "PrivilegedHelperTools", title: String(localized: "Ayrıcalıklı yardımcı"), userData: false, matches: family),
                Rule(folder: "Application Support", title: String(localized: "Ortak uygulama verileri"), userData: true, matches: exact),
                Rule(folder: "Preferences", title: String(localized: "Ortak tercihler"), userData: true,
                     matches: { $0 == id + ".plist" }),
                Rule(folder: "Caches", title: String(localized: "Ortak önbellek"), userData: false, matches: family),
            ]
        }
        return [
            Rule(folder: "Caches", title: String(localized: "Önbellek"), userData: false, matches: family),
            Rule(folder: "Logs", title: String(localized: "Günlükler"), userData: false, matches: family),
            Rule(folder: "HTTPStorages", title: String(localized: "HTTP verileri"), userData: true, matches: family),
            Rule(folder: "Preferences", title: String(localized: "Tercihler"), userData: true, matches: plist),
            Rule(folder: "Preferences/ByHost", title: String(localized: "Bu Mac’e özel tercihler"), userData: true, matches: plist),
            Rule(folder: "Application Support", title: String(localized: "Uygulama verileri"), userData: true, matches: exact),
            Rule(folder: "Saved Application State", title: String(localized: "Kaydedilmiş durum"), userData: true,
                 matches: { $0 == id + ".savedstate" }),
            Rule(folder: "WebKit", title: String(localized: "Web verileri"), userData: true, matches: family),
            Rule(folder: "Containers", title: String(localized: "Uygulama kapsayıcısı"), userData: true, matches: family),
            Rule(folder: "Group Containers", title: String(localized: "Grup kapsayıcısı"), userData: true,
                 matches: group),
            Rule(folder: "Application Scripts", title: String(localized: "Uygulama betikleri"), userData: false, matches: family),
            Rule(folder: "Cookies", title: String(localized: "Çerezler"), userData: true, matches: { $0 == id + ".binarycookies" }),
            Rule(folder: "LaunchAgents", title: String(localized: "Başlangıç öğesi"), userData: false, matches: plist),
        ]
    }

    /// Folders that apps name after themselves instead of their bundle identifier.
    private static let nameKeyedFolders: [(folder: String, title: String, userData: Bool)] = [
        ("Application Support", String(localized: "Uygulama verileri (ada göre)"), true),
        ("Caches", String(localized: "Önbellek (ada göre)"), false),
        ("Logs", String(localized: "Günlükler (ada göre)"), false),
    ]

    /// Names too generic to prove ownership.
    private static let minimumNameLength = 4
    /// Folders named after a tool or a vendor rather than one app (Homebrew.app and the `brew` command share
    /// ~/Library/Caches/Homebrew), lowercased.
    private static let sharedFolderNames: Set<String> = ["homebrew", "google", "microsoft", "jetbrains", "apple", "yarn", "pip",
                                                         "node-gyp", "python", "java", "mozilla", "adobe"]
    /// Identifiers with fewer dot-separated parts than this are matched exactly, never by prefix.
    private static let minimumIdentifierComponents = 3

    /// Everything that provably belongs to the application: exact bundle identifier families in the user's
    /// Library and, when `systemLibrary` is given, in /Library; plus folders named exactly like the app.
    /// Vendor-wide folders (a shared prefix such as `com.vendor`) are never inferred. `siblingIDs` are the
    /// other installed applications' identifiers: an app named `com.x.Editor` must not take the data of an
    /// installed `com.x.Editor.beta` with it just because the names share a prefix.
    public static func plan(_ application: InstalledApplication, home: URL = FileManager.default.homeDirectoryForCurrentUser,
                            systemLibrary: URL? = defaultSystemLibrary, siblingIDs: Set<String> = [],
                            others: [InstalledApplication] = []) throws -> UninstallPlan {
        try validateApplication(application)
        let id = application.bundleID
        let others = others.filter { $0.url.standardizedFileURL != application.url.standardizedFileURL }
        let otherCopy = others.first { $0.bundleID.lowercased() == id.lowercased() }?.url
        guard id.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]+$"#, options: .regularExpression) != nil,
              !id.contains("..") else { throw FileServiceError.outsideScope }
        var candidates = [UninstallCandidate(title: String(localized: "Uygulama"), containsUserData: false,
            request: .init(url: application.url, identity: application.identity, root: application.url, applicationBundle: true))]
        var seen = Set([application.url.path])
        func add(_ url: URL, root: URL, title: String, userData: Bool, system: Bool, byName: Bool = false) {
            guard let identity = lstatIdentity(url.path), !identity.isSymbolicLink, seen.insert(url.path).inserted else { return }
            candidates.append(.init(title: title, containsUserData: userData,
                                    request: .init(url: url, identity: identity, root: root),
                                    isSystemLevel: system, matchedByName: byName,
                                    launchdLabel: launchdLabel(url, folder: root, system: system), usedByOtherCopy: otherCopy))
        }
        let library = try canonicalFileURL(home).appendingPathComponent("Library", isDirectory: true)
        // Only identifiers nested under this one can collide with its prefix matches; unrelated or ancestor
        // identifiers must never hide this application's own data.
        let siblings = Set((siblingIDs.union(others.map(\.bundleID))).map { $0.lowercased() }.filter { $0.hasPrefix(id.lowercased() + ".") })
        scan(library, rules: rules(id: id, system: false), siblings: siblings) { add($0, root: library, title: $1, userData: $2, system: false) }
        if let systemLibrary, let canonical = try? canonicalFileURL(systemLibrary) {
            scan(canonical, rules: rules(id: id, system: true), siblings: siblings) { add($0, root: canonical, title: $1, userData: $2, system: true) }
        }
        let otherNames = Set(others.flatMap(nameCandidates).map { $0.lowercased() })
        for name in nameCandidates(application) where !otherNames.contains(name.lowercased()) && !sharedFolderNames.contains(name.lowercased()) {
            for (folder, title, userData) in nameKeyedFolders {
                let url = library.appendingPathComponent(folder).appendingPathComponent(name)
                add(url, root: library, title: title, userData: userData, system: false, byName: true)
            }
        }
        return .init(application: application, candidates: candidates, createdAt: Date(), home: home,
                     systemLibrary: systemLibrary, siblingIDs: siblingIDs, others: others)
    }

    private static func nameCandidates(_ application: InstalledApplication) -> [String] {
        let names = [application.name, application.url.deletingPathExtension().lastPathComponent]
        var unique: [String] = []
        for name in names where name.count >= minimumNameLength && !name.contains("/") && !unique.contains(name) { unique.append(name) }
        return unique
    }

    /// True when `name` (lowercased) is the data of another installed application: its identifier or a family
    /// member of it.
    private static func belongsToSibling(_ name: String, siblings: Set<String>) -> Bool {
        siblings.contains { name == $0 || name.hasPrefix($0 + ".") || name.hasSuffix("." + $0) }
    }

    private static func scan(_ library: URL, rules: [Rule], siblings: Set<String>, found: (URL, String, Bool) -> Void) {
        for rule in rules {
            let directory = library.appendingPathComponent(rule.folder, isDirectory: true)
            guard let identity = lstatIdentity(directory.path), identity.isDirectory, !identity.isSymbolicLink,
                  let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { continue }
            for name in names.sorted() where rule.matches(name.lowercased()) && !belongsToSibling(name.lowercased(), siblings: siblings) {
                found(directory.appendingPathComponent(name), rule.title, rule.userData)
            }
        }
    }

    private static func launchdLabel(_ url: URL, folder: URL, system: Bool) -> String? {
        guard url.pathExtension == "plist", url.deletingLastPathComponent().lastPathComponent.hasPrefix("Launch"),
              let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let label = plist["Label"] as? String, AdministratorRemover.isValidLaunchdLabel(label) else { return nil }
        return label
    }
}

public enum UninstallProcessScope {
    /// Executable containment is component-bounded. Names, bundle-ID prefixes and parent PIDs are not
    /// ownership proof.
    public static func contains(_ executable: String, applicationURL: URL) -> Bool {
        guard executable.hasPrefix("/"), applicationURL.isFileURL,
              applicationURL.standardizedFileURL.pathExtension.lowercased() == "app" else { return false }
        let root = applicationURL.standardizedFileURL.resolvingSymlinksInPath().path
        let path = URL(fileURLWithPath: executable).standardizedFileURL.resolvingSymlinksInPath().path
        return path.hasPrefix(root + "/")
    }
}

public struct HomebrewCask: Identifiable, Sendable, Equatable {
    public var id: String { token }
    public let token: String
    public let name: String
    public let installedVersion: String
    public let currentVersion: String
    public let applicationNames: [String]
    public let outdated: Bool
    public let pinned: Bool
    /// Where the cask put its apps: its install folder (`--appdir`) joined with each app's target name. Empty
    /// for outdated-list entries, which do not say.
    public var applicationPaths: [String] = []
}

public enum HomebrewError: Error, LocalizedError {
    case unavailable, failed(String), malformed, invalidToken, notInstalled
    /// Another Homebrew change in MacPocket is running (`HomebrewOperationGate`).
    case busy(String)
    public var errorDescription: String? {
        switch self {
        case .busy(let running): String(localized: "Önce süren işlem bitmeli: \(running)")
        case .unavailable: String(localized: "Homebrew bulunamadı. Homebrew güncellemeleri bu Mac'te kullanılamıyor.")
        case .failed(let output): String(localized: "Homebrew işlemi tamamlanamadı: \(output.suffix(2000))")
        case .malformed: String(localized: "Homebrew yanıtı okunamadı.")
        case .invalidToken: String(localized: "Geçersiz uygulama kimliği.")
        case .notInstalled: String(localized: "Bu uygulama Homebrew'ün kurulu listesinde bulunmuyor.")
        }
    }
}

public actor HomebrewApplications {
    public init() {}
    public func installed() async throws -> [HomebrewCask] {
        let output = try await command(["info", "--cask", "--installed", "--json=v2"], timeout: 60)
        let caskroom = HomebrewLocator.locate().map { URL(fileURLWithPath: $0).deletingLastPathComponent().deletingLastPathComponent().appending(path: "Caskroom") }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return try Self.decodeInstalled(output) { token in
            let configuration = caskroom.flatMap { try? String(contentsOf: $0.appending(path: "\(token)/.metadata/config.json"), encoding: .utf8) }
            return Self.applicationDirectory(configuration: configuration, home: home)
        }
    }

    /// Homebrew's default install folder for apps.
    static let defaultApplicationDirectory = "/Applications"

    /// The app folder a cask was installed with, from `Caskroom/<token>/.metadata/config.json`: an explicit
    /// `--appdir` wins over the default of that install; the standard folder when the file says neither.
    static func applicationDirectory(configuration: String?, home: String) -> String {
        guard let configuration, let object = try? JSONSerialization.jsonObject(with: Data(configuration.utf8)) as? [String: Any] else {
            return defaultApplicationDirectory
        }
        let folder = ["explicit", "default"].lazy.compactMap { (object[$0] as? [String: Any])?["appdir"] as? String }.first { !$0.isEmpty }
        guard let folder else { return defaultApplicationDirectory }
        return folder.hasPrefix("~/") ? home + folder.dropFirst() : folder
    }

    /// The cask that installed the app at `path`, decided by the path itself: another copy with the same name in
    /// another folder was put there by hand, and brew would remove the other one.
    public static func cask(managing path: String, in casks: [HomebrewCask],
                            resolve: (String) -> String = { URL(fileURLWithPath: $0).standardizedFileURL.resolvingSymlinksInPath().path }) -> HomebrewCask? {
        let target = resolve(path)
        return casks.first { $0.applicationPaths.contains { resolve($0) == target } }
    }
    public func updates() async throws -> [HomebrewCask] {
        let output = try await command(["outdated", "--cask", "--json=v2"], timeout: 60)
        return try Self.decodeUpdates(output)
    }
    public func upgrade(_ token: String) async throws -> String {
        guard Self.validToken(token) else { throw HomebrewError.invalidToken }
        let applications = try await installed()
        guard applications.contains(where: { $0.token == token && !$0.pinned }) else { throw HomebrewError.notInstalled }
        return try await exclusively("brew upgrade --cask \(token)") { try await command(["upgrade", "--cask", token], timeout: 600) }
    }
    /// - Parameter environment: what a person-started removal adds so sudo steps of the cask's uninstall
    ///   (`pkgutil`, `launchctl`) can ask for the password in MacPocket (`HomebrewAskpass`).
    /// - Parameter onOutput: brew's output as it comes, so a password prompt can tell a rejected password
    ///   ("Sorry, try again") from a second step that asks.
    public func uninstall(_ token: String, environment: [String: String] = [:],
                          onOutput: @escaping @Sendable (String) -> Void = { _ in }) async throws -> String {
        guard Self.validToken(token) else { throw HomebrewError.invalidToken }
        guard try await installed().contains(where: { $0.token == token }) else { throw HomebrewError.notInstalled }
        guard let executable = HomebrewLocator.locate() else { throw HomebrewError.unavailable }
        return try await exclusively("brew uninstall --cask \(token)") {
            try await Self.streamed(executable, ["uninstall", "--cask", token], timeout: 600,
                                    environment: Self.commandEnvironment(adding: environment), onOutput: onOutput)
        }
    }

    /// Runs a changing brew command with its output handed over line by line; a non-zero exit is a failure
    /// carrying that output.
    static func streamed(_ executable: String, _ arguments: [String], timeout: TimeInterval, environment: [String: String],
                         onOutput: @escaping @Sendable (String) -> Void) async throws -> String {
        let result = try await BoundedProcess.stream(executable, arguments, timeout: timeout, environment: environment, onOutput: onOutput)
        guard result.status == 0 else { throw HomebrewError.failed(result.output) }
        return result.output
    }

    /// Holds the gate the Developer page's Homebrew tab shares, so two changes never run at once.
    private func exclusively(_ label: String, _ work: () async throws -> String) async throws -> String {
        guard await HomebrewOperationGate.shared.enter(label) else {
            throw HomebrewError.busy(await HomebrewOperationGate.shared.running ?? label)
        }
        do {
            let output = try await work()
            await HomebrewOperationGate.shared.leave()
            return output
        } catch {
            await HomebrewOperationGate.shared.leave()
            throw error
        }
    }

    static func validToken(_ token: String) -> Bool {
        !token.isEmpty && token.range(of: #"^[a-z0-9][a-z0-9+_.@-]*$"#, options: .regularExpression) != nil
            && !token.contains("..")
    }
    static func decodeUpdates(_ output: String) throws -> [HomebrewCask] {
        let object = try jsonObject(output)
        guard let casks = object["casks"] as? [[String: Any]] else { throw HomebrewError.malformed }
        return casks.compactMap { item in
            guard let token = item["name"] as? String, validToken(token),
                  let current = item["current_version"] as? String,
                  let versions = item["installed_versions"] as? [String] else { return nil }
            return .init(token: token, name: token, installedVersion: versions.joined(separator: ", "),
                         currentVersion: current, applicationNames: [], outdated: true, pinned: item["pinned"] as? Bool ?? false)
        }
    }
    static func decodeInstalled(_ output: String, applicationDirectory: (String) -> String = { _ in defaultApplicationDirectory }) throws -> [HomebrewCask] {
        let object = try jsonObject(output)
        guard let casks = object["casks"] as? [[String: Any]] else { throw HomebrewError.malformed }
        return casks.compactMap { item in
            guard let token = item["token"] as? String, validToken(token) else { return nil }
            let artifacts = item["artifacts"] as? [[String: Any]] ?? []
            let apps = artifacts.compactMap { $0["app"] as? [Any] }
            let names = apps.flatMap { $0 }.compactMap { $0 as? String }.filter { $0.hasSuffix(".app") }
            let folder = applicationDirectory(token)
            // `app "Source.app", target: "Name.app"`: the target names the installed copy, relative to the folder
            // unless it is a full path.
            let paths = apps.compactMap { app -> String? in
                guard let source = app.first as? String, source.hasSuffix(".app") else { return nil }
                let target = app.dropFirst().compactMap { ($0 as? [String: Any])?["target"] as? String }.first
                    ?? URL(fileURLWithPath: source).lastPathComponent
                return target.hasPrefix("/") ? target : folder + "/" + target
            }
            return .init(token: token, name: (item["name"] as? [String])?.first ?? token,
                         installedVersion: item["installed"] as? String ?? "—",
                         currentVersion: item["version"] as? String ?? "—", applicationNames: names,
                         outdated: item["outdated"] as? Bool ?? false, pinned: item["pinned"] as? Bool ?? false, applicationPaths: paths)
        }
    }
    private static func jsonObject(_ output: String) throws -> [String: Any] {
        guard let start = output.firstIndex(of: "{"), let end = output.lastIndex(of: "}"), start <= end,
              let object = try JSONSerialization.jsonObject(with: Data(output[start...end].utf8)) as? [String: Any] else {
            throw HomebrewError.malformed
        }
        return object
    }

    /// brew's environment: a fixed base, plus only the password-helper variables a person-started step adds.
    static func commandEnvironment(adding extra: [String: String] = [:]) -> [String: String] {
        let base = ["PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
                    "HOME": FileManager.default.homeDirectoryForCurrentUser.path,
                    "TMPDIR": FileManager.default.temporaryDirectory.path,
                    "LANG": "en_US.UTF-8", "LC_ALL": "en_US.UTF-8",
                    "HOMEBREW_NO_AUTO_UPDATE": "1", "HOMEBREW_NO_ANALYTICS": "1", "HOMEBREW_NO_ENV_HINTS": "1"]
        let allowed: Set<String> = [HomebrewAskpass.helperVariable, HomebrewAskpass.runVariable]
        return base.merging(extra.filter { allowed.contains($0.key) }) { current, _ in current }
    }

    private func command(_ arguments: [String], timeout: TimeInterval) async throws -> String {
        guard let executable = HomebrewLocator.locate() else { throw HomebrewError.unavailable }
        // stderr stays separate so JSON on stdout parses; a long upgrade is never killed for being chatty,
        // and cancellation interrupts brew first so it can stop its own child processes.
        let runner = SystemDiagnosticCommandRunner(executable: executable, arguments: arguments, timeout: timeout, outputLimit: 4_194_304,
            environment: Self.commandEnvironment(),
            separateErrorOutput: true, stopOnOutputLimit: false, interruptGracePeriod: 10)
        let result = try await withTaskCancellationHandler {
            try await BlockingWork.run { try runner.execute() }
        } onCancel: { runner.cancel() }
        guard result.exitCode == 0 else {
            throw HomebrewError.failed([result.errorOutput, result.output].filter { !$0.isEmpty }.joined(separator: "\n"))
        }
        return result.output
    }
}
